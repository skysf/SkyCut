import Darwin
import Foundation

// Which local app's own connector service started this helper, read from the helper's parent process. Only Doubao's
// counts: its connector names itself "rmcp" on the wire, so that name never identifies it. The parent must be Doubao's
// MCP worker (`McpHelperWorker`, which runs each custom STDIO connector) inside Doubao Desktop or Doubao Work. A shell,
// an interpreter or any other process does not count, even one inside Doubao's bundle: its agent runs commands under
// AgentInfraService and could start this helper itself. This is a display hint and the only thing that verifies the
// Doubao tile in Connect AI, never an authorization (docs/architecture/ai-control-mcp.md section 6).
public enum MCPLocalClient {
    /// Doubao's MCP worker: McpService.xpc/Contents/Helpers/McpHelperWorker in both apps (2.38.20, 2.39.17).
    public static let doubaoWorker = "McpHelperWorker"
    /// Doubao Desktop and Doubao Work: one tile in Connect AI.
    public static let doubaoBundleIDs: Set<String> = ["com.bot.pc.doubao", "com.work.pc.doubao"]
    /// The client name shown for either app (the tile's name, 「豆包工作」).
    public static let doubaoName = "Doubao Work"

    /// The bundle identifier of the Doubao app whose MCP worker started this helper, or nil.
    public static let doubaoHost: String? = {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(getppid(), &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return doubaoHost(parent: URL(fileURLWithPath: String(cString: buffer)))
    }()

    /// `parent` is the parent process's executable. Its name must be Doubao's worker and an enclosing app must be Doubao.
    public static func doubaoHost(parent: URL, bundleID: (URL) -> String? = { Bundle(url: $0)?.bundleIdentifier }) -> String? {
        guard parent.lastPathComponent == doubaoWorker else { return nil }
        var directory = parent.deletingLastPathComponent()
        while !directory.path.isEmpty, directory.path != "/" {
            if directory.pathExtension == "app", let id = bundleID(directory), doubaoBundleIDs.contains(id) { return id }
            directory.deleteLastPathComponent()
        }
        return nil
    }
}
