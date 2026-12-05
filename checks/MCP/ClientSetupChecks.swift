import Foundation
import SrtFlowMCPKit

// Checks the edition-specific paths, Doubao Work's single tile and what can verify it.
func pairedClientChecks() {
    checkEqual(AIConnectClient.allCases, [.claudeDesktop, .claudeCode, .codex, .antigravity,
        .workBuddyChina, .workBuddyInternational, .doubaoWork], "Connect AI: three pairs, then Doubao Work alone")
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
                                      registeredApp: { $0 == "com.google.GeminiMacOS" ? renamed : nil })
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
        try doubaoTileChecks(home: home, apps: apps)
    } catch { check(false, "could not prepare isolated client profiles: \(error)") }
    doubaoVerificationChecks()
}

// Doubao Work is one tile for both Doubao apps, found by bundle id or by name; it never has a writable path.
private func doubaoTileChecks(home: URL, apps: URL) throws {
    let fm = FileManager.default
    let none = AIClientLocations(home: home.path, applications: [apps.path], binaryDirectories: [])
    check(!none.isInstalled(.doubaoWork), "no Doubao app, no Doubao Work tile")
    check(none.jsonConfig(.doubaoWork) == nil, "Doubao Work never supplies a writable path")
    for id in ["com.bot.pc.doubao", "com.work.pc.doubao"] {
        let registered = AIClientLocations(home: home.path, applications: [apps.path], binaryDirectories: [],
                                           registeredApp: { $0 == id ? apps.appendingPathComponent("Renamed.app") : nil })
        check(registered.isInstalled(.doubaoWork), "\(id) alone, renamed, shows the Doubao Work tile")
    }
    for name in ["Doubao", "豆包", "DoubaoWork", "Doubao Work", "豆包工作"] {
        let app = apps.appendingPathComponent(name + ".app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        check(none.isInstalled(.doubaoWork), "\(name).app alone shows the Doubao Work tile")
        try fm.removeItem(at: app)
    }
}

// Only Doubao's own connector service verifies the tile: the helper's parent must be Doubao's MCP worker inside either
// app (seen on 2.38.20 and 2.39.17), and a read verifies only through that attestation, never the client's own name
// (docs/bugfixes/2026-12-05-doubao-verified-without-its-connector.md).
private func doubaoVerificationChecks() {
    let bundles = ["Doubao.app": "com.bot.pc.doubao", "DoubaoWork.app": "com.work.pc.doubao",
                   "Doubao Browser.app": "com.bot.pc.doubao.browser", "DoubaoWork Browser.app": "com.work.pc.doubao.browser",
                   "Other.app": "com.example.other"]
    let ids: (URL) -> String? = { bundles[$0.lastPathComponent] }
    let desktop = "/Applications/Doubao.app/Contents/Helpers/Doubao Browser.app/Contents"
    let work = "/Applications/DoubaoWork.app/Contents/Helpers/DoubaoWork Browser.app/Contents"
    for (root, id) in [(desktop, "com.bot.pc.doubao"), (work, "com.work.pc.doubao")] {
        let worker = URL(fileURLWithPath: root + "/XPCServices/McpService.xpc/Contents/Helpers/McpHelperWorker")
        checkEqual(MCPLocalClient.doubaoHost(parent: worker, bundleID: ids), id, "Doubao's MCP worker in \(id) attests its connector")
    }
    // Doubao's agent runs commands under AgentInfraService and its file tools under file_utils_host, both inside the
    // bundle; a shell or an interpreter may sit in between. None of them is Doubao's connector.
    let others = [desktop + "/XPCServices/AgentInfraService.xpc/Contents/MacOS/AgentInfraService",
                  work + "/XPCServices/AgentInfraService.xpc/Contents/MacOS/AgentInfraService",
                  desktop + "/Frameworks/Doubao Browser Framework.framework/Versions/147.0.7727.149/Libraries/file_utils_host",
                  desktop + "/MacOS/Doubao Browser", "/Applications/Doubao.app/Contents/MacOS/Doubao",
                  desktop + "/XPCServices/McpService.xpc/Contents/MacOS/McpService",
                  "/bin/bash", "/bin/zsh", "/bin/sh", "/usr/bin/python3", "/opt/homebrew/bin/node",
                  "/Users/someone/Library/Application Support/Doubao/sandbox_runtime/bases/9867/bin/node",
                  "/Applications/Other.app/Contents/Helpers/McpHelperWorker", "/tmp/McpHelperWorker"]
    for parent in others {
        check(MCPLocalClient.doubaoHost(parent: URL(fileURLWithPath: parent), bundleID: ids) == nil, "not Doubao's connector: \(parent)")
    }
    // The router's rule: only get_status, only when it succeeded, only through an attested Doubao app.
    for host in ["com.bot.pc.doubao", "com.work.pc.doubao"] {
        checkEqual(AIConnectClient.verifiedClient(tool: .getStatus, failed: false, host: host), .doubaoWork, "a read through \(host)'s connector verifies")
        check(AIConnectClient.verifiedClient(tool: .getStatus, failed: true, host: host) == nil, "a failed read verifies nothing")
        check(AIConnectClient.verifiedClient(tool: .getTimeline, failed: false, host: host) == nil, "only get_status verifies")
    }
    // Names a client may give itself (the incident's agent, Doubao's own "rmcp") are never an attestation.
    for name in [nil, "doubao", "Doubao", "Doubao Desktop", "Doubao Work", "doubao-work", "豆包", "豆包工作", "豆包电脑版", "rmcp",
                 "com.bot.pc.doubao.browser", "com.bot.pc.doubao.browser.mcp"] as [String?] {
        check(AIConnectClient.verifiedClient(tool: .getStatus, failed: false, host: name) == nil, "\(name ?? "no host") does not verify")
    }
    // The helper's real host reaches the App: through the session stamp and the bridge's encode / decode, still verifying.
    let attested = MCPBridge.Request(tool: MCPToolName.getStatus.rawValue, arguments: [:], client: MCPLocalClient.doubaoName,
                                     host: "com.bot.pc.doubao")
    let stamped = MCPSessionProject().stamp(attested)
    checkEqual(stamped.host, "com.bot.pc.doubao", "the session stamp keeps the helper's Doubao host")
    if let data = try? JSONEncoder().encode(stamped), let arrived = try? JSONDecoder().decode(MCPBridge.Request.self, from: data) {
        checkEqual(arrived.host, "com.bot.pc.doubao", "the Doubao host crosses the bridge's encode / decode")
        checkEqual(AIConnectClient.verifiedClient(tool: MCPToolName(rawValue: arrived.tool) ?? .skycutGuide, failed: false,
                                                  host: arrived.host), .doubaoWork, "the get_status that arrives verifies Doubao Work")
    } else {
        check(false, "a stamped request with a host encodes and decodes")
    }
    // Doubao splits 「命令」 at spaces and reads double quotes: the Beta's path goes in quotes, a plain one as it is.
    let release = "/Applications/SkyCut.app/Contents/Helpers/skycut-mcp"
    checkEqual(AIConnectClient.doubaoCommand(helper: release), release, "a plain helper path is copied as it is")
    checkEqual(AIConnectClient.doubaoCommand(helper: "/Applications/SkyCut Beta.app/Contents/Helpers/skycut-mcp"),
               "\"/Applications/SkyCut Beta.app/Contents/Helpers/skycut-mcp\"", "the Beta's path with its space is quoted")
    checkEqual(AIConnectClient.doubaoCommand(helper: "/Users/a/下载/SkyCut.app/Contents/Helpers/skycut-mcp"),
               "\"/Users/a/下载/SkyCut.app/Contents/Helpers/skycut-mcp\"", "a path with other than plain ASCII characters is quoted")
    checkEqual(AIConnectClient.doubaoCommand(helper: #"/tmp/a"b\c$d`e/skycut-mcp"#), #""/tmp/a\"b\\c\$d\`e/skycut-mcp""#,
               "quotes, backslashes, dollars and backticks are escaped inside the quotes")
}
