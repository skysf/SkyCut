import CryptoKit
import Foundation
import SrtFlowCore

// MARK: - Which file each clip plays, for the edit receipt: content identities on each side (plan sections 4.1, 5.1)
//
// What it covers: a clip's media identity (`key(for:)`): the content hash of the file it plays (an upscaled clip's original
// plus `upscale.sourceOffset`, a still's picture, a web-motion clip's page), proven or not. The identities are resolved per
// side of a receipt from what was captured with that side: each file's identity (path, inode, device, size, time) stat'ed
// when the baseline or the frozen "after" was taken. The "after" side's files are hashed only as they were then (a file that
// changed since gets none: unproven). The "before" side takes the hash of the very file it captured: the same file now, the
// hash this Mac remembers for that identity, or the same file object moved to another path; anything else is unproven, so
// a file replaced in place between two reads can never look unchanged.
// What it doesn't: hashing (EditContentHashes), building snapshots (EditSnapshotAdapter), comparing (SrtFlowShared).

struct EditAssetKeys: Sendable {
    typealias Identity = EditContentHashes.FileIdentity

    /// Standardized path → content hash.
    var hashes: [String: String] = [:]
    /// Standardized path → the file's identity the side was captured with (what a hash, a reading of its sound or new
    /// words must still match).
    var identities: [String: Identity] = [:]
    /// A code shot's movie (standardized path) → the SHA-256 its receipt binds it to, read where a part render may have kept its
    /// frames (`movieDigests`): what a composite's base must equal for its change to be only the frames it drew.
    var movies: [String: String] = [:]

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

    func key(for clip: EditClip) -> Key {
        if let record = clip.webMotion {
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

    /// The files a side is taken with: every identity's media, and every file whose sound is read (an upscaled clip plays its
    /// own movie: its levels must match that file's version too, Codex CXRCPT2 I).
    static func capturedURLs(of state: TimelineState) -> [String: URL] {
        var urls = mediaURLs(of: state)
        for clip in state.allClips where clip.hasAudio { urls[clip.sourceURL.standardizedFileURL.path] = clip.sourceURL }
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

    /// The movies of `before`'s code shots that a part render may have kept frames of: the same clip in `after` drawn in parts,
    /// under another movie. Each by the SHA-256 its receipt binds, only while the file is the one its receipt names (a stat): never
    /// hashed or written here. Blocking: off the main thread.
    static func movieDigests(before: TimelineState, after: TimelineState) -> [String: String] {
        let composites = Dictionary((after.mainClips + after.laneClips).compactMap { clip in
            clip.webMotion?.parts == nil ? nil : (clip.id, clip.webMotion?.provenance?.fingerprint)
        }, uniquingKeysWith: { first, _ in first })
        guard !composites.isEmpty else { return [:] }
        var result: [String: String] = [:]
        for clip in before.mainClips + before.laneClips {
            guard let record = clip.webMotion, let key = composites[clip.id], key != record.provenance?.fingerprint,
                  let digest = WebMotionReceipts.boundDigest(clip.sourceURL) else { continue }
            result[clip.sourceURL.standardizedFileURL.path] = digest
        }
        return result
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
