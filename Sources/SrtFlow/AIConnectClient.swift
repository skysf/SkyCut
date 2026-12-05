import Foundation
import SrtFlowMCPKit

// The tiles of Connect AI, in order: three pairs, then Doubao Work alone (the grid's eighth cell stays empty for a
// later app). Each case has its own settings and status. Doubao Work is one tile for Doubao Desktop and Doubao Work
// (user, 2026-12-05: their work tasks are the same).
enum AIConnectClient: String, CaseIterable, Identifiable {
    case claudeDesktop, claudeCode, codex, antigravity, workBuddyChina, workBuddyInternational, doubaoWork

    var id: String { rawValue }

    var title: String {
        switch self {
        case .claudeDesktop: return "Claude Desktop"
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .workBuddyChina: return "WorkBuddy China"
        case .workBuddyInternational: return "WorkBuddy International"
        case .doubaoWork: return "Doubao Work"
        }
    }

    var iconName: String {
        switch self {
        case .claudeDesktop, .claudeCode: return "claude"
        case .codex: return "codex"
        case .antigravity: return "antigravity"
        case .workBuddyChina, .workBuddyInternational: return "workbuddy"
        case .doubaoWork: return "doubao"
        }
    }

    var needsManualSetup: Bool { self == .doubaoWork }

    /// The manual client a successful get_status verifies: only one whose helper its own connector service started
    /// (`MCPBridge.Request.host`, read from the helper's parent process). The client's own MCP name never verifies:
    /// Doubao's connector calls itself "rmcp", and a script Doubao's agent writes can call itself anything
    /// (docs/bugfixes/2026-12-05-doubao-verified-without-its-connector.md).
    static func verifiedClient(tool: MCPToolName, failed: Bool, host: String?) -> Self? {
        guard tool == .getStatus, !failed, let host, MCPLocalClient.doubaoBundleIDs.contains(host) else { return nil }
        return .doubaoWork
    }

    /// What goes into Doubao's 「命令」 field: the helper's path, in double quotes when it holds anything but plain path
    /// characters. Doubao splits the field at spaces (SkyCut Beta's path then fails with 「运行失败」) and reads double
    /// quotes (2.38.20, 2026-12-05); a quoted `\`, `"`, `$` or backtick gets a backslash.
    static func doubaoCommand(helper path: String) -> String {
        let plain = path.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "/._-+@%,:=".unicodeScalars.contains($0)) }
        guard !plain else { return path }
        var quoted = "\""
        for character in path {
            if "\\\"$`".contains(character) { quoted.append("\\") }
            quoted.append(character)
        }
        return quoted + "\""
    }
}

// Client-owned, user-level paths. No project file or other edition is a write target.
struct AIClientLocations {
    let home: String
    let applications: [String]
    let binaryDirectories: [String]
    let registeredApp: (String) -> URL?
    private let fm = FileManager.default

    init(home: String, applications: [String]? = nil, binaryDirectories: [String]? = nil,
         registeredApp: @escaping (String) -> URL? = { _ in nil }) {
        self.home = home
        self.applications = applications ?? ["/Applications", home + "/Applications"]
        self.binaryDirectories = binaryDirectories ?? ["/opt/homebrew/bin", "/usr/local/bin"]
        self.registeredApp = registeredApp
    }

    var claudeCodeSettings: String { home + "/.claude/settings.json" }
    var codexConfig: String { home + "/.codex/config.toml" }

    func jsonConfig(_ client: AIConnectClient) -> String? {
        switch client {
        case .claudeDesktop: return home + "/Library/Application Support/Claude/claude_desktop_config.json"
        case .claudeCode: return home + "/.claude.json"
        case .antigravity:
            let current = home + "/.gemini/config/mcp_config.json"
            let classic = home + "/.gemini/antigravity/mcp_config.json"
            if entryExists(current) || hasModernAntigravity { return current }
            if exists(".gemini/antigravity") || hasClassicAntigravity { return classic }
            return current
        case .workBuddyChina, .workBuddyInternational:
            let directory = home + (client == .workBuddyChina ? "/.workbuddy" : "/.workbuddy-ai")
            let hidden = directory + "/.mcp.json"
            // The real WorkBuddy client ignores the entire plain file when the hidden file exists.
            // An invalid or dangling high-priority entry must fail visibly, without editing its shadow.
            return entryExists(hidden) ? hidden : directory + "/mcp.json"
        case .codex, .doubaoWork: return nil
        }
    }

    func isInstalled(_ client: AIConnectClient) -> Bool {
        switch client {
        case .claudeDesktop: return app(["Claude"]) || exists("Library/Application Support/Claude")
        case .claudeCode: return exists(".claude.json") || claudeCLI != nil
        case .codex: return app(["Codex"]) || exists(".codex")
        case .antigravity:
            return hasModernAntigravity || app(["Antigravity", "Antigravity IDE"]) || exists(".gemini/antigravity/mcp_config.json")
        case .workBuddyChina: return app(["WorkBuddy"]) || exists(".workbuddy")
        case .workBuddyInternational: return app(["WorkBuddy AI"]) || exists(".workbuddy-ai")
        case .doubaoWork:
            // Either app: Doubao Desktop or Doubao Work, found by bundle id or by name.
            return MCPLocalClient.doubaoBundleIDs.contains { registeredApp($0) != nil }
                || app(["Doubao", "豆包", "DoubaoWork", "Doubao Work", "豆包工作"])
        }
    }

    var claudeCLI: URL? { executable("claude", extra: [home + "/.claude/local/claude"]) }

    private var hasModernAntigravity: Bool {
        if exists(".gemini/config/mcp_config.json") || exists(".gemini/antigravity-cli") || executable("agy") != nil { return true }
        if applications.contains(where: { fm.isExecutableFile(atPath: $0 + "/Antigravity.app/Contents/Helpers/agy") }) { return true }
        guard let gemini = registeredApp("com.google.GeminiMacOS") else { return false }
        return fm.isExecutableFile(atPath: gemini.appendingPathComponent("Contents/Helpers/agy").path)
    }

    private var hasClassicAntigravity: Bool {
        app(["Antigravity IDE"]) || applications.contains {
            fm.fileExists(atPath: $0 + "/Antigravity.app/Contents/Resources/app/product.json")
        }
    }

    private func entryExists(_ path: String) -> Bool {
        // lstat distinguishes a missing file from a dangling symlink or an unreadable directory.
        var info = stat()
        return lstat(path, &info) == 0 || errno != ENOENT
    }

    private func app(_ names: [String]) -> Bool {
        applications.contains { directory in
            names.contains { fm.fileExists(atPath: directory + "/" + $0 + ".app") }
        }
    }

    private func exists(_ relative: String) -> Bool { fm.fileExists(atPath: home + "/" + relative) }

    private func executable(_ name: String, extra: [String] = []) -> URL? {
        let paths = [home + "/.local/bin/" + name] + extra
            + (binaryDirectories + [home + "/.npm-global/bin", home + "/.bun/bin"]).map { $0 + "/" + name }
        return paths.first(where: fm.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }
}
