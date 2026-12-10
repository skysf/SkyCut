import AppKit
import Foundation
import SrtFlowMCPKit

// MARK: - SkyCut 这一头的 Sky Studio 账号：Key 存没存、上一次 /me 问到了什么、什么时候再问
//
// 管什么：设置里存 / 删 Key（存的时候马上问一次，Sky Studio 不认就不留）；拿 Key 问 /me —— 启动时、回到 SkyCut 时、
// 每小时看一眼，按 SkyStudioRefresh 的规矩到时候了才真去问；回答存进 UserDefaults，断网时照它用到 valid_until；
// 此刻作数的授权（`license`，规则在 SkyCutLicense）；what the licence decides is asked here (the export watermark, Sky Studio's
// styles and craft cards; the rules in SkyCutGates; no AI tool is ever refused for it, 2026-12-11), and an AI call whose answer
// depends on the licence or the key settles it here first (`settledForAI`)；
// 每次存下回答，同时能开几个任务（两个池）交给 SkyStudioJobSlots 照它排。
// 订阅它的只有设置那一节和导出面板上「会带水印」那一行（一个小对象，不读工程）。
// 不管什么：HTTP（SkyStudioAPI）、钥匙串（SkyStudioKey / KeychainSecret）、where the watermark goes (VideoEditExporter).
//
// **后台问的时候从不弹钥匙串的授权框**（用户没在看，弹出来的框没人懂）：读不到就记下「要授权」，设置里点一下才弹。

@MainActor
final class SkyStudioAccount: ObservableObject {
    static let shared = SkyStudioAccount()

    /// 上一次问到的 /me 存在这里（UserDefaults，身份类的名字照旧用 SrtFlow 前缀，docs/architecture/product-name.md）。
    static let storedAnswerKey = "SrtFlow.skystudio.me.v1"

    /// 有没有存 Key。变了：记着的 /models 作废、同步「配了哪些提供方」的小文件（给旧版小程序看的；2026-10-30 起清单始终列出花钱的工具，不跟着 Key 变）。
    @Published private(set) var hasKey: Bool {
        didSet {
            guard hasKey != oldValue else { return }
            SkyStudioCatalogCache.shared.forget()
            syncProviders()
        }
    }
    @Published private(set) var stored: SkyStudioStoredAnswer?
    @Published private(set) var checking = false
    /// 设置那一节下面要说的一件事 (the AI's plan status and Sky Studio content refusals say it too).
    @Published private(set) var problem: SkyStudioProblem?
    @Published private(set) var keychainNoticeVisible = false
    @Published private(set) var authorizingKeychain = false

    private let defaults: UserDefaults
    private let keychainNotice: SkyStudioKeychainNoticePolicy
    private var keychainChecked = false
    private var lastFailure: Date?
    private var started = false
    private var timer: Timer?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let previous = Self.load(defaults)
        stored = previous
        hasKey = previous != nil
        Self.adoptSlots(previous)
        keychainNotice = SkyStudioKeychainNoticePolicy(build: ScreenCapturePermissionRepair.runningBuildHash())
    }

    /// 此刻作数的授权。
    var license: SkyCutLicense { SkyCutLicense.evaluate(stored, hasKey: hasKey, now: Date()) }

    // MARK: What the licence decides (the rules in SkyCutGates)

    /// 导出要不要因为授权带水印：导出器和导出面板那一行都问它（测试开关另算，在 WatermarkPolicy）。
    var exportsWithWatermark: Bool { SkyCutGates.watermark(license: license, enforced: SkyCutGates.enforced()) }

    /// For an AI call whose answer depends on the licence or the key: the keychain looked at once and, with a key but no answer in
    /// force, /me asked first (`settledLicense`, at most one request's timeout). Until 2026-12-11 the router did this before every
    /// call (the AI gate, removed: AI editing works on every plan); now only the calls that need it do, so a keychain prompt or a
    /// slow /me never holds up anything else (docs/bugfixes/2026-11-10-guide-waits-for-license.md). The class is pinned by
    /// checks/sky-studio-wiring/ai-for-everyone.sh: get_status, get_settings / set_settings, export_video's watermark, recipes,
    /// craft_cards, generate_media, upscale_clip, add_voiceover with a Sky Studio voice, manage_characters.
    @discardableResult
    func settledForAI() async -> SkyCutLicense {
        await settledLicense(waitingUpTo: SkyStudioAPI.requestTimeout)
    }

    /// Reading one of Sky Studio's editing styles (recipes): nil while the licence includes `features.recipes`, else what the AI
    /// is told (SS5 plan 5.1). The style library checks the same licence again before it serves a copy from this Mac.
    var styleRefusal: String? {
        let license = self.license
        return license.recipes ? nil : SkyCutGates.styleRefusal(license: license, problem: problem)
    }

    /// Reading Sky Studio's craft cards (craft_cards): the same licence rule as the styles (SS5 plan 5.6).
    var cardRefusal: String? {
        let license = self.license
        return license.recipes ? nil : SkyCutGates.cardRefusal(license: license, problem: problem)
    }

    /// 此刻的授权不作数（没问到过、过期了）又有 Key 时，先问一次再算: the first export after launch, or after days offline, must
    /// not carry the watermark only because Sky Studio had not answered yet.
    /// 正在问就等它；该问了就问（没问成过不到 5 分钟的不再问，照 SkyStudioRefresh）。最多等 `limit` 秒，到了按那时的算。
    func settledLicense(waitingUpTo limit: TimeInterval) async -> SkyCutLicense {
        // Only a started account settles: the launch (start) takes the first look at the keychain and asks /me. In the App the
        // AI bridge cannot hand over a call before start() (both in SrtFlowApp.startServices, on the main actor); a check that
        // calls a tool directly without launching the account never reads the keychain or asks Sky Studio this way.
        guard started else { return license }
        if !keychainChecked { await prepareKeychain() }
        if problem == .needsKeychainPermission { return license }
        guard hasKey, license.basis != .server else { return license }
        refreshIfDue(.beforeUse)
        let deadline = Date().addingTimeInterval(limit)
        // 先睡一下再看：refreshIfDue 起的那一次要在主线程上轮到它才把 checking 设上。
        repeat {
            try? await Task.sleep(for: .milliseconds(100))
        } while checking && problem != .needsKeychainPermission && Date() < deadline
        return license
    }

    // MARK: 什么时候问

    /// 启动时调一次：到时候了就问；之后回到 SkyCut 时、每小时各看一眼。
    func start() {
        guard !started else { return }
        started = true
        syncProviders()
        NotificationCenter.default.addObserver(forName: SkyStudioKeychainNoticePolicy.permissionNeeded, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.requireKeychainPermission() }
        }
        NotificationCenter.default.addObserver(forName: SkyStudioKeychainNoticePolicy.keyRead, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keychainReadSucceeded() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfDue(.activation) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfDue(.background) }
        }
        // 独立冒烟 App 只对回环假服务装入假 Key；正式 / Beta 的身份和生产地址都不认这个钩子。
        let environment = ProcessInfo.processInfo.environment
        if Bundle.main.bundleIdentifier?.hasSuffix(".skystudiosmoke") == true,
           let host = SkyStudioAPI.configuredBase(environment).host, SkyStudioAPI.isLoopback(host),
           let key = environment["SRTFLOW_SMOKE_SKYSTUDIO_KEY"] {
            // A fresh smoke identity uses its loopback fixture in memory, including while the first /me is pending.
            keychainChecked = true
            Task { await installKey(key, secret: nil) }
        } else {
            Task {
                await prepareKeychain()
                refreshIfDue(.activation)
            }
        }
    }

    /// 启动与 Key 变化时同步工具提供方标记：只有名字，没有密钥；保持既有目录与文件身份。
    private func syncProviders() {
        let url = AIBridgeLocation.providerMarker
        do { try MCPProviderMarker.write(hasKey ? [.skystudio] : [], to: url) }
        catch { FileHandle.standardError.write(Data("SkyCut: could not update provider marker.\n".utf8)) }
    }

    func refreshIfDue(_ trigger: SkyStudioRefresh.Trigger) {
        guard hasKey, !checking,
              SkyStudioRefresh.isDue(stored: stored, lastFailure: lastFailure, now: Date(), trigger: trigger) else { return }
        Task { await refresh() }
    }

    /// 后台与「再查一次」只静默读；授权必须由独立的 Allow 按钮入口触发。
    func refresh() async {
        guard hasKey, !checking else { return }
        checking = true
        defer { checking = false }
        let read = await SkyStudioKey.keyWithoutPrompt()
        await handleKeychainRead(read, checkPlan: true)
    }

    /// 启动先试 Key，即使 /me 的缓存尚未到刷新时间，也能及时提示新构建需要授权。
    private func prepareKeychain() async {
        let read = await SkyStudioKey.keyWithoutPrompt()
        await handleKeychainRead(read, checkPlan: false)
    }

    /// 只有用户点了提示条或设置里的 Allow 才走这一条；不被后台的 checking 状态挡住。
    func allowKeychain() async {
        guard !authorizingKeychain else { return }
        authorizingKeychain = true
        defer { authorizingKeychain = false }
        let read = await SkyStudioKey.cache.key()
        await handleKeychainRead(read, checkPlan: true)
    }

    private func handleKeychainRead(_ read: KeychainSecret.ReadResult, checkPlan: Bool, retried: Bool = false) async {
        keychainChecked = true
        switch read {
        case .slow where !retried:
            // 钥匙串慢、没弹框（要授权时零点几秒就拒）：先不挂「允许…」，过几秒再静默读一次（那次读迟到的 Key 会缓存）；
            // 还不行（那次读还没回来，缓存改报要授权；或者又慢了）才照要授权处理。同 AI 那边「先重试」（2026-11-11）。
            try? await Task.sleep(for: SkyStudioKeychainNoticePolicy.slowRetryDelay)
            await handleKeychainRead(await SkyStudioKey.keyWithoutPrompt(), checkPlan: checkPlan, retried: true)
        case .key(let key):
            hasKey = true
            keychainReadSucceeded()
            // 升级前就开着全部权限：新版第一次读到 Key 时替用户记上长期授权（这台 Mac 上只做一次，SkyStudioVoiceStanding）。
            SkyStudioVoiceStanding.shared.migrateIfNeeded(key: key)
            // 重启之前在建的声音库收费单（设计、建 MiniMax 版）：接着跟到底、按原来那一笔结账（SkyStudioVoiceLibraryOrders）。
            SkyStudioVoiceLibraryOrders.resume(key: key, api: SkyStudioAPI())
            if checkPlan { await ask(with: key) }
        case .missing:
            // 在「钥匙串访问」里被删掉了：当没有 Key。
            forget()
        case .needsPermission, .slow:
            requireKeychainPermission()
        case .failed(let status):
            problem = .keychain(KeychainSecret.StoreError(status: status).message)
        }
    }

    func requireKeychainPermission() {
        hasKey = true
        problem = .needsKeychainPermission
        if keychainNotice.shouldPresent(in: defaults) { keychainNoticeVisible = true }
    }

    func keychainReadSucceeded() {
        if problem == .needsKeychainPermission { problem = nil }
        keychainNoticeVisible = false
    }

    func keychainNoticeDidAppear() { keychainNotice.didPresent(in: defaults) }
    func dismissKeychainNotice() { keychainNoticeVisible = false }

    // MARK: 存 / 删 Key

    /// 存一把新 Key：整理、存进钥匙串、马上问一次 /me。Sky Studio 不认（`invalid_key`）就不留着它；没连上就先留着，之后再问。
    func saveKey(_ raw: String) async {
        await installKey(raw, secret: SkyStudioKey.secret)
    }

    private func installKey(_ raw: String, secret: KeychainSecret?) async {
        guard !checking, !authorizingKeychain else { return }
        guard let key = SkyStudioKey.normalized(raw) else {
            problem = .notAKey
            return
        }
        checking = true
        defer { checking = false }
        do {
            try await secret?.save(key)
        } catch {
            problem = .keychain((error as? KeychainSecret.StoreError)?.message ?? error.localizedDescription)
            return
        }
        await SkyStudioKey.cache.remember(key)
        keychainChecked = true
        keychainNoticeVisible = false
        hasKey = true
        SkyStudioCatalogCache.shared.forget()
        SkyStudioCharacterAccess.invalidate()
        SkyStudioVoiceStanding.shared.accountChanged()
        // 上一把 Key 问到的那份不算这一把的。
        replaceStored(nil)
        lastFailure = nil
        problem = nil
        await ask(with: key)
        if case .keyRejected? = problem {
            try? await secret?.delete()
            await SkyStudioKey.cache.remember(nil)
            hasKey = false
        } else {
            SkyStudioVoiceStanding.shared.migrateIfNeeded(key: key)
        }
    }

    func removeKey() async {
        guard !checking, !authorizingKeychain else { return }
        checking = true
        defer { checking = false }
        do {
            try await SkyStudioKey.secret.delete()
        } catch {
            problem = .keychain((error as? KeychainSecret.StoreError)?.message ?? error.localizedDescription)
            return
        }
        await SkyStudioKey.cache.remember(nil)
        forget()
    }

    // MARK: 问

    private func ask(with key: String) async {
        do {
            let me = try await SkyStudioAPI().me(key: key)
            replaceStored(SkyStudioStoredAnswer(me: me, receivedAt: Date()))
            problem = nil
            lastFailure = nil
        } catch is CancellationError {
            return
        } catch let failure as SkyStudioFailure {
            lastFailure = Date()
            problem = Self.problem(for: failure)
            // Key 作废了：这把 Key 以前问到的授权不再作数（不然一直用到 valid_until）。
            if case .keyRejected = problem { replaceStored(nil) }
        } catch {
            lastFailure = Date()
            problem = .unreachable(String(format: L10n("Could not reach Sky Studio (%@)."), error.localizedDescription))
        }
    }

    static func problem(for failure: SkyStudioFailure) -> SkyStudioProblem {
        switch failure {
        case .server(let error) where error.code == SkyStudioServerError.invalidKey:
            return .keyRejected(error.message)
        case .server(let error) where error.code == SkyStudioServerError.upgradeRequired:
            return .updateRequired(error.message, error.downloadURL)
        case .server(let error):
            return .unreachable(error.message)
        case .network(let detail):
            return .unreachable(String(format: L10n("Could not reach Sky Studio (%@)."), detail))
        case .uploadFailed(let failure):
            return .unreachable(SkyStudioUploadWords.shown(failure))
        case .badAnswer(let status):
            return .unreachable(String(format: L10n("Sky Studio sent an answer SkyCut does not understand (HTTP %d)."), status))
        }
    }

    // MARK: 存下来的回答

    private func forget() {
        SkyStudioCatalogCache.shared.forget()
        SkyStudioCharacterAccess.invalidate()
        SkyStudioVoiceStanding.shared.accountChanged()
        hasKey = false
        replaceStored(nil)
        problem = nil
        lastFailure = nil
        keychainNoticeVisible = false
    }

    private func replaceStored(_ answer: SkyStudioStoredAnswer?) {
        if stored?.me.account.id != answer?.me.account.id { SkyStudioCharacterAccess.invalidate() }
        stored = answer
        Self.adoptSlots(answer)
        // Sky Studio's editing styles on this Mac: texts go when this answer leaves out `recipes`, everything when the key went.
        SkyStudioStyles.shared.licenceChanged(hasKey: hasKey, entitled: answer?.me.skycut.features.recipes == true)
        if let answer, let data = try? SkyStudioJSON.encoder().encode(answer) {
            defaults.set(data, forKey: Self.storedAnswerKey)
        } else {
            defaults.removeObject(forKey: Self.storedAnswerKey)
        }
    }

    /// 同时能开几个任务（两个池）照这份回答排（SkyStudioJobSlots）；没有回答按共用池 3 个、没有声音池。
    private static func adoptSlots(_ answer: SkyStudioStoredAnswer?) {
        let license = answer?.me.skycut
        SkyStudioJobSlots.shared.adopt(.init(shared: license?.maxRunningJobs, audio: license?.maxRunningAudioJobs))
    }

    private static func load(_ defaults: UserDefaults) -> SkyStudioStoredAnswer? {
        guard let data = defaults.data(forKey: storedAnswerKey) else { return nil }
        return try? SkyStudioJSON.decoder().decode(SkyStudioStoredAnswer.self, from: data)
    }
}
