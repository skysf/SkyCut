import Foundation
import SrtFlowCore
import SrtFlowShared
import SrtFlowWebMotionKit
@testable import SrtFlow

// The receipt's code shots on real App objects (docs/plans/2026-12-18-code-shots.md section 9; docs/architecture/edit-receipt.md):
// - the adapter's snapshot: a shot's moments where its piece puts them, its movie, method and recipe; every tied item (a clip, a text,
//   a line with its translation) with where its anchor sits; the Linkage switch as given;
// - a re-render that moves a moment, settled by the real TimelineSettlement: with Linkage on the tied items followed (explained: no
//   move, no retimed item); with it off they are off their moment, why linkage_off, through EditReceiptAnalysis with the switch the
//   read froze;
// - the same page drawn again in another rendering environment: never unchanged;
// - a part render's base: the movie the clip had, by the SHA-256 its receipt binds (EditAssetKeys.movieDigests: read only, the
//   receipt's bytes untouched; a movie replaced in place proves nothing), narrowed to the frames it drew;
// - add_clips follow whose moment moved near 0:00 meanwhile lands at 0:00 with its head trimmed, its hit on the moment: nothing off it;
// - part 2's leftover, never silent: two tied lines merged keep one tie, and the other shows under near_moment, gone;
// - a project without code shots: no moments section in the JSON.

private let motionFolder = FileManager.default.temporaryDirectory.appendingPathComponent("srtflow-receipt-shots-\(UUID().uuidString)")

/// A 5 s code shot at `start` whose page puts "crack" at 0.5 s and "land" at `land`, drawn into `movie` with key `key`.
private func shot(at start: Double = 1, land: Double = 2, key: String = String(repeating: "a", count: 64), build: String = "25A",
                  parameters: String = ##"{"glass":"#ffffff"}"##, movie: URL? = nil) -> EditClip {
    var clip = EditClip(sourceURL: movie ?? motionFolder.appendingPathComponent("motion-\(key).mov"), sourceDuration: 5, timelineStart: start)
    var record = WebMotionClipRecord(page: "<canvas></canvas>", parametersJSON: parameters, duration: 5, fps: 30)
    record.provenance = WebMotionClipProvenance(
        fingerprint: key, renderer: 3, macOS: "26.7", macOSBuild: build, webKit: "621",
        moments: [WebMotionClipMoment(name: "crack", frame: 15, time: 0.5), WebMotionClipMoment(name: "land", frame: Int(land * 30), time: land)])
    clip.webMotion = record
    return clip
}

/// V1 a picture; V2 the shot; A1 an effect tied to "land" at its first second; a title tied the same; a line tied with its translation.
private func scene(_ media: Media, shot s: EditClip) -> TimelineState {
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

/// A re-render of `state`'s shot whose page now puts "land" at `land`, settled as a commit would be.
private func rerendered(_ state: TimelineState, land: Double, linkage: Bool) -> TimelineState {
    var next = state
    let id = state.overlayTracks[0].clips[0].id
    next.update(id) { clip in
        clip.webMotion?.parametersJSON = ##"{"glass":"#d9a441"}"##
        clip.webMotion?.provenance?.fingerprint = String(repeating: "b", count: 64)
        clip.webMotion?.provenance?.moments = [WebMotionClipMoment(name: "crack", frame: 15, time: 0.5),
                                               WebMotionClipMoment(name: "land", frame: Int(land * 30), time: land)]
    }
    TimelineSettlement.settle(&next, after: state, linkage: linkage, deletesContent: false)
    return next
}

/// The receipt of `before` → `after` through the real adapter (the before side's movie digests as given).
@MainActor
private func made(_ before: TimelineState, _ after: TimelineState, linkage: Bool? = nil, movies: [String: String] = [:]) -> EditReceipt {
    var beforeKeys = EditAssetKeys()
    beforeKeys.movies = movies
    let diff = EditDiff.make(before: EditSnapshotAdapter.snapshot(of: before, keys: beforeKeys),
                             after: EditSnapshotAdapter.snapshot(of: after, keys: EditAssetKeys(), linkage: linkage),
                             tolerances: EditReceiptAnalysis.tolerances)
    return EditReceipt.make(diff: diff, cuts: [], words: WordRevision(revision: "none", assets: [:]))
}

/// The take alone on V1: no code shot, no tie.
private func plain(_ media: Media) -> TimelineState {
    var state = TimelineState()
    state.mainClips = [media.talkClip()]
    return state
}

@MainActor
func runShotChecks(_ checks: Checks, media: Media) async throws {
    try FileManager.default.createDirectory(at: motionFolder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: motionFolder) }
    checkSnapshot(checks, media: media)
    checkFollowing(checks, media: media)
    try await checkAnalysis(checks, media: media)
    checkDrawnAgain(checks, media: media)
    try checkPartRender(checks, media: media)
    checkFollowBeforeZero(checks, media: media)
    checkMergedLines(checks, media: media)
}

@MainActor
private func checkSnapshot(_ checks: Checks, media: Media) {
    let s = shot()
    let state = scene(media, shot: s)
    let snapshot = EditSnapshotAdapter.snapshot(of: state, keys: EditAssetKeys(), linkage: false)
    let only = snapshot.shots.first
    checks.require(snapshot.shots.count == 1 && only?.track == "V2" && only?.movie == String(repeating: "a", count: 64),
                   "the snapshot holds the code shot with its movie's key: \(snapshot.shots)")
    checks.require(only?.moments?.map(\.name) == ["crack", "land"] && only?.moments?.map(\.at) == [1.5, 3] && only?.moments?.allSatisfy(\.shown) == true,
                   "its moments at their timeline times, shown: \(String(describing: only?.moments))")
    let ties = Dictionary(snapshot.ties.map { ($0.kind, $0) }, uniquingKeysWith: { first, _ in first })
    checks.require(Set(ties.keys) == ["clip", "text", "subtitle"] && snapshot.ties.allSatisfy { $0.anchorAt == 3 && $0.moment == "land" },
                   "every tied item with its anchor on the moment: \(snapshot.ties)")
    checks.require(ties["subtitle"]?.followers.map(\.kind) == ["translation"], "a tied line's translation moves with it")
    checks.require(snapshot.linkage == false, "the Linkage switch as given")
    checks.require(EditSnapshotAdapter.snapshot(of: plain(media), keys: EditAssetKeys()).shots.isEmpty,
                   "a timeline without code shots has none")
}

@MainActor
private func checkFollowing(_ checks: Checks, media: Media) {
    let before = scene(media, shot: shot())
    // Linkage on: the effect, the title and the line (with its translation) followed "land" from 3.0 to 2.5 s.
    let on = made(before, rerendered(before, land: 1.5, linkage: true), linkage: true)
    checks.require(on.moments?.moved.map(\.to) == [2.5], "the re-render moved the moment: \(String(describing: on.moments?.moved))")
    checks.require(Set(on.moments?.followed.map(\.kind) ?? []) == ["clip", "text", "subtitle", "translation"],
                   "every tied item followed it: \(String(describing: on.moments?.followed))")
    checks.require(on.moves.isEmpty && on.items.isEmpty, "explained: no unexplained move, no retimed item: \(on.moves) \(on.items)")
    checks.require(on.moments?.offMoment.isEmpty ?? false, "and none is off it")
    // Linkage off: they stayed, each off its moment by 0.5 s; the receipt says why.
    let off = made(before, rerendered(before, land: 1.5, linkage: false), linkage: false)
    checks.require(off.moments?.offMoment.count == 3 && off.moments?.offMoment.allSatisfy({ $0.why == "linkage_off" && abs($0.offBy - 0.5) < 1e-9 }) == true,
                   "with Linkage off the three tied items are off their moment, why linkage_off: \(String(describing: off.moments?.offMoment))")
    checks.require(off.counts.needsLook == 3, "each needs a look (the translation is its line's): \(off.counts) \(String(describing: off.moments))")
}

@MainActor
private func checkAnalysis(_ checks: Checks, media: Media) async throws {
    // The whole analysis, with the switch the read froze (`Fixing.linkage`): the JSON names the off moments and why.
    let before = scene(media, shot: shot())
    let fixing = EditReceiptAnalysis.Fixing(revision: "shots-r1", linkage: false, handsOff: ProjectHandsOff())
    let outcome = try await EditReceiptAnalysis.run(before: before, after: rerendered(before, land: 1.5, linkage: false), projectURL: nil,
                                                     fixing: fixing)
    let moments = outcome.json["moments"]
    checks.require(moments?["off_moment"]?.arrayValue?.count == 3 && moments?["moved"]?.arrayValue?.count == 1,
                   "the analysis's JSON has the moments section: \(String(describing: moments))")
    checks.require(moments?["off_moment"]?.arrayValue?.first?["why"]?.stringValue == "linkage_off", "with the frozen switch's why")
    // No code shots: no moments section at all.
    var other = plain(media)
    let unchanged = try await EditReceiptAnalysis.run(before: other, after: other, projectURL: nil, fixing: fixing)
    other.mainClips[0].opacity = 0.5
    let edited = try await EditReceiptAnalysis.run(before: plain(media), after: other, projectURL: nil, fixing: fixing)
    checks.require(unchanged.json["moments"] == nil && edited.json["moments"] == nil, "a project without code shots has no moments section")
}

@MainActor
private func checkDrawnAgain(_ checks: Checks, media: Media) {
    // The same page drawn again on another macOS build (another key): a change, never unchanged.
    let s = shot()
    var elsewhere = s
    elsewhere.sourceURL = motionFolder.appendingPathComponent("motion-\(String(repeating: "c", count: 64)).mov")
    elsewhere.webMotion?.provenance?.fingerprint = String(repeating: "c", count: 64)
    elsewhere.webMotion?.provenance?.macOSBuild = "26A"
    var before = TimelineState()
    before.overlayTracks = [EditLane(clips: [s])]
    var after = before   // the same lane: only the clip's movie differs
    after.overlayTracks[0].clips = [elsewhere]
    let receipt = made(before, after)
    checks.require(receipt.moments?.drawnAgain.map(\.why) == [.anotherSystem], "drawn again on another system: \(String(describing: receipt.moments))")
    checks.require(receipt.unchanged.runs == 0 && receipt.counts.changed == 1,
                   "never counted unchanged: \(receipt.unchanged) \(receipt.counts) \(receipt.changes) \(String(describing: receipt.moments))")
}

@MainActor
private func checkPartRender(_ checks: Checks, media: Media) throws {
    // The clip's movie and its receipt, as a render publishes them: the receipt binds the file by its SHA-256 and identity.
    let movie = motionFolder.appendingPathComponent("motion-\(String(repeating: "a", count: 64)).mov")
    try Data("frames of the first render".utf8).write(to: movie)
    let digest = try WebMotionMovieDigest.sha256(of: movie).digest
    var result = WebMotionResult(accepted: true, checks: WebMotionCheckName.allCases.map { WebMotionCheck(name: $0, passed: true, detail: "") },
                                 failure: nil, pageErrors: [], frameCount: 150, frameHashes: [], blankFrames: [], alpha: nil,
                                 versions: nil, timing: WebMotionTiming(), webKitProcesses: [])
    (result.movieSHA256, result.movieBytes, result.movieFile) = (digest, 26, WebMotionFileIdentity.of(movie))
    let receiptFile = WebMotionReceipts.url(beside: movie)
    try JSONEncoder().encode(result).write(to: receiptFile)
    let receiptBytes = try Data(contentsOf: receiptFile)

    let s = shot(movie: movie)
    var drawn = s
    drawn.sourceURL = motionFolder.appendingPathComponent("motion-\(String(repeating: "d", count: 64)).mov")
    drawn.webMotion?.parametersJSON = ##"{"glass":"#d9a441"}"##
    drawn.webMotion?.provenance?.fingerprint = String(repeating: "d", count: 64)
    // Frames 90…150 (3…5 s of the page) drawn again over the clip's movie: source 0's encode, the rest the earlier page's.
    drawn.webMotion?.parts = WebMotionClipParts(frameCount: 150, encodes: [.init(source: 0, firstFrame: 90), .init(source: 1, firstFrame: 0)],
                                                parts: [.init(start: 0, end: 90, encode: 1, drawn: ""), .init(start: 90, end: 150, encode: 0, drawn: "")],
                                                base: digest, format: "hevc", hasAlpha: false)
    drawn.webMotion?.earlier = [WebMotionEarlierPage(page: "<canvas></canvas>", parametersJSON: ##"{"glass":"#ffffff"}"##, fonts: [])]
    var before = TimelineState()
    before.overlayTracks = [EditLane(clips: [s])]
    var after = before
    after.overlayTracks[0].clips = [drawn]
    let movies = EditAssetKeys.movieDigests(before: before, after: after)
    checks.require(movies[movie.standardizedFileURL.path] == digest, "the clip's movie by the digest its receipt binds: \(movies)")
    checks.require((try? Data(contentsOf: receiptFile)) == receiptBytes, "reading it changes nothing: the receipt's bytes are as they were")
    let narrowed = made(before, after, movies: movies)
    checks.require(narrowed.moments?.partRenders.first?.redrawn == [SourceSpan(start: 4, end: 6)],
                   "only the frames it drew changed: \(String(describing: narrowed.moments?.partRenders))")
    checks.require(narrowed.changes.first { $0.clip == s.id.uuidString }?.redrawn == [SourceSpan(start: 4, end: 6)],
                   "its change says so: \(narrowed.changes)")
    // The movie replaced in place since its receipt was written: its digest can't be told from the receipt; the whole shot changed.
    try Data("another render's frames!!".utf8).write(to: movie)
    checks.require(EditAssetKeys.movieDigests(before: before, after: after).isEmpty, "a movie that isn't the receipt's file proves nothing")
    checks.require(made(before, after).moments?.partRenders.isEmpty ?? true, "without the clip's movie's digest nothing is narrowed")
}

@MainActor
private func checkFollowBeforeZero(_ checks: Checks, media: Media) {
    // add_clips follow read "land" at 0.5 s; meanwhile the shot moved so that "land" is at 0.1 s. The effect's hit is 0.4 s into it.
    var state = TimelineState()
    state.mainClips = [media.talkClip()]
    let s = shot(at: 0, land: 0.1)
    state.overlayTracks = [EditLane(clips: [s])]
    let before = state
    let effect = EditClip(sourceURL: media.music, isAudioOnly: true, sourceDuration: 1, timelineStart: 0)
    // On A1, as add_clips track "A1" plans it: a named audio track takes its start as it is (no clamp of its own).
    let track = try? AITrackLanding.request("A1", in: state)
    var plans = [AITimelineEdits.PlannedClip(clip: effect, isAudio: true, target: track?.target, start: 0.1, audioNumber: track?.audioNumber)]
    let targets = [effect.id: AIClipFollow.Target(shot: s.id, moment: "land", at: 0.5)]
    var landings = [effect.id: AIClipHit.Landing(start: 0.1, sourceIn: 0, hit: 0.4, asked: nil)]
    let anchors = try? AIClipFollow.land(&plans, &landings, targets, items: [effect.id: 0], in: state)
    AITimelineEdits.place(plans, insert: false, linkage: true, in: &state)
    AIClipFollow.tie(targets, anchors: anchors ?? [:], in: &state)
    let landed = state.clip(with: effect.id)
    checks.require(landed?.timelineStart == 0 && abs((landed?.sourceStart ?? 0) - 0.3) < 1e-9 && landed?.momentTie?.anchor == 0.4,
                   "it lands at 0:00, never before, its head trimmed so its hit is on the moment: \(String(describing: landed))")
    let moments = made(before, state).moments
    checks.require(moments?.offMoment.isEmpty ?? true, "on its moment: the receipt reports nothing off it: \(String(describing: moments?.offMoment))")
}

@MainActor
private func checkMergedLines(_ checks: Checks, media: Media) {
    // Two lines tied to "crack" (1.5 s) and "land" (3 s), merged: the merged line keeps the first one's tie; the other shows.
    let s = shot()
    var state = TimelineState()
    state.overlayTracks = [EditLane(clips: [s])]
    let one = SubtitleCue(start: 1.5, end: 2.8, text: "it cracks"), two = SubtitleCue(start: 3, end: 4, text: "it lands")
    state.subtitle = SubtitleDocumentModel(cues: [one, two])
    var companion = SubtitleCompanion()
    companion.cueMeta[one.id] = CueMeta(origin: .editedManually, tie: MomentTie(shot: s.id, moment: "crack", anchor: 0, offset: 0))
    companion.cueMeta[two.id] = CueMeta(origin: .editedManually, tie: MomentTie(shot: s.id, moment: "land", anchor: 0, offset: 0))
    state.subtitleCompanion = companion
    var merged = state
    merged.editSubtitleTracks { original, companion in _ = SubtitleTrackEditing.mergeCues(ids: [one.id, two.id], original: &original, companion: &companion) }
    checks.require(merged.subtitleCues(of: .original).count == 1, "the two lines are one")
    let near = made(state, merged).moments?.nearMoment
    checks.require(near?.map { "\($0.item == two.id.uuidString) \($0.moment) \($0.gone == true)" } == ["true land true"],
                   "the line merged away took its tie with it, and the receipt says so: \(String(describing: near))")
}
