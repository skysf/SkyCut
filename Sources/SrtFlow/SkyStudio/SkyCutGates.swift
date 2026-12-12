import Foundation
import SrtFlowMCPKit

// MARK: - What SkyCut's plan decides, and what the AI is told about it (pure)
//
// What this owns (AI editing for everyone, 2026-12-11: docs/plans/2026-10-27-paid-plans-and-sky-studio-key.md items 39–44):
// - no AI tool is ever refused for the plan, the key or the licence: every plan runs every MCP tool, with or without a Sky Studio
//   key, so there is no AI gate here or anywhere (checks/sky-studio-wiring/ai-for-everyone.sh pins its absence);
// - whether an export carries the watermark: the server's `watermark` (the free plan and a trial carry it, Pro does not: the
//   server decides). On since 2026-10-28 (`enforcedByDefault`); the testing switch can only turn it on, never off:
//   defaults write com.srtflow.SrtFlow.beta skystudio.testGates -bool true (the release without .beta);
// - Sky Studio's editing styles and craft cards need `features.recipes` (SkyCut Pro): what the AI is told without it;
// - the sentences for the AI (English): an export's watermark note and get_status' `skycut_plan`.
// Not this file: working out the licence (SkyCutLicense), asking and settling it (SkyStudioAccount), where the watermark goes
// (VideoEditExporter + WatermarkPolicy), the export panel's line (ExportWatermarkNotice), export_video, get_status.

enum SkyCutGates {
    /// The watermark rule is on (since 2026-10-28: Sky Studio's API live, the owner on Pro, a real-server regression run;
    /// checks/SkyStudio/GateChecks.swift pins it).
    static let enforcedByDefault = true
    /// The testing switch's UserDefaults key (it can only turn the rule on; no effect while it is on by default).
    static let testingKey = "skystudio.testGates"

    static func enforced(_ defaults: UserDefaults = .standard) -> Bool {
        enforcedByDefault || defaults.bool(forKey: testingKey)
    }

    /// 导出要不要因为授权带水印（测试开关另算，在 WatermarkPolicy）。
    static func watermark(license: SkyCutLicense, enforced: Bool) -> Bool {
        enforced && license.watermark
    }

    // MARK: What the AI is told (English)

    /// How the user gets SkyCut Pro on this Mac: managing the account's Macs when it reached its Mac limit; with no key, a Sky
    /// Studio account first (Settings then shows how to get Pro); otherwise the server's purchase page, or the support email.
    static func activatePro(license: SkyCutLicense) -> String {
        if license.isMachineLimited {
            let usage: String
            if let limit = license.machineLimit, limit > 0 {
                usage = "This account is already using SkyCut on \(limit) \(limit == 1 ? "Mac" : "Macs")."
            } else {
                usage = "This account has reached its Mac limit."
            }
            let action = license.manageMachinesURL.map {
                "Ask the user to open \($0.absoluteString) and remove a Mac in Sky Studio to use this account here."
            } ?? "Ask the user to email \(SkyStudioLinks.supportEmail) to use this account on this Mac."
            return usage + " This Mac is using the free plan. " + action
        }
        if license.basis == .noKey {
            return "SkyCut Pro comes with a Sky Studio account: ask the user to \(connectAccount); Settings then shows how to get Pro."
        }
        let explanation = license.unrecognizedPlanMessage.map { $0 + " " } ?? ""
        if let url = license.proActivationURL {
            return explanation + "To activate SkyCut Pro, ask the user to open \(url.absoluteString) and buy Pro for their Sky Studio account."
        }
        return explanation + "To activate SkyCut Pro, the user emails \(SkyStudioLinks.supportEmail) with the email address of their Sky Studio account."
    }

    /// An export's watermark, from the licence and the problem of the moment the export started (export_video says it then, and
    /// get_job from what the job kept): the AI sees the logo when it looks at the video, so it can say why it is there and how to
    /// export without it. When the user has something to fix first (no answer from Sky Studio in force, a refused key, an old
    /// SkyCut, the keychain, the Mac limit), what to do comes from the same place as skycut_plan's `next_step`.
    static func watermarkNote(license: SkyCutLicense, problem: SkyStudioProblem?) -> String {
        let note = "This video carries the Sky Studio watermark (the logo moves between the corners and the center every 4 seconds). "
        guard problem == .needsKeychainPermission || needsUser(license, problem: problem) else {
            return note + "SkyCut Pro exports without it. " + activatePro(license: license)
        }
        let unchecked = license.basis == .notChecked || license.basis == .expired
        return note + (unchecked ? "SkyCut could not check the plan with Sky Studio for this export. " : "")
            + (snag(problem).map { $0 + " " } ?? "") + nextStep(license, problem: problem)
    }

    /// An AI call that needs the account while its check failed (a key, no answer in force, the last ask failed): not done, what
    /// happened and what the user does, as skycut_plan's `next_step` says it (AIAccountStep).
    static func accountFailure(license: SkyCutLicense, problem: SkyStudioProblem) -> String {
        "Not done: " + (snag(problem).map { $0 + " " } ?? "") + nextStep(license, problem: problem)
    }

    /// How many seconds after `account_checking` the AI calls again: the call did nothing, so the retry is a new call (no token).
    static let checkingRetryAfter = 2

    /// While the account is being checked (AIAccountStep: the key not read yet, an ask, Allow or a key change in flight):
    /// skycut_plan / get_settings say only that; the plan and the key stay unknown until the check is done.
    static func checkingJSON() -> JSONValue {
        ["checking": true, "retry_after": .number(Double(checkingRetryAfter)),
         "note": "SkyCut is checking the Sky Studio account: the plan, the key and the export watermark are known in a few seconds. Ask again then."]
    }

    /// Reading one of Sky Studio's editing styles when the licence leaves out `features.recipes` (SS5 plan 5.1): not done,
    /// why, what the user can do, and that the presets and the user's own styles still work.
    static func styleRefusal(license: SkyCutLicense, problem: SkyStudioProblem?) -> String {
        contentRefusal("Sky Studio's editing styles", license: license, problem: problem,
                       still: "The preset styles and the user's own styles still work: pick one of them from recipes.")
    }

    /// Reading Sky Studio's craft cards (craft_cards, SS5 plan 5.6) without `features.recipes`: the same rule as the styles.
    static func cardRefusal(license: SkyCutLicense, problem: SkyStudioProblem?) -> String {
        contentRefusal("Sky Studio's craft cards", license: license, problem: problem, still: "Editing works without them.")
    }

    /// Sky Studio's content for SkyCut (`what`) needs `features.recipes`: not done, why, what the user can do, what still works.
    private static func contentRefusal(_ what: String, license: SkyCutLicense, problem: SkyStudioProblem?, still: String) -> String {
        // A trial, Pro or a plan SkyCut does not know whose answer leaves `recipes` out: buying Pro is not the answer.
        let planLacksThem = license.basis == .server && !license.isMachineLimited && license.plan != .free
        var sentences: [String]
        if license.isMachineLimited {
            sentences = ["Not done: \(what) need SkyCut Pro on this Mac."]
        } else if planLacksThem {
            sentences = ["Not done: \(what) need SkyCut Pro, and this Sky Studio account's SkyCut plan does not include them."]
        } else {
            sentences = ["Not done: \(what) need SkyCut Pro, and \(reason(license))."]
        }
        if let snag = snag(problem) { sentences.append(snag) }
        sentences.append(planLacksThem
            ? "If the user's plan should include them, they email \(SkyStudioLinks.supportEmail)."
            : nextStep(license, problem: problem))
        sentences.append(still)
        return sentences.joined(separator: " ")
    }

    /// get_status' (and get_settings') `skycut_plan`: what this Mac's plan includes now. It never says an AI tool is refused (none
    /// is). `next_step` only when the user has something to fix (the keychain, the key, an old SkyCut, no answer from Sky Studio,
    /// the Mac limit) or a Pro renewal to see to; on a plain free plan or a trial, how to get Pro is in `pro`, to tell the user when
    /// they ask: as a `next_step` the AI would pitch Pro at the start of every session.
    static func statusJSON(license: SkyCutLicense, problem: SkyStudioProblem?, now: Date) -> JSONValue {
        var plan: [String: JSONValue] = [
            "plan": license.plan.map { .string($0.rawValue) } ?? .null,
            "source": .string(source(license.basis)),
            "export_watermark": .bool(license.watermark)
        ]
        if let days = license.trialDaysLeft(now: now) { plan["trial_days_left"] = .number(Double(days)) }
        if license.plan == .pro, let until = license.paidUntil { plan["pro_until"] = .string(day(until)) }
        if let snag = snag(problem) { plan["problem"] = .string(snag) }
        if let message = license.unrecognizedPlanMessage { plan["plan_message"] = .string(message) }
        if problem == .needsKeychainPermission {
            plan["keychain_permission"] = .string("required")
            plan["next_step"] = .string(nextStep(license, problem: problem))
        } else if license.watermark {
            if needsUser(license, problem: problem) {
                plan["next_step"] = .string("Exports carry the Sky Studio watermark for now. " + nextStep(license, problem: problem))
            } else {
                plan["pro"] = .string("SkyCut Pro removes the export watermark and adds Sky Studio's editing styles and craft cards. "
                    + activatePro(license: license) + " Mention it only when the user asks about the watermark or SkyCut Pro.")
            }
        }
        if let notice = license.proNotice {
            let details = proNoticeJSON(notice)
            plan["pro_notice"] = .object(details)
            if plan["next_step"] == nil { plan["next_step"] = details["next_step"] }
        }
        return .object(plan)
    }

    // MARK: 几句话的零件

    /// The same notice as Settings and the export panel, in English for the AI; it only explains and never changes the watermark.
    private static func proNoticeJSON(_ notice: SkyCutProNotice) -> [String: JSONValue] {
        var details: [String: JSONValue]
        let purpose: String
        switch notice.kind {
        case .expiring(let days):
            details = [
                "state": .string("expiring"), "days_left": .number(Double(days)),
                "message": .string("SkyCut Pro expires in \(days) \(days == 1 ? "day" : "days") and will not renew automatically.")
            ]
            purpose = "renew SkyCut Pro"
        case .paymentGrace(let until):
            let end = day(until)
            details = [
                "state": .string("payment_grace"), "until": .string(end),
                "message": .string("The renewal payment failed. SkyCut Pro is kept until \(end). Please update the payment method for the existing subscription.")
            ]
            purpose = "update the payment method for the existing subscription"
        }
        let action = notice.actionURL.map { "Ask the user to open \($0.absoluteString) to \(purpose)." }
            ?? "Ask the user to email \(SkyStudioLinks.supportEmail) to \(purpose)."
        details["next_step"] = .string(action)
        return details
    }

    /// Why Sky Studio's content cannot be read (after "need SkyCut Pro, and"); the Mac limit and a plan without it are said apart.
    private static func reason(_ license: SkyCutLicense) -> String {
        switch license.basis {
        case .noKey: return "no Sky Studio account is connected to SkyCut"
        case .notChecked: return "SkyCut has not been able to check the plan with Sky Studio yet"
        case .expired: return "SkyCut's last plan check with Sky Studio has run out"
        case .server: return "this Sky Studio account is on the free plan"
        }
    }

    /// The watermark is there although the user may expect none, or stays until they fix something: no answer from Sky Studio in
    /// force (not asked yet, run out, a refused key), an old SkyCut, the Mac limit. Then `skycut_plan` says what to do in
    /// `next_step`. A failed ask while a free answer is still in force is not one: the plan is known.
    private static func needsUser(_ license: SkyCutLicense, problem: SkyStudioProblem?) -> Bool {
        if license.isMachineLimited { return true }
        if case .updateRequired? = problem { return true }
        switch license.basis {
        case .notChecked, .expired: return true
        case .noKey, .server: return false
        }
    }

    /// 上一次问 Sky Studio 出了什么事（没出事、粘的不像 Key 都不说）。
    private static func snag(_ problem: SkyStudioProblem?) -> String? {
        switch problem {
        case .keyRejected(let message)?: return "Sky Studio did not accept the API key: \(message)"
        case .updateRequired(let message, _)?: return "Sky Studio needs a newer SkyCut: \(message)"
        case .unreachable?: return "SkyCut could not reach Sky Studio just now."
        case .needsKeychainPermission?: return "SkyCut needs the user's permission to read the API key from the macOS keychain."
        case .keychain?: return "The macOS keychain did not give SkyCut the API key."
        case .notAKey?, nil: return nil
        }
    }

    /// How the user connects SkyCut to their Sky Studio account (after "ask the user to"): one-click Connect, which only the user
    /// starts in Settings (no tool does), with pasting a key there as the fallback (2026-12-11, CONNECT0 §6.4).
    private static var connectAccount: String {
        "click Connect Sky Studio in SkyCut Settings → Sky Studio, then enter the code SkyCut shows and click Allow in the browser that "
            + "opens (pasting an API key there also works)"
    }

    /// 请用户做什么。按钮的名字照设置里「Sky Studio」一节写（Allow…、Check Again）。
    private static func nextStep(_ license: SkyCutLicense, problem: SkyStudioProblem?) -> String {
        let activatePro = Self.activatePro(license: license)
        let machineAdvice = license.isMachineLimited ? " " + activatePro : ""
        switch problem {
        case .needsKeychainPermission?: return SkyStudioKeychainNoticePolicy.aiNextStep + machineAdvice
        case .updateRequired?: return "Ask the user to update SkyCut, then try again." + machineAdvice
        case .keyRejected?: return "Ask the user to \(connectAccount)."
        case .unreachable?, .keychain?, .notAKey?, nil: break
        }
        switch license.basis {
        case .noKey, .server: return activatePro
        case .notChecked, .expired:
            return "Ask the user to check the internet connection and click Check Again in SkyCut Settings → Sky Studio, then try again."
        }
    }

    private static func source(_ basis: SkyCutLicense.Basis) -> String {
        switch basis {
        case .server: return "sky_studio"
        case .noKey: return "no_key"
        case .notChecked: return "not_checked_yet"
        case .expired: return "check_expired"
        }
    }

    private static func day(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return formatter.string(from: date)
    }
}
