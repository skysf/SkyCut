import Foundation
import Security

// MARK: - The Connect candidate: a picked-up key that is not the working key yet
//
// What this owns (CONNECT0 Revision 2 §5, R3; Codex on PR #604 round 2): the keychain item `<bundle id>.skystudio` /
// `connect-candidate` (identity-class names, never renamed: checks/product-name.sh) holding, as JSON, the key the poll's
// `approved` answer delivered, the request and verifier it came from, this attempt's identity, the Mac hash, the local confirm
// deadline and what the daily item held when the attempt began (`daily_before`: its key's SHA-256, or `none`). It stays until Sky
// Studio gives a definite answer, however late — across launches — and only then is the key promoted into the daily `api-key`
// item (SkyStudioAccount.promote, one executor job that also deletes this item, allowed only while the daily item still holds
// `daily_before`: a paste or Disconnect after the attempt began always wins) or the item deleted. The item is written once, only
// where none is (a leftover is never overwritten), and deleted only while it still holds what SkyCut read or wrote (its SHA-256);
// what the user asked of it lives in SkyStudioConnectIntents, never in this item. The daily key is never touched by it: the old
// connection keeps working until the promote.
// Never in UserDefaults or a log; the verifier lives only here and in memory.
// Not this file: what an answer means (SkyStudioConnectMatrix), when it is resolved (SkyStudioConnectResolver), the native calls
// (KeychainSecret).

struct SkyStudioConnectCandidate: Codable, Equatable, Sendable {
    var key: String
    var requestID: String
    var codeVerifier: String
    /// This attempt's identity (random), so a late answer is told from the current attempt's.
    var attempt: String
    var machineHash: String
    /// The local time the confirm window ends (the poll's `confirm_within` from when the key arrived).
    var confirmBy: Date
    /// What the daily item held when the attempt began: its key's SHA-256 (hex), or `none`. The promote's precondition.
    var dailyBefore: String

    static let noDailyKey = "none"

    enum CodingKeys: String, CodingKey {
        case key, attempt
        case requestID = "request_id"
        case codeVerifier = "code_verifier"
        case machineHash = "machine_hash"
        case confirmBy = "confirm_by"
        case dailyBefore = "daily_before"
    }

    /// `daily_before` as a write names it.
    var dailyBeforeContent: KeychainSecret.Content { dailyBefore == Self.noDailyKey ? .absent : .digest(dailyBefore) }

    /// `daily_before` for a content read at the start (nil: anything else cannot start an attempt).
    static func dailyBefore(_ content: KeychainSecret.Content) -> String? {
        switch content {
        case .absent: return noDailyKey
        case .digest(let digest): return digest
        case .anything: return nil
        }
    }

    func encoded() -> String? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// A stored item that is not a whole candidate (damaged, from another build) reads as nil.
    static func decoded(_ text: String) -> SkyStudioConnectCandidate? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let candidate = try? decoder.decode(Self.self, from: Data(text.utf8)), SkyStudioKey.normalized(candidate.key) == candidate.key,
              SkyStudioConnectFlow.isToken(candidate.requestID), !candidate.codeVerifier.isEmpty,
              candidate.dailyBefore == noDailyKey || isDigest(candidate.dailyBefore) else { return nil }
        return candidate
    }

    private static func isDigest(_ text: String) -> Bool {
        text.count == 64 && text.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }
}

/// The candidate's keychain item: written once silently (or from the user's Allow… click) where none is, read silently at launch
/// (interactively only from Allow…), deleted once Sky Studio answered — only while it still holds what SkyCut read or wrote.
enum SkyStudioConnectCandidateItem {
    static let account = "connect-candidate"
    static let secret = KeychainSecret(service: SkyStudioKey.defaultService, account: account,
                                       keychainName: "SkyCut Sky Studio connection in progress")
    /// Its own cache: the 3 s silent bound; the interactive read only from a click.
    static let cache = KeychainSecretCache(secret)

    enum Read: Equatable, Sendable {
        case none
        /// A whole candidate and what the item holds (the SHA-256 of the text read: its delete names it).
        case candidate(SkyStudioConnectCandidate, KeychainSecret.Content)
        case needsPermission
        case unavailable
    }

    /// Into the item only where none is (`.stale`: one is there, never overwritten).
    static func store(_ candidate: SkyStudioConnectCandidate, access: KeychainSecret.Access) async -> KeychainSecret.SaveResult {
        guard let text = candidate.encoded() else { return .failed(errSecParam) }
        let result = await secret.save(text, origin: nil, access: access, expecting: .absent)
        if result == .saved { await cache.remember(text) }
        return result
    }

    /// `interactive`: only from the user's Allow… click. A damaged item reads as none and is deleted (only that content: it cannot
    /// be resolved).
    static func read(interactive: Bool = false) async -> Read {
        switch interactive ? await cache.key() : await cache.keyWithoutPrompt() {
        case .key(let text):
            if let candidate = SkyStudioConnectCandidate.decoded(text) { return .candidate(candidate, .of(text)) }
            _ = await delete(expecting: .of(text))
            return .none
        case .missing: return .none
        case .needsPermission: return .needsPermission
        case .slow, .failed: return .unavailable
        }
    }

    /// Deleted only while it holds `expecting` (checked in the delete's own keychain job).
    @discardableResult
    static func delete(expecting: KeychainSecret.Content, access: KeychainSecret.Access = .silent) async -> KeychainSecret.RemoveResult {
        let removed = await secret.remove(expecting: expecting, access: access)
        if removed == .removed { await cache.remember(nil) }
        return removed
    }
}

extension SkyStudioConnectCandidate {
    /// What the item holds once this candidate is written (the encoded text's SHA-256).
    var itemContent: KeychainSecret.Content { encoded().map(KeychainSecret.Content.of) ?? .absent }
}
