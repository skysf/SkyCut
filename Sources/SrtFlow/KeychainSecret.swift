import Foundation
import Security

// MARK: - 钥匙串里的一条通用密码（一把 Key）
//
// 管什么：一条通用密码项（服务名 + 账号）存没存过、读、存、删，所有原生调用只在串行执行器上。
// Sky Studio 的 Key（SkyStudioKey）使用它：读钥匙串分两档这条规则只有这一份。
// Writes have the same two levels (2026-12-11, one-click Connect, CONNECT0 §5 / F6): a silent write switches the process's
// keychain interaction off for the call and back on after it, like a silent read, so a write the keychain would ask about
// answers `.needsPermission` instead of a dialog; and where the key came from (Connect or a paste) is written into the same
// item (`kSecAttrGeneric`), so it commits with the key in one call. Reading it back reads attributes only (never the secret,
// never a dialog).
// 不管什么：哪把 Key 用哪个服务名、粘进来的话怎么整理（各自的文件）、何时读（调用方）、缓存和期限（KeychainSecretCache）。
//
// 2026-11-07 探针：固定自签名证书没有 Team ID，分区名单按 cdhash 记，每个新构建仍需「始终允许」。
// 只有 kSecUseAuthenticationUIFail 拦不住分区密码框；静默档必须关闭进程交互，再恢复原状态。
// 所有读写经 KeychainSecretExecutor 互斥，缓存与静默期限由 KeychainSecretCache 管。
// 详见 docs/bugfixes/2026-11-07-keychain-prompt-blocks-ai-calls.md。
// - 不用 data-protection 钥匙串：它要 entitlement，ad-hoc 签名的 App 用不了。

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

    /// A write's definite result (never a silent early return): stored, refused because the keychain would have asked (a silent
    /// write; an interactive one the user cancelled), or refused with the keychain's status.
    enum SaveResult: Equatable, Sendable {
        case saved
        case needsPermission
        case failed(OSStatus)
    }

    /// Where the stored key came from, kept in the item itself as `{"origin":"connect","v":1}` (CONNECT0 §5): a key Connect
    /// made, which Disconnect revokes in Sky Studio, or a pasted one, which Disconnect only removes from this Mac. An item
    /// without it (stored before 2026-12-11) and an origin SkyCut does not know read as a paste: never revoked from here.
    enum Origin: String, Sendable {
        case connect, paste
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

    /// The stored item's origin, from its attributes only (no secret, no dialog): nil when there is no item or its attributes
    /// cannot be read; an item without the origin is a paste.
    func storedOrigin() async -> Origin? {
        await KeychainSecretExecutor.run {
            let (status, result) = copyMatching(data: false, access: .silent)
            guard status == errSecSuccess, let attributes = result as? [String: Any] else { return nil }
            return Self.origin(from: attributes[kSecAttrGeneric as String] as? Data)
        }
    }

    /// A paste (Settings' Save Key, from the user's click): stored with the origin `paste`. Throws the keychain's refusal.
    func save(_ value: String) async throws {
        let status = await write(value, origin: .paste, access: .interactive)
        guard status == errSecSuccess else { throw StoreError(status: status) }
    }

    /// 存（已经有就换掉），with `origin` in the same call when given. `.silent` never shows a dialog (a background write: Connect's
    /// key arrives while the user may be looking at the browser); `.interactive` only from the user's own click.
    func save(_ value: String, origin: Origin?, access: Access) async -> SaveResult {
        let status = await write(value, origin: origin, access: access)
        switch status {
        case errSecSuccess: return .saved
        case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled: return .needsPermission
        default: return .failed(status)
        }
    }

    /// 整理用户粘的话是调用方的事，这里原样存。
    private func write(_ value: String, origin: Origin?, access: Access) async -> OSStatus {
        await KeychainSecretExecutor.run {
            KeychainSecretExecutor.preconditionIsolated()
            var fields: [String: Any] = [kSecValueData as String: Data(value.utf8)]
            if let origin { fields[kSecAttrGeneric as String] = Self.attribute(origin) }
            return Self.withInteraction(access) {
                var status = SecItemUpdate(baseQuery as CFDictionary, fields as CFDictionary)
                if status == errSecItemNotFound {
                    var add = baseQuery
                    add.merge(fields) { _, new in new }
                    add[kSecAttrLabel as String] = keychainName
                    status = SecItemAdd(add as CFDictionary, nil)
                }
                return (status, nil)
            }.0
        }
    }

    /// 从钥匙串里抹掉。本来就没有也算成功。
    func delete() async throws {
        let status = await KeychainSecretExecutor.run {
            KeychainSecretExecutor.preconditionIsolated()
            return SecItemDelete(baseQuery as CFDictionary)
        }
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StoreError(status: status) }
    }

    /// The origin as stored: a small JSON object with a version, so a later SkyCut can add fields.
    static func attribute(_ origin: Origin) -> Data {
        Data(#"{"origin":"\#(origin.rawValue)","v":1}"#.utf8)
    }

    /// The origin read back: `connect` only when the item says so; anything else (missing, unreadable, unknown) is a paste.
    static func origin(from attribute: Data?) -> Origin {
        guard let attribute, let object = try? JSONSerialization.jsonObject(with: attribute) as? [String: Any],
              let name = object["origin"] as? String, let origin = Origin(rawValue: name) else { return .paste }
        return origin
    }

    /// 文件钥匙串保留旧查询标记，并用进程开关挡住它拦不住的分区授权框，不换 LAContext。
    private static var neverPrompt: [String: Any] {
        [kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail]
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private func copyMatching(data: Bool, access: Access) -> (OSStatus, CFTypeRef?) {
        KeychainSecretExecutor.preconditionIsolated()
        var query = baseQuery
        query[(data ? kSecReturnData : kSecReturnAttributes) as String] = true
        if access == .silent { query.merge(Self.neverPrompt) { _, new in new } }
        return Self.withInteraction(access) {
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            return (status, result)
        }
    }

    /// One native call with the process's keychain interaction set for `access` (off for `.silent`), restored after it.
    /// 执行器串行保证关闭交互期间不会有另一档读写。原生调用结束才恢复，不能在超时那边恢复。
    private static func withInteraction(_ access: Access, _ call: () -> (OSStatus, CFTypeRef?)) -> (OSStatus, CFTypeRef?) {
        var original = DarwinBoolean(true)
        let saved = SecKeychainGetUserInteractionAllowed(&original)
        guard saved == errSecSuccess else { return (saved, nil) }
        let changed = SecKeychainSetUserInteractionAllowed(access == .interactive)
        guard changed == errSecSuccess else { return (changed, nil) }
        let (status, result) = call()
        let restored = SecKeychainSetUserInteractionAllowed(original.boolValue)
        return restored == errSecSuccess ? (status, result) : (restored, nil)
    }
}
