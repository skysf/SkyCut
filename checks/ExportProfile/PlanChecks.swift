import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlow

// AI editing on every plan (2026-12-11; docs/plans/2026-10-27-paid-plans-and-sky-studio-key.md items 39–44), with real App
// objects (the router, SkyStudioAccount, export_video and the exporter):
// - every MCP tool gets past the router to its own code under every licence: no key, Pro, a trial, the free plan, this Mac past
//   the account's Mac limit, a check that ran out, a key Sky Studio refused (not checked). AIToolRouter.handle with a helper that
//   has stopped waiting (`begin` false) answers "the AI helper stopped waiting", which only `execute` says, after the argument
//   check and where the AI gate used to refuse;
// - the first export_video after launch decides its watermark from a settled licence: the account launched with a key, Sky Studio
//   holding its /me answer (Pro), export_video exports nothing until the answer, then without the watermark, saying nothing about
//   one. Until 2026-12-11 the router's gate did that wait; now export_video does (SkyStudioAccount.settledForAI).
// The account asks a fake Sky Studio on a loopback address (PlanSkyStudio, a URLProtocol) with a fake key in SkyCut's in-memory
// key cache: the keychain is never read and nothing leaves the Mac. Runs first in this binary; the account is launched (start)
// right before the first export, as the App does, and left on a free answer valid for a day with the fake still answering (the
// other checks' exports carry the watermark, as before, and nothing they do can reach the real Sky Studio or the keychain).
@MainActor enum PlanChecks {
    static let stoppedWaiting = "Not done: the AI helper stopped waiting for this call."

    static func run(root: URL, project: VideoEditProject, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        require(!account.hasKey && account.license.basis == .noKey, "the check starts as a launch without a key: \(account.license)")
        await everyToolGetsThrough("no key", require: require)

        // Installed for the rest of this binary: an activation of the started account may ask /me again later.
        PlanSkyStudio.install()
        setenv(SkyStudioAPI.baseEnvironmentKey, PlanSkyStudio.base, 1)
        await SkyStudioKey.cache.remember(PlanSkyStudio.key)
        await firstExportAfterLaunch(root: root, project: project, require: require)
        _ = await until(seconds: 20) { !account.checking }
        await everyToolGetsThrough("pro", require: require)

        let states: [(String, PlanSkyStudio.Answer, (SkyCutLicense) -> Bool)] = [
            ("trial", .me(plan: "trial", watermark: true), { $0.basis == .server && $0.plan == .trial }),
            ("free", .me(plan: "free", watermark: true), { $0.basis == .server && $0.plan == .free && !$0.isMachineLimited }),
            ("machine-limited", .me(plan: "free", watermark: true, machineLimited: true), { $0.isMachineLimited }),
            ("expired", .me(plan: "pro", watermark: false, validFor: -60), { $0.basis == .expired }),
            ("not checked (key refused)", .refused, { $0.basis == .notChecked })
        ]
        for (name, answer, expected) in states {
            PlanSkyStudio.answer = answer
            await account.refresh()
            require(expected(account.license) && account.hasKey, "\(name): the account holds that licence: \(account.license)")
            await everyToolGetsThrough(name, require: require)
        }
        // The rest of this binary exports on a free answer valid for a day: the watermark, as before.
        PlanSkyStudio.answer = .me(plan: "free", watermark: true)
        await account.refresh()
        require(account.license.basis == .server && account.exportsWithWatermark, "left on a free answer: \(account.license)")
    }

    /// Every tool, through the router's real entry, reaches `execute` (the first thing it does is ask `begin`).
    private static func everyToolGetsThrough(_ licence: String, require: (Bool, String) -> Void) async {
        var refused: [String] = []
        for tool in MCPToolName.allCases {
            let request = MCPBridge.Request(tool: tool.rawValue, arguments: [:], client: "PlanCheck", session: "plan-check")
            let answer = await AIToolRouter.shared.handle(request, begin: { false })
            let text = answer.result["content"]?.arrayValue?.first?["text"]?.stringValue ?? answer.result.encodedString()
            if text != stoppedWaiting { refused.append("\(tool.rawValue): \(text.prefix(200))") }
        }
        require(refused.isEmpty, "\(licence): all \(MCPToolName.allCases.count) tools get past the router to their own code: \(refused)")
    }

    /// The launch with a key and no /me answer yet (start: the keychain looked at, /me asked), Sky Studio holding its Pro answer;
    /// export_video right away waits for it and decides the watermark from it.
    private static func firstExportAfterLaunch(root: URL, project: VideoEditProject, require: (Bool, String) -> Void) async {
        let exporter = VideoEditExporter.shared
        // The font catalogue loaded first (a cold scan takes seconds, and export_video waits for it), so an export that does not
        // wait for the licence reaches its watermark decision at once (reverse check).
        FontCatalogStore.shared.loadIfNeeded()
        require(await until(seconds: 90) { !FontCatalogStore.shared.isLoading }, "the font catalogue loads")
        PlanSkyStudio.answer = .me(plan: "pro", watermark: false)
        PlanSkyStudio.hold(true)
        SkyStudioAccount.shared.start()
        let asked = await until(seconds: 15) { PlanSkyStudio.meAsked > 0 }
        require(asked, "the launch asks Sky Studio for the plan (/me asked \(PlanSkyStudio.meAsked))")
        let path = root.appendingPathComponent("plan-first-export.mp4")
        let call = Task { @MainActor () -> JSONValue? in
            try? await AIExportTools.export(AIToolArguments(["path": .string(path.path), "preset": "quick_review", "encoder": "software"]),
                                            project).payload
        }
        let early = await until(seconds: 3) { exporter.isExporting }
        require(!early, "while Sky Studio has not answered, export_video waits: nothing is exported (\(exporter.watermarked ? "watermarked" : "clean"))")
        PlanSkyStudio.hold(false)
        guard let result = await call.value else { return require(false, "the first export_video starts") }
        require(result["watermark"] == nil && !exporter.watermarked && SkyStudioAccount.shared.license.plan == .pro,
                "the first export after launch is decided on the settled Pro licence: no watermark (\(result["watermark"] ?? "none"), "
                    + "watermarked \(exporter.watermarked), \(SkyStudioAccount.shared.license))")
        if let id = result["job_id"]?.stringValue, let job = AIJobs.shared.job(id) {
            for _ in 0..<6 where job.status == .running { await AIJobs.shared.wait(for: job, seconds: 30) }
            require(job.status == .done, "the first export finishes: \(job.message ?? "")")
        } else {
            require(false, "the first export_video returns its job: \(result)")
        }
        _ = await until(seconds: 30) { !exporter.isExporting }
    }

    private static func until(seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        return condition()
    }
}

/// A fake Sky Studio on a loopback address: `/me` answers what the check sets (held until released when asked to).
final class PlanSkyStudio: URLProtocol, @unchecked Sendable {
    enum Answer {
        case me(Data)
        case refused

        static func me(plan: String, watermark: Bool, machineLimited: Bool = false, validFor: TimeInterval = 86_400) -> Answer {
            let now = Date()
            let time = ISO8601DateFormatter()
            var skycut: [String: Any] = [
                "plan": plan, "features": ["mcp": plan != "free", "watermark": watermark, "recipes": plan == "pro"],
                "valid_until": time.string(from: now.addingTimeInterval(validFor)), "max_running_jobs": 3
            ]
            if plan == "trial" {
                skycut["trial_started_at"] = time.string(from: now.addingTimeInterval(-86_400))
                skycut["trial_ends_at"] = time.string(from: now.addingTimeInterval(6 * 86_400))
            }
            if plan == "pro" { skycut["paid_until"] = time.string(from: now.addingTimeInterval(30 * 86_400)) }
            if machineLimited {
                skycut["plan_reason"] = "machine_limit_reached"
                skycut["machines"] = ["limit": 2, "used": 2, "current_allowed": false]
            }
            let me: [String: Any] = ["account": ["id": "plan-check", "email": "plan-check@example.com"], "credits": ["balance": 0],
                                     "skycut": skycut, "server_time": time.string(from: now)]
            return .me((try? JSONSerialization.data(withJSONObject: me)) ?? Data())
        }
    }

    static let base = "http://127.0.0.1/plan-check/api/skycut/v1"
    static let key = "sk-" + String(repeating: "P", count: 43)
    private static let lock = NSLock()
    nonisolated(unsafe) private static var held = false
    nonisolated(unsafe) private static var asked = 0
    nonisolated(unsafe) private static var current = Answer.refused

    static var meAsked: Int { lock.withLock { asked } }
    /// What `/me` answers next (set by the check on the main thread, read on the loading thread: under the lock).
    static var answer: Answer {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    static func install() {
        lock.withLock { asked = 0 }
        URLProtocol.registerClass(PlanSkyStudio.self)
    }

    static func hold(_ value: Bool) { lock.withLock { held = value } }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "127.0.0.1" && (request.url?.path.hasPrefix("/plan-check/") ?? false)
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard request.url?.path.hasSuffix("/me") == true, request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.key)" else {
            return reply(404, Data(#"{"error": {"code": "not_found", "message": "Not here."}}"#.utf8))
        }
        Self.lock.withLock { Self.asked += 1 }
        // Held: this loading thread waits (at most 20 s) until the check releases the answer, then answers on its own thread.
        let deadline = Date().addingTimeInterval(20)
        while Self.lock.withLock({ Self.held }), Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        switch Self.answer {
        case .me(let data): reply(200, data)
        case .refused: reply(401, Data(#"{"error": {"code": "invalid_key", "message": "This API key was revoked."}}"#.utf8))
        }
    }

    private func reply(_ status: Int, _ data: Data) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json", "Content-Length": String(data.count)])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
