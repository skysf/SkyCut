import Foundation

// MARK: - 交活之前要的两样：Key、模型表（这一次运行里记一份）
//
// 管什么：（1）拿 Sky Studio 的 Key：用户点了按钮起的活可以弹钥匙串授权框（`.prompting`），AI 起的活不弹（`.silent`：没人在看，
// 读不到就请用户去设置里点「允许…」，同 SkyStudioAccount 后台问 /me 的规矩）；没存 Key、读不到各说一句。钥匙串只是慢（`.slow`，
// 没弹框）先叫 AI 过几秒重试、不挂「允许…」的提示，重试时还没回来缓存才改报要授权（2026-11-11）。
// （2）`GET /models` 记一份：10 分钟内不再问，同时只问一次；换了 Key 就作废（SkyStudioAccount 存 / 删 Key 时调 `forget`）。
// 不管什么：HTTP（SkyStudioAPI）、钥匙串（SkyStudioKey / KeychainSecret）、每种活怎么用这些（upscale、生成、配旁白）。

@MainActor
enum SkyStudioJobKey {
    enum Mode { case prompting, silent }

    /// 读不到 Key 时给 AI / 界面的话（英文；界面那边各自按语言换）。
    enum Problem: Error, Equatable {
        case noKey
        case needsPermission
        /// 钥匙串在期限内没回答、没有弹框：过几秒同样的调用再来一次（迟到的 Key 会缓存）；那时还不行才是 `needsPermission`。
        case keychainSlow
        case keychain(Int32)

        var message: String {
            switch self {
            case .noKey:
                return "No Sky Studio account is connected to SkyCut. Ask the user to click Connect Sky Studio in SkyCut Settings → Sky Studio "
                    + "and finish in the browser (pasting an API key there also works)."
            case .needsPermission:
                return "SkyCut needs the user's permission to read the Sky Studio key. " + SkyStudioKeychainNoticePolicy.aiNextStep
            case .keychainSlow:
                return SkyStudioKeychainNoticePolicy.aiSlowNextStep
            case .keychain(let status):
                return "The macOS keychain did not give SkyCut the Sky Studio key (error \(status))."
            }
        }
    }

    /// `willAsk`：要弹授权框之前在主线程上叫一声（界面先说一句这是什么）；`.silent` 从不弹。
    static func key(_ mode: Mode, willAsk: @escaping @MainActor @Sendable () -> Void = {}, cache: KeychainSecretCache = SkyStudioKey.cache) async -> Result<String, Problem> {
        let result = mode == .prompting ? await cache.key(willAsk: willAsk) : await cache.keyWithoutPrompt()
        switch result {
        case .key(let key):
            NotificationCenter.default.post(name: SkyStudioKeychainNoticePolicy.keyRead, object: nil)
            return .success(key)
        case .missing: return .failure(.noKey)
        case .needsPermission:
            NotificationCenter.default.post(name: SkyStudioKeychainNoticePolicy.permissionNeeded, object: nil)
            return .failure(.needsPermission)
        // 慢不是要授权：不发 permissionNeeded（不挂「允许…」的提示），只叫调用方过几秒再来。
        case .slow: return .failure(.keychainSlow)
        case .failed(let status): return .failure(.keychain(status))
        }
    }
}

/// `/models` 记一份。
@MainActor
final class SkyStudioCatalogCache {
    static let shared = SkyStudioCatalogCache()
    static let lifetime: TimeInterval = 600

    private var stored: (catalog: SkyStudioCatalog, at: Date)?
    private var loading: Task<SkyStudioCatalog, Error>?
    private var invalidation = 0

    /// 有就用；没有、或者过了 10 分钟就问一次（正在问就等那一次）。
    func catalog(key: String, api: SkyStudioAPI = SkyStudioAPI(), now: Date = Date()) async throws -> SkyStudioCatalog {
        if let stored, now.timeIntervalSince(stored.at) < Self.lifetime, now >= stored.at { return stored.catalog }
        if let loading { return try await loading.value }
        let observedInvalidation = invalidation
        let task = Task { try await api.models(key: key) }
        loading = task
        defer { if observedInvalidation == invalidation { loading = nil } }
        let catalog = try await task.value
        if observedInvalidation == invalidation { stored = (catalog, Date()) }
        return catalog
    }

    /// 只读已热且未过期的公开目录；作者存盘不能在这里偷偷联网。换 Key 的 forget 同时使迟到请求不能回填。
    func cachedCatalog(now: Date = Date()) -> SkyStudioCatalog? {
        guard let stored, now >= stored.at, now.timeIntervalSince(stored.at) < Self.lifetime else { return nil }
        return stored.catalog
    }

    /// 换了 Key（模型和价可能跟账号走）。
    func forget() {
        invalidation += 1
        stored = nil
        loading = nil
    }
}
