import Foundation
import SrtFlowMCPKit
import SrtFlowWebMotionKit
@testable import SrtFlow

// Code shots through the real App and helper (docs/plans/2026-12-18-code-shots.md, sections 5.3, 7.1–7.7): a render records its
// moments; part of a shot drawn over its movie keeps the rest byte for byte and records its recipe, the earlier page and the movie it
// kept samples of, under a key of its own; one undo step back and forth; an unchanged call keeps the composite, a changed whole
// render drops the recipe and says so; a deleted composite is drawn again from its recipe, drawn the same, with no undo step; a recipe
// that can't be read is left missing with the reason; each refusal (length, a receipt from before, a clean-up under way, every frame,
// another key) has its reason and changes nothing.

/// The `shots` group. Shots drawn whole (`ShotsWhole`) and lost or cleaned-up movies (`ShotsRepair`) are groups of their own.
@MainActor func runMotionShotChecks(_ root: URL) async throws {
    runMotionShotUIChecks()
    try await withMotionShotFixture(root, drawsFollowsAndRecovers)
}

/// A project of its own for one of the code shots' groups.
@MainActor func withMotionShotFixture(_ root: URL, _ checks: @MainActor (MotionFixture) async throws -> Void) async throws {
    let fixture = try MotionFixture(root: root.appendingPathComponent("shots"))
    defer { _ = OpenProjects.shared.close(fixture.project) }
    try await checks(fixture)
}

@MainActor private func drawsFollowsAndRecovers(_ fixture: MotionFixture) async throws {
    print("motion checks: a shot drawn in parts")
    let placed = try await WebMotionActions.place(record: ShotPage.record(fixture, ["late": "#e0e0e0"]), at: 1, project: fixture.project)
    motionRequire(placed.clip.webMotion?.provenance?.moments == [WebMotionClipMoment(name: "land", frame: 18, time: 0.75)],
                  "a render records the page's moments on the clip: \(String(describing: placed.clip.webMotion?.provenance?.moments))")
    let composite = try await drawsPart(fixture, over: placed.clip)
    try await keepsOrDropsTheRecipe(fixture, composite)
    try await refusals(fixture)
    print("motion checks: a composite drawn again from its recipe")
    try await recoversComposite(fixture)
    print("motion checks: ties")
    try await runMotionShotTieChecks(fixture)
    print("motion checks: the AI's range, ties and follow")
    try await runMotionShotAIChecks(fixture)
    print("motion checks: methods")
    try await runMotionShotMethodChecks(fixture)
}

/// 1 s at the project's 24 fps, 320 × 180, opaque: a box that turns `late` from `from` seconds on; one moment, 'land' at 0.75 s.
enum ShotPage {
    static let page = #"""
    <!doctype html><html><style>html,body{margin:0;background:#102030;overflow:hidden}canvas{display:block}</style>
    <canvas id="c"></canvas><script>
    const c=document.getElementById('c');c.width=MOTION_RENDER.pixelWidth;c.height=MOTION_RENDER.pixelHeight;
    const x=c.getContext('2d'),P=MOTION_PARAMS;
    window.motion={moments:{land:0.75},frame(t){x.fillStyle='#102030';x.fillRect(0,0,c.width,c.height);
    x.fillStyle=(P.from!==undefined&&t>=P.from)?P.late:'#e0e0e0';x.fillRect(20+t*100,40,60,60);}};
    </script></html>
    """#

    @MainActor static func record(_ fixture: MotionFixture, _ parameters: [String: Any], page: String = page) -> WebMotionClipRecord {
        let json = String(data: try! JSONSerialization.data(withJSONObject: parameters, options: [.sortedKeys]), encoding: .utf8)!
        return WebMotionClipRecord(page: page, parametersJSON: json, name: "Shot", duration: 1, hitTime: 0, width: 320, height: 180,
                                   fps: fixture.project.state.frameRate.fps)
    }

    /// The clip's record with other parameters, everything else kept (a part render's request).
    static func revised(_ clip: EditClip, _ parameters: [String: Any]) -> WebMotionClipRecord {
        var record = clip.webMotion!
        var values = WebMotionParameters.object(record.parametersJSON)
        for (key, value) in parameters {
            values[key] = (value as? String).map(JSONValue.string) ?? (value as? Double).map(JSONValue.number) ?? .null
        }
        record.parametersJSON = try! WebMotionParameters.canonical(values)
        return record
    }
}

@MainActor private func drawsPart(_ fixture: MotionFixture, over clip: EditClip) async throws -> EditClip {
    let project = fixture.project
    fixture.resetUndo()
    let request = ShotPage.revised(clip, ["late": "#ffbf00", "from": 0.5])
    let part = try await WebMotionActions.place(record: request, replacing: clip.id, range: 0.5...1.0, project: project)
    let record = part.clip.webMotion
    let baseDigest = WebMotionReceipts.read(beside: clip.sourceURL)?.movieSHA256
    motionRequire(record?.parts?.parts.map { [$0.start, $0.end] } == [[0, 12], [12, 24]] && record?.parts?.base == baseDigest
                    && record?.earlier.map(\.parametersJSON) == [clip.webMotion!.parametersJSON],
                  "part of a shot drawn over its movie records its recipe, the earlier page and the movie it kept samples of")
    motionRequire(part.rendered.result.part?.keptByteForByte == true && part.rendered.result.part?.drawn == [12..<24]
                    && part.clip.sourceURL != clip.sourceURL && part.clip.id == clip.id,
                  "…keeping the other frames byte for byte, under a key of its own, on the same clip")
    motionRequire(record?.parts?.parts.allSatisfy { !$0.drawn.isEmpty } == true && record?.provenance?.moments?.map(\.name) == ["land"],
                  "…with how each part draws and the shot's moments")
    project.ownUndoManager.undo()
    motionRequire(project.state.clip(with: clip.id)?.sourceURL == clip.sourceURL && project.state.clip(with: clip.id)?.webMotion?.parts == nil
                    && FileManager.default.fileExists(atPath: clip.sourceURL.path),
                  "one undo step gives the shot drawn whole back, with its movie")
    project.ownUndoManager.redo()
    motionRequire(project.state.clip(with: clip.id)?.webMotion == record, "…and redo the composite")
    return project.state.clip(with: clip.id)!
}

@MainActor private func keepsOrDropsTheRecipe(_ fixture: MotionFixture, _ composite: EditClip) async throws {
    let same = try await WebMotionActions.place(record: composite.webMotion!, replacing: composite.id, project: fixture.project)
    motionRequire(same.rendered.cacheHit && same.clip.webMotion?.parts == composite.webMotion?.parts && !same.droppedParts,
                  "an unchanged call keeps the composite and its movie")
    let whole = try await WebMotionActions.place(record: ShotPage.revised(composite, ["late": "#33cc66"]), replacing: composite.id,
                                                 project: fixture.project)
    motionRequire(whole.droppedParts && whole.clip.webMotion?.parts == nil && whole.clip.webMotion?.earlier.isEmpty == true,
                  "a whole render draws every frame with the newest page and drops the recipe, saying so")
    fixture.project.ownUndoManager.undo()
    motionRequire(fixture.project.state.clip(with: composite.id)?.webMotion?.parts != nil, "undo brings the composite back")
}

@MainActor private func refusals(_ fixture: MotionFixture) async throws {
    let project = fixture.project
    guard let clip = project.state.allClips.first(where: { $0.webMotion?.parts != nil }) else { return motionRequire(false, "a composite to refuse on") }
    func refused(_ label: String, _ reason: String, range: ClosedRange<Double> = 0.5...1.0, record: WebMotionClipRecord? = nil,
                 on target: EditClip? = nil) async {
        let before = project.state
        do {
            _ = try await WebMotionActions.place(record: record ?? ShotPage.revised(target ?? clip, ["late": "#123456", "from": 0.5]),
                                                 replacing: (target ?? clip).id, range: range, project: project)
            motionRequire(false, "\(label) is refused")
        } catch let refusal as WebMotionPartRender.Refusal {
            motionRequire(refusal.reason == reason && project.state == before, "\(label) is refused (\(reason)), nothing changed: \(refusal.message)")
        } catch {
            motionRequire(false, "\(label) is refused with a reason: \(error)")
        }
    }
    var longer = ShotPage.revised(clip, ["late": "#123456", "from": 0.5])
    longer.duration = 2
    await refused("a range that changes the shot's length", "timing_differs", record: longer)
    await refused("a range over every frame", "range_whole", range: 0...1)
    await WebMotionRecovery.pause(project, generation: project.documentGeneration)
    await refused("a range while the project's motion files are cleaned up", "clean_up_running")
    WebMotionRecovery.resume(project, generation: project.documentGeneration)
    // Another key: the clip's movie was drawn on another system (its recorded key isn't what its record renders here today).
    var elsewhere = clip
    elsewhere.webMotion?.provenance?.fingerprint = String(repeating: "c", count: 64)
    project.applyDocumentRepair { $0.update(clip.id) { $0 = elsewhere } }
    await refused("a range over a movie drawn on another system", "key_changed", on: elsewhere)
    project.applyDocumentRepair { $0.update(clip.id) { $0 = clip } }
    // A receipt from before SkyCut could keep parts of a movie: render the whole shot first.
    let receipt = WebMotionReceipts.url(beside: clip.sourceURL), bound = try Data(contentsOf: receipt)
    defer { try? bound.write(to: receipt) }
    if var legacy = WebMotionReceipts.read(beside: clip.sourceURL) {
        (legacy.movieSHA256, legacy.movieBytes, legacy.movieFile) = (nil, nil, nil)
        try JSONEncoder().encode(legacy).write(to: receipt)
    }
    await refused("a range over a movie whose receipt binds nothing", "receipt_unbound")
    try? bound.write(to: receipt)
    // The kept movie replaced while the range rendered: nothing is committed (plan 7.7: its key and identity at the commit).
    let before = project.state
    WebMotionActions.beforeFolderCheckForChecks = { _ in
        WebMotionActions.beforeFolderCheckForChecks = nil
        let bytes = (try? Data(contentsOf: clip.sourceURL)) ?? Data()
        try? FileManager.default.removeItem(at: clip.sourceURL)
        try? bytes.write(to: clip.sourceURL)
    }
    defer { WebMotionActions.beforeFolderCheckForChecks = nil }
    let replaced = try? await WebMotionActions.place(record: ShotPage.revised(clip, ["late": "#aa00aa", "from": 0.5]), replacing: clip.id,
                                                     range: 0.5...1.0, project: project)
    motionRequire(replaced == nil && project.state == before, "a range whose kept movie was replaced meanwhile commits nothing")
}

@MainActor private func recoversComposite(_ fixture: MotionFixture) async throws {
    let project = fixture.project
    guard let clip = project.state.allClips.first(where: { $0.webMotion?.parts != nil }) else { return motionRequire(false, "a composite to recover") }
    let record = clip.webMotion!
    fixture.resetUndo()
    try FileManager.default.removeItem(at: clip.sourceURL)
    try? FileManager.default.removeItem(at: WebMotionReceipts.url(beside: clip.sourceURL))
    project.revalidateMediaLocations()
    let deadline = Date().addingTimeInterval(45)
    while Date() < deadline, !(FileManager.default.fileExists(atPath: clip.sourceURL.path) && recoveryFinished(project)) {
        try await Task.sleep(for: .milliseconds(100))
    }
    let back = project.state.clip(with: clip.id)
    motionRequire(FileManager.default.fileExists(atPath: clip.sourceURL.path) && back?.sourceURL == clip.sourceURL
                    && back?.webMotion?.parts == record.parts && WebMotionReceipts.hit(clip.sourceURL) != nil
                    && WebMotionReceipts.hit(clip.sourceURL)?.part?.keptByteForByte == nil,
                  "a deleted composite is drawn again from its recipe under its own name, every part drawn as it was, nothing kept")
    motionRequire(!project.ownUndoManager.canUndo, "…as a document repair, with no undo step")
    // On the same system every part must draw as it did when the shot was put together: a part that doesn't is never joined again.
    var drifted = clip
    drifted.webMotion?.parts?.parts[0].drawn = String(repeating: "0", count: 64)
    project.applyDocumentRepair { $0.update(clip.id) { $0 = drifted } }
    try FileManager.default.removeItem(at: clip.sourceURL)
    project.notice = nil
    project.revalidateMediaLocations()
    let drawUntil = Date().addingTimeInterval(30)
    while Date() < drawUntil, project.notice == nil { try await Task.sleep(for: .milliseconds(100)) }
    motionRequire(!FileManager.default.fileExists(atPath: clip.sourceURL.path) && project.notice?.contains("don't draw as they did") == true,
                  "a part that doesn't draw as it did leaves the composite missing, with why: \(project.notice ?? "no notice")")
    // A recipe that can't be read is left missing, with the reason, never drawn whole with the newest page.
    var unreadable = clip
    unreadable.webMotion?.parts = .unreadable
    project.applyDocumentRepair { $0.update(clip.id) { $0 = unreadable } }
    try? FileManager.default.removeItem(at: clip.sourceURL)   // still missing: the drifted recipe wasn't joined again
    project.notice = nil
    project.revalidateMediaLocations()
    let until = Date().addingTimeInterval(20)
    while Date() < until, project.notice == nil { try await Task.sleep(for: .milliseconds(100)) }
    motionRequire(!FileManager.default.fileExists(atPath: clip.sourceURL.path) && project.notice?.contains("render the whole shot") == true,
                  "a recipe that can't be read leaves the movie missing and says why: \(project.notice ?? "no notice")")
    project.applyDocumentRepair { $0.update(clip.id) { $0 = clip } }
}
