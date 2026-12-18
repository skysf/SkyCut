import CryptoKit
import Foundation
import SrtFlowCore
@testable import SrtFlow

// Content hashes and the project word store (docs/plans/2026-12-17-edit-receipt.md section 5.1): the hash is the whole file's
// SHA-256 and is remembered per file identity; a word file merges per locale and keeps the others; a file of another schema
// or one that can't be read is never overwritten (Codex CXRCPT1 finding 4); two writes at once both land; Save As carries
// words into a folder that already has some, filling only what it doesn't cover (finding 3), and media not hashed yet
// follow in the background (S1); recognition times survive the file, and the follow at the switch merges by them
// (CXRCPT3 J): exactly, through any number of writes, a tie keeping the new folder's words (CXRCPT4 1).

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

    // Acceptance 13.5 item 7: two windows meeting at 3.703 s each named the "the" across the seam: once, the one already
    // there. The same word further apart (a real repeat) stays twice.
    func window(_ from: Double, _ to: Double, _ words: [TimedWord]) -> ProjectWordFile.Entry {
        ProjectWordFile.Entry(locale: "en_US", recognizer: "r", configVersion: 1, covered: [SourceRange(start: from, end: to)], words: words,
                              updatedAt: Date(timeIntervalSince1970: 400))
    }
    var seam = ProjectWordFile(hash: "seam")
    seam.merge(window(1.288, 3.703, [TimedWord(text: "into", start: 3.368, end: 3.548), TimedWord(text: "the", start: 3.548, end: 3.668)]))
    seam.merge(window(3.703, 6.177, [TimedWord(text: "the", start: 3.683, end: 3.803), TimedWord(text: "ground.", start: 3.803, end: 4.163),
                                     TimedWord(text: "The", start: 4.5, end: 4.6)]))
    checks.require(seam.entries.first?.words.map { "\($0.text)@\($0.start)" } == ["into@3.368", "the@3.548", "ground.@3.803", "The@4.5"],
                   "a word named on both sides of a seam is one word (\(seam.entries.first?.words.map { "\($0.text)@\($0.start)" } ?? []))")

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
    // Codex CXRCPT3 J: the times survive the file. A word recognized at 100.9 s, written and read back, keeps against an
    // older empty recognition from 100.1 s; a file written with whole seconds is still read.
    var precise = newer
    precise.updatedAt = Date(timeIntervalSince1970: 100.9)
    var written = ProjectWordFile(hash: "p")
    written.merge(precise)
    var reread = try ProjectWordFile.decoder().decode(ProjectWordFile.self, from: ProjectWordFile.encoder().encode(written))
    var older = stale
    older.updatedAt = Date(timeIntervalSince1970: 100.1)
    reread.merge(older)
    checks.require(reread.entries.first?.words.map(\.text) == ["NEWER"],
                   "a word recognized at 100.9 s, read back from its file, survives an older empty result from 100.1 s")
    let wholeSeconds = Data(#"{"entries":[{"configVersion":1,"covered":[{"end":4,"start":0}],"locale":"en-US","recognizer":"r","updatedAt":"2026-12-17T10:00:00Z","words":[]}],"hash":"w","schema":1}"#.utf8)
    checks.require((try? ProjectWordFile.decoder().decode(ProjectWordFile.self, from: wholeSeconds))?.entries.first?.updatedAt
                   == Date(timeIntervalSince1970: 1_797_501_600), "a words file written with whole seconds is still read")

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
    try await checkExactTimes(checks, media: media)
}

/// Codex CXRCPT4 1: recognition times come back from the file exactly, however often it is written, and Save As's follow
/// (the store's merge of the old folder's file) never lets an older or equally old recognition erase the new folder's words.
@MainActor
private func checkExactTimes(_ checks: Checks, media: Media) async throws {
    let base = 1_797_501_600.0   // 2026-12-17T10:00:00Z
    func file(_ words: [String], at seconds: Double) -> ProjectWordFile {
        ProjectWordFile(hash: "x", entries: [ProjectWordFile.Entry(
            locale: "en-US", recognizer: "exact", configVersion: 1, covered: [SourceRange(start: 0, end: 4)],
            words: words.map { TimedWord(text: $0, start: 1, end: 1.4) }, updatedAt: Date(timeIntervalSince1970: seconds))])
    }
    func cycled(_ file: ProjectWordFile, _ times: Int) throws -> ProjectWordFile {
        var file = file
        for _ in 0..<times { file = try ProjectWordFile.decoder().decode(ProjectWordFile.self, from: ProjectWordFile.encoder().encode(file)) }
        return file
    }
    // Written and read 50 times: the same times and the same bytes (Codex's .0059 crept to .003 in three cycles).
    var many = file(["a"], at: base)
    many.entries[0].covered = (0..<200).map { SourceRange(start: Double($0), end: Double($0) + 1) }
    many.entries[0].coveredAt = [0.0059, 0.1231, 0.1239].map { Date(timeIntervalSince1970: base + $0) } + [Date()]
        + (4..<200).map { Date(timeIntervalSince1970: base + Double($0) / 7) }
    let bytes = try ProjectWordFile.encoder().encode(many), again = try cycled(many, 50)
    let rewrittenBytes = try ProjectWordFile.encoder().encode(again)
    checks.require(again == many && rewrittenBytes == bytes, "recognition times come back exactly after 50 writes and reads, the bytes unchanged")
    let fractional = Data(#"{"entries":[{"configVersion":1,"covered":[{"end":4,"start":0}],"locale":"en-US","recognizer":"r","updatedAt":"2026-12-17T10:00:00.123Z","words":[]}],"hash":"f","schema":1}"#.utf8)
    let readBack = (try? ProjectWordFile.decoder().decode(ProjectWordFile.self, from: fractional))?.entries.first?.updatedAt
    checks.require(abs((readBack?.timeIntervalSince1970 ?? 0) - (base + 0.123)) < 0.0005, "a file with fractional ISO 8601 seconds is still read")

    // The follow: the new folder's word stays against an older empty result (.1231 against .1239; .0041 against .0059 written
    // three times) and against one from the same whole second (both files written with whole seconds, before).
    let encoder = ProjectWordFile.encoder(), legacy = JSONEncoder()
    legacy.dateEncodingStrategy = .iso8601
    func followed(_ name: String, kept: Data, incoming: Data) async throws -> [String] {
        let folder = media.work.appendingPathComponent("exact-\(name)/SkyCut/Words", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try kept.write(to: folder.appendingPathComponent("x.json"))
        let store = ProjectWordStore.forFolder(folder), old = try ProjectWordFile.decoder().decode(ProjectWordFile.self, from: incoming)
        await store.merge(old)
        return await store.read(["x"]).files["x"]?.entries.first?.words.map(\.text) ?? []
    }
    let close = try await followed("close", kept: encoder.encode(file(["kept"], at: base + 0.1239)),
                                   incoming: encoder.encode(file([], at: base + 0.1231)))
    checks.require(close == ["kept"], "the follow keeps a word recognized at .1239 against an empty result from .1231 (\(close))")
    let rewritten = try await followed("rewritten", kept: encoder.encode(cycled(file(["kept"], at: base + 0.0059), 3)),
                                       incoming: encoder.encode(file([], at: base + 0.0041)))
    checks.require(rewritten == ["kept"], "a word from .0059, written three times, keeps against an empty result from .0041 (\(rewritten))")
    let tie = try await followed("tie", kept: legacy.encode(file(["kept"], at: base + 0.4)), incoming: legacy.encode(file([], at: base + 0.2)))
    checks.require(tie == ["kept"], "on a tie (one whole second in older files) the follow keeps the new folder's word (\(tie))")
    // Fresh recognition keeps its rule: it takes a range recognized at the same time.
    var fresh = file(["old"], at: base + 0.5)
    fresh.merge(file([], at: base + 0.5).entries[0])
    checks.require(fresh.entries.first?.words.isEmpty == true, "fresh recognition still replaces a range recognized at the same time")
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
    ProjectWordIndexing.followPending(state, from: from.appendingPathComponent("A.skycut"), to: pendingTarget.appendingPathComponent("E.skycut"))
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

    // Codex CXRCPT3 J: the follow at the switch runs whatever was on its way and merges by recognition time. The carry copied
    // "old"; the old folder then recognized "latest" for that range, the new folder "mine" later still for another: the new
    // folder ends with "latest" and keeps "mine".
    let timedFrom = media.work.appendingPathComponent("timed-from", isDirectory: true)
    let timedTo = media.work.appendingPathComponent("timed-to", isDirectory: true)
    let timedSource = ProjectWordStore.forFolder(timedFrom.appendingPathComponent("SkyCut/Words", isDirectory: true))
    let timedTarget = ProjectWordStore.forFolder(timedTo.appendingPathComponent("SkyCut/Words", isDirectory: true))
    func timed(_ text: String, from start: Double, at seconds: Double) -> ProjectWordFile.Entry {
        ProjectWordFile.Entry(locale: "en-US", recognizer: "timed", configVersion: 1, covered: [SourceRange(start: start, end: start + 4)],
                              words: [TimedWord(text: text, start: start + 0.5, end: start + 0.8)], updatedAt: Date(timeIntervalSince1970: seconds))
    }
    await timedSource.merge(timed("old", from: 0, at: 1000), hash: expected)
    await timedSource.merge(timed("old2", from: 4, at: 1000), hash: expected)
    let (oldProject, newProject) = (timedFrom.appendingPathComponent("F.skycut"), timedTo.appendingPathComponent("G.skycut"))
    ProjectWordIndexing.carry(state, from: oldProject, to: newProject)
    await timedSource.merge(timed("latest", from: 0, at: 2000), hash: expected)
    await timedTarget.merge(timed("mine", from: 4, at: 3000), hash: expected)
    ProjectWordIndexing.followPending(state, from: oldProject, to: newProject)
    var followed: [String] = []
    for _ in 0..<100 {
        followed = await timedTarget.read([expected]).files[expected]?.entries.first { $0.recognizer == "timed" }?.words.map(\.text) ?? []
        if followed.contains("latest") { break }
        try await Task.sleep(nanoseconds: 50_000_000)
    }
    checks.require(followed == ["latest", "mine"],
                   "the follow after Save As takes the old folder's newer words and keeps the new folder's own newer ones (\(followed))")
}
