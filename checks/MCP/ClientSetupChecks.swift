import Foundation
import SrtFlowMCPKit

// Checks the edition-specific paths and the names that can verify a manual connector.
func pairedClientChecks() {
    checkEqual(AIConnectClient.allCases, [.claudeDesktop, .claudeCode, .codex, .antigravity,
        .workBuddyChina, .workBuddyInternational, .doubao, .doubaoWork], "Connect AI pairs are stable")
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("skycut-client-" + UUID().uuidString)
    defer { try? fm.removeItem(at: home) }
    let locations = AIClientLocations(home: home.path)
    let china = home.appendingPathComponent(".workbuddy")
    let international = home.appendingPathComponent(".workbuddy-ai")
    do {
        try fm.createDirectory(at: china, withIntermediateDirectories: true)
        try fm.createDirectory(at: international, withIntermediateDirectories: true)
        let hidden = international.appendingPathComponent(".mcp.json")
        try Data("{}".utf8).write(to: hidden)
        checkEqual(locations.jsonConfig(.workBuddyChina), china.appendingPathComponent("mcp.json").path, "China uses its own profile")
        checkEqual(locations.jsonConfig(.workBuddyInternational), hidden.path, "the international profile uses its existing hidden config")
        checkEqual(locations.jsonConfig(.antigravity), home.appendingPathComponent(".gemini/config/mcp_config.json").path, "Antigravity uses the shared user config")
        check(locations.jsonConfig(.doubao) == nil && locations.jsonConfig(.doubaoWork) == nil, "manual editions never supply a writable path")
        checkEqual(AIConnectClient.manualClient(named: "Doubao Work"), .doubaoWork, "Work verifies independently")
        checkEqual(AIConnectClient.manualClient(named: "Doubao"), .doubao, "Desktop verifies independently")
        check(AIConnectClient.manualClient(named: "generic-mcp-client") == nil, "unknown client identity cannot verify either edition")
        let worker = URL(fileURLWithPath: "/Applications/Renamed.app/Contents/Helpers/Browser.app/Contents/XPCServices/McpService.xpc/Contents/Helpers/McpHelperWorker")
        for (identifier, edition) in [("com.work.pc.doubao", AIConnectClient.doubaoWork), ("com.bot.pc.doubao", .doubao)] {
            let name = MCPLocalClient.doubaoName(containing: worker) { $0.lastPathComponent == "Renamed.app" ? identifier : nil }
            checkEqual(AIConnectClient.manualClient(named: name), edition, "a nested native connector identifies the correct outer app")
        }
        check(MCPLocalClient.doubaoName(containing: worker, bundleID: { _ in nil }) == nil, "unrecognized parents keep their MCP clientInfo")
    } catch { check(false, "could not prepare isolated client profiles: \(error)") }
}
