import CryptoKit
import Foundation
import SrtFlowCore
@testable import SrtFlow

// Content hashes and the project word store (docs/plans/2026-12-17-edit-receipt.md section 5.1): the hash is the whole file's
// SHA-256 and is remembered per file identity; a word file merges per locale and keeps the others; a file of another schema
// or one that can't be read is never overwritten (Codex CXRCPT1 finding 4); two writes at once both land; Save As carries
// words into a folder that already has some, filling only what it doesn't cover (finding 3), and media not hashed yet
// follow in the background (S1).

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

    // Recognition times per range (Codex CXRCPT2 J): an older recognition landing late never erases a newer word; a newer
    // one replaces it.
    let newer = ProjectWordFile.Entry(locale: "en-US", recognizer: "r", configVersion: 1, covered: [SourceRange(start: 0, end: 4)],
                                      words: [TimedWord(text: "NEWER", start: 1, end: 1.4)], updatedAt: Date(timeIntervalSince1970: 200))
    var stamped = ProjectWordFile(hash: "s", entries: [newer])
    var stale = newer
    stale.words = []
    stale.updatedAt = Date(timeIntervalSince1970: 100)
    stamped.merge(stale)
    checks.require(stamped.entries.first?.words.map(\.text) == ["NEWER"], "an older empty recognition landing late keeps the newer word")
    var later = stale
    later.updatedAt = Date(timeIntervalSince1970: 300)
    stamped.merge(later)
    checks.require(stamped.entries.first?.words.isEmpty == true, "a newer recognition of the range replaces it")

    // The store: two writes at once both land; a file of another schema is left alone.
    let folder = media.work.appendingPathComponent("store/SkyCut/Words", isDirectory: true)
    let store = ProjectWordStore.forFolder(folder)
    let second = chinese
    async let one = store.merge(english, hash: "aa")
    async let two = store.merge(second, hash: "aa")
    _ = await (one, two)
    let read = await store.read(["aa"])
    checks.require(read.files["aa"]?.entries.count == 2 && read.revision == 2, "two writes at once both land (\(read.revision))")
    let future = folder.appendingPathComponent("bb.json")
    let futureBytes = Data(#"{"schema":9,"hash":"bb","entries":[]}"#.utf8)
    try futureBytes.write(to: future)
    let futureOutcome = await store.merge(english, hash: "bb")
    checks.require(try Data(contentsOf: future) == futureBytes, "a file of another schema (a newer SkyCut's) is never overwritten")
    if case .kept = futureOutcome {} else { checks.require(false, "and the write says it kept the file (\(futureOutcome))") }
    // A file there that can't be read (no permission) is not "missing": it is kept, and the write says so.
    let locked = folder.appendingPathComponent("cc.json")
    let lockedBytes = try ProjectWordFile.encoder().encode(ProjectWordFile(hash: "cc", entries: [chinese]))
    try lockedBytes.write(to: locked)
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
    let lockedOutcome = await store.merge(english, hash: "cc")
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path)
    checks.require(try Data(contentsOf: locked) == lockedBytes, "a words file that can't be read is never replaced by an empty one")
    if case .kept(let why) = lockedOutcome {
        checks.require(why.contains("can't be read"), "the write says why: \(why)")
    } else {
        checks.require(false, "a write over an unreadable file is kept, not \(lockedOutcome)")
    }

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

    // The new folder's own recognition of the same kind is newer for 0–4 s: the carry keeps it and fills only 4–9 s.
    let newer = media.work.appendingPathComponent("carry-newer", isDirectory: true)
    let newerFile = newer.appendingPathComponent("SkyCut/Words/\(expected).json")
    try FileManager.default.createDirectory(at: newerFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    let own = ProjectWordFile.Entry(locale: "en-US", recognizer: "seeded", configVersion: 1, covered: [SourceRange(start: 0, end: 4)],
                                    words: [TimedWord(text: "NEWER", start: 1, end: 1.4)], updatedAt: Date().addingTimeInterval(1000))
    try ProjectWordFile.encoder().encode(ProjectWordFile(hash: expected, entries: [own])).write(to: newerFile)
    ProjectWordIndexing.carry(state, from: from.appendingPathComponent("A.skycut"), to: newer.appendingPathComponent("C.skycut"))
    let filled = try ProjectWordFile.decoder().decode(ProjectWordFile.self, from: Data(contentsOf: newerFile)).entries.first
    checks.require(filled?.words.map(\.text) == ["NEWER", "s1w2", "s1w3", "s2w0", "s2w1", "s2w2", "s2w3"],
                   "a carry keeps the folder's own words and fills only what it doesn't cover (\(filled?.words.map(\.text) ?? []))")
    checks.require(filled.map { TranscriptLedger.normalize($0.covered) } == [SourceRange(start: 0, end: 9)],
                   "and its coverage joins (each part keeps when it was recognized)")

    // A file this Mac never hashed: hashed in the background, then carried (the save never waits for it).
    let unhashed = media.work.appendingPathComponent("talk never hashed.mov")
    try? FileManager.default.removeItem(at: unhashed)
    try FileManager.default.copyItem(at: media.talk, to: unhashed)
    var fresh = TimelineState()
    fresh.mainClips = [EditClip(sourceURL: unhashed, sourceDuration: 9, timelineStart: 0, info: media.talkInfo)]
    let later = media.work.appendingPathComponent("carry-later", isDirectory: true)
    let laterFile = later.appendingPathComponent("SkyCut/Words/\(expected).json")
    ProjectWordIndexing.carry(fresh, from: from.appendingPathComponent("A.skycut"), to: later.appendingPathComponent("D.skycut"))
    for _ in 0..<100 where !FileManager.default.fileExists(atPath: laterFile.path) { try await Task.sleep(nanoseconds: 50_000_000) }
    checks.require(FileManager.default.fileExists(atPath: laterFile.path), "media not hashed yet are hashed in the background and carried")

    // A write on its way to the old folder when Save As moves the project (a harvested window waiting for its hash): it
    // follows once it lands (the switch's `followPending`; TranscriptionChecks drive it through a real Save As).
    let source = ProjectWordStore.forFolder(from.appendingPathComponent("SkyCut/Words", isDirectory: true))
    let pendingTarget = media.work.appendingPathComponent("carry-pending", isDirectory: true)
    let pendingFile = pendingTarget.appendingPathComponent("SkyCut/Words/\(expected).json")
    source.beginPending()
    ProjectWordIndexing.carry(state, from: from.appendingPathComponent("A.skycut"), to: pendingTarget.appendingPathComponent("E.skycut"))
    await ProjectWordIndexing.followPending(state, from: from.appendingPathComponent("A.skycut"), to: pendingTarget.appendingPathComponent("E.skycut"))
    let landed = ProjectWordFile.Entry(locale: "de-DE", recognizer: "seeded", configVersion: 1, covered: [SourceRange(start: 0, end: 1)],
                                       words: [TimedWord(text: "spät", start: 0.2, end: 0.5)], updatedAt: Date())
    await source.merge(landed, hash: expected)
    source.endPending()
    var carriedLate: [String] = []
    for _ in 0..<100 {
        carriedLate = (try? ProjectWordFile.decoder().decode(ProjectWordFile.self, from: Data(contentsOf: pendingFile)))?.entries.map(\.locale) ?? []
        if carriedLate.contains("de-DE") { break }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    checks.require(carriedLate.contains("de-DE"), "a write still on its way to the old folder is carried once it lands (\(carriedLate))")
}
