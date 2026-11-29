import Foundation

// The order is the four pairs in Connect AI. Each case has its own settings and status.
enum AIConnectClient: String, CaseIterable, Identifiable {
    case claudeDesktop, claudeCode, codex, antigravity, workBuddyChina, workBuddyInternational, doubao, doubaoWork

    var id: String { rawValue }

    var title: String {
        switch self {
        case .claudeDesktop: return "Claude Desktop"
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .workBuddyChina: return "WorkBuddy China"
        case .workBuddyInternational: return "WorkBuddy International"
        case .doubao: return "Doubao Desktop"
        case .doubaoWork: return "Doubao Work"
        }
    }

    var iconName: String {
        switch self {
        case .claudeDesktop, .claudeCode: return "claude"
        case .codex: return "codex"
        case .antigravity: return "antigravity"
        case .workBuddyChina, .workBuddyInternational: return "workbuddy"
        case .doubao, .doubaoWork: return "doubao"
        }
    }

    var needsManualSetup: Bool { self == .doubao || self == .doubaoWork }

    // Only an unambiguous clientInfo name on a successful read identifies a manual edition.
    static func manualClient(named name: String?) -> Self? {
        switch name?.lowercased().filter({ $0.isLetter || $0.isNumber }) {
        case "doubao", "doubaodesktop", "豆包", "豆包电脑版": return .doubao
        case "doubaowork", "豆包工作": return .doubaoWork
        default: return nil
        }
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
            if entryExists(classic) || exists(".gemini/antigravity") || hasClassicAntigravity { return classic }
            return current
        case .workBuddyChina, .workBuddyInternational:
            let directory = home + (client == .workBuddyChina ? "/.workbuddy" : "/.workbuddy-ai")
            let hidden = directory + "/.mcp.json"
            // The real WorkBuddy client ignores the entire plain file when the hidden file exists.
            // An invalid or dangling high-priority entry must fail visibly, without editing its shadow.
            return entryExists(hidden) ? hidden : directory + "/mcp.json"
        case .codex, .doubao, .doubaoWork: return nil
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
        case .doubao: return registeredApp("com.bot.pc.doubao") != nil || app(["Doubao", "豆包"])
        case .doubaoWork: return registeredApp("com.work.pc.doubao") != nil || app(["DoubaoWork", "Doubao Work", "豆包工作"])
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
