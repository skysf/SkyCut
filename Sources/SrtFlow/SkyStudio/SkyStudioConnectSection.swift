import SwiftUI

// MARK: - Settings → Sky Studio: the Connect rows
//
// What this owns (CONNECT0 Revision 2 §6.1–6.2; the user's mockups 01–07 and 17): the rows while not connected — the prominent
// Connect Sky Studio…, the line of the last attempt, "Paste a key instead" and the paste fallback under it — and while connecting:
// the code to type in the browser with Open the Browser Again and Cancel, the quiet no-connection line, Finishing the connection…
// with Cancel, Allow… when the keychain asks before the key can be saved; the grey "Not sure yet" line while a candidate's answer is
// unknown; the line after Disconnect. Also where the App's runner is made (`SkyStudioConnect.shared`). Subscribes to
// SkyStudioConnect (the paste rows to SkyStudioAccount), never reads a project.
// Not this file: the attempt (SkyStudioConnect), the intro and the connected rows (SkyStudioSettingsSection).

extension SkyStudioConnect {
    /// Checks and renders only: the account and services `shared` uses, set before it is first touched (the App leaves it nil).
    static var sharedSetup: (account: any SkyStudioConnectAccount, services: SkyStudioConnectServices)?

    static let shared: SkyStudioConnect = {
        if let setup = sharedSetup { return SkyStudioConnect(account: setup.account, services: setup.services) }
        return SkyStudioConnect(account: SkyStudioAccount.shared, services: .production())
    }()
}

/// The caption under Connect: what happens when it is clicked.
private struct SkyStudioConnectCaption: View {
    var body: some View {
        let _ = PerfCounters.body(Self.self)
        Text("SkyCut opens your browser: sign in, enter the code from SkyCut and click Allow. No key to copy.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Not connected (Connect, the last attempt's line, the paste fallback) and connecting (the code, finishing, Allow…).
struct SkyStudioConnectRows: View {
    @ObservedObject var connect: SkyStudioConnect

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        switch connect.phase {
        case .idle, .starting:
            accountRow {
                if connect.phase == .starting { ProgressView().controlSize(.small) }
                Button("Connect Sky Studio…") { connect.connect() }
                    .buttonStyle(.borderedProminent)
                    .disabled(connect.phase == .starting || connect.disconnecting)
                    .accessibilityIdentifier("skystudio-connect")
                    .instantHelp("Open Sky Studio in your browser to connect this Mac")
            }
            if connect.notSure { SkyStudioNotSureLine(connect: connect, reconnecting: false) }
            if let outcome = connect.outcome { SkyStudioConnectOutcomeLine(outcome: outcome) }
            if let note = connect.note { SkyStudioDisconnectNoteLine(note: note) }
            if connect.revokeUnconfirmed { SkyStudioRevokeUnconfirmedLine() }
            if connect.pasteOpen {
                SkyStudioConnectCaption()
                SkyStudioPasteKeyRows()
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    SkyStudioConnectCaption()
                    Spacer(minLength: 8)
                    SkyStudioPasteInsteadButton(connect: connect)
                }
            }
        case .waiting(let waiting):
            SkyStudioConnectWaitingRows(connect: connect, waiting: waiting)
        case .finishing:
            accountRow {
                busy("Finishing the connection…")
                Button("Cancel") { connect.cancel() }
                    .controlSize(.small)
                    .accessibilityIdentifier("skystudio-connect-cancel")
                    .instantHelp("Stop waiting; nothing gets connected")
            }
        case .needsPermission(let permission):
            accountRow { busy("Finishing the connection…") }
            VStack(alignment: .leading, spacing: 4) {
                Text("macOS needs your permission before SkyCut can save the key.")
                Text("In the macOS dialog, enter your Mac login password and choose Always Allow. Choosing Allow only will ask again the next time SkyCut starts.")
                HStack(spacing: 6) {
                    Button("Allow…") { connect.allowSavingKey() }
                        .accessibilityIdentifier("skystudio-connect-allow")
                        .instantHelp("Let macOS ask whether SkyCut may save the key")
                    // A confirmed key waiting to be saved has nothing left to cancel (§5): only Allow….
                    if permission == .saveCandidate {
                        Button("Cancel") { connect.cancel() }
                            .instantHelp("Stop waiting; nothing gets connected")
                    }
                }
                .controlSize(.small)
            }
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func accountRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LabeledContent {
            HStack(spacing: 8) { content() }
        } label: {
            Text("Sky Studio account")
        }
    }

    private func busy(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(.secondary)
        }
    }
}

/// "Paste a key instead": opens the paste fallback (Settings' API key field, as before Connect).
struct SkyStudioPasteInsteadButton: View {
    @ObservedObject var connect: SkyStudioConnect

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        Button("Paste a key instead") { connect.pasteOpen = true }
            .buttonStyle(.link)
            .accessibilityIdentifier("skystudio-paste-instead")
    }
}

/// Waiting for Allow: the code to type in the browser (shown only here, never on the page), Open the Browser Again, Cancel.
private struct SkyStudioConnectWaitingRows: View {
    @ObservedObject var connect: SkyStudioConnect
    let waiting: SkyStudioConnect.Waiting

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        LabeledContent {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Waiting for you to click Allow in the browser…").foregroundStyle(.secondary)
            }
        } label: {
            Text("Sky Studio account")
        }
        HStack(alignment: .center, spacing: 8) {
            Text("Enter this code in the browser")
            Spacer(minLength: 8)
            Text(verbatim: waiting.code)
                .font(.system(size: 26, weight: .semibold, design: .monospaced))
                .textSelection(.enabled)
                .accessibilityIdentifier("skystudio-connect-code")
        }
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("The link works for \(waiting.minutes) minutes.").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("Open the Browser Again") { connect.openBrowserAgain() }
                .accessibilityIdentifier("skystudio-connect-reopen")
            Button("Cancel") { connect.cancel() }
                .accessibilityIdentifier("skystudio-connect-cancel")
                .instantHelp("Stop waiting; nothing gets connected")
        }
        .controlSize(.small)
        if waiting.offline {
            Text("No connection to Sky Studio right now. SkyCut keeps trying until the link expires.")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The paste fallback: the API key field and where keys are made (manual paste works exactly as before Connect).
struct SkyStudioPasteKeyRows: View {
    @ObservedObject private var account = SkyStudioAccount.shared
    @ObservedObject private var connect = SkyStudioConnect.shared
    @State private var keyText = ""

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        LabeledContent {
            HStack(spacing: 6) {
                SecureField("sk-…", text: $keyText)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 160)
                    .accessibilityIdentifier("skystudio-key-field")
                    .onSubmit(saveKey)
                Button("Save Key", action: saveKey)
                    .accessibilityIdentifier("skystudio-save-key")
                    .disabled(!canSave)
                    .instantHelp("Store the key in the macOS keychain and check it with Sky Studio")
            }
            .controlSize(.small)
        } label: {
            Text("API key")
        }
        // 网页上没有叫「设置」的菜单：建 Key 在右上角头像 → SkyCut（2026-10-28 Sky Studio 那边定的），按钮直接打开那个窗口。
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("Create a key in Sky Studio (your avatar at the top right → SkyCut), then paste it here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Link("Create a Key in Sky Studio", destination: SkyStudioLinks.keysPage)
                .controlSize(.small)
                .accessibilityIdentifier("skystudio-open-keys-page")
                .instantHelp("Open the page in Sky Studio where you create SkyCut keys")
        }
    }

    /// The button's conditions, which Enter obeys too (Codex on PR #604 round 3, finding 1): a key, no account work in flight, and
    /// not while Disconnect runs (its delete is bound to the key it began with: a paste waits for it).
    private var canSave: Bool {
        SkyStudioKey.normalized(keyText) != nil && !account.checking && !connect.disconnecting
    }

    /// The paste is recorded for Connect only once the keychain stored it (`written`).
    private func saveKey() {
        guard canSave else { return }
        let text = keyText
        Task {
            await account.saveKey(text, written: connect.pasteReplacedKey)
            if account.hasKey { keyText = "" }
        }
    }
}

/// A candidate whose answer is unknown (CONNECT0 Revision 2 §6.1, mockup 17): grey, no Cancel; Connect Sky Studio… resolves it first.
/// `reconnecting`: over the connected rows (the previous connection keeps working). A candidate the keychain would not let SkyCut
/// read silently offers Allow….
struct SkyStudioNotSureLine: View {
    @ObservedObject var connect: SkyStudioConnect
    let reconnecting: Bool

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 4) {
            if reconnecting {
                Text("Not sure yet whether the connection finished. Your previous connection keeps working; SkyCut checks again when it can reach Sky Studio.")
            } else {
                Text("Not sure yet whether the connection finished. SkyCut checks again when it can reach Sky Studio.")
            }
            if connect.candidateNeedsPermission {
                Text("macOS needs your permission before SkyCut can read the key.")
                Button("Allow…") { connect.allowReadingCandidate() }
                    .controlSize(.small)
                    .accessibilityIdentifier("skystudio-connect-read-allow")
                    .instantHelp("Let macOS ask whether SkyCut may read the key")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("skystudio-connect-not-sure")
    }
}

/// Why the last attempt ended without a connection (orange); Connect Sky Studio… above stays the way out.
struct SkyStudioConnectOutcomeLine: View {
    let outcome: SkyStudioConnectOutcome

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 4) {
            switch outcome {
            case .expired: Text("The link expired before you clicked Allow. Click Connect Sky Studio to start again.")
            case .denied: Text("You clicked Deny in the browser, so nothing was connected.")
            case .locked: Text("Too many wrong codes were entered in the browser, so this connection stopped. Click Connect Sky Studio to start again.")
            case .offline: Text("Could not reach Sky Studio. Check the internet connection and try again.")
            case .tooManyKeys(let limit):
                Text("This Sky Studio account already has \(limit) API keys. Revoke one in Sky Studio (your avatar → SkyCut), then connect again.")
                Link("Open Sky Studio", destination: SkyStudioLinks.keysPage)
                    .controlSize(.small)
                    .instantHelp("Open the page in Sky Studio where you create SkyCut keys")
            case .didNotFinish: Text("The connection did not finish. Click Connect Sky Studio to try again.")
            case .keychainRefused(let status):
                // The status as plain digits (a number would be grouped: "-25,293").
                Text("macOS did not let SkyCut save the key (error \(String(status))), so nothing was connected. Try again.")
            case .removeRefused(let status):
                Text("macOS did not let SkyCut remove an old key from this Mac (error \(String(status))), so nothing was connected. Click Connect Sky Studio and allow it in the macOS dialog, or paste a key instead.")
            case .unavailable: Text("One-click connect is not available right now. Paste a key instead.")
            case .tooManyTries(let minutes): Text("Too many tries from this Mac. Try again in \(minutes) min.")
            case .updateRequired(let message, let download):
                Text(verbatim: message)
                if let download { Link("Download SkyCut", destination: download).controlSize(.small) }
            case .connectionEnded:
                Text("This connection ended: the key was revoked in Sky Studio. Click Connect Sky Studio to connect again.")
            }
        }
        .font(.caption)
        .foregroundStyle(.orange)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .accessibilityIdentifier("skystudio-connect-outcome")
    }
}

/// After Disconnect: what happened in Sky Studio and on this Mac, said apart.
struct SkyStudioDisconnectNoteLine: View {
    let note: SkyStudioDisconnectNote

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        Group {
            switch note {
            case .stillWorksInSkyStudio:
                Text("The key was removed from this Mac. It still works in Sky Studio: revoke it there if you no longer use it.")
                    .foregroundStyle(.secondary)
            case .removeRefused(let status):
                Text("macOS did not let SkyCut remove the key (error \(String(status))). SkyCut no longer uses it and will try again.")
                    .foregroundStyle(.orange)
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .accessibilityIdentifier("skystudio-disconnect-note")
    }
}

/// A revoke Sky Studio did not confirm (Disconnect's, or a committed candidate's): kept until a later connection revokes that key,
/// beside any other line (Codex on PR #604 round 2, note 1), with the way to stop the key in Sky Studio.
struct SkyStudioRevokeUnconfirmedLine: View {
    var body: some View {
        let _ = PerfCounters.body(Self.self)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("Sky Studio did not confirm that the key was revoked. It may still work: revoke it in Sky Studio (your avatar → SkyCut). It is also revoked after this Mac connects again.")
            Spacer(minLength: 8)
            Link("Open Sky Studio", destination: SkyStudioLinks.keysPage)
                .controlSize(.small)
                .instantHelp("Open the page in Sky Studio where you create SkyCut keys")
        }
        .foregroundStyle(.orange)
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .accessibilityIdentifier("skystudio-revoke-unconfirmed")
    }
}
