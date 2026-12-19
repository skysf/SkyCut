import Foundation
import SrtFlowMCPKit
import SrtFlowWebMotionKit
@testable import SrtFlow

// Codex CXSHOTS6 R1, R2 and R4 through the real cache, helper and AI calls, each red without its fix: a movie another clip or an undo
// step may use is never replaced, whatever its receipt says (a render that can't take it goes under the next name); a receipt set aside
// comes back or stays under a name of its own, and nothing that isn't a receipt is ever moved or removed; a cleaned-up shot drawn in
// parts is refused a range with Render Again as the next step, which keeps its parts, and after which the range works.

@MainActor func runMotionShotRepairChecks(_ fixture: MotionFixture) async throws {
    let project = fixture.project
    let placed = try await WebMotionActions.place(record: ShotPage.record(fixture, ["late": "#e0e0e0", "seed": 11.0]), at: 50, project: project)
    let part = try await WebMotionActions.place(record: ShotPage.revised(placed.clip, ["late": "#ffbf00", "from": 0.5]), replacing: placed.clip.id,
                                                range: 0.5...1.0, project: project)
    try await rejectedPairStays(fixture, part.clip)
    try await cleanedShotComesBack(fixture, part.clip)
    try await receiptsSetAside(fixture)
    try await notAReceiptStays(fixture)
}

/// A valid pair at the composite's name whose frames don't draw as its recipe recorded (another movie's receipt): recovery draws the
/// composite again under the next name; the pair that was there stays, byte for byte.
@MainActor private func rejectedPairStays(_ fixture: MotionFixture, _ clip: EditClip) async throws {
    let movie = clip.sourceURL, url = WebMotionReceipts.url(beside: movie)
    let original = try Data(contentsOf: url), bytes = try Data(contentsOf: movie)
    guard var receipt = WebMotionReceipts.hit(movie), let record = clip.webMotion else { return motionRequire(false, "the composite has its pair") }
    receipt.frameHashes = receipt.frameHashes.map { _ in String(repeating: "0", count: 64) }
    try JSONEncoder().encode(receipt).write(to: url)
    defer { try? original.write(to: url) }
    let tampered = try Data(contentsOf: url)
    let drawn = try? await WebMotionCache.render(record, directory: movie.deletingLastPathComponent(), policy: .recorded)
    motionRequire(drawn.map { $0.file != movie && !$0.cacheHit } == true && (try? Data(contentsOf: movie)) == bytes && (try? Data(contentsOf: url)) == tampered,
                  "a valid pair that can't stand for a render is never replaced: the render takes the next name: \(String(describing: drawn?.file.lastPathComponent))")
}

/// A shot drawn in parts whose movie was cleaned up: the range's next step is Render Again (a whole render would drop its parts), and it works.
@MainActor private func cleanedShotComesBack(_ fixture: MotionFixture, _ clip: EditClip) async throws {
    let project = fixture.project, movie = clip.sourceURL, id = AIShortIDs(state: project.state).short(clip.id)
    let parts = project.state.clip(with: clip.id)?.webMotion?.parts
    try WebMotionProjectFiles.CleanMark(cleanedAt: Date(), bytes: 1_000_000, seconds: 1).write(beside: movie)
    try FileManager.default.removeItem(at: movie)
    try? FileManager.default.removeItem(at: WebMotionReceipts.url(beside: movie))
    let range: [String: JSONValue] = ["clip_id": .string(id), "parameters": ["late": "#22cc88"], "range": [0.5, 1.0]]
    let refused = try await fixture.completed(try await fixture.call(range))
    motionRequire(refused.failed && refused.payload["reason"]?.stringValue == "movie_cleaned" && refused.payload["next_step"]?.stringValue?.contains("restore=true") == true,
                  "a range over a cleaned-up shot drawn in parts is refused with Render Again as the next step: \(refused.payload)")
    let restored = try await finished(fixture, try await fixture.call(["restore": true]))
    motionRequire(restored == "done", "Render Again of the project's cleaned-up motions finishes: \(restored)")
    let back = project.state.clip(with: clip.id)
    motionRequire(back?.webMotion?.parts?.parts.map(\.drawn) == parts?.parts.map(\.drawn) && parts != nil
                    && back.map { FileManager.default.fileExists(atPath: $0.sourceURL.path) } == true,
                  "…Render Again draws it again with its parts as they were")
    let drawn = try await fixture.completed(try await fixture.call(range))
    motionRequire(!drawn.failed && project.state.clip(with: clip.id)?.webMotion?.parts != nil, "…and then the range works: \(drawn.payload)")
}

/// The status a job ends with (a restore's answer is in its detail, not a result).
@MainActor private func finished(_ fixture: MotionFixture, _ started: AIToolResult) async throws -> String {
    guard let id = started.payload["job_id"]?.stringValue else { return started.isError ? "refused" : "no job: \(started.payload)" }
    let deadline = Date().addingTimeInterval(90)
    while Date() < deadline {
        let answer = try await AICallContext.$current.withValue(fixture.context) { try await AIExportTools.job(AIToolArguments(["job_id": .string(id), "wait_seconds": 1])) }
        if let status = answer.payload["status"]?.stringValue, ["done", "failed", "cancelled"].contains(status) { return status }
    }
    return "still running"
}

/// A forced render whose movie can't go in, with something in the way of the receipt it set aside: the receipt stays under its own name, and
/// the error says which (R2); with nothing in the way it comes back (checks/MotionPlacement/ReceiptPairRaces.swift).
@MainActor private func receiptsSetAside(_ fixture: MotionFixture) async throws {
    var record = fixture.record
    record.parametersJSON = ##"{"color":"#445566","text":"ASIDE"}"##
    let folder = fixture.root.appendingPathComponent("aside/SkyCut/Motion")
    let movie = try await WebMotionCache.render(record, directory: folder).file
    let receipt = WebMotionReceipts.url(beside: movie), bytes = try Data(contentsOf: receipt)
    WebMotionCacheFiles.beforeInstallForChecks = { place in
        guard place.standardizedFileURL == movie.standardizedFileURL else { return }
        // Something takes the receipt's place meanwhile, and the drive is full.
        try Data("in the way".utf8).write(to: WebMotionReceipts.url(beside: place))
        throw CocoaError(.fileWriteOutOfSpace)
    }
    var message = ""
    do { _ = try await WebMotionCache.render(record, directory: folder, force: true) } catch { message = WebMotionUIError.message(error) }
    WebMotionCacheFiles.beforeInstallForChecks = nil
    let kept = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter { $0.hasPrefix(".motion-receipt-before-") } ?? []
    motionRequire(kept.count == 1 && message.contains(kept.first ?? "-") && (try? Data(contentsOf: folder.appendingPathComponent(kept.first ?? "-"))) == bytes
                    && (try? Data(contentsOf: receipt)) == Data("in the way".utf8),
                  "a receipt that can't go back where it was is kept under its own name, and the error says which: \(message)")
}

/// A folder where a movie's receipt goes: never moved or removed; the render takes the next name (R2).
@MainActor private func notAReceiptStays(_ fixture: MotionFixture) async throws {
    var record = fixture.record
    record.parametersJSON = ##"{"color":"#665544","text":"FOLDER"}"##
    let scratch = try await WebMotionCache.render(record, directory: fixture.root.appendingPathComponent("folder-scratch/SkyCut/Motion"))
    let folder = fixture.root.appendingPathComponent("folder/SkyCut/Motion")
    let movie = folder.appendingPathComponent(scratch.file.lastPathComponent), inside = WebMotionReceipts.url(beside: movie).appendingPathComponent("kept.txt")
    try FileManager.default.createDirectory(at: inside.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("kept".utf8).write(to: inside)
    let rendered = try? await WebMotionCache.render(record, directory: folder)
    motionRequire(rendered.map { $0.file != movie && WebMotionReceipts.hit($0.file) != nil } == true && (try? Data(contentsOf: inside)) == Data("kept".utf8),
                  "a folder at a receipt's place is never moved or removed: the render takes the next name: \(String(describing: rendered?.file.lastPathComponent))")
}
