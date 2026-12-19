import Foundation
import SrtFlowMCPKit
import SrtFlowWebMotionKit
@testable import SrtFlow

// A movie and its receipt as a pair (docs/plans/2026-12-18-code-shots.md, section 7.6): the receipt binds its movie (the
// helper's SHA-256, the file's identity after the rename); a hit needs six distinct passed checks and that very file, and a
// copy is hashed once and bound again; Save As carries receipts, checking sizes only; nothing is published over a valid pair;
// a crash between the movie and its receipt leaves no hit; a Save As while rendering carries the pair before the commit.
@MainActor func runMotionReceiptPairChecks(_ root: URL) async throws {
    let fixture = try MotionFixture(root: root.appendingPathComponent("receipt-pairs"))
    defer { _ = OpenProjects.shared.close(fixture.project) }
    let clip = try await WebMotionActions.place(record: fixture.record, at: 2, project: fixture.project).clip
    let pair = MotionPair(movie: clip.sourceURL)
    receiptBindsItsMovie(pair)
    try await sixEntriesAreNotSixChecks(fixture, pair)
    try await saveAsCarriesReceipts(fixture, clip: clip, pair: pair)
    try await nothingPublishedOverValidPair(fixture, pair)
    try await skippedMovieIsStillOurs(fixture, pair)
    try await crashBetweenLeavesNoHit(fixture, pair)
    try await saveAsWhileRenderingCarriesPair(fixture)
}

/// A movie, its receipt's place and the receipt's bytes as first published.
private struct MotionPair {
    let movie: URL
    var receipt: URL { WebMotionReceipts.url(beside: movie) }

    var digest: String? { try? WebMotionMovieDigest.sha256(of: movie).digest }
    var saved: Data? { try? Data(contentsOf: receipt) }
    func restore(_ bytes: Data?) { if let bytes { try? bytes.write(to: receipt, options: .atomic) } }
}

@MainActor private func receiptBindsItsMovie(_ pair: MotionPair) {
    let receipt = WebMotionReceipts.read(beside: pair.movie)
    motionRequire(receipt?.movieSHA256 != nil && receipt?.movieSHA256 == pair.digest,
                  "the receipt carries the SHA-256 of the whole movie, as the helper read it back")
    motionRequire(receipt?.movieFile != nil && receipt?.movieFile == WebMotionFileIdentity.of(pair.movie)
                    && receipt?.movieBytes == WebMotionFileIdentity.of(pair.movie)?.size,
                  "…and the identity the movie file has after its rename")
    motionRequire(receipt?.timing.hashSeconds != nil, "the helper reports how long hashing took")
    motionRequire(WebMotionReceipts.hit(pair.movie) != nil, "a movie with its bound receipt is a hit")
}

@MainActor private func sixEntriesAreNotSixChecks(_ fixture: MotionFixture, _ pair: MotionPair) async throws {
    let original = pair.saved
    defer { pair.restore(original) }
    guard var receipt = WebMotionReceipts.read(beside: pair.movie) else { return motionRequire(false, "the placed motion has a receipt") }
    receipt.checks = Array(repeating: WebMotionCheck(name: .loads, passed: true, detail: "Passed."), count: WebMotionCheckName.allCases.count)
    try JSONEncoder().encode(receipt).write(to: pair.receipt)
    motionRequire(WebMotionReceipts.hit(pair.movie) == nil, "six passed entries of one check are not six checks: no hit")
    try await withRendererSentinel(root: fixture.root) { marker in
        _ = try? await WebMotionCache.render(fixture.record, directory: pair.movie.deletingLastPathComponent())
        motionRequire(FileManager.default.fileExists(atPath: marker.path), "…so the cache renders again instead of reusing the movie")
    }
}

@MainActor private func saveAsCarriesReceipts(_ fixture: MotionFixture, clip: EditClip, pair: MotionPair) async throws {
    let copy = fixture.root.appendingPathComponent("receipt-copy/Copy.skycut")
    try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
    _ = try VideoEditProjectIO.save(fixture.project.state, to: copy)
    let carried = MotionPair(movie: WebMotionProjectFiles.directory(for: copy).appendingPathComponent(pair.movie.lastPathComponent))
    let before = WebMotionReceipts.read(beside: carried.movie)
    motionRequire(before != nil && before?.movieSHA256 == pair.digest, "Save As carries the receipt beside the carried movie")
    motionRequire(before?.movieFile != WebMotionFileIdentity.of(carried.movie),
                  "…as it was: the save checks sizes only and hashes nothing (the copy is another file)")
    let first = WebMotionReceipts.hit(carried.movie)
    motionRequire(first != nil && WebMotionReceipts.read(beside: carried.movie)?.movieFile == WebMotionFileIdentity.of(carried.movie),
                  "its first use hashes the copy once, and the receipt is bound to the copy from then on")
    try await withRendererSentinel(root: fixture.root) { marker in
        let reused = try? await WebMotionCache.render(fixture.record, directory: carried.movie.deletingLastPathComponent())
        motionRequire(reused?.cacheHit == true && !FileManager.default.fileExists(atPath: marker.path),
                      "the copy's movie is a hit without starting the renderer")
    }
    // The copy changed after it was bound (same size, other bytes): the identity no longer matches and the hash says no.
    let handle = try FileHandle(forUpdating: carried.movie)
    try handle.seek(toOffset: 64)
    let byte = try handle.read(upToCount: 1) ?? Data([0])
    try handle.seek(toOffset: 64)
    try handle.write(contentsOf: Data([byte[0] ^ 0xFF]))
    try handle.close()
    motionRequire(WebMotionReceipts.hit(carried.movie) == nil, "a movie whose bytes changed is no hit for the receipt that bound it")
}

@MainActor private func nothingPublishedOverValidPair(_ fixture: MotionFixture, _ pair: MotionPair) async throws {
    let original = pair.saved, bytes = try Data(contentsOf: pair.movie)
    try FileManager.default.removeItem(at: pair.receipt)
    // While this render runs, another one of the same fingerprint publishes its pair (here: the receipt comes back).
    WebMotionReceipts.beforePublishForChecks = { _ in pair.restore(original) }
    defer { WebMotionReceipts.beforePublishForChecks = nil }
    let rendered = try await WebMotionCache.render(fixture.record, directory: pair.movie.deletingLastPathComponent())
    motionRequire(rendered.cacheHit && (try? Data(contentsOf: pair.movie)) == bytes && pair.saved == original,
                  "a render that finds a valid pair at publication keeps it: the movie and its receipt stay, byte for byte")
}

/// A movie an older Save As carried without its receipt: the render takes the next name, and the one left there, which nothing shows any
/// more, is still SkyCut's own to the clean-ups (its page lies beside it), so it doesn't fill the drive for ever.
@MainActor private func skippedMovieIsStillOurs(_ fixture: MotionFixture, _ pair: MotionPair) async throws {
    let folder = fixture.root.appendingPathComponent("older-save-as/SkyCut/Motion"), alone = folder.appendingPathComponent(pair.movie.lastPathComponent)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: pair.movie, to: alone)
    let key = WebMotionProjectFiles.fingerprint(ofMovie: alone.lastPathComponent) ?? "", bytes = try Data(contentsOf: alone)
    let before = WebMotionFolderUse.report(folder: folder, elsewhere: []).movies[key]
    let rendered = try await WebMotionCache.render(fixture.record, directory: folder)
    let after = WebMotionFolderUse.report(folder: folder, elsewhere: []).movies
    motionRequire(before == nil && rendered.file != alone && (try? Data(contentsOf: alone)) == bytes && after[key] != nil && after.count == 2,
                  "a movie without its receipt that a render had to leave can be cleaned up once nothing uses it: \(after.keys.sorted())")
}

@MainActor private func crashBetweenLeavesNoHit(_ fixture: MotionFixture, _ pair: MotionPair) async throws {
    try FileManager.default.removeItem(at: pair.receipt)
    WebMotionReceipts.afterMovieForChecks = { _ in throw CocoaError(.fileWriteOutOfSpace) }
    do {
        _ = try await WebMotionCache.render(fixture.record, directory: pair.movie.deletingLastPathComponent())
        motionRequire(false, "a render that stops between its movie and its receipt must fail")
    } catch {
        motionRequire(WebMotionUIError.message(error).contains("receipt could not be written"), "…and says so: \(WebMotionUIError.message(error))")
    }
    WebMotionReceipts.afterMovieForChecks = nil
    motionRequire(FileManager.default.fileExists(atPath: pair.movie.path) && WebMotionReceipts.hit(pair.movie) == nil,
                  "the movie published without its receipt is no hit")
    let bytes = try Data(contentsOf: pair.movie)
    let again = try await WebMotionCache.render(fixture.record, directory: pair.movie.deletingLastPathComponent())
    motionRequire(!again.cacheHit && WebMotionReceipts.hit(again.file) != nil, "the next request renders again and publishes a pair")
    motionRequire(again.file != pair.movie && (try? Data(contentsOf: pair.movie)) == bytes,
                  "…under a name of its own: the movies left without a receipt stay as they are (Codex CXSHOTS6 R1)")
}

/// A Save As while a render runs moves the project's motion folder without a new generation: the commit carries the pair first.
@MainActor private func saveAsWhileRenderingCarriesPair(_ fixture: MotionFixture) async throws {
    var record = fixture.record
    record.parametersJSON = ##"{"color":"#dd7733","text":"SAVED AS"}"##
    let moved = fixture.root.appendingPathComponent("receipt-save-as/Moved.skycut")
    try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
    WebMotionActions.beforeFolderCheckForChecks = { project in
        WebMotionActions.beforeFolderCheckForChecks = nil
        motionRequire(project.saveDocument(as: moved), "the Save As during the render is written")
    }
    defer { WebMotionActions.beforeFolderCheckForChecks = nil }
    let placed = try await WebMotionActions.place(record: record, at: 6, project: fixture.project).clip
    let folder = WebMotionProjectFiles.directory(for: moved)
    motionRequire(placed.sourceURL.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL,
                  "the committed clip shows its movie in the folder beside the project as it is now")
    motionRequire(FileManager.default.fileExists(atPath: placed.sourceURL.path) && WebMotionReceipts.hit(placed.sourceURL) != nil,
                  "…where the movie and its receipt were carried before the commit")
}
