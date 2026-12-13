import AVFoundation
import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// set_motion's format (docs/architecture/web-motion-renderer.md, section 8) through the real AI call and helper: SkyCut decides when it is left
// out, a forced prores4444 stays with the clip (parameter edits, its template, the project file) until auto, a see-through page asked for in
// hevc says why it isn't, and get_timeline shows a forced format.
@MainActor func runMotionFormatChecks(_ root: URL) async throws {
    let fixture = try MotionFixture(root: root.appendingPathComponent("formats"))
    let project = fixture.project
    defer { _ = OpenProjects.shared.close(project) }
    AIAccessStore.shared.setMode(.ask)
    let opaque = MotionFixture.page.replacingOccurrences(of: "ctx.clearRect(0,0,canvas.width,canvas.height);",
                                                         with: "ctx.fillStyle='#204060';ctx.fillRect(0,0,canvas.width,canvas.height);")
    motionRequire(opaque != MotionFixture.page, "the fixture page has the background to fill")

    let first = try await placed(fixture, ["page": .string(opaque), "parameters": ["text": "FORMAT"], "duration": 0.5, "at": 1])
    motionRequire(first.answer["format"] == "hevc" && first.codec == kCMVideoCodecType_HEVC && first.answer["format_note"] == nil,
                  "an opaque page without a format becomes HEVC (\(first.summary))")
    motionRequire(first.clip.webMotion?.forcedFormat == nil && first.clip.info?.alpha == .opaque, "…nothing about it is stored, and the clip is opaque")
    let megabytes = first.answer["movie_mb"]?.doubleValue ?? -1
    let bytes = (try? FileManager.default.attributesOfItem(atPath: first.clip.sourceURL.path)[.size] as? Int) ?? 0
    motionRequire(megabytes >= 0 && abs(megabytes - Double(bytes) / 1_000_000) <= 0.051, "movie_mb is the file's size (\(megabytes), \(bytes) bytes)")

    let id: JSONValue = .string(first.clip.id.uuidString)
    let same = try await placed(fixture, ["clip_id": id, "format": "hevc"])
    motionRequire(same.answer["cache_hit"] == true && same.answer["unchanged"] == true && same.clip == first.clip,
                  "asking for the format it already has renders and changes nothing (\(same.summary))")
    let forced = try await placed(fixture, ["clip_id": id, "format": "prores4444"])
    motionRequire(forced.answer["format"] == "prores4444" && forced.codec == kCMVideoCodecType_AppleProRes4444
                  && forced.clip.webMotion?.forcedFormat == .prores4444 && forced.clip.sourceURL != first.clip.sourceURL,
                  "prores4444 renders a ProRes 4444 movie of its own and is stored with the clip (\(forced.summary))")
    motionRequire(AIMotionSummary.clip(forced.clip.webMotion!)["format"] == "prores4444"
                  && AIMotionSummary.clip(first.clip.webMotion!)["format"] == nil, "get_timeline names a forced format, and only that")

    let edited = try await placed(fixture, ["clip_id": id, "parameters": ["text": "EDITED"]])
    motionRequire(edited.answer["format"] == "prores4444" && edited.clip.webMotion?.forcedFormat == .prores4444,
                  "a parameter edit that names no format keeps the forced one (\(edited.summary))")
    let copy = try await placed(fixture, ["template": .string("project:\(first.clip.id.uuidString.lowercased())"), "at": 8])
    motionRequire(copy.clip.id != first.clip.id && copy.clip.webMotion?.forcedFormat == .prores4444 && copy.codec == kCMVideoCodecType_AppleProRes4444,
                  "a new clip made from its template is prores4444 too (\(copy.summary))")
    motionRequire(AIMotionSummary.library(project.state).arrayValue?.contains { $0["kind"] == "web" && $0["format"] == "prores4444" } == true,
                  "…which the library says beforehand")
    let official = try await placed(fixture, ["clip_id": id, "template": "official:box_to_earth"])
    motionRequire(official.clip.webMotion?.forcedFormat == .prores4444 && official.clip.webMotion?.templateID == "official:box_to_earth",
                  "a template placed on the clip keeps it too (\(official.summary))")
    _ = try await placed(fixture, ["clip_id": id, "page": .string(opaque), "parameters": ["text": "EDITED"]])
    motionRequire(project.saveNow(), "the project with a forced format saves")
    let saved = try VideoEditProjectIO.load(from: project.documentURL!).timeline.clip(with: first.clip.id)
    motionRequire(saved?.webMotion?.forcedFormat == .prores4444, "…and the project file keeps it")
    try await lostMovieComesBackForced(project, id: first.clip.id)
    let freed = try await placed(fixture, ["clip_id": id, "format": "auto"])
    motionRequire(freed.answer["format"] == "hevc" && freed.clip.webMotion?.forcedFormat == nil, "auto hands the choice back to SkyCut (\(freed.summary))")

    let clear = try await placed(fixture, ["page": .string(MotionFixture.page), "parameters": ["text": "CLEAR"], "duration": 0.5, "at": 4, "format": "hevc"])
    motionRequire(clear.answer["format"] == "prores4444" && clear.codec == kCMVideoCodecType_AppleProRes4444
                  && clear.answer["format_note"]?.stringValue?.contains("see-through parts (first at 0.00 s") == true
                  && clear.clip.webMotion?.forcedFormat == nil, "a see-through page asked for in hevc is prores4444 and says why (\(clear.summary))")

    setenv("SRTFLOW_WEB_MOTION_TEST_HEVC", "missing", 1)
    defer { unsetenv("SRTFLOW_WEB_MOTION_TEST_HEVC") }
    let without = try await placed(fixture, ["page": .string(opaque + "<!-- no encoder -->"), "parameters": ["text": "FORMAT"], "duration": 0.5, "at": 6])
    motionRequire(without.answer["format"] == "prores4444" && without.answer["format_note"]?.stringValue?.contains("could not write HEVC") == true,
                  "a Mac that can't write HEVC renders ProRes 4444 and says so (\(without.summary))")
    let before = project.state
    do {
        _ = try await fixture.call(["clip_id": id, "format": "av1"])
        motionRequire(false, "a format that doesn't exist is refused")
    } catch {
        motionRequire("\(error)".contains("prores4444") && project.state == before, "a format that doesn't exist is refused with the ones that do (\(error))")
    }
}

/// Recovery asks for the format the clip keeps, not for what SkyCut would decide.
@MainActor private func lostMovieComesBackForced(_ project: VideoEditProject, id: UUID) async throws {
    guard let movie = project.state.clip(with: id)?.sourceURL else { return motionRequire(false, "the forced clip has a movie") }
    for file in [movie, movie.deletingPathExtension().appendingPathExtension("render.json")] { try FileManager.default.removeItem(at: file) }
    project.revalidateMediaLocations()
    let deadline = Date().addingTimeInterval(45)
    while Date() < deadline, !(FileManager.default.fileExists(atPath: movie.path) && recoveryFinished(project)) { try await Task.sleep(for: .milliseconds(100)) }
    let format = try await AVURLAsset(url: movie).loadTracks(withMediaType: .video).first?.load(.formatDescriptions).first
    motionRequire(format.map(CMFormatDescriptionGetMediaSubType) == kCMVideoCodecType_AppleProRes4444, "a lost movie of it comes back in ProRes 4444")
}

private struct PlacedFormat {
    var answer: JSONValue
    var clip: EditClip
    var codec: FourCharCode
    var summary: String {
        "format \(answer["format"]?.stringValue ?? "none"), codec \(codec), note \(answer["format_note"]?.stringValue ?? "none")"
    }
}

@MainActor private func placed(_ fixture: MotionFixture, _ values: [String: JSONValue]) async throws -> PlacedFormat {
    let answer = try await fixture.completed(fixture.call(values))
    guard !answer.failed, let short = answer.payload["clip_id"]?.stringValue,
          let clip = fixture.project.state.clip(with: try AIShortIDs(state: fixture.project.state).resolve(short)) else {
        throw AIToolError("The format case \(values.keys.sorted()) was not placed: \(answer.payload["error"]?.stringValue ?? "no clip")")
    }
    let track = try await AVURLAsset(url: clip.sourceURL).loadTracks(withMediaType: .video).first
    let format = try await track?.load(.formatDescriptions).first
    return PlacedFormat(answer: answer.payload, clip: clip, codec: format.map(CMFormatDescriptionGetMediaSubType) ?? 0)
}
