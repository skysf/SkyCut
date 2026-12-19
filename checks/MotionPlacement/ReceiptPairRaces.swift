import Foundation
import SrtFlowWebMotionKit
@testable import SrtFlow

// Codex CXSHOTS3 B1–B3 (docs/plans/2026-12-18-code-shots.md, section 7.6), each red without its fix:
// - a receipt from before code shots, left where a clean-up deleted the movie, never vouches for the new movie, also when
//   publication stops between the movie and its receipt (B1);
// - a commit carried into its project's new folder takes the valid pair there with that movie's own facts, and publishes its
//   own pair under a name of its own beside a file that has its movie's name (B2; CXSHOTS6 R1);
// - a Save As never puts a receipt that binds nothing beside a movie that is there on its own (B2);
// - the file a receipt binds is the one publication staged, never one that replaced it at the place (B3);
// - a Save As carrying into a place while a render publishes there waits for it, then keeps that pair (B3).
// Codex CXSHOTS4: a pair taken there counts as a cache hit (C1); a Save As refuses a file there that isn't the clip's movie, and takes
// one that is (C2); a movie a project shows as an ordinary file is never replaced (C2); a movie that can't go in keeps the receipt
// it had (B1's note).
@MainActor func runMotionReceiptRaceChecks(_ root: URL) async throws {
    let fixture = try MotionFixture(root: root.appendingPathComponent("receipt-races"))
    defer { _ = OpenProjects.shared.close(fixture.project) }
    let clip = try await WebMotionActions.place(record: fixture.record, at: 2, project: fixture.project).clip
    // Pairs of their own, in folders no project uses: an open project's recovery would render a deleted movie again meanwhile.
    try await legacyReceiptNeverVouches(try await loosePair(fixture, "LEGACY"))
    try await commitTakesThePairThere(fixture)
    try await commitKeepsAnUnboundMovie(fixture)
    try saveAsVouchesOnlyWithBoundReceipts(fixture, clip: clip)
    try await installedFileIsTheStagedOne(try await loosePair(fixture, "STAGED"))
    try await carryWaitsForPublication(try await loosePair(fixture, "CARRIED"))
    try await plainNeverReplaced(try await loosePair(fixture, "PLAIN"))
    try await failedInstallKeepsReceipt(try await loosePair(fixture, "KEPT"))
    try await takenMeanwhileKeepsReceipt(try await loosePair(fixture, "TAKEN"))
}

/// A record with its own words, rendered into a folder of its own that no project uses.
private struct LoosePair {
    let record: WebMotionClipRecord
    let movie: URL
}

@MainActor private func loosePair(_ fixture: MotionFixture, _ text: String) async throws -> LoosePair {
    var record = fixture.record
    record.parametersJSON = "{\"color\":\"#5566aa\",\"text\":\"\(text)\"}"
    let made = try await WebMotionCache.render(record, directory: fixture.root.appendingPathComponent("loose-\(text)/SkyCut/Motion"))
    return LoosePair(record: record, movie: made.file)
}

/// The receipt beside `movie` as one from before code shots: no hash, no identity.
private func makeLegacy(_ movie: URL) throws {
    guard var receipt = WebMotionReceipts.read(beside: movie) else { throw CocoaError(.fileReadNoSuchFile) }
    (receipt.movieSHA256, receipt.movieBytes, receipt.movieFile) = (nil, nil, nil)
    try JSONEncoder().encode(receipt).write(to: WebMotionReceipts.url(beside: movie))
}

@MainActor private func legacyReceiptNeverVouches(_ pair: LoosePair) async throws {
    let movie = pair.movie
    try makeLegacy(movie)
    try FileManager.default.removeItem(at: movie)
    WebMotionReceipts.afterMovieForChecks = { _ in throw CocoaError(.fileWriteOutOfSpace) }
    _ = try? await WebMotionCache.render(pair.record, directory: movie.deletingLastPathComponent())
    WebMotionReceipts.afterMovieForChecks = nil
    motionRequire(FileManager.default.fileExists(atPath: movie.path) && WebMotionReceipts.hit(movie) == nil,
                  "publication stopped between the movie and its receipt leaves no hit, also where a receipt from before code shots was left")
    let left = try Data(contentsOf: movie)
    let again = try await WebMotionCache.render(pair.record, directory: movie.deletingLastPathComponent())
    motionRequire(!again.cacheHit && WebMotionReceipts.read(beside: again.file)?.movieSHA256 != nil,
                  "…and the next request renders again and publishes a bound pair")
    motionRequire(again.file != movie && (try? Data(contentsOf: movie)) == left, "…under a name of its own, the movie left there as it is (CXSHOTS6 R1)")
}

/// A Save As to `name` while `record` renders for the fixture's project; returns the placement.
@MainActor private func placeSavingAs(_ fixture: MotionFixture, _ record: WebMotionClipRecord, to moved: URL,
                                      at start: Double) async throws -> WebMotionActions.Placement {
    WebMotionActions.beforeFolderCheckForChecks = { project in
        WebMotionActions.beforeFolderCheckForChecks = nil
        motionRequire(project.saveDocument(as: moved), "the Save As during the render is written")
    }
    defer { WebMotionActions.beforeFolderCheckForChecks = nil }
    return try await WebMotionActions.place(record: record, at: start, project: fixture.project)
}

@MainActor private func commitTakesThePairThere(_ fixture: MotionFixture) async throws {
    var record = fixture.record
    record.parametersJSON = ##"{"color":"#aa4411","text":"THERE"}"##
    let moved = fixture.root.appendingPathComponent("race-there/Moved.skycut")
    // Another render of the fingerprint is there already, with facts of its own (a render time nobody else has).
    let there = try await WebMotionCache.render(record, directory: WebMotionProjectFiles.directory(for: moved))
    guard var receipt = WebMotionReceipts.read(beside: there.file) else { return motionRequire(false, "the render there has a receipt") }
    receipt.timing.totalSeconds = 4242
    try JSONEncoder().encode(receipt).write(to: WebMotionReceipts.url(beside: there.file))
    let placed = try await placeSavingAs(fixture, record, to: moved, at: 8)
    motionRequire(placed.clip.sourceURL.standardizedFileURL == there.file.standardizedFileURL
                    && placed.rendered.result.timing.totalSeconds == 4242 && placed.rendered.cacheHit,
                  "a commit carried into a folder holding a valid pair of its fingerprint takes that pair's own facts, not its render's "
                    + "(\(placed.rendered.result.timing.totalSeconds) s)")
}

@MainActor private func commitKeepsAnUnboundMovie(_ fixture: MotionFixture) async throws {
    var record = fixture.record
    record.parametersJSON = ##"{"color":"#11aa44","text":"UNBOUND"}"##
    let scratch = try await WebMotionCache.render(record, directory: fixture.root.appendingPathComponent("race-scratch/SkyCut/Motion"))
    let moved = fixture.root.appendingPathComponent("race-unbound/Moved.skycut")
    let place = WebMotionProjectFiles.directory(for: moved).appendingPathComponent(scratch.file.lastPathComponent)
    try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
    let left = Data(repeating: 7, count: 4096)
    try left.write(to: place)
    let placed = try await placeSavingAs(fixture, record, to: moved, at: 12)
    let bound = WebMotionReceipts.hit(placed.clip.sourceURL)
    motionRequire(placed.clip.sourceURL.deletingLastPathComponent().standardizedFileURL == place.deletingLastPathComponent().standardizedFileURL
                    && placed.clip.sourceURL.lastPathComponent != place.lastPathComponent && bound != nil
                    && bound?.movieSHA256 == (try? WebMotionMovieDigest.sha256(of: placed.clip.sourceURL).digest)
                    && placed.clip.webMotion?.provenance?.fingerprint == WebMotionProjectFiles.fingerprint(ofMovie: placed.clip.sourceURL.lastPathComponent)
                    && (placed.clip.info?.duration ?? 0) > 0.4,
                  "a commit into a folder where another file has its movie's name publishes its pair under a name of its own, with its facts")
    motionRequire((try? Data(contentsOf: place)) == left, "…and the file that was there stays as it is (CXSHOTS6 R1)")
}

@MainActor private func saveAsVouchesOnlyWithBoundReceipts(_ fixture: MotionFixture, clip: EditClip) throws {
    let movie = clip.sourceURL
    let bound = try Data(contentsOf: WebMotionReceipts.url(beside: movie))
    defer { try? bound.write(to: WebMotionReceipts.url(beside: movie)) }
    try makeLegacy(movie)
    let copy = fixture.root.appendingPathComponent("race-legacy/Copy.skycut")
    let place = WebMotionProjectFiles.directory(for: copy).appendingPathComponent(movie.lastPathComponent)
    try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
    // The movie itself, there on its own (an older save carried no receipts).
    try FileManager.default.copyItem(at: movie, to: place)
    var state = TimelineState()
    state.overlayTracks = [EditLane(clips: [clip])]
    _ = try VideoEditProjectIO.save(state, to: copy)
    motionRequire(!FileManager.default.fileExists(atPath: WebMotionReceipts.url(beside: place).path) && WebMotionReceipts.hit(place) == nil,
                  "a Save As never puts a receipt that binds nothing beside a movie that is there on its own")
    // Other bytes there under the movie's name: the save is refused, never pointing the clip at them (CXSHOTS4 C2).
    let garbage = fixture.root.appendingPathComponent("race-garbage/Copy.skycut")
    let junk = WebMotionProjectFiles.directory(for: garbage).appendingPathComponent(movie.lastPathComponent)
    try FileManager.default.createDirectory(at: junk.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(repeating: 9, count: 4096).write(to: junk)
    motionRequire((try? VideoEditProjectIO.save(state, to: garbage)) == nil && !FileManager.default.fileExists(atPath: garbage.path),
                  "a Save As over other bytes under the movie's name is refused")
}

/// A movie a project shows as an ordinary file (its `.plain` mark), without a receipt that makes a hit: never replaced (CXSHOTS4 C2);
/// a render of its key takes a name of its own (CXSHOTS6 R1, R4).
@MainActor private func plainNeverReplaced(_ pair: LoosePair) async throws {
    let movie = pair.movie, bytes = try Data(contentsOf: movie)
    try FileManager.default.removeItem(at: WebMotionReceipts.url(beside: movie))
    try Data("plain".utf8).write(to: WebMotionProjectFiles.plainMark(beside: movie))
    let rendered = try? await WebMotionCache.render(pair.record, directory: movie.deletingLastPathComponent())
    motionRequire(rendered.map { $0.file != movie && WebMotionReceipts.hit($0.file) != nil } == true && (try? Data(contentsOf: movie)) == bytes,
                  "a movie a project shows as an ordinary file is never replaced: a render of its key takes a name of its own")
}

/// The movie can't go in (the rename fails): the receipt at the place is the one it had (CXSHOTS4, B1's note).
@MainActor private func failedInstallKeepsReceipt(_ pair: LoosePair) async throws {
    let movie = pair.movie, receipt = try Data(contentsOf: WebMotionReceipts.url(beside: movie))
    WebMotionCacheFiles.beforeInstallForChecks = { place in
        guard place.standardizedFileURL == movie.standardizedFileURL else { return }
        throw CocoaError(.fileWriteOutOfSpace)
    }
    let rendered = try? await WebMotionCache.render(pair.record, directory: movie.deletingLastPathComponent(), force: true)
    WebMotionCacheFiles.beforeInstallForChecks = nil
    motionRequire(rendered == nil && (try? Data(contentsOf: WebMotionReceipts.url(beside: movie))) == receipt && WebMotionReceipts.hit(movie) != nil,
                  "a movie that can't go in leaves the pair as it was, its receipt included")
}

/// Another SkyCut's movie takes the name right before the rename: the receipt set aside (left there without its movie) comes back as it
/// was, the other movie stays, and the render takes the next name.
@MainActor private func takenMeanwhileKeepsReceipt(_ pair: LoosePair) async throws {
    let movie = pair.movie, folder = movie.deletingLastPathComponent(), receipt = try Data(contentsOf: WebMotionReceipts.url(beside: movie))
    try FileManager.default.removeItem(at: movie)
    WebMotionCacheFiles.beforeInstallForChecks = { place in
        if place.standardizedFileURL == movie.standardizedFileURL { try Data("theirs".utf8).write(to: place) }
    }
    let rendered = try? await WebMotionCache.render(pair.record, directory: folder)
    WebMotionCacheFiles.beforeInstallForChecks = nil
    let aside = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".motion-receipt-before-") }
    motionRequire(rendered.map { $0.file != movie && WebMotionReceipts.hit($0.file) != nil } == true && (try? Data(contentsOf: movie)) == Data("theirs".utf8)
                    && (try? Data(contentsOf: WebMotionReceipts.url(beside: movie))) == receipt && aside.isEmpty,
                  "a name taken right before the rename: the receipt that was there comes back, the other movie stays: \(aside)")
}

@MainActor private func installedFileIsTheStagedOne(_ pair: LoosePair) async throws {
    let movie = pair.movie
    try FileManager.default.removeItem(at: WebMotionReceipts.url(beside: movie))
    try FileManager.default.removeItem(at: movie)
    // Another writer replaces the file right after publication renamed it in: same size, other bytes, another inode.
    WebMotionReceipts.afterMovieForChecks = { place in
        let bytes = try Data(contentsOf: place)
        let other = place.deletingLastPathComponent().appendingPathComponent(".replacement-\(UUID().uuidString).mov")
        try Data(bytes.reversed()).write(to: other)
        guard rename(other.path, place.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
    _ = try? await WebMotionCache.render(pair.record, directory: movie.deletingLastPathComponent())
    WebMotionReceipts.afterMovieForChecks = nil
    motionRequire(FileManager.default.fileExists(atPath: movie.path) && WebMotionReceipts.hit(movie) == nil,
                  "a file that replaced the published movie at its place is never bound to the render's hash")
    let again = try await WebMotionCache.render(pair.record, directory: movie.deletingLastPathComponent())
    motionRequire(!again.cacheHit && WebMotionReceipts.hit(again.file) != nil, "…and the next request renders again and publishes a pair")
}

@MainActor private func carryWaitsForPublication(_ pair: LoosePair) async throws {
    let movie = pair.movie
    // A copy of the pair elsewhere, to be carried into the place by a Save As while a render publishes there.
    let elsewhere = movie.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Elsewhere")
    try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
    let source = elsewhere.appendingPathComponent(movie.lastPathComponent)
    try FileManager.default.copyItem(at: movie, to: source)
    try FileManager.default.copyItem(at: WebMotionReceipts.url(beside: movie), to: WebMotionReceipts.url(beside: source))
    try FileManager.default.removeItem(at: movie)
    try FileManager.default.removeItem(at: WebMotionReceipts.url(beside: movie))
    let times = CarryTimes()
    WebMotionCacheFiles.beforeInstallForChecks = { place in
        guard place.standardizedFileURL == movie.standardizedFileURL else { return }
        Thread { try? WebMotionProjectFiles.carry(source, to: movie); times.set(carried: Date()) }.start()
        Thread.sleep(forTimeInterval: 0.5)
        times.set(installing: Date())
    }
    let rendered = try await WebMotionCache.render(pair.record, directory: movie.deletingLastPathComponent())
    WebMotionCacheFiles.beforeInstallForChecks = nil
    for _ in 0..<50 where times.carried == nil { try await Task.sleep(nanoseconds: 100_000_000) }
    let carriedAfter = times.carried.flatMap { carried in times.installing.map { carried > $0 } } ?? false
    motionRequire(carriedAfter && WebMotionReceipts.hit(movie)?.movieSHA256 == rendered.result.movieSHA256,
                  "a Save As carrying into a place while a render publishes there waits for it, then keeps that pair")
}

private final class CarryTimes: @unchecked Sendable {
    private let lock = NSLock()
    private var carriedAt: Date?
    private var installingAt: Date?
    var carried: Date? { lock.withLock { carriedAt } }
    var installing: Date? { lock.withLock { installingAt } }
    func set(carried: Date) { lock.withLock { carriedAt = carried } }
    func set(installing: Date) { lock.withLock { installingAt = installing } }
}
