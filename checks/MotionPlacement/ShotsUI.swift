import Foundation
import SrtFlowCore
import SrtFlowShared
import SrtFlowWebMotionKit
@testable import SrtFlow

// What the person sees of code shots, from the timeline's own records (docs/plans/2026-12-18-code-shots.md section 11): a block's ticks
// and part seams and a tied item's head, each made from its own clip or item (which moments a piece shows: SrtFlowShared's rule,
// through a trim and a speed change); the inspector's moments, the spans earlier pages still draw (neighbouring parts joined) and the
// simpler method's cause from the kind the render recorded (none recorded, none said); a render no method could draw said as its kind,
// never in the helper's words, which name rendering APIs.

@MainActor func runMotionShotUIChecks() {
    // Page seconds 0.5…3.5 at twice the speed, from 10 s: 1.5 s on the timeline. Moments at 0.3 (trimmed), 2.0 (shown), 4.0 (past it).
    var clip = EditClip(sourceURL: URL(fileURLWithPath: "/tmp/srtflow-shots-ui/motion.mov"), sourceStart: 0.5, sourceDuration: 3, speed: 2,
                        timelineStart: 10)
    var record = WebMotionClipRecord(page: "<p>", duration: 5, fps: 30)
    record.provenance = WebMotionClipProvenance(fingerprint: "k", renderer: 3, macOS: "26", webKit: "1",
                                                moments: [WebMotionClipMoment(name: "early", frame: 9, time: 0.3),
                                                          WebMotionClipMoment(name: "land", frame: 60, time: 2),
                                                          WebMotionClipMoment(name: "late", frame: 120, time: 4)])
    // Frames 0…44 from one earlier page, 45…89 from another, 90…149 the newest: seams at 1.5 and 3 s.
    record.parts = WebMotionClipParts(frameCount: 150, encodes: [.init(source: 0, firstFrame: 90), .init(source: 1, firstFrame: 0),
                                                                 .init(source: 2, firstFrame: 45)],
                                      parts: [.init(start: 0, end: 45, encode: 1, drawn: ""), .init(start: 45, end: 90, encode: 2, drawn: ""),
                                              .init(start: 90, end: 150, encode: 0, drawn: "")],
                                      base: "b", format: "hevc", hasAlpha: false)
    clip.webMotion = record
    let layout = CodeShotMarks(clip: clip)?.layout(on: clip, pps: 100)
    motionRequire(layout?.ticks == [CodeShotMarks.Layout.Tick(x: 75, name: "land")], "a block ticks only the moments its piece shows, where they fall: \(String(describing: layout))")
    motionRequire(layout?.seams == [50, 125], "and draws a seam where one part meets the next: \(String(describing: layout?.seams))")
    motionRequire(CodeShotMarks(clip: EditClip(sourceURL: clip.sourceURL, sourceDuration: 1)) == nil, "a clip that isn't a code shot draws none")

    clip.momentTie = MomentTie(shot: UUID(), moment: "land", anchor: 2, offset: 0)
    motionRequire(MomentTieMark(clip: clip)?.offset == 0.75, "a tied clip's head sits at its anchor's second on the block")
    motionRequire(MomentTieMark(tie: MomentTie(shot: UUID(), moment: "land", anchor: 0.4, offset: 0))?.offset == 0.4,
                  "a tied text's, shape's, filter's or line's head at its anchor from its start")

    // The ticks' names, on the block's own bubble: around each line, inside the block, never under a trim handle.
    func names(_ ticks: [(x: Double, name: String)], edge: Double = 0) -> [CGRect] {
        CodeShotMarks.Layout(ticks: ticks.map { .init(x: $0.x, name: $0.name) }, seams: []).names(on: CGSize(width: 150, height: 40), edge: edge).map(\.frame)
    }
    motionRequire(names([(75, "land")]) == [CGRect(x: 70, y: 15, width: 10, height: 25)], "a tick is named around its line: \(names([(75, "land")]))")
    let ends = [(x: 0.0, name: "first"), (x: 145.0, name: "last")]
    motionRequire(names(ends) == [CGRect(x: 0, y: 15, width: 5, height: 25), CGRect(x: 140, y: 15, width: 10, height: 25)]
                  && names(ends, edge: 8) == [CGRect(x: 140, y: 15, width: 2, height: 25)], "inside the block and clear of its handles: \(names(ends, edge: 8))")

    let notes = CodeShotNotes(clip: clip)
    motionRequire(notes.moments.map(\.shown) == [false, true, false], "the inspector says which moments the piece shows")
    motionRequire(notes.earlier == [CodeShotNotes.Span(from: 0, to: 3)], "and the spans earlier pages still draw, joined: \(notes.earlier)")
    motionRequire(notes.method == nil, "a movie drawn as asked says nothing of its method")
    let causes: [(String?, MotionMethodNote.Why)] = [("out_of_memory", .graphicsMemory), ("device_lost", .graphicsReset),
                                                     ("context_lost", .graphicsReset), ("unavailable", .unavailable),
                                                     ("no_adapter", .unavailable), (nil, .unknown)]
    for (kind, why) in causes {
        var stepped = clip
        stepped.webMotion?.provenance?.method = WebMotionClipMethod(used: "webgl2", wanted: "webgpu", why: "what the helper saw", kind: kind)
        motionRequire(CodeShotNotes(clip: stepped).method?.why == why, "a simpler drawing says the cause its render recorded: \(String(describing: kind))")
    }

    // A render no method could draw: the person reads its kind, never the helper's words.
    let lost = WebMotionCapabilityFailure(method: "webgpu", kind: .outOfMemory, why: "The WebGPU device ran out of memory.")
    for error in [WebMotionRenderError.capability(lost), .noMethod(.unavailable, "WebGPU found no graphics adapter; no WebGL2 context")] {
        let said = WebMotionUIError.message(error)
        motionRequire(!said.lowercased().contains("webgpu") && !said.lowercased().contains("webgl") && said.hasPrefix("This motion couldn"),
                      "a capability failure is said as its kind: \(said)")
    }
    motionRequire(String(describing: WebMotionRenderError.noMethod(.unavailable, "the helper's text")) == "the helper's text",
                  "while the AI reads the helper's own text")
}
