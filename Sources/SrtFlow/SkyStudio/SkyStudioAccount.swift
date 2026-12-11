import AppKit
import Foundation
import Security
import SrtFlowMCPKit

// MARK: - SkyCut 这一头的 Sky Studio 账号：Key 存没存、上一次 /me 问到了什么、什么时候再问
//
// 管什么：设置里存 / 删 Key（存的时候马上问一次，Sky Studio 不认就不留）；拿 Key 问 /me —— 启动时、回到 SkyCut 时、
// 每小时看一眼，按 SkyStudioRefresh 的规矩到时候了才真去问；回答存进 UserDefaults，断网时照它用到 valid_until；
// 此刻作数的授权（`license`，规则在 SkyCutLicense）；what the licence decides is asked here (the export watermark, Sky Studio's
// styles and craft cards; the rules in SkyCutGates; no AI tool is ever refused for it, 2026-12-11), and an AI call that needs
// the licence, the key or /me has it prepared here before it takes a line (`prepareForAI`, for AIAccountStep)；
// 每次存下回答，同时能开几个任务（两个池）交给 SkyStudioJobSlots 照它排。
// One-click Connect (CONNECT0 Revision 2 §5): a confirmed candidate is promoted into the daily key here (`promote`, one executor job
// that also deletes the candidate item, refused when the key generation moved on); promote, paste, delete and disconnect bump the
// generation (SkyStudioKey.generation) and an older /me answer or voice-grant result is dropped; Disconnect's local half
// (`removeStoredKey`) takes a key the keychain will not delete out of daily use at once and tries again at the next launch. The
// voice standing-grant migration runs only for a legacy key (stored before Connect: no origin attribute). The browser wait is the
// Settings runner's (SkyStudioConnect), never this object's `checking`.
// 订阅它的只有设置那一节和导出面板上「会带水印」那一行（一个小对象，不读工程）。
// 不管什么：HTTP（SkyStudioAPI）、钥匙串（SkyStudioKey / KeychainSecret）、where the watermark goes (VideoEditExporter).
//
// **后台问的时候从不弹钥匙串的授权框**（用户没在看，弹出来的框没人懂）：读不到就记下「要授权」，设置里点一下才弹。

@MainActor
final class SkyStudioAccount: ObservableObject {
    /// Checks only (checks/ExportProfile/PlanChecks.swift): where the shared account keeps its /me answer and writes the providers
    /// marker, set before `shared` is first used, so a check never writes under the login home. The App keeps both as they are.
    static var sharedDefaults: UserDefaults = .standard
    static var sharedProviderMarker: URL?
    static let shared = SkyStudioAccount(defaults: sharedDefaults, providerMarker: sharedProviderMarker ?? AIBridgeLocation.providerMarker)

    /// 上一次问到的 /me 存在这里（UserDefaults，身份类的名字照旧用 SrtFlow 前缀，docs/architecture/product-name.md）。
    static let storedAnswerKey = "SrtFlow.skystudio.me.v1"
    /// Disconnect could not delete the daily key (the keychain refused): it stays out of use and the delete is tried at the next launch.
    static let deadKeyPendingKey = "SrtFlow.skystudio.deadKeyPending.v1"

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
    private let providerMarker: URL
    private let keychainNotice: SkyStudioKeychainNoticePolicy
    private var keychainChecked = false
    private var lastFailure: Date?
    private var started = false
    private var timer: Timer?
    /// The launch's first look (start: the keychain, then /me when it is due) while it runs: AI calls that need the account wait
    /// for it (prepareForAI) instead of reading the keychain next to it, where the read would answer `.slow`.
    private var launching: Task<Void, Never>?
    /// The first silent look at the keychain while it runs (the launch's, or the first settle's): one at a time.
    private var lookingAtKeychain: Task<Void, Never>?
    /// The /me ask refreshIfDue started, while it runs (set at once, so a caller that waits for it sees it).
    private var asking: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, providerMarker: URL = AIBridgeLocation.providerMarker) {
        self.defaults = defaults
        self.providerMarker = providerMarker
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

    /// For AIAccountStep, before an AI call takes its line (2026-12-11, PR #603 review): the launch's first look waited for, so
    /// a call that needs the key never reads the keychain next to it; with `licence`, a key but no answer in force (not asked yet,
    /// run out), /me asked first (not when an ask failed under 5 minutes ago: SkyStudioRefresh); with `exportWatermark`, an ask
    /// already on its way waited for while the answer in force still says watermark (a Pro bought since: the first export after
    /// it must not carry the logo). Each wait ends at `deadline`; nothing here shows a keychain dialog. Only a started account
    /// prepares: the App starts it before the AI bridge (SrtFlowApp.startServices); a check that calls a tool directly without
    /// launching the account never reads the keychain or asks Sky Studio this way.
    func prepareForAI(licence: Bool, exportWatermark: Bool, until deadline: Date) async {
        guard started else { return }
        await waitWhile(until: deadline) { self.launching != nil || self.lookingAtKeychain != nil }
        guard licence || exportWatermark else { return }
        if !keychainChecked { await prepareKeychain() }
        if problem == .needsKeychainPermission { return }
        if hasKey, license.basis != .server {
            refreshIfDue(.beforeUse)
        } else if !(exportWatermark && exportsWithWatermark) {
            return
        }
        await waitWhile(until: deadline) { (self.checking || self.asking != nil) && self.problem != .needsKeychainPermission }
    }

    private func waitWhile(until deadline: Date, _ busy: () -> Bool) async {
        while busy(), Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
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
            launching = Task {
                await installKey(key, secret: nil)
                launching = nil
            }
        } else {
            launching = Task {
                await retryDeadKeyDelete()
                await prepareKeychain()
                refreshIfDue(.activation)
                launching = nil
            }
        }
    }

    /// The launch's first look, finished (SrtFlowApp then resolves a Connect candidate left from before).
    func launched() async {
        await launching?.value
    }

    /// A key Disconnect could not delete stays out of daily use (every read answers missing) until the keychain lets SkyCut delete it.
    private func retryDeadKeyDelete() async {
        guard defaults.bool(forKey: Self.deadKeyPendingKey) else { return }
        await SkyStudioKey.cache.refuseStoredKey(true)
        let generation = SkyStudioKey.generation
        if await SkyStudioKey.writes.remove(generation.expecting(generation.current)) == .removed {
            generation.bump()
            defaults.removeObject(forKey: Self.deadKeyPendingKey)
            await SkyStudioKey.cache.refuseStoredKey(false)
        }
    }

    /// 启动与 Key 变化时同步工具提供方标记：只有名字，没有密钥；保持既有目录与文件身份。
    private func syncProviders() {
        let url = providerMarker
        do { try MCPProviderMarker.write(hasKey ? [.skystudio] : [], to: url) }
        catch { FileHandle.standardError.write(Data("SkyCut: could not update provider marker.\n".utf8)) }
    }

    func refreshIfDue(_ trigger: SkyStudioRefresh.Trigger) {
        guard hasKey, !checking, asking == nil,
              SkyStudioRefresh.isDue(stored: stored, lastFailure: lastFailure, now: Date(), trigger: trigger) else { return }
        asking = Task {
            await refresh()
            asking = nil
        }
    }

    /// 后台与「再查一次」只静默读；授权必须由独立的 Allow 按钮入口触发。
    func refresh() async {
        guard hasKey, !checking else { return }
        checking = true
        defer { checking = false }
        let read = await SkyStudioKey.keyWithoutPrompt()
        await handleKeychainRead(read, checkPlan: true)
    }

    /// 启动先试 Key，即使 /me 的缓存尚未到刷新时间，也能及时提示新构建需要授权。One look at a time: a caller while one runs (the
    /// launch's) waits for it, slow-keychain retry included, instead of reading beside it.
    private func prepareKeychain() async {
        if let lookingAtKeychain { return await lookingAtKeychain.value }
        let look = Task {
            let read = await SkyStudioKey.keyWithoutPrompt()
            await handleKeychainRead(read, checkPlan: false)
        }
        lookingAtKeychain = look
        await look.value
        lookingAtKeychain = nil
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
            // Only for a legacy key (stored before Connect, no origin attribute: CONNECT0 R6); a late result for another
            // generation is dropped.
            await migrateIfLegacy(key)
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

    /// The voice standing-grant migration, only for the legacy key it was made for (never Connect, never a new paste).
    private func migrateIfLegacy(_ key: String) async {
        guard await SkyStudioKey.cache.storedOrigin() == .legacy else { return }
        let generation = keyGeneration
        SkyStudioVoiceStanding.shared.migrateIfNeeded(key: key) { [weak self] in self?.keyGeneration == generation }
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
        if secret != nil {
            let generation = SkyStudioKey.generation
            switch await SkyStudioKey.writes.save(key, .paste, .interactive, generation.expecting(generation.current)) {
            case .saved: break
            case .needsPermission: return problem = .keychain(KeychainSecret.StoreError(status: errSecAuthFailed).message)
            case .stale: return problem = .keychain(KeychainSecret.StoreError(status: errSecInvalidOwnerEdit).message)
            case .failed(let status): return problem = .keychain(KeychainSecret.StoreError(status: status).message)
            }
        }
        SkyStudioKey.generation.bump()
        defaults.removeObject(forKey: Self.deadKeyPendingKey)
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
            let generation = SkyStudioKey.generation
            if secret != nil { _ = await SkyStudioKey.writes.remove(generation.expecting(generation.current)) }
            generation.bump()
            await SkyStudioKey.cache.remember(nil)
            hasKey = false
        }
        // A new paste never migrates the voice standing grant (CONNECT0 R6): its grant is read per account; first use asks.
    }

    // MARK: 问

    private func ask(with key: String) async {
        let generation = keyGeneration
        do {
            let me = try await SkyStudioAPI().me(key: key)
            guard generation == keyGeneration else { return }   // an answer for a key no longer in force
            replaceStored(SkyStudioStoredAnswer(me: me, receivedAt: Date()))
            problem = nil
            lastFailure = nil
        } catch is CancellationError {
            return
        } catch let failure as SkyStudioFailure {
            guard generation == keyGeneration else { return }
            lastFailure = Date()
            problem = Self.problem(for: failure)
            // Key 作废了：这把 Key 以前问到的授权不再作数（不然一直用到 valid_until）。
            if case .keyRejected = problem { replaceStored(nil) }
        } catch {
            guard generation == keyGeneration else { return }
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
        SkyStudioKey.generation.bump()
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

// MARK: - One-click Connect: the account side (SkyStudioConnect; CONNECT0 Revision 2 §5, §6.1)

extension SkyStudioAccount: SkyStudioConnectAccount {
    /// The key generation now (SkyStudioKey.generation, shared with the keychain executor).
    var keyGeneration: Int { SkyStudioKey.generation.current }

    /// One account operation (an AI call that needs the account waits for it, at most 20 s each): the confirmed key into the daily
    /// item with the origin `connect` and the candidate item deleted, in one executor job, only while the generation is still
    /// `expected`; then a new generation, the stored /me and the catalog / character / voice caches dropped, /me asked under it.
    /// Never the voice standing-grant migration: a Connect account's grant is read per account and first use asks as today.
    func promote(_ key: String, expected: Int, access: KeychainSecret.Access) async -> SkyStudioConnectPromote {
        await waitWhile(until: Date().addingTimeInterval(SkyStudioAPI.requestTimeout)) { self.checking || self.authorizingKeychain }
        checking = true
        defer { checking = false }
        let generation = SkyStudioKey.generation
        switch await SkyStudioKey.writes.promote(key, access, generation.expecting(expected)) {
        case .saved: break
        case .needsPermission: return .needsPermission
        case .stale: return .stale
        case .failed(let status): return .failed(status)
        }
        generation.bump()
        defaults.removeObject(forKey: Self.deadKeyPendingKey)
        await SkyStudioConnectCandidateItem.cache.remember(nil)
        await SkyStudioKey.cache.remember(key)
        keychainChecked = true
        keychainNoticeVisible = false
        hasKey = true
        SkyStudioCatalogCache.shared.forget()
        SkyStudioCharacterAccess.invalidate()
        SkyStudioVoiceStanding.shared.accountChanged()
        replaceStored(nil)
        lastFailure = nil
        problem = nil
        await ask(with: key)
        return .promoted
    }

    /// connect_revoked: the candidate's commit had also revoked this install's older Connect key, so the daily key may be dead:
    /// a new generation, the stored /me and the caches dropped, /me asked again (a pasted web key keeps working).
    func connectionEnded() async {
        SkyStudioKey.generation.bump()
        SkyStudioCatalogCache.shared.forget()
        SkyStudioCharacterAccess.invalidate()
        SkyStudioVoiceStanding.shared.accountChanged()
        replaceStored(nil)
        lastFailure = nil
        refreshIfDue(.activation)
    }

    /// Disconnect's local half: the daily item deleted (generation-checked). A delete the keychain refuses still takes the key out
    /// of daily use at once (every read answers missing, hasKey false, caches dropped) and is tried again at the next launch.
    func removeStoredKey() async -> SkyStudioConnectRemove {
        await waitWhile(until: Date().addingTimeInterval(SkyStudioAPI.requestTimeout)) { self.checking || self.authorizingKeychain }
        checking = true
        defer { checking = false }
        let generation = SkyStudioKey.generation
        let removed = await SkyStudioKey.writes.remove(generation.expecting(generation.current))
        if removed == .removed {
            defaults.removeObject(forKey: Self.deadKeyPendingKey)
            await SkyStudioKey.cache.remember(nil)
        } else {
            defaults.set(true, forKey: Self.deadKeyPendingKey)
            await SkyStudioKey.cache.refuseStoredKey(true)
        }
        forget()
        if case .failed(let status) = removed { return .refused(status) }
        return removed == .removed ? .removed : .refused(errSecInvalidOwnerEdit)
    }
}
