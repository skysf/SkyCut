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
// it is a legacy item, stored before Connect. A write or delete of the daily key may carry the account generation it expects and
// is refused (`.stale`) in the executor when the account has moved on; promote writes the confirmed key and deletes the candidate in
// one executor job; `add` never updates (the install proof: the first writer wins).
// 不管什么：哪把 Key 用哪个服务名、粘进来的话怎么整理（各自的文件）、何时读（调用方）、缓存和期限（KeychainSecretCache）。
//
// 2026-11-07 探针：固定自签名证书没有 Team ID，分区名单按 cdhash 记，每个新构建仍需「始终允许」。
// 只有 kSecUseAuthenticationUIFail 拦不住分区密码框；静默档必须关闭进程交互，再恢复原状态。
// 所有读写经 KeychainSecretExecutor 互斥，缓存与静默期限由 KeychainSecretCache 管。
// 详见 docs/bugfixes/2026-11-07-keychain-prompt-blocks-ai-calls.md。
// - 不用 data-protection 钥匙串：它要 entitlement，ad-hoc 签名的 App 用不了。

/// The account's key generation as the keychain executor sees it (CONNECT0 Revision 2 R3): bumped by promote, paste, delete and
/// disconnect; a write or delete of the daily key that expects an older value is refused there, so a late job never overwrites
/// or removes a newer key.
final class KeychainGeneration: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var current: Int { lock.withLock { value } }

    @discardableResult
    func bump() -> Int { lock.withLock { value += 1; return value } }

    func expecting(_ expected: Int) -> KeychainSecret.Expectation { KeychainSecret.Expectation(generation: self, value: expected) }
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

    /// A write's definite result (never a silent early return): stored; refused because the keychain would have asked (a silent
    /// write; an interactive one the user cancelled); refused because the account generation moved on; or the keychain's status.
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
        /// Gone (or there was none).
        case removed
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

    /// The generation a write or delete expects (KeychainGeneration).
    struct Expectation: Sendable {
        let generation: KeychainGeneration
        let value: Int
        var holds: Bool { generation.current == value }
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
    /// The native calls: nil = `KeychainNative.active` (the real keychain, or the lock an in-process check took); a check's own
    /// stand-in otherwise (never the real keychain).
    var native: KeychainNative? = nil

    private var layer: KeychainNative { native ?? KeychainNative.active }

    /// 存过没有。**只查属性，不读密钥、不弹授权框**。
    func exists() async -> Bool {
        await KeychainSecretExecutor.run { copyMatching(data: false, access: .silent).0 == errSecSuccess }
    }

    func read(_ access: Access) async -> ReadResult {
        await KeychainSecretExecutor.run { readOnExecutor(access) }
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

    /// A paste (Settings' Save Key, from the user's click): stored with the origin `paste`. Throws the keychain's refusal.
    func save(_ value: String) async throws {
        switch await save(value, origin: .paste, access: .interactive) {
        case .saved: return
        case .needsPermission: throw StoreError(status: errSecAuthFailed)
        case .stale: throw StoreError(status: errSecInvalidOwnerEdit)
        case .failed(let status): throw StoreError(status: status)
        }
    }

    /// 存（已经有就换掉），with `origin` in the same call when given. `.silent` never shows a dialog (a background write: Connect's
    /// key arrives while the user may be in the browser); `.interactive` only from the user's own click. `expecting`: refused
    /// (`.stale`) unless the account generation still has that value when the executor runs it.
    func save(_ value: String, origin: Origin?, access: Access, expecting: Expectation? = nil) async -> SaveResult {
        await KeychainSecretExecutor.run {
            KeychainSecretExecutor.preconditionIsolated()
            if let expecting, !expecting.holds { return .stale }
            return Self.saved(writeOnExecutor(value, origin: origin, access: access))
        }
    }

    /// Promote (CONNECT0 Revision 2 §5): the confirmed key into this item with the origin `connect`, then `candidate` deleted, in
    /// one executor job and only while `expecting` holds. `.saved` once the key is in (a candidate item that would not go is
    /// resolved again later: its confirm answers `repeat` and promotes the same key).
    func promote(_ value: String, removing candidate: KeychainSecret, access: Access, expecting: Expectation) async -> SaveResult {
        await KeychainSecretExecutor.run {
            KeychainSecretExecutor.preconditionIsolated()
            guard expecting.holds else { return .stale }
            // The candidate goes in the same silent (or interactive) window as the write: a background promote never asks for it.
            let status = withInteraction(access) {
                let written = writeFields(value, origin: .connect)
                if written == errSecSuccess { _ = candidate.layer.delete(candidate.baseQuery) }
                return (written, nil)
            }.0
            return Self.saved(status)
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

    /// 从钥匙串里抹掉。本来就没有也算成功。The user's own click (the manual keychain check): the keychain may ask.
    func delete() async throws {
        if case .failed(let status) = await remove(access: .interactive) { throw StoreError(status: status) }
    }

    /// Deletes the item (none is fine) in `access`'s tier like a write: `.silent` (background: a candidate, the launch's retry)
    /// never asks. `expecting`: refused (`.stale`) once the account generation moved on.
    func remove(expecting: Expectation? = nil, access: Access = .silent) async -> RemoveResult {
        await KeychainSecretExecutor.run {
            KeychainSecretExecutor.preconditionIsolated()
            if let expecting, !expecting.holds { return .stale }
            let status = withInteraction(access) { (layer.delete(baseQuery), nil) }.0
            switch status {
            case errSecSuccess, errSecItemNotFound: return .removed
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

    /// 整理用户粘的话是调用方的事，这里原样存. On the executor only (save, promote).
    private func writeOnExecutor(_ value: String, origin: Origin?, access: Access) -> OSStatus {
        withInteraction(access) { (writeFields(value, origin: origin), nil) }.0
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

    /// One native call with the process's keychain interaction set for `access` (off for `.silent`), restored after it.
    /// 执行器串行保证关闭交互期间不会有另一档读写。原生调用结束才恢复，不能在超时那边恢复。
    private func withInteraction(_ access: Access, _ call: () -> (OSStatus, CFTypeRef?)) -> (OSStatus, CFTypeRef?) {
        let (saved, original) = layer.interactionAllowed()
        guard saved == errSecSuccess else { return (saved, nil) }
        let changed = layer.setInteractionAllowed(access == .interactive)
        guard changed == errSecSuccess else { return (changed, nil) }
        let (status, result) = call()
        let restored = layer.setInteractionAllowed(original)
        return restored == errSecSuccess ? (status, result) : (restored, nil)
    }
}
