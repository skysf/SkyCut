import Foundation
import SrtFlowCore
import SrtFlowShared
import SrtFlowWebMotionKit
@testable import SrtFlow

// Timelines with a code shot for the edit receipt's checks (ShotChecks, ShotTieChecks), on real App objects: a 5 s shot on V2 whose page
// puts "crack" at 0.5 s and "land" where asked (and its hit), an effect, a title and a line with its translation tied to "land"; a
// re-render of the shot settled as a commit would be; and the receipt of two timelines through the real adapter.

enum ShotCase {
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("srtflow-receipt-shots-\(UUID().uuidString)")

    /// A 5 s code shot at `start` whose page puts "crack" at 0.5 s and "land" at `land`, drawn into `movie` with key `key`.
    static func shot(at start: Double = 1, land: Double = 2, hit: Double = 0, key: String = String(repeating: "a", count: 64),
                     build: String = "25A", parameters: String = ##"{"glass":"#ffffff"}"##, movie: URL? = nil) -> EditClip {
        var clip = EditClip(sourceURL: movie ?? folder.appendingPathComponent("motion-\(key).mov"), sourceDuration: 5, timelineStart: start)
        var record = WebMotionClipRecord(page: "<canvas></canvas>", parametersJSON: parameters, duration: 5, hitTime: hit, fps: 30)
        record.provenance = WebMotionClipProvenance(
            fingerprint: key, renderer: 3, macOS: "26.7", macOSBuild: build, webKit: "621",
            moments: [WebMotionClipMoment(name: "crack", frame: 15, time: 0.5), WebMotionClipMoment(name: "land", frame: Int(land * 30), time: land)])
        clip.webMotion = record
        return clip
    }

    /// V1 a picture; V2 the shot; A1 an effect tied to "land" at its first second; a title tied the same; a line tied with its translation.
    static func scene(_ media: Media, shot s: EditClip) -> TimelineState {
        var state = TimelineState()
        state.mainClips = [media.talkClip()]
        state.overlayTracks = [EditLane(clips: [s])]
        var effect = EditClip(sourceURL: media.music, isAudioOnly: true, sourceDuration: 0.5, timelineStart: 3)
        effect.momentTie = MomentTie(shot: s.id, moment: "land", anchor: 0, offset: 0)
        state.audioTracks = [EditLane(clips: [effect])]
        var title = TextOverlay(text: "LAND", timelineStart: 3, duration: 1, row: 0)
        title.momentTie = MomentTie(shot: s.id, moment: "land", anchor: 0, offset: 0)
        state.textOverlays = [title]
        let line = SubtitleCue(start: 3, end: 4, text: "it lands"), translated = SubtitleCue(start: 3, end: 4, text: "aterriza")
        state.subtitle = SubtitleDocumentModel(cues: [line])
        var companion = SubtitleCompanion(translation: SubtitleDocumentModel(cues: [translated]))
        companion.cueMeta[line.id] = CueMeta(origin: .editedManually, tie: MomentTie(shot: s.id, moment: "land", anchor: 0, offset: 0))
        companion.translationLinks[translated.id] = TranslationLink(sourceIDs: [line.id], sourceText: "it lands")
        state.subtitleCompanion = companion
        return state
    }

    /// A re-render of `state`'s shot whose page now puts "land" at `land` (and its hit at `hit`), settled as a commit would be.
    static func rerendered(_ state: TimelineState, land: Double, hit: Double? = nil, linkage: Bool) -> TimelineState {
        var next = state
        let id = state.overlayTracks[0].clips[0].id
        next.update(id) { clip in
            if let hit { clip.webMotion?.hitTime = hit }
            clip.webMotion?.parametersJSON = ##"{"glass":"#d9a441"}"##
            clip.webMotion?.provenance?.fingerprint = String(repeating: "b", count: 64)
            clip.webMotion?.provenance?.moments = [WebMotionClipMoment(name: "crack", frame: 15, time: 0.5),
                                                   WebMotionClipMoment(name: "land", frame: Int(land * 30), time: land)]
        }
        TimelineSettlement.settle(&next, after: state, linkage: linkage, deletesContent: false)
        return next
    }

    /// The receipt of `before` → `after` through the real adapter.
    @MainActor
    static func made(_ before: TimelineState, _ after: TimelineState, linkage: Bool? = nil) -> EditReceipt {
        let diff = EditDiff.make(before: EditSnapshotAdapter.snapshot(of: before, keys: EditAssetKeys()),
                                 after: EditSnapshotAdapter.snapshot(of: after, keys: EditAssetKeys(), linkage: linkage),
                                 tolerances: EditReceiptAnalysis.tolerances)
        return EditReceipt.make(diff: diff, cuts: [], words: WordRevision(revision: "none", assets: [:]))
    }

    /// The take alone on V1: no code shot, no tie.
    static func plain(_ media: Media) -> TimelineState {
        var state = TimelineState()
        state.mainClips = [media.talkClip()]
        return state
    }
}
