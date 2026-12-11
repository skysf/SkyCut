import SwiftUI

// MARK: - 设置里的「Sky Studio」一节
//
// 管什么：收费方案第 5 刀第一步的界面 —— 是哪个账号、免费 / 体验还剩几天 / 正式到哪天、积分余额、
// 问不成时为什么；不是正式版就写一句怎么开通（SkyStudioContactRow，和导出面板共用：SkyStudioProHints.swift，
// 台数满了先给管理 Mac，其余有 /me 的购买地址就给链接，否则照旧给邮箱）；正式版按共享 proNotice 提醒续约。
// The intro says what the account is for since 2026-12-11: AI editing works on every plan without one; SkyCut Pro removes the
// export watermark and adds Sky Studio's styles and craft cards; paid making uses credits. A trial an account still holds (granted
// by hand in Sky Studio's admin console) is still shown.
// Since 2026-12-11 the account is connected with one click (Connect Sky Studio…: SkyStudioConnectSection, the runner
// SkyStudioConnect), pasting a key stays behind "Paste a key instead"; the connected rows end with Disconnect (a Connect key is
// revoked in Sky Studio, a pasted one only removed here). While connecting, only the Connect rows show (no problem line, no Pro line).
// 只订阅 SkyStudioAccount 和 SkyStudioConnect（两个小对象），不读工程。
// 不管什么：Key 怎么存、什么时候问（SkyStudioAccount）、授权怎么算（SkyCutLicense）、连接的过程（SkyStudioConnect）。

struct SkyStudioSettingsSection: View {
    @ObservedObject private var account = SkyStudioAccount.shared
    @ObservedObject private var connect = SkyStudioConnect.shared

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let license = account.license
        let idle = connect.phase == .idle
        Section("Sky Studio") {
            Text("AI editing works on every plan — no account needed. SkyCut Pro removes the export watermark and adds Sky Studio's editing styles and craft cards. Making images, video, upscales and Sky Studio voices uses Sky Studio credits. For these, connect your Sky Studio account.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if account.hasKey, idle {
                // A reconnect whose answer is unknown: the line goes over the connected rows (the previous connection keeps working).
                if connect.notSure { SkyStudioNotSureLine(connect: connect, reconnecting: true) }
                SkyStudioAccountRows(account: account, connect: connect, license: license)
            } else {
                SkyStudioConnectRows(connect: connect)
            }
            if idle, let problem = account.problem {
                SkyStudioProblemLine(problem: problem, license: license)
                if account.hasKey, case .keyRejected = problem, connect.pasteOpen { SkyStudioPasteKeyRows() }
            }
            // While a key stays (a reconnect that ended, a delete the keychain refused) its lines are under the account rows;
            // without one they are in the Connect rows.
            if idle, account.hasKey, let outcome = connect.outcome {
                SkyStudioConnectOutcomeLine(outcome: outcome)
            }
            if idle, account.hasKey, let note = connect.note {
                SkyStudioDisconnectNoteLine(note: note)
            }
            if idle, account.hasKey, connect.revokeUnconfirmed { SkyStudioRevokeUnconfirmedLine() }
            if idle {
                if license.plan != .pro || license.isMachineLimited {
                    SkyStudioContactRow(license: license)
                } else {
                    if let message = license.unrecognizedPlanMessage {
                        Text(verbatim: message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    if let notice = license.proNotice {
                        SkyStudioProNoticeRow(notice: notice)
                    }
                }
            }
        }
        // A candidate whose answer is unknown is asked again whenever this pane shows (CONNECT0 Revision 2 §5).
        .onAppear { connect.settingsOpened() }
    }
}

/// 存了 Key 之后的三行：账号、授权、积分。
private struct SkyStudioAccountRows: View {
    @ObservedObject var account: SkyStudioAccount
    @ObservedObject var connect: SkyStudioConnect
    let license: SkyCutLicense

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let me = account.stored?.me
        LabeledContent {
            HStack(spacing: 6) {
                Text(verbatim: me?.account.email ?? "—")
                    .lineLimit(1)
                    .truncationMode(.middle)
                // One button for both origins (the user's choice, CONNECT0 §9 row 6): its tooltip says what happens to this key.
                Button("Disconnect Sky Studio") { connect.disconnect() }
                    .disabled(account.checking || account.authorizingKeychain || connect.disconnecting)
                    .accessibilityIdentifier("skystudio-disconnect")
                    .instantHelp(connect.keyOrigin == .origin(.connect)
                        ? LocalizedStringKey("Revoke this Mac's key in Sky Studio and remove it from this Mac")
                        : LocalizedStringKey("Remove the key from this Mac; it still works in Sky Studio"))
            }
            .controlSize(.small)
        } label: {
            Text("Account")
        }
        .task(id: account.hasKey) { await connect.refreshOrigin() }
        LabeledContent {
            HStack(spacing: 6) {
                planText
                Button("Check Again") { Task { await account.refresh() } }
                    .accessibilityIdentifier("skystudio-check-again")
                    .disabled(account.checking)
                    .instantHelp("Ask Sky Studio again about this account")
            }
            .controlSize(.small)
        } label: {
            Text("Plan")
        }
        if let me {
            LabeledContent {
                HStack(spacing: 6) {
                    Text(verbatim: Self.balanceText(me.credits.balance)).monospacedDigit()
                    if let recharge = me.skycut.rechargeURL {
                        Link("Add Credits", destination: recharge)
                            .instantHelp("Open Sky Studio to add credits")
                    }
                }
                .controlSize(.small)
            } label: {
                Text("Sky Studio credits")
            }
        }
        // SkyCut's own setting, shown with any key (not only after a /me answer): a daily-limit refusal sends the user here (MSG1).
        SkyStudioCreditLimitRow()
    }

    @ViewBuilder
    private var planText: some View {
        switch license.basis {
        case .noKey:
            Text("Free plan")
        case .notChecked:
            // 两个字面量各自成一个 Text：写成 `Text(a ? "…" : "…")` 会走不查表的 String 重载（docs/architecture/localization.md 第二节）。
            (account.checking ? Text("Checking…") : Text("Not checked yet")).foregroundStyle(.secondary)
        case .expired:
            Text("Free plan · could not check with Sky Studio").foregroundStyle(.orange)
        case .server:
            switch license.plan {
            case .pro?:
                if let until = license.paidUntil {
                    Text("Pro · until \(until, format: .dateTime.year().month().day())").foregroundStyle(.green)
                } else {
                    Text("Pro").foregroundStyle(.green)
                }
            case .trial?:
                switch license.trialDaysLeft(now: Date()) {
                case 1?: Text("Trial · 1 day left")
                case let days?: Text("Trial · \(days) days left")
                case nil: Text("Trial")
                }
            case .free?, nil:
                Text("Free plan")
            }
        }
    }

    /// 积分：整数就不带小数，不是整数留一位。
    static func balanceText(_ balance: Double) -> String {
        balance == balance.rounded() ? String(Int(balance)) : String(format: "%.1f", balance)
    }
}

/// SkyCut's daily credit limit for AI (SkyStudioSpendStore, 1,000 by default): a hard limit for the AI and the paid panels alike;
/// only the user raises it, here or by approving set_settings in the chat (it always asks).
/// Also the Change Limit… popover of the paid panels (DailyCreditLimitNote): the same row, edited in place.
struct SkyStudioCreditLimitRow: View {
    @ObservedObject private var spend = SkyStudioSpendStore.shared
    @State private var limitText = ""

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        LabeledContent {
            HStack(spacing: 4) {
                TextField("Daily limit for AI", text: $limitText)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("skystudio-limit-field")
                    .onSubmit(commit)
                Text("credits")
                Text(verbatim: "·").foregroundStyle(.tertiary)
                Text("Spent today \(SkyStudioCredits.text(spend.spentToday()))")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .controlSize(.small)
        } label: {
            Text("Daily limit for AI")
        }
        .instantHelp("AI pauses at this daily budget. Raise it in Settings to continue; permission mode never bypasses it.")
        .onAppear { limitText = SkyStudioCredits.text(spend.dailyLimit) }
        .onChange(of: spend.dailyLimit) { _, value in
            limitText = SkyStudioCredits.text(value)
        }
        .onDisappear(perform: commit)
    }

    private func commit() {
        let cleaned = limitText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
        if let value = Double(cleaned) { spend.setDailyLimit(value) }
        limitText = SkyStudioCredits.text(spend.dailyLimit)
    }
}

/// 问不成、存不了时那一句（橙色），能自己解决的带一个按钮 / 链接。
private struct SkyStudioProblemLine: View {
    @ObservedObject private var account = SkyStudioAccount.shared
    let problem: SkyStudioProblem
    let license: SkyCutLicense

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 4) {
            switch problem {
            case .keyRejected(let message):
                Text(verbatim: message) + Text(verbatim: " ") + Text("Connect again, or paste a new key.")
                HStack(spacing: 8) {
                    Button("Connect Sky Studio…") { SkyStudioConnect.shared.connect() }
                        .controlSize(.small)
                        .accessibilityIdentifier("skystudio-connect-again")
                        .instantHelp("Open Sky Studio in your browser to connect this Mac")
                    SkyStudioPasteInsteadButton(connect: SkyStudioConnect.shared)
                }
            case .updateRequired(let message, let download):
                Text(verbatim: message)
                if let download {
                    Link("Download SkyCut", destination: download)
                }
            case .unreachable(let message):
                Text(verbatim: message)
                if license.basis == .server, let until = license.validUntil {
                    Text("SkyCut keeps using the last answer until \(until, format: .dateTime.month().day().hour().minute()).")
                }
            case .needsKeychainPermission:
                Text("macOS needs your permission before SkyCut can read the key.")
                Text("In the macOS dialog, enter your Mac login password and choose Always Allow. Choosing Allow only will ask again the next time SkyCut starts.")
                Button("Allow…") { Task { await account.allowKeychain() } }
                    .controlSize(.small)
                    .disabled(account.authorizingKeychain)
                    .instantHelp("Let macOS ask whether SkyCut may read the key")
            case .keychain(let message):
                Text(verbatim: message)
            case .notAKey:
                Text("That does not look like a Sky Studio key: it starts with sk-.")
            }
        }
        .font(.caption)
        .foregroundStyle(.orange)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
}
