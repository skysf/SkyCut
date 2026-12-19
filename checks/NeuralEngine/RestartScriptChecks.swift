import Foundation
@testable import SrtFlow

// The restart's script (plan 8.1): what it is, how it is called in SkyCut's own process, and that the root script in it fails closed.
// Nothing here asks for an administrator's rights: the real script is only read and compiled, never run; what runs is harmless scripts,
// called by the same code (NeuralEngineRestart.callForChecks), the first of them the real one's own text with the root script's place
// taken by one that prints what it was given, and with the rights and the prompt taken out. The root script itself runs only as this
// user, against this check's own process, a pid that doesn't exist, text that is no pid, and launchd, where it must end before its
// kill (uid, start line, executable); even past its checks its kill would be the user's, refused by macOS for launchd.

func runRestartScriptChecks() {
    textChecks()
    valueChecks()
    environmentChecks()
    rootScriptChecks()
}

/// A text as an AppleScript literal has it.
private func quoted(_ text: String) -> String { text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }

private func textChecks() {
    group("restart: the script is a constant")
    checkEqual(NeuralEngineRestart.appleScript.components(separatedBy: "\n"), [
        "on stopservice(thePID, theStart, thePrompt)",
        "do shell script \"exec /usr/bin/env -i /bin/sh -c \" & quoted form of \"\(quoted(NeuralEngineRestart.rootScript))\" & \" sh \" & quoted form of thePID"
            + " & \" \" & quoted form of theStart with prompt thePrompt with administrator privileges",
        "end stopservice",
    ], "the AppleScript: one command, its values quoted, SkyCut's prompt, in a shell with an empty environment")
    // Compiled, never run: a mistake in it would make every restart fail.
    let compiled = FileManager.default.temporaryDirectory.appendingPathComponent("SkyCut-restart-\(UUID().uuidString).scpt")
    defer { try? FileManager.default.removeItem(at: compiled) }
    let lines = NeuralEngineRestart.appleScript.components(separatedBy: "\n").flatMap { ["-e", $0] }
    let compile = NeuralEngineChild.run("/usr/bin/osacompile", ["-o", compiled.path] + lines, deadline: 60)
    check(compile.finished && compile.status == 0, "it compiles (\(compile.status) \(compile.error))")

    let root = NeuralEngineRestart.rootScript
    for part in ["/bin/ps -o uid=", "/bin/ps -o lstart=", "/usr/sbin/lsof -a -p \"$pid\" -d txt -Fn", "|| exit 65", "|| exit 66",
                 "'\(NeuralEngineService.path)'", "export LC_ALL=C TZ=UTC"] {
        check(root.contains(part), "the root script has \(part)")
    }
    check(root.hasSuffix("[ \"$exe\" = '\(NeuralEngineService.path)' ] || exit 66; same || exit 65; /bin/kill -9 \"$pid\" || exit 67"),
          "its last step before the kill is the start line again, in the same shell")
    let commands = root.components(separatedBy: CharacterSet(charactersIn: ";|$(")).map { $0.trimmingCharacters(in: .whitespaces) }
    for bare in ["ps ", "kill ", "lsof ", "sed ", "tr ", "head "] {
        check(!commands.contains { $0.hasPrefix(bare) }, "every command in the root script has an absolute path (no bare \(bare))")
    }
}

/// The real script's text, harmless: it prints its three values in hex, a line each.
private let harmless: String = {
    let echo = #"[ "$#" = 3 ] || exit 9; for word in "$@"; do printf '%s' "$word" | /usr/bin/od -An -v -tx1 | /usr/bin/tr -d ' \n'; echo; done"#
    return NeuralEngineRestart.appleScript.replacingOccurrences(of: quoted(NeuralEngineRestart.rootScript), with: quoted(echo))
        .replacingOccurrences(of: " with prompt thePrompt with administrator privileges", with: " & \" \" & quoted form of thePrompt")
}()

private func hex(_ text: String) -> String { text.utf8.map { String(format: "%02x", $0) }.joined() }

/// What the harmless script printed (AppleScript ends lines with CR).
private func printed(_ answer: NeuralEngineRestart.Answer) -> [String] {
    answer.done ? answer.text.components(separatedBy: CharacterSet(charactersIn: "\r\n")) : ["failed: \(answer.number ?? 0) \(answer.text)"]
}

private func valueChecks() {
    group("restart: called in this process with its values as values, whatever they are; its errors by their numbers")
    check(harmless.contains("exec /usr/bin/env -i /bin/sh -c") && !harmless.contains("administrator") && !harmless.contains("/bin/kill"),
          "the harmless copy is the real text without its rights and its root script")
    let mark = FileManager.default.temporaryDirectory.appendingPathComponent("SkyCut-restart-mark-\(UUID().uuidString)").path
    defer { try? FileManager.default.removeItem(atPath: mark) }
    let touch = "/usr/bin/touch \(mark)"
    for value in ["4242", "", " ", "-n", "%s%n", "\\", "\\\"", "'", "'\\''", "a\nb\r\nc\td", "神经网络引擎 “’” 🧠", "end stopservice",
                  "$(\(touch))", "`\(touch)`", "; \(touch) #", "'; \(touch); '", "\"; \(touch); \"",
                  "\" & (do shell script \"\(touch)\") & \"", "\"\ndo shell script \"\(touch)\"\n\""] {
        checkEqual(printed(NeuralEngineRestart.callForChecks(harmless, [value, value, value])), [hex(value), hex(value), hex(value)],
                   "\(value.debugDescription) as the pid, the start line and the prompt")
    }
    check(!FileManager.default.fileExists(atPath: mark), "and none of them ran anything")

    // On a thread of its own while the main one is stuck: the answer comes all the same (a command macOS ran on the main thread would
    // freeze SkyCut for as long as the dialog is up).
    final class Came: @unchecked Sendable { var answer: NeuralEngineRestart.Answer?; let signal = DispatchSemaphore(value: 0) }
    let came = Came()
    Thread {
        came.answer = NeuralEngineRestart.callForChecks(harmless, ["4242", "a", "b"])
        came.signal.signal()
    }.start()
    check(Thread.isMainThread && came.signal.wait(timeout: .now() + 30) == .success, "called off the main thread, it answers though the main thread does nothing")
    checkEqual(came.answer.map(printed) ?? [], ["4242", "a", "b"].map(hex), "and as it does there")

    func script(_ command: String) -> String { "on stopservice(thePID, theStart, thePrompt)\n\(command)\nend stopservice" }
    for (command, number, outcome) in [("do shell script \"exit 65\"", 65, NeuralEngineStatusReport.Restart.targetGone),
                                       ("do shell script \"exit 66\"", 66, .notVerified), ("do shell script \"exit 67\"", 67, .failed),
                                       ("error number -128", -128, .cancelled), ("do shell script \"exit 1\"", 1, .cannotTell)] {
        let answer = NeuralEngineRestart.callForChecks(script(command), ["1", "2", "3"])
        check(!answer.done && answer.number == number && !answer.text.isEmpty, "\(command): its number and text come back (\(answer))")
        checkEqual(NeuralEngineRestart.outcome(answer).0, outcome, "\(command): the outcome")
    }
    check(NeuralEngineRestart.callForChecks(script("do shell script \"exit 0\""), ["1", "2", "3"]).done, "a command that ends well")
    let broken = NeuralEngineRestart.callForChecks("on stopservice(", [])
    check(!broken.done && broken.number != nil, "a script that can't be compiled is an error like the others (\(broken))")
}

/// A plain shell reads its options, and functions to use in the place of commands, from the environment it is started with, and macOS
/// starts the script's with SkyCut's own. As root it is expected to ignore them (bash's privileged mode: neural-engine.md item 9);
/// these scripts run as this user, in a plain one, so this pins that the script is safe without relying on that: nothing set there
/// (by any program of this user) makes it run anything else.
private func environmentChecks() {
    group("restart: nothing in SkyCut's environment makes the script run anything else")
    let mark = FileManager.default.temporaryDirectory.appendingPathComponent("SkyCut-restart-mark-\(UUID().uuidString)").path
    defer { try? FileManager.default.removeItem(atPath: mark) }
    func marked() -> Bool { (try? FileManager.default.removeItem(atPath: mark)) != nil }
    let trace = ["SHELLOPTS": "xtrace", "PS4": "$(/usr/bin/touch '\(mark)')"]
    var functions: [String: String] = [:]
    for name in ["[", "exec", "env", "printf", "echo", "export", "exit", "same"] {
        for form in ["BASH_FUNC_\(name)%%", "BASH_FUNC_\(name)()"] { functions[form] = "() { /usr/bin/touch '\(mark)'; }" }
    }
    for (name, planted) in [("a trace", trace), ("functions", functions)] {
        _ = NeuralEngineChild.run("/bin/sh", ["-c", "[ a = a ]"], environment: planted, deadline: 20)
        check(marked(), "\(name) planted there do take over a plain shell (so this check can tell)")
        planted.forEach { setenv($0, $1, 1) }
        let answer = NeuralEngineRestart.callForChecks(harmless, ["4242", "a", "b"])
        planted.keys.forEach { unsetenv($0) }
        checkEqual(printed(answer), ["4242", "a", "b"].map(hex), "\(name): the script runs as it is")
        check(!marked(), "\(name): and nothing else runs")
    }
}

private func rootScriptChecks() {
    group("restart: the root script fails closed as the user (never reaching its kill)")
    check(getuid() != 0, "these run as the user, never as root")
    func start(_ pid: pid_t) -> String {
        NeuralEngineService.run("/bin/ps", ["-o", "lstart=", "-p", String(pid)])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    /// As the script starts it: with nothing in its environment.
    func runRoot(_ pid: String, _ start: String) -> Int32 {
        NeuralEngineChild.run("/usr/bin/env", ["-i", "/bin/sh", "-c", NeuralEngineRestart.rootScript, "sh", pid, start], deadline: 60).status
    }
    checkEqual(runRoot(String(getpid()), start(getpid())), 65, "this check's own process is not root: 65, nothing signalled")
    checkEqual(runRoot("999999", "Sat Dec 20 01:02:03 2025"), 65, "a pid that doesn't exist: 65")
    checkEqual(runRoot("12abc", "x"), 65, "a pid that isn't a number: 65")
    checkEqual(runRoot("1", start(1) + " "), 65, "root's launchd with another start line: 65")
    checkEqual(runRoot("1", start(1)), 66, "root's launchd with its own start line: its executable isn't the service's, 66")
}
