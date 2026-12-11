import Foundation
import SrtFlowMCPKit

// SkyCutGates after AI editing became free for everyone (2026-12-11, docs/plans/2026-10-27-paid-plans-and-sky-studio-key.md items
// 39–44). Nothing here refuses an AI tool any more: that every tool reaches its own code under every licence is checked with real
// App objects through the router (checks/ExportProfile/PlanChecks.swift), and the absence of a gate is scanned
// (checks/sky-studio-wiring/ai-for-everyone.sh). Here: the watermark rule on by default, its testing switch unable to turn it off;
// the watermark per licence; get_status' skycut_plan under every licence and problem never says an AI tool is refused, has no
// ai_tools, and on a plain free plan or a trial keeps how to get Pro out of next_step (in `pro`, for when the user asks); the
// export's watermark note; Sky Studio's styles and craft cards need SkyCut Pro (never "a trial").

func runGateChecks() {
    // 1. 默认打开（2026-10-28：接口上线、用户给自己开了正式版、真服务器回归走完）。测试开关只能打开，不能用它关掉。
    checkEqual(SkyCutGates.enforcedByDefault, true, "the watermark rule is on: Sky Studio's API is live and the owner has Pro")
    checkEqual(SkyCutGates.testingKey, "skystudio.testGates", "the testing switch's key")
    let scratch = ScratchDefaults("gate-checks")
    defer { scratch.remove() }
    let defaults = scratch.defaults
    check(SkyCutGates.enforced(defaults), "on by default")
    defaults.set(false, forKey: SkyCutGates.testingKey)
    check(SkyCutGates.enforced(defaults), "the testing switch cannot turn it off")
    defaults.set(true, forKey: SkyCutGates.testingKey)
    check(SkyCutGates.enforced(defaults), "the testing switch set to on: still on")

    let now = moment()
    let licences = everyLicence()
    let free = licences["free"]!, trial = licences["trial"]!, pro = licences["pro"]!

    // 2. 导出的水印：关着时不因为授权加；开着时听服务器的。
    check(!SkyCutGates.watermark(license: free, enforced: false), "rule off: no licence watermark")
    check(SkyCutGates.watermark(license: free, enforced: true), "free: watermark")
    check(SkyCutGates.watermark(license: trial, enforced: true), "trial: watermark (the server says so)")
    check(!SkyCutGates.watermark(license: pro, enforced: true), "pro: no watermark")
    for name in ["no key", "not checked", "expired", "machine-limited"] {
        check(SkyCutGates.watermark(license: licences[name]!, enforced: true), "\(name): watermark")
    }

    runEveryPlanStatusChecks(licences, now: now)
    runWatermarkNoteChecks(licences)
    runContentRefusalWordingChecks(licences)
    runStatusChecks(licences, now: now)
}

/// The licences an AI session can meet: no key, a key never checked, a check that ran out, the free plan, this Mac past the
/// account's Mac limit, a trial (granted by hand in Sky Studio's admin console), Pro.
private func everyLicence() -> [String: SkyCutLicense] {
    let free = SkyCutLicense(plan: .free, watermark: true, basis: .server, validUntil: moment(3 * 86_400))
    var limited = free
    limited.planReason = "machine_limit_reached"
    limited.machineLimit = 2
    let trial = SkyCutLicense(
        plan: .trial, watermark: true, basis: .server, trialEndsAt: moment(5 * 86_400 + 60), validUntil: moment(3 * 86_400)
    )
    let pro = SkyCutLicense(plan: .pro, watermark: false, recipes: true, basis: .server, paidUntil: moment(365 * 86_400),
                            validUntil: moment(3 * 86_400))
    return ["no key": .free(.noKey), "not checked": .free(.notChecked), "expired": .free(.expired), "free": free,
            "machine-limited": limited, "trial": trial, "pro": pro]
}

/// Words that would tell the AI a tool is refused, or that AI editing needs a plan or a trial.
private func soundsBlocked(_ text: String) -> String? {
    let lower = text.lowercased()
    return ["not done", "ai tools", "ai editing", "mcp", "trial", "refused", "skycut_guide"].first { lower.contains($0) }
}

/// get_status' skycut_plan under every licence × every problem: no ai_tools, nothing that says AI is blocked.
private func runEveryPlanStatusChecks(_ licences: [String: SkyCutLicense], now: Date) {
    let problems: [SkyStudioProblem?] = [nil, .unreachable("x"), .needsKeychainPermission, .keychain("x"), .notAKey,
                                         .keyRejected("This API key was revoked."), .updateRequired("Update SkyCut.", nil)]
    for (name, license) in licences.sorted(by: { $0.key < $1.key }) {
        for problem in problems {
            let plan = SkyCutGates.statusJSON(license: license, problem: problem, now: now).objectValue ?? [:]
            let label = "\(name), \(problem.map { String(describing: $0) } ?? "no problem")"
            check(plan["ai_tools"] == nil, "\(label): skycut_plan has no ai_tools (every plan has AI)")
            for field in ["next_step", "pro"] {
                guard let text = plan[field]?.stringValue else { continue }
                check(soundsBlocked(text) == nil, "\(label): \(field) never says AI is blocked (\(soundsBlocked(text) ?? "")): \(text)")
            }
            checkEqual(plan["export_watermark"]?.boolValue, license.watermark, "\(label): export_watermark is the licence's")
        }
    }
}

/// An export's watermark note: why, and how to export without it, per licence; with something for the user to fix first (a
/// refused key, an old SkyCut, the keychain, no answer in force), the action skycut_plan's next_step gives (PR #603 review).
private func runWatermarkNoteChecks(_ licences: [String: SkyCutLicense]) {
    let email = SkyStudioLinks.supportEmail
    let problems: [SkyStudioProblem?] = [nil, .keyRejected("This API key was revoked."), .updateRequired("Update SkyCut.", nil),
                                         .unreachable("Could not reach Sky Studio."), .needsKeychainPermission]
    for (name, license) in licences {
        for problem in problems {
            let note = SkyCutGates.watermarkNote(license: license, problem: problem)
            check(note.hasPrefix("This video carries the Sky Studio watermark"), "\(name): the note says the video carries the watermark")
            check(soundsBlocked(note) == nil, "\(name), \(String(describing: problem)): the note never says AI is blocked: \(note)")
        }
    }
    let free = SkyCutGates.watermarkNote(license: licences["free"]!, problem: nil)
    check(free.contains("SkyCut Pro exports without it.") && free.contains(email), "free: Pro exports without it, and how (email)")
    let offline = SkyCutGates.watermarkNote(license: licences["free"]!, problem: .unreachable("Could not reach Sky Studio."))
    checkEqual(offline, free, "free answer in force, Sky Studio unreachable just now: the plan is known, the note is the free one")
    let noKey = SkyCutGates.watermarkNote(license: licences["no key"]!, problem: nil)
    check(noKey.contains("SkyCut Pro comes with a Sky Studio account") && noKey.contains("click Connect Sky Studio in SkyCut Settings → Sky Studio")
          && noKey.contains("pasting an API key there also works") && !noKey.contains(email),
          "no key: Pro starts with connecting a Sky Studio account (Connect first, paste as the fallback): \(noKey)")
    for name in ["not checked", "expired"] {
        let stale = SkyCutGates.watermarkNote(license: licences[name]!, problem: nil)
        check(stale.contains("could not check the plan") && stale.contains("Check Again") && !stale.contains("SkyCut Pro exports without it"),
              "\(name): the note says the plan could not be checked and how to check again: \(stale)")
        let rejected = SkyCutGates.watermarkNote(license: licences[name]!, problem: .keyRejected("This API key was revoked."))
        check(rejected.contains("did not accept the API key") && rejected.contains("click Connect Sky Studio in SkyCut Settings → Sky Studio")
              && !rejected.contains("Check Again"), "\(name), a refused key: connect again (or paste a new key), not Check Again: \(rejected)")
        let old = SkyCutGates.watermarkNote(license: licences[name]!, problem: .updateRequired("Update SkyCut.", nil))
        check(old.contains("needs a newer SkyCut") && old.contains("update SkyCut") && !old.contains("Check Again"),
              "\(name), an old SkyCut: update SkyCut, not Check Again: \(old)")
        let keychain = SkyCutGates.watermarkNote(license: licences[name]!, problem: .needsKeychainPermission)
        check(keychain.contains(SkyStudioKeychainNoticePolicy.aiNextStep) && !keychain.contains("Check Again"),
              "\(name), the keychain: the Allow step, not Check Again: \(keychain)")
    }
    let limited = SkyCutGates.watermarkNote(license: licences["machine-limited"]!, problem: nil)
    check(limited.contains("on 2 Macs") && !limited.contains("SkyCut Pro exports without it") && !limited.contains("activate SkyCut Pro"),
          "the Mac limit: manage the Macs, never buy Pro again: \(limited)")
}

/// Sky Studio's styles and craft cards need SkyCut Pro: every refusal says so, never "a trial", never that AI is blocked.
private func runContentRefusalWordingChecks(_ licences: [String: SkyCutLicense]) {
    var withoutRecipes = licences
    withoutRecipes["pro"] = nil
    var proWithoutRecipes = licences["pro"]!
    proWithoutRecipes.recipes = false
    withoutRecipes["pro without recipes"] = proWithoutRecipes
    for (name, license) in withoutRecipes {
        for problem in [nil, SkyStudioProblem.unreachable("Could not reach Sky Studio (offline).")] {
            for (prefix, text) in [("Not done: Sky Studio's editing styles need SkyCut Pro", SkyCutGates.styleRefusal(license: license, problem: problem)),
                                   ("Not done: Sky Studio's craft cards need SkyCut Pro", SkyCutGates.cardRefusal(license: license, problem: problem))] {
                check(text.hasPrefix(prefix), "\(name): \(prefix): \(text)")
                check(!text.lowercased().contains("trial") && !text.contains("AI tools") && !text.contains("AI editing"),
                      "\(name): no trial, nothing about AI editing: \(text)")
                check(!text.contains("(offline)"), "\(name): the UI-language detail stays out of the AI's text")
            }
        }
    }
    check(SkyCutGates.styleRefusal(license: proWithoutRecipes, problem: nil).contains("plan does not include them"),
          "Pro without recipes: its plan leaves them out, not \"buy Pro\"")
    let noKey = SkyCutGates.styleRefusal(license: licences["no key"]!, problem: nil)
    check(noKey.contains("no Sky Studio account is connected to SkyCut") && noKey.contains("click Connect Sky Studio in SkyCut Settings → Sky Studio"),
          "no key: no account connected, and how to connect one: \(noKey)")
}

/// get_status 里的 skycut_plan.
private func runStatusChecks(_ licences: [String: SkyCutLicense], now: Date) {
    let email = SkyStudioLinks.supportEmail
    let trialPlan = SkyCutGates.statusJSON(license: licences["trial"]!, problem: nil, now: now).objectValue ?? [:]
    checkEqual(trialPlan["plan"]?.stringValue, "trial", "trial: plan")
    checkEqual(trialPlan["source"]?.stringValue, "sky_studio", "trial: from Sky Studio")
    checkEqual(trialPlan["export_watermark"]?.boolValue, true, "trial: watermark")
    checkEqual(trialPlan["trial_days_left"]?.intValue, 6, "trial: 5 days and a minute left shows as 6")
    check(trialPlan["next_step"] == nil, "trial: how to get Pro is no next_step (the AI would pitch it at every session start)")
    check(trialPlan["pro"]?.stringValue?.contains(email) == true
          && trialPlan["pro"]?.stringValue?.contains("Mention it only when the user asks") == true, "trial: how to drop the watermark, in pro")

    let proPlan = SkyCutGates.statusJSON(license: licences["pro"]!, problem: nil, now: now).objectValue ?? [:]
    checkEqual(proPlan["plan"]?.stringValue, "pro", "pro: plan")
    checkEqual(proPlan["pro_until"]?.stringValue, "2027-10-27", "pro: until when (a date)")
    check(proPlan["next_step"] == nil && proPlan["trial_days_left"] == nil && proPlan["pro"] == nil, "pro: nothing to do")
    for name in ["pro", "trial", "free", "not checked", "expired"] {
        let locked = SkyCutGates.statusJSON(license: licences[name]!, problem: .needsKeychainPermission, now: now).objectValue ?? [:]
        checkEqual(locked["keychain_permission"]?.stringValue, "required", "\(name): get_status exposes required keychain permission")
        checkEqual(locked["next_step"]?.stringValue, SkyStudioKeychainNoticePolicy.aiNextStep, "\(name): permission recovery comes first")
    }

    let none = SkyCutGates.statusJSON(license: licences["no key"]!, problem: nil, now: now).objectValue ?? [:]
    checkEqual(none["source"]?.stringValue, "no_key", "no key: source")
    check(none["next_step"] == nil, "no key: nothing the user must do (AI editing needs no account)")
    check(none["pro"]?.stringValue?.contains("click Connect Sky Studio in SkyCut Settings → Sky Studio") == true,
          "no key: Pro starts with connecting a Sky Studio account (Connect, or a pasted key)")
    let free = SkyCutGates.statusJSON(license: licences["free"]!, problem: nil, now: now).objectValue ?? [:]
    checkEqual(free["plan"]?.stringValue, "free", "free: plan")
    check(free["next_step"] == nil && free["pro"]?.stringValue?.contains(email) == true, "free: how to get Pro is in pro, not next_step")
    let freeOffline = SkyCutGates.statusJSON(license: licences["free"]!, problem: .unreachable("x"), now: now).objectValue ?? [:]
    check(freeOffline["next_step"] == nil, "a failed ask while a free answer is in force is not a next step: the plan is known")

    let stale = SkyCutGates.statusJSON(license: licences["expired"]!, problem: .unreachable("x"), now: now).objectValue ?? [:]
    checkEqual(stale["source"]?.stringValue, "check_expired", "expired: source")
    checkEqual(stale["problem"]?.stringValue, "SkyCut could not reach Sky Studio just now.", "expired: what went wrong")
    check(stale["next_step"]?.stringValue?.contains("Check Again") == true, "expired: the watermark stays until SkyCut can check again")
    for name in ["not checked", "machine-limited"] {
        let plan = SkyCutGates.statusJSON(license: licences[name]!, problem: nil, now: now).objectValue ?? [:]
        check(plan["next_step"]?.stringValue?.hasPrefix("Exports carry the Sky Studio watermark for now.") == true && plan["pro"] == nil,
              "\(name): what to fix is a next step: \(plan)")
    }
    let old = SkyCutGates.statusJSON(license: licences["free"]!, problem: .updateRequired("Update SkyCut.", nil), now: now).objectValue ?? [:]
    check(old["next_step"]?.stringValue?.contains("update SkyCut") == true, "an old SkyCut: the next step is updating it")
}
