import CryptoKit
import Foundation
import Security

// MARK: - 钥匙串里的一条通用密码（一把 Key）
//
// 管什么：一条通用密码项（服务名 + 账号）存没存过、读、存、删，所有原生调用只在串行执行器上。
// Sky Studio 的 Key（SkyStudioKey）使用它：读钥匙串分两档这条规则只有这一份。
// Writes have the same two levels (2026-12-11, one-click Connect, CONNECT0 Revision 2 §5): a silent write switches the process's
// keychain interaction off for the call and back on after it, like a silent read, so a write the keychain would ask about answers
// `.needsPermission` instead of a dialog. Where the daily key came from (Connect or a paste) is written into the same item
// (`kSecAttrGeneric`) in the same call; reading it back reads attributes only (never the secret, never a dialog); an item without
// it is a legacy item, stored before Connect.
// Every write and delete names what it expects the item to hold (`Content`: a SHA-256 of the stored secret, or no item) and is
// refused (`.stale`) unless the item holds exactly that **in the same executor job** that writes or deletes; a generation given
// (`advancing`) moves on inside that job too (Codex on PR #604 round 2, findings 1, 3 and 4): nothing can change the item, and no
// main-actor step can sit, between the check and the act. Promote writes the confirmed key and deletes the candidate in one job,
// only while the daily item still holds what it held when the attempt began; `add` never updates (the install proof: the first
// writer wins). Every interactive native call is counted in KeychainDialogs while it runs (macOS may be showing its dialog).
// 不管什么：哪把 Key 用哪个服务名、粘进来的话怎么整理（各自的文件）、何时读（调用方）、缓存和期限（KeychainSecretCache）。
//
// 2026-11-07 探针：固定自签名证书没有 Team ID，分区名单按 cdhash 记，每个新构建仍需「始终允许」。
// 只有 kSecUseAuthenticationUIFail 拦不住分区密码框；静默档必须关闭进程交互，再恢复原状态。
// 所有读写经 KeychainSecretExecutor 互斥，缓存与静默期限由 KeychainSecretCache 管。
// 详见 docs/bugfixes/2026-11-07-keychain-prompt-blocks-ai-calls.md。
// - 不用 data-protection 钥匙串：它要 entitlement，ad-hoc 签名的 App 用不了。

/// The account's key generation (CONNECT0 Revision 2 R3): what in-memory answers (/me, the voice grant's result) are checked
/// against. A write or delete of the daily key advances it inside its own executor job; forgetting or ending a connection
/// advances it on the main actor (no keychain change). Thread-safe.
final class KeychainGeneration: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var current: Int { lock.withLock { value } }

    @discardableResult
    func bump() -> Int { lock.withLock { value += 1; return value } }
}

struct KeychainSecret: Sendable {
    enum Access: Sendable { case silent, interactive }

    enum ReadResult: Equatable, Sendable {
        case key(String)
        case missing
        /// 只读了「不弹框」那档、而这一版还没被允许读：要 `.interactive` 才读得到。
        case needsPermission
        /// 只由 `KeychainSecretCache` 的静默读给：钥匙串在期限内没回答，**不是要授权**（要授权时原生读零点几秒就拒了，
        /// 2026-11-07 实测）。那次读还在跑、迟到的 Key 会缓存，过几秒再问就有；再问时它还没回来，缓存改报 `needsPermission`。
        case slow
        case failed(OSStatus)
    }

    /// What a write or delete expects the item to hold when the executor runs it.
    enum Content: Equatable, Sendable {
        /// No item at all.
        case absent
        /// An item whose secret has this SHA-256 (lowercase hex: `KeychainSecret.digest`).
        case digest(String)
        /// Whatever is stored: only the user's own paste (their newest action wins); never a background write or a delete.
        case anything

        static func of(_ secret: String) -> Content { .digest(KeychainSecret.digest(secret)) }
    }

    /// The item's content as one executor job saw it.
    enum ContentRead: Equatable, Sendable {
        case content(Content)
        case needsPermission
        case failed(OSStatus)
    }

    /// A write's definite result (never a silent early return): stored; refused because the keychain would have asked (a silent
    /// write; an interactive one the user cancelled); refused because the item did not hold what the write expected; or the
    /// keychain's status.
    enum SaveResult: Equatable, Sendable {
        case saved
        case needsPermission
        case stale
        case failed(OSStatus)
    }

    /// `add`: a new item only, never an update; `.duplicate` when one is already there (read it back and use it).
    enum AddResult: Equatable, Sendable {
        case added
        case duplicate
        case needsPermission
        case failed(OSStatus)
    }

    enum RemoveResult: Equatable, Sendable {
        /// Gone (it held what was expected, or it was expected absent and is).
        case removed
        /// It held something else: untouched.
        case stale
        case failed(OSStatus)
    }

    /// Promote's result: the key is in the daily item (`candidateLeft`: the candidate item would not go, or held another
    /// candidate, and stays); the keychain asks first; the daily item no longer holds what the attempt began with; the status.
    enum PromoteResult: Equatable, Sendable {
        case promoted(candidateLeft: Bool)
        case needsPermission
        case stale
        case failed(OSStatus)
    }

    /// Where the daily key came from, kept in the item itself as `{"origin":"connect","v":1}` (CONNECT0 §5): a key Connect made,
    /// which Disconnect revokes in Sky Studio, or a pasted one, which Disconnect only removes from this Mac.
    enum Origin: String, Sendable {
        case connect, paste
    }

    /// What the item's attributes say. An item without the origin was stored by a build before Connect (`legacy`: the only kind
    /// the voice standing-grant migration ever runs for); an origin SkyCut does not know reads as a paste.
    enum StoredOrigin: Equatable, Sendable {
        case none
        case legacy
        case origin(Origin)
        case unreadable
    }

    struct StoreError: Error, Equatable {
        let status: OSStatus
        var message: String {
            "The macOS keychain refused (\(status): \((SecCopyErrorMessageString(status, nil) as String?) ?? "unknown error"))."
        }
    }

    let service: String
    let account: String
    /// 「钥匙串访问」里看到的名字（不是界面文案，不翻译）。
    let keychainName: String
    /// A check's own stand-in for the native calls (never the real keychain: only KeychainNative.swift can reach that, and the
    /// lock a check process takes wins over everything else); nil = KeychainNative.active.
    var native: KeychainNative? = nil

    private var layer: KeychainNative { KeychainNative.layer(native) }

    /// A secret's identity without the secret (SHA-256, lowercase hex).
    static func digest(_ secret: String) -> String {
        SHA256.hash(data: Data(secret.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// 存过没有。**只查属性，不读密钥、不弹授权框**。
    func exists() async -> Bool {
        await KeychainSecretExecutor.run { copyMatching(data: false, access: .silent).0 == errSecSuccess }
    }

    func read(_ access: Access) async -> ReadResult {
        await KeychainSecretExecutor.run { readOnExecutor(access) }
    }

    /// The key and its origin from one executor job (Disconnect: the origin decides the revoke, so both describe one item).
    func readWithOrigin(_ access: Access) async -> (ReadResult, StoredOrigin) {
        await KeychainSecretExecutor.run {
            let read = readOnExecutor(access)
            guard case .key = read else { return (read, read == .missing ? .none : .unreadable) }
            let (status, result) = copyMatching(data: false, access: .silent)
            guard status == errSecSuccess, let attributes = result as? [String: Any] else { return (read, .unreadable) }
            return (read, Self.origin(from: attributes[kSecAttrGeneric as String] as? Data))
        }
    }

    /// What the item holds now, as a write or delete would name it (Connect records the daily item's at the start of an attempt).
    func content(_ access: Access) async -> ContentRead {
        await KeychainSecretExecutor.run { contentOnExecutor(access) }
    }

    private func readOnExecutor(_ access: Access) -> ReadResult {
        let (status, result) = copyMatching(data: true, access: access)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let text = String(data: data, encoding: .utf8), !text.isEmpty else { return .missing }
            return .key(text)
        case errSecItemNotFound:
            return .missing
        case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled:
            return .needsPermission
        default:
            return .failed(status)
        }
    }

    /// The item's origin, from its attributes only (no secret, no dialog).
    func storedOrigin() async -> StoredOrigin {
        await KeychainSecretExecutor.run {
            let (status, result) = copyMatching(data: false, access: .silent)
            if status == errSecItemNotFound { return .none }
            guard status == errSecSuccess, let attributes = result as? [String: Any] else { return .unreadable }
            return Self.origin(from: attributes[kSecAttrGeneric as String] as? Data)
        }
    }

    /// A paste (the manual keychain check): stored with the origin `paste` over whatever is there. Throws the keychain's refusal.
    func save(_ value: String) async throws {
        switch await save(value, origin: .paste, access: .interactive, expecting: .anything) {
        case .saved: return
        case .needsPermission: throw StoreError(status: errSecAuthFailed)
        case .stale: throw StoreError(status: errSecInvalidOwnerEdit)
        case .failed(let status): throw StoreError(status: status)
        }
    }

    /// 存（已经有就换掉），with `origin` in the same call when given, only while the item holds `expecting` (checked in this
    /// job). `.silent` never shows a dialog (a background write: Connect's key arrives while the user may be in the browser);
    /// `.interactive` only from the user's own click. Once the item is written, in this job: `written`, then `advancing` moves on.
    func save(_ value: String, origin: Origin?, access: Access, expecting: Content, advancing: KeychainGeneration? = nil,
              written: (@Sendable () -> Void)? = nil) async -> SaveResult {
        await KeychainSecretExecutor.run {
            KeychainSecretExecutor.preconditionIsolated()
            if let refused = refusal(expecting, access) { return refused }
            let status = withInteraction(access) { (writeFields(value, origin: origin), nil) }.0
            if status == errSecSuccess { written?(); advancing?.bump() }
            return Self.saved(status)
        }
    }

    /// Promote (CONNECT0 Revision 2 §5): the confirmed key into this item with the origin `connect`, then `candidate` deleted if it
    /// still holds `candidateHolds`, in one executor job, only while this item still holds `expecting` (what it held when the
    /// attempt began). An item that already holds this very key was promoted by this attempt before (a repeated answer): promoted
    /// again, never stale (so a repeated confirm can never revoke the key its own promote stored).
    func promote(_ value: String, expecting: Content, removing candidate: KeychainSecret, candidateHolds: Content, access: Access,
                 advancing: KeychainGeneration? = nil) async -> PromoteResult {
        await KeychainSecretExecutor.run {
            KeychainSecretExecutor.preconditionIsolated()
            switch contentOnExecutor(access) {
            case .needsPermission: return .needsPermission
            case .failed(let status): return .failed(status)
            case .content(let found) where found == .of(value):
                advancing?.bump()
                return .promoted(candidateLeft: !candidate.goneOnExecutor(expecting: candidateHolds, access: access))
            case .content(let found):
                guard found == expecting else { return .stale }
            }
            let status = withInteraction(access) { (writeFields(value, origin: .connect), nil) }.0
            switch Self.saved(status) {
            case .saved:
                advancing?.bump()
                return .promoted(candidateLeft: !candidate.goneOnExecutor(expecting: candidateHolds, access: access))
            case .needsPermission: return .needsPermission
            case .stale: return .stale
            case .failed(let status): return .failed(status)
            }
        }
    }

    /// A new item only, never an update, never synchronised (the install proof): `.duplicate` when another writer was first.
    func add(_ value: String, access: Access) async -> AddResult {
        await KeychainSecretExecutor.run {
            KeychainSecretExecutor.preconditionIsolated()
            let add = newItem(value)
            let status = withInteraction(access) { (layer.add(add), nil) }.0
            switch status {
            case errSecSuccess: return .added
            case errSecDuplicateItem: return .duplicate
            case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled: return .needsPermission
            default: return .failed(status)
            }
        }
    }

    /// 从钥匙串里抹掉。本来就没有也算成功。The user's own click (the manual keychain check): whatever it holds; the keychain may ask.
    func delete() async throws {
        let status = await KeychainSecretExecutor.run { withInteraction(.interactive) { (layer.delete(baseQuery), nil) }.0 }
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StoreError(status: status) }
    }

    /// Deletes the item only while it holds `expecting` and, given `since`, `advancing` is still at it (no write since), both
    /// checked in this job, in `access`'s tier like a write (`.silent`: never asks); `advancing` moves on once it is gone.
    func remove(expecting: Content, access: Access = .silent, advancing: KeychainGeneration? = nil,
                since: Int? = nil) async -> RemoveResult {
        await KeychainSecretExecutor.run {
            KeychainSecretExecutor.preconditionIsolated()
            guard expecting != .anything else { return .stale }   // a delete always names what it deletes
            if let since, advancing?.current != since { return .stale }
            switch refusal(expecting, access) {
            case .stale?: return .stale
            case .needsPermission?: return .failed(errSecInteractionNotAllowed)
            case .failed(let status)?: return .failed(status)
            case .saved?, nil: break
            }
            if expecting == .absent { return .removed }
            let status = withInteraction(access) { (layer.delete(baseQuery), nil) }.0
            switch status {
            case errSecSuccess, errSecItemNotFound:
                advancing?.bump()
                return .removed
            case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled: return .failed(errSecInteractionNotAllowed)
            default: return .failed(status)
            }
        }
    }

    /// The origin as stored: a small JSON object with a version, so a later SkyCut can add fields.
    static func attribute(_ origin: Origin) -> Data {
        Data(#"{"origin":"\#(origin.rawValue)","v":1}"#.utf8)
    }

    /// The origin read back: none = legacy (a build before Connect); `connect` only when the item says so; anything else a paste.
    static func origin(from attribute: Data?) -> StoredOrigin {
        guard let attribute else { return .legacy }
        guard let object = try? JSONSerialization.jsonObject(with: attribute) as? [String: Any],
              let name = object["origin"] as? String, let origin = Origin(rawValue: name) else { return .origin(.paste) }
        return .origin(origin)
    }

    /// 文件钥匙串保留旧查询标记，并用进程开关挡住它拦不住的分区授权框，不换 LAContext。
    private static var neverPrompt: [String: Any] {
        [kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail]
    }

    /// What `add` asks the keychain to create: this item with its label, never synchronised to other Macs (the install proof:
    /// CONNECT0 R9). A value, so checks read it without a keychain.
    func newItem(_ value: String) -> [String: Any] {
        var add = baseQuery
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrLabel as String] = keychainName
        add[kSecAttrSynchronizable as String] = kCFBooleanFalse
        return add
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private static func saved(_ status: OSStatus) -> SaveResult {
        switch status {
        case errSecSuccess: return .saved
        case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled: return .needsPermission
        default: return .failed(status)
        }
    }

    /// On the executor: the item's content now (its secret's SHA-256, or none).
    private func contentOnExecutor(_ access: Access) -> ContentRead {
        let (status, result) = copyMatching(data: true, access: access)
        switch status {
        case errSecSuccess: return .content(.digest(Self.digest(String(decoding: (result as? Data) ?? Data(), as: UTF8.self))))
        case errSecItemNotFound: return .content(.absent)
        case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled: return .needsPermission
        default: return .failed(status)
        }
    }

    /// On the executor: why a write expecting `expected` may not go on (nil: it may).
    private func refusal(_ expected: Content, _ access: Access) -> SaveResult? {
        guard expected != .anything else { return nil }
        switch contentOnExecutor(access) {
        case .content(let found): return found == expected ? nil : .stale
        case .needsPermission: return .needsPermission
        case .failed(let status): return .failed(status)
        }
    }

    /// On the executor (promote's candidate): gone afterwards — absent already, or it held `expecting` and was deleted.
    private func goneOnExecutor(expecting: Content, access: Access) -> Bool {
        guard case .content(let found) = contentOnExecutor(access) else { return false }
        if found == .absent { return true }
        guard found == expecting else { return false }
        let status = withInteraction(access) { (layer.delete(baseQuery), nil) }.0
        return status == errSecSuccess || status == errSecItemNotFound
    }

    /// The update-or-add itself, inside a caller's interaction window.
    private func writeFields(_ value: String, origin: Origin?) -> OSStatus {
        var fields: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        if let origin { fields[kSecAttrGeneric as String] = Self.attribute(origin) }
        var status = layer.update(baseQuery, fields)
        if status == errSecItemNotFound {
            var add = baseQuery
            add.merge(fields) { _, new in new }
            add[kSecAttrLabel as String] = keychainName
            status = layer.add(add)
        }
        return status
    }

    private func copyMatching(data: Bool, access: Access) -> (OSStatus, CFTypeRef?) {
        KeychainSecretExecutor.preconditionIsolated()
        var query = baseQuery
        query[(data ? kSecReturnData : kSecReturnAttributes) as String] = true
        if access == .silent { query.merge(Self.neverPrompt) { _, new in new } }
        return withInteraction(access) { layer.copyMatching(query) }
    }

    /// One native call with the process's keychain interaction set for `access` (off for `.silent`), restored after it; an
    /// interactive call is counted in KeychainDialogs while it runs (macOS may be showing its dialog).
    /// 执行器串行保证关闭交互期间不会有另一档读写。原生调用结束才恢复，不能在超时那边恢复。
    private func withInteraction(_ access: Access, _ call: () -> (OSStatus, CFTypeRef?)) -> (OSStatus, CFTypeRef?) {
        let (saved, original) = layer.interactionAllowed()
        guard saved == errSecSuccess else { return (saved, nil) }
        let changed = layer.setInteractionAllowed(access == .interactive)
        guard changed == errSecSuccess else { return (changed, nil) }
        let (status, result) = access == .interactive ? KeychainDialogs.during(call) : call()
        let restored = layer.setInteractionAllowed(original)
        return restored == errSecSuccess ? (status, result) : (restored, nil)
    }
}
