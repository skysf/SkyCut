import CryptoKit
import Foundation
import SrtFlowCore
import SrtFlowMCPKit
import SrtFlowShared
@testable import SrtFlow

// The snapshot adapter and the whole analysis on real timelines and the script's take (docs/plans/2026-12-17-edit-receipt.md
// sections 4, 5, 6): a no-op split is no change; a sentence deleted with a ripple loses its four words and makes one cut, in a
// pause on both sides by the cut judge's measured levels, so clean; a trim inside a word clips it (on speech, with the index's
// word); a muted master is an output change and nothing is heard; an upscaled clip is its original's identity; a relink to a
// copy of the file is no change; the cut judge's subtitle evidence for 2,000 clips in milliseconds (acceptance 13.3).

@MainActor
func runAdapterChecks(_ checks: Checks, media: Media) async throws {
    let folder = try media.seededFolder("adapter")
    let project = folder.appendingPathComponent("Adapter.skycut")
    var take = TimelineState()
    take.mainClips = [media.talkClip()]

    var split = take
    split.split(clipID: take.mainClips[0].id, at: 4.5)
    let noop = try await EditReceiptAnalysis.run(before: take, after: split, projectURL: project)
    checks.require(noop.receipt.isEmpty, "a split that changes nothing is no change: \(noop.receipt.summary)")
    checks.require(noop.receipt.unchanged.runs == 2, "the picture and its sound are each one unchanged run (\(noop.receipt.unchanged.runs))")

    // Sentence 2 (3.3–5.1 s) deleted between the pauses at 3.05 and 5.95 s, the rest moved up.
    var deleted = take
    deleted.mainClips = [media.talkClip(from: 0, to: 3.05), media.talkClip(from: 5.95, to: 9, at: 3.05)]
    let cut = try await EditReceiptAnalysis.run(before: take, after: deleted, projectURL: project)
    checks.require(cut.receipt.words.lost.map(\.text) == ["s1w0 s1w1 s1w2 s1w3"],
                   "the deleted sentence's four words are lost (\(cut.receipt.words.lost.map(\.text)))")
    let joins = cut.receipt.cuts.filter { $0.place == .between }
    checks.require(joins.count == 1 && joins[0].outgoing?.verdict?.kind == .inPause && joins[0].incoming?.verdict?.kind == .inPause,
                   "one new cut, in a pause on both sides by the measured levels (\(cut.receipt.cuts.map { "\($0.place) \($0.outgoing?.verdict?.kind.rawValue ?? "-")/\($0.incoming?.verdict?.kind.rawValue ?? "-")" }))")
    checks.require(joins.first?.clean == true && joins.first?.clickHint == nil, "a cut in a pause is clean and silent: no click hint")
    checks.require(cut.receipt.words.unknown.isEmpty && cut.receipt.wordsRevision.contains("1 of 1"),
                   "the take's words come from the project's index (\(cut.receipt.wordsRevision))")
    checks.require(cut.json["summary"]?.stringValue?.contains("4 word(s) lost") == true, "the JSON carries the summary")

    // The end trimmed inside "s2w2" (7.1–7.4 s): clipped, judged on speech with the index's word.
    var trimmed = take
    trimmed.mainClips = [media.talkClip(from: 0, to: 7.2)]
    let inWord = try await EditReceiptAnalysis.run(before: take, after: trimmed, projectURL: project)
    checks.require(inWord.receipt.words.clipped.contains { $0.word == "s2w2" && $0.state == .clipped },
                   "a trim inside a word clips it (\(inWord.receipt.words.clipped.map { "\($0.word) \($0.state.rawValue)" }))")
    checks.require(inWord.receipt.cuts.contains { $0.outgoing?.verdict?.kind == .onSpeech && $0.outgoing?.verdict?.word == "s2w2" },
                   "the cut judge names the word it is on")
    checks.require(inWord.receipt.cuts.contains { $0.clickHint != nil }, "a hard cut on a loud tone is a click hint, with its levels")
    // The suggestion is named as the guide names it, and as cut_speech and listen cuts=true do (Codex CXRCPT1 S8).
    let serialized = inWord.json.encodedString()
    checks.require(serialized.contains("\"suggested_source_out\"") && !serialized.contains("\"suggested_source\""),
                   "a tail's suggestion is suggested_source_out in the JSON (\(serialized.prefix(200)))")
    let guide = MCPGuideTopics.topic(for: .getTimeline).sections.first { $0.name == "changes" }?.text ?? ""
    checks.require(guide.contains("suggested_source_out") && guide.contains("suggested_source_in") && !guide.contains("suggested_source "),
                   "and the guide names the keys the JSON has")

    try await checkCutBesideAPause(checks, media: media)
    checkSubtitleEvidenceScales(checks, media: media)

    var muted = take
    muted.masterVolume = 0
    let silent = try await EditReceiptAnalysis.run(before: take, after: muted, projectURL: project)
    checks.require(silent.receipt.output.contains { $0.what == "master_volume" }, "a muted master is an output change")
    checks.require(silent.receipt.words.lost.reduce(0) { $0 + $1.words } == 12, "and every word heard before is lost")

    // An upscaled clip is its original file plus the offset; a relink to a copy of the file is no change.
    var upscaled = media.talkClip(from: 1, to: 3)
    upscaled.sourceURL = media.work.appendingPathComponent("talk copy.mov")
    upscaled.sourceStart = 0
    upscaled.upscale = ClipUpscaleRecord(originalURL: media.talk, sourceOffset: 1, tier: "2x", originalInfo: media.talkInfo,
                                         originalRemoteKey: nil, madeAt: Date())
    var known = EditAssetKeys()
    known.hashes[media.talk.standardizedFileURL.path] = try media.talkHash
    checks.require(known.key(for: upscaled).asset == "sha256:" + (try media.talkHash) && known.key(for: upscaled).offset == 1,
                   "an upscaled clip is its original file plus upscale.sourceOffset")
    var relinked = take
    relinked.mainClips[0].sourceURL = media.work.appendingPathComponent("talk copy.mov")
    let relink = try await EditReceiptAnalysis.run(before: take, after: relinked, projectURL: project)
    checks.require(relink.receipt.isEmpty, "a relink to a copy of the same file is no change: \(relink.receipt.summary)")
}

/// Acceptance 13.3: the cut judge's subtitle evidence is built on every read that judges a cut; each cue finds its clip in one
/// table, so 2,000 clips with a cue each take milliseconds (a scan of every clip per cue took a warm read's 12 ms on the
/// episode, about a second here). A read with nothing to judge builds none (EditCutVerdictAdapter).
@MainActor
private func checkSubtitleEvidenceScales(_ checks: Checks, media: Media) {
    var state = TimelineState()
    state.mainClips = (0..<2_000).map { media.talkClip(from: 0, to: 1, at: Double($0)) }
    let cues = state.mainClips.map { SubtitleCue(start: $0.timelineStart, end: $0.timelineStart + 1, text: "line") }
    state.subtitle = SubtitleDocumentModel(cues: cues, format: .srt)
    state.subtitleCompanion = SubtitleCompanion(cueMeta: Dictionary(uniqueKeysWithValues: zip(cues, state.mainClips).map { cue, clip in
        (cue.id, CueMeta(provenance: CueProvenance(clipID: clip.id, sourceStart: 0, sourceEnd: 1)))
    }))
    let started = Date()
    let evidence = AIInspectionSpeech.subtitled(in: state)
    let seconds = Date().timeIntervalSince(started)
    checks.require(evidence[media.talk]?.lines.count == 2_000 && seconds < 0.25,
                   "the subtitle evidence of 2,000 clips and cues within 0.25 s (\(seconds) s, \(evidence[media.talk]?.lines.count ?? 0) lines)")
}

/// Codex CXRCPT2 G, through the judge and the receipt together: silence until 1.024 s, a word at −6 dBFS from there, the clip's
/// head trimmed to 1.060 s. 36 ms into the word is within the snapping tolerance of the pause (cut_speech's), never in it.
@MainActor
private func checkCutBesideAPause(_ checks: Checks, media: Media) async throws {
    let edge = media.work.appendingPathComponent("edge.wav")
    let folder = media.work.appendingPathComponent("pause-edge", isDirectory: true)
    let words = folder.appendingPathComponent("SkyCut/Words", isDirectory: true)
    try FileManager.default.createDirectory(at: words, withIntermediateDirectories: true)
    let hash = SHA256.hash(data: try Data(contentsOf: edge)).map { String(format: "%02x", $0) }.joined()
    let entry = ProjectWordFile.Entry(locale: "en-US", recognizer: "seeded", configVersion: 1, covered: [SourceRange(start: 0, end: 2.5)],
                                      words: [TimedWord(text: "loud", start: 1.024, end: 1.4)], updatedAt: Date())
    try ProjectWordFile.encoder().encode(ProjectWordFile(hash: hash, entries: [entry])).write(to: words.appendingPathComponent("\(hash).json"))
    var before = TimelineState()
    before.mainClips = [media.talkClip()]
    before.audioTracks = [EditLane(clips: [EditClip(sourceURL: edge, isAudioOnly: true, sourceDuration: 2.5, timelineStart: 0,
                                                    audioAssetDuration: 2.5)])]
    var after = before
    after.audioTracks[0].clips[0].sourceStart = 1.06
    after.audioTracks[0].clips[0].sourceDuration = 1.44
    after.audioTracks[0].clips[0].timelineStart = 1.06
    let outcome = try await EditReceiptAnalysis.run(before: before, after: after, projectURL: folder.appendingPathComponent("Edge.skycut"))
    let head = outcome.receipt.cuts.first { $0.incoming?.file.hasSuffix("edge.wav") == true }
    checks.require(head != nil && head?.clean == false && head?.incoming?.verdict?.kind != .inPause,
                   "a cut 36 ms into a word beside a pause is not in the pause, and not clean (\(String(describing: head?.incoming?.verdict)))")
    checks.require(outcome.receipt.words.clipped.contains { $0.word == "loud" },
                   "and the word it cuts is named (\(outcome.receipt.words.clipped.map(\.word)))")
}

