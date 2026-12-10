import Foundation
import SrtFlowMCPKit

// MARK: - The helper's half of set_view focus=true: ask Launch Services to bring SkyCut forward
//
// What: runs `open -b <SkyCut's bundle id>` once, as the command-line tool the user's AI app started, after SkyCut answered
// another_app_in_front (MCPFocusHandoff says why that hands the front over and when there must be no hand-off).
// Not: deciding whether to hand off (MCPFocusHandoff.wants); bringing the window forward and checking it (SkyCut, on the
// call AppConnection sends again right after this).

struct ActivationHandoff {
    /// `/usr/bin/open`, or a test's fake (MCPFocusHandoff.openTool).
    let open: String
    let bundleIdentifier: String

    /// `open` is given this long: on macOS 26 command-line activation has been seen not to return (Apple developer forums
    /// thread 807805). Past it the helper stops waiting and lets SkyCut check what happened.
    static let timeout: TimeInterval = 5

    /// The running SkyCut by its bundle id: a path (`-a`) could start a second copy of the app. No `-g`: bringing SkyCut
    /// forward is the point. Returns false only when `open` could not be started (nothing to check again then).
    func bringForward() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: open)
        process.arguments = ["-b", bundleIdentifier]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return false
        }
        if finished.wait(timeout: .now() + Self.timeout) == .timedOut { process.terminate() }
        return true
    }
}
