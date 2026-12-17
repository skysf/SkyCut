import CryptoKit
import Foundation
import SrtFlowCore
@testable import SrtFlow

// Content hashes and the project word store (docs/plans/2026-12-17-edit-receipt.md section 5.1): the hash is the whole file's
// SHA-256 and is remembered per file identity; a word file merges per locale and keeps the others; a file of another schema
// is never overwritten; two writes at once both land; Save As carries words into a folder that already has some.

@MainActor
func runWordStoreChecks(_ checks: Checks, media: Media) async throws {
    // Hashes.
    let hashes = EditContentHashes(folder: media.work.appendingPathComponent("hashes", isDirectory: true))
    let expected = try media.talkHash
    let first = await hashes.hash(media.talk)
    checks.require(first == expected, "the content hash is the whole file's SHA-256 (\(first ?? "nil"))")
    checks.require(hashes.known(media.talk) == expected, "and is remembered for the file as it is")
    let copy = media.work.appendingPathComponent("talk copy.mov")
    try FileManager.default.copyItem(at: media.talk, to: copy)
    checks.require(hashes.known(copy) == nil, "a copy at another path is not known before it is hashed")
    checks.require(await hashes.hash(copy) == expected, "and has the same hash: content, not path")
    let changed = media.work.appendingPathComponent("talk changed.mov")
    try FileManager.default.copyItem(at: media.talk, to: changed)
    _ = await hashes.hash(changed)
    let handle = try FileHandle(forWritingTo: changed)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data([0]))
    try handle.close()
    checks.require(hashes.known(changed) == nil, "a file that changed since it was hashed is not known any more")

    // The word file's merge rule.
    let english = ProjectWordFile.Entry(locale: "en-US", recognizer: "r", configVersion: 1, covered: [SourceRange(start: 0, end: 4)],
                                        words: [TimedWord(text: "one", start: 1, end: 1.4), TimedWord(text: "two", start: 3, end: 3.4)],
                                        updatedAt: Date(timeIntervalSince1970: 1))
    var file = ProjectWordFile(hash: "h", entries: [english])
    var again = english
    again.covered = [SourceRange(start: 2, end: 6)]
    again.words = [TimedWord(text: "TWO", start: 3, end: 3.4), TimedWord(text: "three", start: 5, end: 5.4)]
    file.merge(again)
    checks.require(file.entries.count == 1 && file.entries[0].words.map(\.text) == ["one", "TWO", "three"],
                   "a new range of the same locale replaces the words in it and keeps the rest (\(file.entries.map { $0.words.map(\.text) }))")
    checks.require(file.entries[0].covered == [SourceRange(start: 0, end: 6)], "and its coverage joins")
    var chinese = english
    chinese.locale = "zh-CN"
    chinese.covered = [SourceRange(start: 0, end: 9)]
    file.merge(chinese)
    checks.require(file.entries.map(\.locale) == ["en-US", "zh-CN"], "a second language never overwrites the first")
    checks.require(file.assetWords?.covered.first?.end == 9, "the receipt reads the entry that covers the most")

    // The store: two writes at once both land; a file of another schema is left alone.
    let folder = media.work.appendingPathComponent("store/SkyCut/Words", isDirectory: true)
    let store = ProjectWordStore.forFolder(folder)
    async let one: Void = store.merge(english, hash: "aa")
    async let two: Void = store.merge(chinese, hash: "aa")
    _ = await (one, two)
    let read = await store.read(["aa"])
    checks.require(read.files["aa"]?.entries.count == 2 && read.revision == 2, "two writes at once both land (\(read.revision))")
    let future = folder.appendingPathComponent("bb.json")
    let futureBytes = Data(#"{"schema":9,"hash":"bb","entries":[]}"#.utf8)
    try futureBytes.write(to: future)
    await store.merge(english, hash: "bb")
    checks.require(try Data(contentsOf: future) == futureBytes, "a file of another schema (a newer SkyCut's) is never overwritten")

    try await checkCarry(checks, media: media, expected: expected)
}

/// Save As into another folder carries the timeline's word files, merging into one already there.
@MainActor
private func checkCarry(_ checks: Checks, media: Media, expected: String) async throws {
    _ = await EditContentHashes.shared.hash(media.talk)
    let from = try media.seededFolder("carry-from")
    let to = media.work.appendingPathComponent("carry-to", isDirectory: true)
    let target = to.appendingPathComponent("SkyCut/Words/\(expected).json")
    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    let other = ProjectWordFile.Entry(locale: "fr-FR", recognizer: "seeded", configVersion: 1, covered: [SourceRange(start: 0, end: 2)],
                                      words: [TimedWord(text: "un", start: 0.5, end: 0.8)], updatedAt: Date())
    try ProjectWordFile.encoder().encode(ProjectWordFile(hash: expected, entries: [other])).write(to: target)
    var state = TimelineState()
    state.mainClips = [media.talkClip()]
    ProjectWordIndexing.carry(state, from: from.appendingPathComponent("A.skycut"), to: to.appendingPathComponent("B.skycut"))
    let carried = try ProjectWordFile.decoder().decode(ProjectWordFile.self, from: Data(contentsOf: target))
    checks.require(Set(carried.entries.map(\.locale)) == ["en-US", "fr-FR"],
                   "Save As merges the carried words into the file already there (\(carried.entries.map(\.locale)))")
    checks.require(carried.entries.first { $0.locale == "en-US" }?.words.count == 12, "with all of the take's words")
}
