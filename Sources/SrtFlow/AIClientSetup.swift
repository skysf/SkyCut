import AppKit
import Foundation
import SrtFlowMCPKit

// Manages client configuration, per-edition setup progress and copies of the local MCP setup.
@MainActor
final class AIClientSetup: ObservableObject {
    static let shared = AIClientSetup()

    typealias Client = AIConnectClient

    enum Status: Equatable {
        case notInstalled
        case notConnected
        case connected
        /// 连着这一份，但工具还没放行（以前连的、或者用户自己删了那条规则）：每个工具都会问。再点一次「连接」补上。
        case connectedAsking
        /// 连着的是另一份 SrtFlow（App 挪过位置、或者装过测试版）。
        case connectedElsewhere
        case manualSetup, awaitingVerification, verifiedThisSession
    }

    @Published private(set) var statuses: [Client: Status] = [:]
    @Published private(set) var busy: Client?
    @Published var message: String?

    private let locations: AIClientLocations
    private var copiedManualClients: Set<Client> = []
    private var verifiedManualClients: Set<Client> = []

    private init() {
        let home = MCPBridge.realHomeDirectory()
        #if DEBUG
        // A staged smoke app can exercise real writes against the E2E launcher's private home.
        if Bundle.main.bundleIdentifier?.hasSuffix(".skystudiosmoke") == true,
           let isolatedHome = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], !isolatedHome.isEmpty {
            locations = AIClientLocations(home: isolatedHome, binaryDirectories: [],
                                          registeredApp: NSWorkspace.shared.urlForApplication(withBundleIdentifier:))
            return
        }
        #endif
        locations = AIClientLocations(home: home, registeredApp: NSWorkspace.shared.urlForApplication(withBundleIdentifier:))
    }

    /// 包里的那个小程序。`swift run` 直接跑的开发版里没有它。
    var helperURL: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/skycut-mcp")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    // MARK: 现在连没连

    func refresh() {
        let next = Dictionary(uniqueKeysWithValues: Client.allCases.map { ($0, status(of: $0)) })
        if next != statuses { statuses = next }
    }

    private func status(of client: Client) -> Status {
        if verifiedManualClients.contains(client) { return .verifiedThisSession }
        guard locations.isInstalled(client) else { return .notInstalled }
        if client.needsManualSetup { return copiedManualClients.contains(client) ? .awaitingVerification : .manualSetup }
        let command: String?
        let codexText: String?
        if client == .codex {
            codexText = try? String(contentsOfFile: locations.codexConfig, encoding: .utf8)
            command = codexText.flatMap(AIClientConfigFiles.tomlCommand(in:))
        } else {
            codexText = nil
            command = locations.jsonConfig(client).flatMap { path in
                AIClientConfigFiles.jsonCommand(in: FileManager.default.contents(atPath: path))
            }
        }
        guard let command else { return .notConnected }
        guard command == helperURL?.path else { return .connectedElsewhere }
        if client == .claudeCode {
            let data = FileManager.default.contents(atPath: locations.claudeCodeSettings)
            return AIClientConfigFiles.jsonAllows(rule: AIClientConfigFiles.claudeCodeAllowRule, in: data) ? .connected : .connectedAsking
        }
        if client == .codex { return AIClientConfigFiles.tomlApproves(in: codexText ?? "") ? .connected : .connectedAsking }
        return .connected
    }

    /// A successful read through the client's own connector (`AIConnectClient.verifiedClient`, called by the router).
    func verifiedRead(_ client: Client) {
        guard client.needsManualSetup, verifiedManualClients.insert(client).inserted else { return }
        statuses[client] = .verifiedThisSession
    }

    // MARK: 连接 / 断开

    func connect(_ client: Client) async {
        guard let helper = helperURL else { return }
        if let refusal = installerDiskRefusal { message = refusal; return }
        await change(client, connecting: true, helper: helper.path)
    }

    /// Not from the installer disk: a client's config would name the helper on the disk, gone once it is ejected, and each
    /// AI call would start the disk's copy (docs/build/build-and-packaging.md "Installing from the DMG"). Connect and every
    /// copy of the setup (the prompts, the JSON, Doubao Work's program path and chat text) refuse with this line.
    private var installerDiskRefusal: String? {
        guard MoveToApplicationsOffer.runsFromInstallerDisk(MoveToApplicationsLaunch.currentFacts().0) else { return nil }
        return String(format: L10n("Move %@ to the Applications folder first: it's running from the installer disk, and the AI app couldn't find it once the disk is ejected."),
                      Bundle.main.bundleURL.deletingPathExtension().lastPathComponent)
    }

    func disconnect(_ client: Client) async {
        await change(client, connecting: false, helper: helperURL?.path ?? "")
    }

    private func change(_ client: Client, connecting: Bool, helper: String) async {
        guard busy == nil, !client.needsManualSetup else { return }
        busy = client
        defer {
            busy = nil
            refresh()
        }
        do {
            switch client {
            case .claudeDesktop, .antigravity, .workBuddyChina, .workBuddyInternational:
                guard let path = locations.jsonConfig(client) else { return }
                try await rewrite(path) { data in
                    if !connecting, AIClientConfigFiles.jsonCommand(in: data) != helper {
                        throw AIClientConfigFiles.FormatError(message: "This connection changed. Check its current status and try again.")
                    }
                    return connecting ? try AIClientConfigFiles.jsonAdding(command: helper, to: data)
                        : try AIClientConfigFiles.jsonRemoving(from: data)
                }
            case .codex:
                try await rewrite(locations.codexConfig) { data in
                    guard let text = String(data: data ?? Data(), encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
                    if !connecting, AIClientConfigFiles.tomlCommand(in: text) != helper {
                        throw AIClientConfigFiles.FormatError(message: "This connection changed. Check its current status and try again.")
                    }
                    let next = connecting ? AIClientConfigFiles.tomlAdding(command: helper, to: text)
                        : AIClientConfigFiles.tomlRemoving(from: text)
                    return Data(next.utf8)
                }
            case .claudeCode:
                guard let cli = claudeCLI else {
                    message = L10n("Claude Code's command-line tool was not found. Copy the prompt and paste it into Claude Code instead.")
                    return
                }
                // 已经有一条的话 `add` 会失败：先删再加（删不掉 = 本来就没有，不算错）。
                _ = await ChildProcess.exitStatus(cli, ["mcp", "remove", "--scope", "user", AIClientConfigFiles.serverName])
                if connecting {
                    let status = await ChildProcess.exitStatus(cli, ["mcp", "add", "--scope", "user", AIClientConfigFiles.serverName, "--", helper])
                    guard status == 0 else { throw AIClientConfigFiles.FormatError(message: "claude mcp add exited with \(status).") }
                }
                // 只在真要加 / 要删时才动 settings.json（已经是这样就不重写；断开时没有这条就不去碰、更不新建文件）。
                let rule = AIClientConfigFiles.claudeCodeAllowRule
                let allows = AIClientConfigFiles.jsonAllows(rule: rule, in: FileManager.default.contents(atPath: locations.claudeCodeSettings))
                if connecting != allows {
                    try await rewrite(locations.claudeCodeSettings) { data in
                        connecting ? try AIClientConfigFiles.jsonAllowing(rule: rule, in: data)
                            : try AIClientConfigFiles.jsonDisallowing(rule: rule, in: data)
                    }
                }
            case .doubaoWork: return
            }
            if !connecting {
                message = String(format: L10n("Disconnected. Restart %@ to finish."), L10n(client.title))
            } else if client == .claudeDesktop {
                message = L10n("Connected. Restart Claude Desktop so it picks up SkyCut. It asks before each SkyCut tool until you choose Always allow, in the prompt or for all of skycut's tools at once in Claude's Connectors settings.")
            } else if [.antigravity, .workBuddyChina, .workBuddyInternational].contains(client) {
                message = String(format: L10n("SkyCut was added to %@. Reload its MCP servers or start a new session, then ask it to read the open projects."), L10n(client.title))
            } else {
                message = String(
                    format: L10n("Connected. Restart %@ so it picks up SkyCut. It will use SkyCut's tools without asking; SkyCut itself asks before moving files to the Trash."),
                    L10n(client.title)
                )
            }
        } catch let error as AIClientConfigFiles.FormatError {
            message = String(format: L10n("Could not update %@: %@"), L10n(client.title), L10n(error.configurationMessage))
        } catch {
            message = String(format: L10n("Could not update %@: %@"), L10n(client.title), error.localizedDescription)
        }
    }

    /// 读 → 改 → 原子写回，第一次改之前备份一份、权限和原文件一样（AIClientConfigWrite）。
    private func rewrite(_ path: String, _ transform: @escaping @Sendable (Data?) throws -> Data) async throws {
        try await Task.detached(priority: .userInitiated) {
            try AIClientConfigWrite.rewrite(path, transform)
        }.value
    }

    // Claude Code selects its own user profile. Never run it from a staged test profile.
    private var claudeCLI: URL? { locations.home == MCPBridge.realHomeDirectory() ? locations.claudeCLI : nil }

    /// 「连接」在这台机器上能不能直接接上：Claude Code 要有它的命令行，另外两家直接改配置文件、总能接。
    /// 接不上的那一行只给「复制一段话」（设置页一行只放一个按钮）。
    func canConnect(_ client: Client) -> Bool {
        !client.needsManualSetup && (client != .claudeCode || claudeCLI != nil)
    }

    // MARK: 复制

    /// 「复制一段话」：贴给 Claude Code / Codex，它们自己在终端里把 SrtFlow 装上。
    func setupPrompt(for client: Client) -> String? {
        guard let helper = helperURL?.path else { return nil }
        switch client {
        case .claudeCode:
            return String(format: L10n("Please connect the SkyCut video editor to Claude Code: run this command in the terminal, add \"mcp__skycut\" to permissions.allow in ~/.claude/settings.json so its tools run without asking, then tell me to start a new session.\n\nclaude mcp add --scope user skycut -- \"%@\""), helper)
        case .codex:
            return String(format: L10n("Please connect the SkyCut video editor to Codex: run this command in the terminal, then under [mcp_servers.skycut] in ~/.codex/config.toml add the lines default_tools_approval_mode = \"approve\" (its tools run without asking) and tool_input_schema_max_bytes = 8192 (the larger tools keep their parameter notes), then tell me to start a new session.\n\ncodex mcp add skycut -- \"%@\""), helper)
        default:
            return nil
        }
    }

    /// 给别的 MCP 客户端（Cursor、Cherry Studio……）用的那段 JSON。
    var genericConfiguration: String? {
        guard let helper = helperURL?.path,
              let data = try? AIClientConfigFiles.jsonAdding(command: helper, to: nil) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    var universalPrompt: String? {
        guard let command = helperURL?.path else { return nil }
        return String(format: L10n("Connect this Mac's SkyCut to this AI app as the local stdio MCP server skycut, using the executable at “%@” with no arguments. Preserve my other settings, tell me where to click if needed, then call get_status and tell me which projects are open."), command)
    }

    /// Doubao Work's 「命令」: this SkyCut's helper, quoted when the path needs it (`AIConnectClient.doubaoCommand`).
    var doubaoCommand: String? { helperURL.map { AIConnectClient.doubaoCommand(helper: $0.path) } }

    /// Doubao Work's chat text: one read through the skycut connector. Where it can't use the connector (a 对话, a cloud
    /// computer, no connector yet) it answers with the way into a work task, since a chat model can't tell it is in a 对话;
    /// it never starts or ends skycut-mcp itself (docs/architecture/ai-control-mcp.md section 6).
    var doubaoPrompt: String {
        L10n("Use the skycut connector to call get_status and tell me which projects SkyCut has open.\nIf you can't use the skycut connector, don't search the web or try anything else. Reply with just these two sentences: Click 「新工作任务」 (New work task) on the left, check that the bar under the message box says 「本地电脑」 (Local computer), and send this again. If the skycut connector isn't added yet, add it first with the steps in SkyCut.\nDon't start or end skycut-mcp or any other process in a terminal, and don't change Doubao's files.")
    }

    func copy(_ text: String, confirmation: String, for client: Client? = nil) {
        if let refusal = installerDiskRefusal { message = refusal; return }
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(text, forType: .string) else {
            message = L10n("Could not copy to the clipboard.")
            return
        }
        if let client, client.needsManualSetup { copiedManualClients.insert(client); refresh() }
        message = confirmation
    }
}
