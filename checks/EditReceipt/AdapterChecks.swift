import Foundation
import SrtFlowCore
import SrtFlowMCPKit
import SrtFlowShared
@testable import SrtFlow

// The snapshot adapter and the whole analysis on real timelines and the script's take (docs/plans/2026-12-17-edit-receipt.md
// sections 4, 5, 6): a no-op split is no change; a sentence deleted with a ripple loses its four words and makes one cut, in a
// pause on both sides by the cut judge's measured levels, so clean; a trim inside a word clips it (on speech, with the index's
// word); a muted master is an output change and nothing is heard; an upscaled clip is its original's identity; a relink to a
// copy of the file is no change.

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
