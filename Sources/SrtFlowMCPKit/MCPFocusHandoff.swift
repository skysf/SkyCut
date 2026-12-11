import Foundation

// MARK: - set_view focus=true: when macOS keeps the user's app in front, the helper hands SkyCut the front
//
// What: the reason SkyCut answers when macOS kept another app in front, whether a set_view answer asks the helper
// (skycut-mcp) for the hand-off, and which `open` runs it. Pure values shared by the App, the helper and the checks.
// Not: how SkyCut brings a window forward and checks it (AIProjectFocus in the App); running `open` (ActivationHandoff in
// the helper).
//
// Why (docs/architecture/open-projects.md, "Focus"): since macOS 14 activation is cooperative. An app's own request
// (NSApp.activate()) is only a request, and only the active app can hand the front over ("Passing control from one app to
// another with cooperative activation", Apple's AppKit documentation; NSWorkspace does it when it opens an app). While the
// user types in their AI app, SkyCut's own request is usually declined. The helper is a command-line tool the AI app
// started, and macOS treats the app the user is in as responsible for the tools it runs (Apple DTS, developer forums
// thread 807805: Terminal "should be the responsible code for any command-line tools that you run"), so Launch Services
// opening SkyCut from the helper is that app handing the front over, the way `open` from Terminal does.

public enum MCPFocusHandoff {
    /// set_view focus=true's `reason` when SkyCut is not the active app after asking for the front.
    public static let anotherAppInFront = "another_app_in_front"

    /// This answer asks for the hand-off: set_view with focus=true, answered (not an error) with focused false and reason
    /// another_app_in_front. Every text item is read: a note (SkyCut was just started, a recording stopped) can come first.
    public static func wants(tool: String, arguments: JSONValue, result: JSONValue) -> Bool {
        guard tool == MCPToolName.setView.rawValue, arguments["focus"]?.flagValue == true,
              result["isError"]?.boolValue != true, let content = result["content"]?.arrayValue else { return false }
        return content.contains { item in
            guard let text = item["text"]?.stringValue, let payload = try? JSONValue.decode(Data(text.utf8)) else { return false }
            return payload["focused"]?.boolValue == false && payload["reason"]?.stringValue == anotherAppInFront
        }
    }

    /// The `open` that runs the hand-off, or nil when there must be none. A test's fake (`SRTFLOW_MCP_OPEN`) wins;
    /// otherwise `/usr/bin/open`, only for a helper inside SkyCut's bundle that talks to that SkyCut. Never for a test App
    /// behind `SRTFLOW_MCP_SOCKET` without a fake: Launch Services would bring forward (or start) the installed SkyCut.
    public static func openTool(insideApp: Bool, environment: [String: String]) -> String? {
        if let fake = environment["SRTFLOW_MCP_OPEN"], !fake.isEmpty { return fake }
        guard insideApp, environment["SRTFLOW_MCP_SOCKET"] == nil else { return nil }
        return "/usr/bin/open"
    }
}
