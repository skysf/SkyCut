import CryptoKit
import Foundation
import SrtFlowCore
import SrtFlowShared
import SrtFlowWebMotionKit

// MARK: - Which file each clip plays, for the edit receipt: content identities on each side (plan sections 4.1, 5.1)
//
// What it covers: a clip's media identity (`key(for:)`): the content hash of the file it plays (an upscaled clip's original
// plus `upscale.sourceOffset`, a still's picture, a web-motion clip's page), proven or not. The identities are resolved per
// side of a receipt from what was captured with that side: each file's identity (path, inode, device, size, time) stat'ed
// when the baseline or the frozen "after" was taken. The "after" side's files are hashed only as they were then (a file that
// changed since gets none: unproven). The "before" side takes the hash of the very file it captured: the same file now, the
// hash this Mac remembers for that identity, or the same file object moved to another path; anything else is unproven, so
// a file replaced in place between two reads can never look unchanged. And for code shots' part renders, what both movies' own
// receipts prove of the frames they kept, for the very files each side was taken with (`motionProofs`).
// What it doesn't: hashing (EditContentHashes), building snapshots (EditSnapshotAdapter), comparing (SrtFlowShared).

struct EditAssetKeys: Sendable {
    typealias Identity = EditContentHashes.FileIdentity

    /// Standardized path → content hash.
    var hashes: [String: String] = [:]
    /// Standardized path → the file's identity the side was captured with (what a hash, a reading of its sound or new
    /// words must still match).
    var identities: [String: Identity] = [:]
    /// The "before" side's movies a part render kept frames of (standardized path → SHA-256), and the "after" side's part renders (by
    /// their movie's path), each proven by its movie's receipt (`motionProofs`).
    var movies: [String: String] = [:]
    var partRenders: [String: SnapshotComposite] = [:]

    struct Key: Equatable {
        var asset: String
        var proven: Bool
        /// Added to the clip's source times: an upscaled clip's are its original's.
        var offset: Double
        var file: String
    }

    /// The media a clip's identity is read from, and its offset.
    static func media(of clip: EditClip) -> (url: URL, offset: Double)? {
        if clip.webMotion != nil { return nil }
        if let upscale = clip.upscale { return (upscale.originalURL, upscale.sourceOffset) }
        return (clip.stillImageURL ?? clip.sourceURL, 0)
    }

    /// For the checks: told of each code shot's page named (put in canonical form and hashed, the dearest thing a snapshot does for a shot).
    nonisolated(unsafe) static var namedPageForChecks: (@Sendable () -> Void)?

    func key(for clip: EditClip) -> Key {
        if var record = clip.webMotion {
            Self.namedPageForChecks?()
            // The shot as it is described, not how its movie was drawn: without its provenance, and in a recipe of parts without what each
            // part looked like as drawn (a recovery on another system writes both anew: the same shot, drawn again).
            for index in record.parts?.parts.indices ?? 0..<0 { record.parts?.parts[index].drawn = "" }
            record.provenance = nil
            let page = EditSnapshotSettings.canonical(record, dropping: ["provenance"])
            let digest = SHA256.hash(data: Data(page.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
            return Key(asset: "motion:" + digest, proven: true, offset: 0, file: clip.sourceURL.path)
        }
        guard let media = Self.media(of: clip) else { return Key(asset: "", proven: false, offset: 0, file: clip.sourceURL.path) }
        let path = media.url.standardizedFileURL.path
        if let hash = hashes[path] { return Key(asset: "sha256:" + hash, proven: true, offset: media.offset, file: path) }
        return Key(asset: "path:" + path, proven: false, offset: media.offset, file: path)
    }

    // MARK: Capturing

    /// Every media file a timeline plays, by standardized path.
    static func mediaURLs(of state: TimelineState) -> [String: URL] {
        var urls: [String: URL] = [:]
        for clip in state.allClips {
            if let media = media(of: clip) { urls[media.url.standardizedFileURL.path] = media.url }
        }
        return urls
    }

    /// The files a side is taken with: every identity's media, every file whose sound is read (an upscaled clip plays its own movie: its
    /// levels must match that file's version too, Codex CXRCPT2 I), and every code shot's movie (which file a receipt's proof is about:
    /// Codex CXSHOTS5 B5).
    static func capturedURLs(of state: TimelineState) -> [String: URL] {
        var urls = mediaURLs(of: state)
        for clip in state.allClips where clip.hasAudio || clip.webMotion != nil { urls[clip.sourceURL.standardizedFileURL.path] = clip.sourceURL }
        return urls
    }

    /// Each file's identity now (a `stat` each; a missing file has none). Blocking: off the main thread.
    static func identities(of urls: [String: URL]) -> [String: Identity] {
        var result: [String: Identity] = [:]
        for (path, url) in urls { result[path] = Identity.of(url) }
        return result
    }

    /// The identities of a timeline's files stat'ed off the main thread.
    static func capture(_ state: TimelineState) -> Task<[String: Identity], Never> {
        let urls = capturedURLs(of: state)
        return Task.detached(priority: .utility) { identities(of: urls) }
    }

    /// Keys for timelines taken a moment apart (a hand edit's two ends, a fix's dry run), from the hashes this Mac remembers for
    /// the files as they are now: a `stat` each, never reading a file; a file not hashed yet is keyed by its path (unproven).
    /// Blocking: off the main thread.
    static func remembered(for states: [TimelineState]) -> EditAssetKeys {
        var keys = EditAssetKeys()
        for state in states {
            for (path, url) in mediaURLs(of: state) where keys.hashes[path] == nil {
                if let hash = EditContentHashes.shared.known(url) { keys.hashes[path] = hash }
            }
        }
        return keys
    }

    /// What the movies' receipts prove of this round's part renders (code-shots plan section 9; Codex CXSHOTS5 B5): for a clip drawn in
    /// parts under another movie than it had, that the movie it plays now — the very file the "after" was taken with — kept every frame it
    /// didn't draw byte for byte (its receipt's part report) of the movie the clip had — by the digest that one's receipt binds to the very
    /// file the "before" was taken with. Anything less proves nothing, and the whole shot changed: a recovery (it draws every frame again,
    /// whatever base its recipe names), a movie replaced, copied or cleaned up since, a receipt from before code shots; and a clip whose
    /// record knew no moments, whatever file is there now: the first baseline looks right after the round's first commit, when an explicit
    /// whole render may already have drawn such a movie again in its place. Two small files read for each such clip, nothing hashed or
    /// written. Blocking: off the main thread.
    static func motionProofs(before: TimelineState, beforeIdentities: [String: Identity], after: TimelineState,
                             afterIdentities: [String: Identity]) -> (movies: [String: String], partRenders: [String: SnapshotComposite]) {
        var proofs = (movies: [String: String](), partRenders: [String: SnapshotComposite]())
        guard hasComposites(after) else { return proofs }
        let composites = (after.mainClips + after.laneClips).filter { $0.webMotion?.parts != nil }
        let earlier = Dictionary((before.mainClips + before.laneClips).filter { $0.webMotion != nil }.map { ($0.id, $0) },
                                 uniquingKeysWith: { first, _ in first })
        for clip in composites {
            guard let record = clip.webMotion, record.fps > 0, let was = earlier[clip.id], was.webMotion?.provenance?.moments != nil,
                  was.webMotion?.provenance?.fingerprint != record.provenance?.fingerprint else { continue }
            let path = clip.sourceURL.standardizedFileURL.path, old = was.sourceURL.standardizedFileURL.path
            guard let part = WebMotionReceipts.bound(clip.sourceURL, as: afterIdentities[path])?.part, part.keptByteForByte == true,
                  let base = part.base, WebMotionReceipts.bound(was.sourceURL, as: beforeIdentities[old])?.movieSHA256 == base else { continue }
            let fps = Double(record.fps)
            proofs.movies[old] = base
            proofs.partRenders[path] = SnapshotComposite(base: base, redrawn: part.drawn.map {
                SourceSpan(start: Double($0.lowerBound) / fps, end: Double($0.upperBound) / fps)
            }, length: record.parts.map { Double($0.frameCount) / fps })
        }
        return proofs
    }

    /// Whether any shot was drawn in parts: without one there is nothing to prove (asked before a thread is taken for it).
    static func hasComposites(_ state: TimelineState) -> Bool {
        ClipScan.contains(in: state) { $0.pointee.isCodeShot && $0.pointee.webMotion?.parts != nil }
    }

    // MARK: Resolving

    /// The keys of both sides. `afterIdentities`: the files as the frozen "after" was taken; `beforeIdentities`: as the
    /// "before" was (the baseline's capture, or a saved version's files not changed since it was saved).
    static func resolve(before: TimelineState, beforeIdentities: [String: Identity], after: TimelineState,
                        afterIdentities: [String: Identity]) async -> (before: EditAssetKeys, after: EditAssetKeys) {
        let hashes = EditContentHashes.shared
        var afterKeys = EditAssetKeys(identities: afterIdentities)
        for (path, url) in mediaURLs(of: after) {
            guard let identity = afterIdentities[path], let hash = await hashes.hash(url, expecting: identity) else { continue }
            afterKeys.hashes[path] = hash
        }
        var beforeKeys = EditAssetKeys(identities: beforeIdentities)
        let objects = Dictionary(afterIdentities.compactMap { path, identity in afterKeys.hashes[path].map { (identity.objectKey, $0) } },
                                 uniquingKeysWith: { first, _ in first })
        for (path, url) in mediaURLs(of: before) {
            guard let identity = beforeIdentities[path] else { continue }
            if afterIdentities[path] == identity, let hash = afterKeys.hashes[path] {
                beforeKeys.hashes[path] = hash   // the same file, read once
            } else if let hash = hashes.known(identity: identity) ?? objects[identity.objectKey] {
                beforeKeys.hashes[path] = hash   // remembered for that very file, or the same file moved
            } else if let hash = await hashes.hash(url, expecting: identity) {
                beforeKeys.hashes[path] = hash   // only on the "before" side, and still as captured
            }
        }
        return (beforeKeys, afterKeys)
    }
}
