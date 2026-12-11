import Foundation
import Security

// MARK: - The Connect candidate: a picked-up key that is not the working key yet
//
// What this owns (CONNECT0 Revision 2 §5, R3): the keychain item `<bundle id>.skystudio` / `connect-candidate` (identity-class
// names, never renamed: checks/product-name.sh) holding, as JSON, the key the poll's `approved` answer delivered, the request and
// verifier it came from, this attempt's identity, the Mac hash, the local confirm deadline and the intent (`confirm` until the user
// cancels, then `cancel`). It stays until Sky Studio gives a definite answer, however late — across launches — and only then is the
// key promoted into the daily `api-key` item (SkyStudioAccount.promote, one executor job that also deletes this item) or the item
// deleted. The daily key is never touched by it: the old connection keeps working until the promote.
// Never in UserDefaults or a log; the verifier lives only here and in the runner's memory.
// Not this file: what an answer means (SkyStudioConnectFlow), when it is resolved (SkyStudioConnect), the native calls (KeychainSecret).

struct SkyStudioConnectCandidate: Codable, Equatable, Sendable {
    /// `confirm` until the user ends the attempt. `cancel` (Cancel): a cancel that comes too late — Sky Studio already confirmed —
    /// promotes the key (Connected, with Disconnect). `disconnect` (Disconnect, or a paste replacing the key): too late means that
    /// key is revoked with key/revoke instead (§5's Disconnect row). Both are a cancel to Sky Studio.
    enum Intent: String, Codable, Sendable {
        case confirm, cancel, disconnect
    }

    var key: String
    var requestID: String
    var codeVerifier: String
    /// This attempt's identity (random), so a late answer is told from the current attempt's.
    var attempt: String
    var machineHash: String
    /// The local time the confirm window ends (the poll's `confirm_within` from when the key arrived).
    var confirmBy: Date
    var intent: Intent

    enum CodingKeys: String, CodingKey {
        case key, attempt, intent
        case requestID = "request_id"
        case codeVerifier = "code_verifier"
        case machineHash = "machine_hash"
        case confirmBy = "confirm_by"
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
              SkyStudioConnectFlow.isToken(candidate.requestID), !candidate.codeVerifier.isEmpty else { return nil }
        return candidate
    }
}

/// The candidate's keychain item: written silently (or from the user's Allow… click), read silently at launch (interactively only
/// from Allow…), deleted once Sky Studio answered.
enum SkyStudioConnectCandidateItem {
    static let account = "connect-candidate"
    static let secret = KeychainSecret(service: SkyStudioKey.defaultService, account: account,
                                       keychainName: "SkyCut Sky Studio connection in progress")
    /// Its own cache: the 3 s silent bound; the interactive read only from a click.
    static let cache = KeychainSecretCache(secret)

    enum Read: Equatable, Sendable {
        case none
        case candidate(SkyStudioConnectCandidate)
        case needsPermission
        case unavailable
    }

    static func write(_ candidate: SkyStudioConnectCandidate, access: KeychainSecret.Access) async -> KeychainSecret.SaveResult {
        guard let text = candidate.encoded() else { return .failed(errSecParam) }
        let result = await secret.save(text, origin: nil, access: access)
        if result == .saved { await cache.remember(text) }
        return result
    }

    /// `interactive`: only from the user's Allow… click. A damaged item reads as none and is deleted (it cannot be resolved).
    static func read(interactive: Bool = false) async -> Read {
        switch interactive ? await cache.key() : await cache.keyWithoutPrompt() {
        case .key(let text):
            if let candidate = SkyStudioConnectCandidate.decoded(text) { return .candidate(candidate) }
            _ = await delete()
            return .none
        case .missing: return .none
        case .needsPermission: return .needsPermission
        case .slow, .failed: return .unavailable
        }
    }

    @discardableResult
    static func delete() async -> Bool {
        let removed = await secret.remove() == .removed
        if removed { await cache.remember(nil) }
        return removed
    }
}
