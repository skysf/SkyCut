import Foundation
import SrtFlowCore
import SrtFlowShared
import SrtFlowWebMotionKit
@testable import SrtFlow

private typealias S = ShotCase

// The receipt's code shots on real App objects (docs/plans/2026-12-18-code-shots.md section 9; docs/architecture/edit-receipt.md):
// - the adapter's snapshot: a shot's moments where its piece puts them, its movie, method and recipe; every tied item (a clip, a text,
//   a line with its translation) with where its anchor sits; the Linkage switch as given;
// - a re-render that moves a moment, settled by the real TimelineSettlement: with Linkage on the tied items followed (explained: no
//   move, no retimed item); with it off they are off their moment, why linkage_off, through EditReceiptAnalysis with the switch the
//   read froze;
// - the same page drawn again in another rendering environment: never unchanged;
// - a part render's kept frames, through EditReceiptAnalysis with real receipts (EditAssetKeys.motionProofs: read only): narrowed to the
//   frames it drew only when the movie the clip has says it kept, byte for byte, frames of the very movie the clip had when the round
//   began; a recovery, an unproven join, a movie replaced on either side: the whole shot;
// - add_clips follow whose moment moved near 0:00 meanwhile lands at 0:00 with its head trimmed, its hit on the moment: nothing off it;
// - part 2's leftover, never silent: two tied lines merged keep one tie, and the other shows under near_moment, gone;
// - a project without code shots: no moments section in the JSON.

@MainActor
func runShotChecks(_ checks: Checks, media: Media) async throws {
    try FileManager.default.createDirectory(at: S.folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: S.folder) }
    checkSnapshot(checks, media: media)
    checkSharedID(checks, media: media)
    checkFollowing(checks, media: media)
    try await checkAnalysis(checks, media: media)
    checkDrawnAgain(checks, media: media)
    try await checkKeptFrames(checks)
    checkFollowBeforeZero(checks, media: media)
    checkMergedLines(checks, media: media)
}

@MainActor
private func checkSnapshot(_ checks: Checks, media: Media) {
    let s = S.shot()
    let state = S.scene(media, shot: s)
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
    // A record that lost its render facts: the movie's own name says its key, never "the same movie" for want of one.
    var bare = s
    bare.webMotion?.provenance = nil
    var other = bare
    other.sourceURL = S.folder.appendingPathComponent("plain.mov")
    checks.require(EditSnapshotShotsAdapter.movie(of: bare, nil) == String(repeating: "a", count: 64)
                    && EditSnapshotShotsAdapter.movie(of: other, nil) == "file:" + other.sourceURL.standardizedFileURL.path,
                   "a shot without render facts is known by its movie file")
    checks.require(EditSnapshotAdapter.snapshot(of: S.plain(media), keys: EditAssetKeys()).shots.isEmpty,
                   "a timeline without code shots has none")
}

/// Two clips of one id (a damaged file opens all the same): a shot's page is its own, never the other clip's media (Codex CXSPEED 1).
@MainActor
private func checkSharedID(_ checks: Checks, media: Media) {
    func pages(_ lanes: [EditClip]) -> [String] {
        var state = TimelineState()
        state.mainClips = [lanes[0]]
        state.overlayTracks = [EditLane(clips: [lanes[1]])]
        return EditSnapshotAdapter.snapshot(of: state, keys: EditAssetKeys()).shots.map(\.page)
    }
    let s = S.shot(), twin = EditClip(id: s.id, sourceURL: media.talk, sourceDuration: 5, timelineStart: 0, info: media.talkInfo)
    let own = EditAssetKeys().key(for: s).asset
    checks.require(pages([twin, s]) == [own] && pages([s, twin]) == [own], "a shot beside a clip of its id keeps its own page: \(pages([twin, s])) for \(own)")
    // The same id on two shots of two pages.
    var other = EditClip(id: s.id, sourceURL: S.folder.appendingPathComponent("motion-\(String(repeating: "b", count: 64)).mov"), sourceDuration: 5, timelineStart: 1)
    other.webMotion = s.webMotion
    other.webMotion?.parametersJSON = ##"{"glass":"#d9a441"}"##
    other.webMotion?.provenance?.fingerprint = String(repeating: "b", count: 64)
    let second = EditAssetKeys().key(for: other).asset
    checks.require(own != second && pages([s, other]) == [own, second], "and so do two shots of one id: \(pages([s, other]))")
    // The shot's page and its movie changed beside the same twin: another page, not the same one drawn again.
    func beside(_ shot: EditClip) -> TimelineState {
        var state = TimelineState()
        state.mainClips = [twin]
        state.overlayTracks = [EditLane(clips: [shot])]
        return state
    }
    let receipt = S.made(beside(s), beside(other))
    checks.require(receipt.moments?.drawnAgain.isEmpty ?? true, "a changed page is never told as drawn again: \(String(describing: receipt.moments?.drawnAgain))")
}

@MainActor
private func checkFollowing(_ checks: Checks, media: Media) {
    let before = S.scene(media, shot: S.shot())
    // Linkage on: the effect, the title and the line (with its translation) followed "land" from 3.0 to 2.5 s.
    let on = S.made(before, S.rerendered(before, land: 1.5, linkage: true), linkage: true)
    checks.require(on.moments?.moved.map(\.to) == [2.5], "the re-render moved the moment: \(String(describing: on.moments?.moved))")
    checks.require(Set(on.moments?.followed.map(\.kind) ?? []) == ["clip", "text", "subtitle", "translation"],
                   "every tied item followed it: \(String(describing: on.moments?.followed))")
    checks.require(on.moves.isEmpty && on.items.isEmpty, "explained: no unexplained move, no retimed item: \(on.moves) \(on.items)")
    checks.require(on.moments?.offMoment.isEmpty ?? false, "and none is off it")
    // Linkage off: they stayed, each off its moment by 0.5 s; the receipt says why.
    let off = S.made(before, S.rerendered(before, land: 1.5, linkage: false), linkage: false)
    checks.require(off.moments?.offMoment.count == 3 && off.moments?.offMoment.allSatisfy({ $0.why == "linkage_off" && abs($0.offBy - 0.5) < 1e-9 }) == true,
                   "with Linkage off the three tied items are off their moment, why linkage_off: \(String(describing: off.moments?.offMoment))")
    checks.require(off.counts.needsLook == 3, "each needs a look (the translation is its line's): \(off.counts) \(String(describing: off.moments))")
}

@MainActor
private func checkAnalysis(_ checks: Checks, media: Media) async throws {
    // The whole analysis, with the switch the read froze (`Fixing.linkage`): the JSON names the off moments and why.
    let before = S.scene(media, shot: S.shot())
    let fixing = EditReceiptAnalysis.Fixing(revision: "shots-r1", linkage: false, handsOff: ProjectHandsOff())
    let outcome = try await EditReceiptAnalysis.run(before: before, after: S.rerendered(before, land: 1.5, linkage: false), projectURL: nil,
                                                     fixing: fixing)
    let moments = outcome.json["moments"]
    checks.require(moments?["off_moment"]?.arrayValue?.count == 3 && moments?["moved"]?.arrayValue?.count == 1,
                   "the analysis's JSON has the moments section: \(String(describing: moments))")
    checks.require(moments?["off_moment"]?.arrayValue?.first?["why"]?.stringValue == "linkage_off", "with the frozen switch's why")
    // No code shots: no moments section at all.
    var other = S.plain(media)
    let unchanged = try await EditReceiptAnalysis.run(before: other, after: other, projectURL: nil, fixing: fixing)
    other.mainClips[0].opacity = 0.5
    let edited = try await EditReceiptAnalysis.run(before: S.plain(media), after: other, projectURL: nil, fixing: fixing)
    checks.require(unchanged.json["moments"] == nil && edited.json["moments"] == nil, "a project without code shots has no moments section")
}

@MainActor
private func checkDrawnAgain(_ checks: Checks, media: Media) {
    // The same page drawn again on another macOS build (another key): a change, never unchanged.
    let s = S.shot()
    var elsewhere = s
    elsewhere.sourceURL = S.folder.appendingPathComponent("motion-\(String(repeating: "c", count: 64)).mov")
    elsewhere.webMotion?.provenance?.fingerprint = String(repeating: "c", count: 64)
    elsewhere.webMotion?.provenance?.macOSBuild = "26A"
    var before = TimelineState()
    before.overlayTracks = [EditLane(clips: [s])]
    var after = before   // the same lane: only the clip's movie differs
    after.overlayTracks[0].clips = [elsewhere]
    let receipt = S.made(before, after)
    checks.require(receipt.moments?.drawnAgain.map(\.why) == [.anotherSystem], "drawn again on another system: \(String(describing: receipt.moments))")
    checks.require(receipt.unchanged.runs == 0 && receipt.counts.changed == 1,
                   "never counted unchanged: \(receipt.unchanged) \(receipt.counts) \(receipt.changes) \(String(describing: receipt.moments))")
    // A shot drawn in parts and recovered there: each part draws differently, so its record keeps other digests. Still the same shot.
    func composite(_ clip: EditClip, _ drawn: String) -> TimelineState {
        var next = clip
        next.webMotion?.parts = WebMotionClipParts(frameCount: 150, encodes: [.init(source: 0, firstFrame: 90), .init(source: 1, firstFrame: 0)],
                                                   parts: [.init(start: 0, end: 90, encode: 1, drawn: drawn), .init(start: 90, end: 150, encode: 0, drawn: drawn)],
                                                   base: "b", format: "hevc", hasAlpha: false)
        next.webMotion?.earlier = [WebMotionEarlierPage(page: "<canvas></canvas>", parametersJSON: ##"{"glass":"#ffffff"}"##, fonts: [])]
        var state = before
        state.overlayTracks[0].clips = [next]
        return state
    }
    let recovered = S.made(composite(s, "here"), composite(elsewhere, "there"))
    checks.require(recovered.moments?.drawnAgain.map(\.why) == [.anotherSystem] && recovered.changes.isEmpty,
                   "a shot drawn in parts, recovered on another system, is drawn again: \(String(describing: recovered.moments)) \(recovered.changes)")
}

/// A movie at `name` with `bytes` in it and the receipt a render publishes beside it (bound to the file; `part`: a part render's report).
private func publish(_ name: String, _ bytes: String, part: WebMotionPartReport? = nil) throws -> (url: URL, digest: String) {
    let movie = S.folder.appendingPathComponent(name)
    try? FileManager.default.removeItem(at: movie)
    try Data(bytes.utf8).write(to: movie)
    let digest = try WebMotionMovieDigest.sha256(of: movie)
    var result = WebMotionResult(accepted: true, checks: WebMotionCheckName.allCases.map { WebMotionCheck(name: $0, passed: true, detail: "") },
                                 failure: nil, pageErrors: [], frameCount: 150, frameHashes: [], blankFrames: [], alpha: nil,
                                 versions: nil, timing: WebMotionTiming(), webKitProcesses: [])
    (result.movieSHA256, result.movieBytes, result.movieFile) = (digest.digest, digest.bytes, WebMotionFileIdentity.of(movie))
    result.part = part
    try JSONEncoder().encode(result).write(to: WebMotionReceipts.url(beside: movie))
    return (movie, digest.digest)
}

/// The kept frames' claim, through the real analysis (Codex CXSHOTS5 B5): only when the movie the clip has says, byte for byte, that it
/// kept frames of the very movie the clip had when the round began; each movie the file its side was taken with. Else the whole shot.
@MainActor
private func checkKeptFrames(_ checks: Checks) async throws {
    let first = try publish("motion-kept-first.mov", "frames of the first render")
    let s = S.shot(movie: first.url)
    var before = TimelineState()
    before.overlayTracks = [EditLane(clips: [s])]
    /// The clip drawn again from frame 90 on over the movie `base`, its own movie published with `part` as its receipt's report.
    func drawn(_ name: String, over base: String, part: WebMotionPartReport?) throws -> TimelineState {
        let movie = try publish(name, "frames of \(name)", part: part)
        var clip = s
        clip.sourceURL = movie.url
        clip.webMotion?.parametersJSON = ##"{"glass":"#d9a441"}"##
        clip.webMotion?.provenance?.fingerprint = name
        clip.webMotion?.parts = WebMotionClipParts(frameCount: 150, encodes: [.init(source: 0, firstFrame: 90), .init(source: 1, firstFrame: 0)],
                                                   parts: [.init(start: 0, end: 90, encode: 1, drawn: ""), .init(start: 90, end: 150, encode: 0, drawn: "")],
                                                   base: base, format: "hevc", hasAlpha: false)
        clip.webMotion?.earlier = [WebMotionEarlierPage(page: "<canvas></canvas>", parametersJSON: ##"{"glass":"#ffffff"}"##, fonts: [])]
        var state = before
        state.overlayTracks[0].clips = [clip]
        return state
    }
    func report(_ drawn: [Range<Int>], kept: Bool?, over base: String?) -> WebMotionPartReport {
        WebMotionPartReport(drawn: drawn, firstFrames: [90, 0], keptByteForByte: kept, seamFramesDecoded: kept == true ? 4 : 0,
                            seamFramesDrawn: kept == true ? 1 : 0, base: base)
    }
    let frozen = await EditAssetKeys.capture(before).value
    func made(_ after: TimelineState, now: [String: EditAssetKeys.Identity]? = nil) async throws -> EditReceipt {
        try await EditReceiptAnalysis.run(before: before, after: after, projectURL: nil, beforeIdentities: frozen, afterIdentities: now).receipt
    }
    func whole(_ receipt: EditReceipt) -> Bool {
        receipt.moments?.partRenders.isEmpty != false && receipt.changes.contains { $0.clip == s.id.uuidString && $0.redrawn == nil }
    }
    // Frames 90…150 (3…5 s of the page: 4…6 s of the timeline) drawn over the clip's movie, the rest kept.
    let part = try drawn("motion-kept-part.mov", over: first.digest, part: report([90..<150], kept: true, over: first.digest))
    let receipts = [first.url, part.overlayTracks[0].clips[0].sourceURL].map(WebMotionReceipts.url(beside:))
    let bytes = try receipts.map { try Data(contentsOf: $0) }
    let narrowed = try await made(part)
    checks.require(narrowed.moments?.partRenders.map(\.redrawn) == [[SourceSpan(start: 4, end: 6)]]
                    && narrowed.changes.first { $0.clip == s.id.uuidString }?.redrawn == [SourceSpan(start: 4, end: 6)],
                   "a part render both receipts prove changed only the frames it drew: \(String(describing: narrowed.moments)) \(narrowed.changes)")
    checks.require(try receipts.map { try Data(contentsOf: $0) } == bytes, "reading the receipts changes nothing")
    let proofs = EditAssetKeys.motionProofs(before: before, beforeIdentities: frozen, after: part, afterIdentities: await EditAssetKeys.capture(part).value)
    checks.require(proofs.partRenders.values.map(\.length) == [5], "how long the movie is comes with them: a transition holds its last frame past that")
    // A movie from before code shots, drawn again in its place before the first baseline looked (set_motion with only its clip_id), then a
    // part of it: the file looked at isn't the one the clip had. Its record says so: it knew no moments.
    var legacy = before
    legacy.overlayTracks[0].clips[0].webMotion?.provenance?.moments = nil
    let redrawn = try await EditReceiptAnalysis.run(before: legacy, after: part, projectURL: nil, beforeIdentities: frozen).receipt
    checks.require(whole(redrawn), "a movie from before code shots may have been drawn again in its place: nothing is claimed kept")
    // The receipt's own ranges, not the recipe's: it drew two stretches.
    let twice = try drawn("motion-kept-twice.mov", over: first.digest, part: report([0..<15, 90..<150], kept: true, over: first.digest))
    checks.require(try await made(twice).moments?.partRenders.first?.redrawn == [SourceSpan(start: 1, end: 1.5), SourceSpan(start: 4, end: 6)],
                   "the ranges are the ones the receipt says were drawn")
    // The composite's movie was lost and recovered: every frame drawn again, the recipe's base still naming the movie it was made over.
    let recovered = try drawn("motion-kept-recovered.mov", over: first.digest, part: report([0..<150], kept: nil, over: nil))
    checks.require(whole(try await made(recovered)), "a recovered composite kept nothing: the whole shot changed")
    let unproven = try drawn("motion-kept-unproven.mov", over: first.digest, part: report([90..<150], kept: false, over: first.digest))
    checks.require(whole(try await made(unproven)), "frames not proven byte for byte aren't claimed")
    // The movie the clip has was replaced since the "after" was taken: its receipt speaks of another file.
    let now = await EditAssetKeys.capture(part).value
    _ = try publish("motion-kept-part.mov", "frames of another file", part: report([90..<150], kept: true, over: first.digest))
    checks.require(whole(try await made(part, now: now)), "a receipt of a file put there later proves nothing")
    // The clip's movie replaced since the round began, by the very one the part render kept frames of: not what the clip had then.
    let second = try publish("motion-kept-first.mov", "frames of another render of it")
    let later = try drawn("motion-kept-later.mov", over: second.digest, part: report([90..<150], kept: true, over: second.digest))
    checks.require(whole(try await made(later)), "kept frames of a movie that isn't the one the round began with prove nothing")
}

@MainActor
private func checkFollowBeforeZero(_ checks: Checks, media: Media) {
    // add_clips follow read "land" at 0.5 s; meanwhile the shot moved so that "land" is at 0.1 s. The effect's hit is 0.4 s into it.
    var state = TimelineState()
    state.mainClips = [media.talkClip()]
    let s = S.shot(at: 0, land: 0.1)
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
    let moments = S.made(before, state).moments
    checks.require(moments?.offMoment.isEmpty ?? true, "on its moment: the receipt reports nothing off it: \(String(describing: moments?.offMoment))")
}

@MainActor
private func checkMergedLines(_ checks: Checks, media: Media) {
    // Two lines tied to "crack" (1.5 s) and "land" (3 s), merged: the merged line keeps the first one's tie; the other shows.
    let s = S.shot()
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
    let near = S.made(state, merged).moments?.nearMoment
    checks.require(near?.map { "\($0.item == two.id.uuidString) \($0.moment) \($0.gone == true)" } == ["true land true"],
                   "the line merged away took its tie with it, and the receipt says so: \(String(describing: near))")
}
