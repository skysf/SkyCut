import Foundation
import SrtFlowMCPKit

// Checks the edition-specific paths and the names that can verify a manual connector.
func pairedClientChecks() {
    checkEqual(AIConnectClient.allCases, [.claudeDesktop, .claudeCode, .codex, .antigravity,
        .workBuddyChina, .workBuddyInternational, .doubao, .doubaoWork], "Connect AI pairs are stable")
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("skycut-client-" + UUID().uuidString)
    defer { try? fm.removeItem(at: home) }
    let apps = home.appendingPathComponent("Applications")
    let locations = AIClientLocations(home: home.path, applications: [apps.path], binaryDirectories: [])
    let china = home.appendingPathComponent(".workbuddy")
    let international = home.appendingPathComponent(".workbuddy-ai")
    do {
        try fm.createDirectory(at: china, withIntermediateDirectories: true)
        try fm.createDirectory(at: international, withIntermediateDirectories: true)
        let hidden = international.appendingPathComponent(".mcp.json")
        try Data("{}".utf8).write(to: hidden)
        try Data("{}".utf8).write(to: international.appendingPathComponent("mcp.json"))
        checkEqual(locations.jsonConfig(.workBuddyChina), china.appendingPathComponent("mcp.json").path, "China uses its own profile")
        checkEqual(locations.jsonConfig(.workBuddyInternational), hidden.path, "the international profile uses its existing hidden config")
        try fm.createDirectory(at: apps.appendingPathComponent("Gemini.app"), withIntermediateDirectories: true)
        check(!locations.isInstalled(.antigravity), "an unrelated Gemini wrapper cannot register Antigravity")
        let renamed = apps.appendingPathComponent("Renamed.app")
        let lookup = AIClientLocations(home: home.path, applications: [apps.path], binaryDirectories: [],
                                      registeredApp: { ["com.google.GeminiMacOS", "com.work.pc.doubao"].contains($0) ? renamed : nil })
        check(lookup.isInstalled(.doubaoWork) && !lookup.isInstalled(.doubao), "renamed Doubao Work resolves independently")
        let agy = renamed.appendingPathComponent("Contents/Helpers/agy")
        try fm.createDirectory(at: agy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: agy)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: agy.path)
        check(lookup.isInstalled(.antigravity), "the registered Gemini app's embedded Antigravity executable is detected")
        let legacy = home.appendingPathComponent(".gemini/antigravity/mcp_config.json")
        let product = apps.appendingPathComponent("Antigravity.app/Contents/Resources/app/product.json")
        try fm.createDirectory(at: product.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: product)
        checkEqual(locations.jsonConfig(.antigravity), legacy.path, "a first-run classic editor uses its own global path")
        let standalone = apps.appendingPathComponent("Antigravity.app/Contents/Helpers/agy")
        try fm.createDirectory(at: standalone.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: agy, to: standalone)
        checkEqual(locations.jsonConfig(.antigravity), home.appendingPathComponent(".gemini/config/mcp_config.json").path,
                   "a standalone modern app with the embedded helper takes precedence over its editor resources")
        try fm.removeItem(at: apps.appendingPathComponent("Antigravity.app"))
        let ide = apps.appendingPathComponent("Antigravity IDE.app")
        try fm.createDirectory(at: ide, withIntermediateDirectories: true)
        checkEqual(locations.jsonConfig(.antigravity), legacy.path, "the first server for a classic-only IDE goes into its own configuration")
        try fm.removeItem(at: ide)
        try fm.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: legacy)
        checkEqual(locations.jsonConfig(.antigravity), legacy.path, "a classic-only installation uses its existing config")
        check(lookup.jsonConfig(.antigravity)?.hasSuffix("/.gemini/config/mcp_config.json") == true, "current Gemini uses the modern shared config")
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
