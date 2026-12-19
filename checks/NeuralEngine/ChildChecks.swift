import Darwin
import Foundation
@testable import SrtFlow

// The children the Neural Engine part starts (`ps`, osascript; NeuralEngineChild): each one ends for certain and whoever waits
// for it goes on within a bound, also when it ignores SIGTERM or when a process it started keeps its output open. Only shells
// this check starts are ever signalled.

/// A child's pid as it printed it, gone (no such process) within a moment.
private func isGone(_ text: String) async -> Bool {
    guard let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 else { return false }
    return await eventually(2) { kill(pid, 0) == -1 && errno == ESRCH }
}

func runChildChecks() async {
    group("child: its own end, its output and its status")
    let said = NeuralEngineChild.run("/bin/sh", ["-c", "echo out; echo err >&2; exit 3"])
    checkEqual(said, .init(status: 3, output: "out\n", error: "err\n"), "a child that ends by itself: its status, its output, its errors")
    checkEqual(NeuralEngineChild.run("/nonexistent/tool", []).status, -1, "one that can't start says so")
    let long = NeuralEngineChild.run("/bin/sh", ["-c", "i=0; while [ $i -lt 4000 ]; do echo 0123456789012345678901234567890123456789; i=$((i+1)); done"],
                                     deadline: 20)
    checkEqual(long.output.utf8.count, 4_000 * 41, "more output than a pipe holds (164 KB) comes through whole, and doesn't block it")

    group("child: a deadline or a request to end it: SIGTERM, then SIGKILL of that child only; its output within a bound")
    var start = ProcessInfo.processInfo.systemUptime
    let polite = NeuralEngineChild.run("/bin/sh", ["-c", "echo $$; exec sleep 30"], deadline: 0.5)
    var took = ProcessInfo.processInfo.systemUptime - start
    check(!polite.finished && took < 2, "past its deadline it is ended, with no status of its own (\(took) s)")
    check(await isGone(polite.output), "and gone")
    start = ProcessInfo.processInfo.systemUptime
    let stubborn = NeuralEngineChild.run("/bin/sh", ["-c", "trap '' TERM; echo $$; exec sleep 30"], deadline: 0.5)
    took = ProcessInfo.processInfo.systemUptime - start
    check(!stubborn.finished && took < 0.5 + 2 * NeuralEngineChild.grace + 1, "one that ignores SIGTERM is killed after the grace period (\(took) s)")
    check(await isGone(stubborn.output), "and gone")

    let handle = ChildHandle()
    let asked = Task.detached { NeuralEngineChild.run("/bin/sh", ["-c", "trap '' TERM; echo $$; exec sleep 30"], handle: handle) }
    try? await Task.sleep(for: .milliseconds(400))
    start = ProcessInfo.processInfo.systemUptime
    handle.end()
    check(ProcessInfo.processInfo.systemUptime - start < 0.2, "asking a child to end (Cancel) returns at once")
    let ended = await asked.value
    check(!ended.finished && handle.ended, "the runner comes back without an answer of the child's")
    check(await isGone(ended.output), "and the child is gone, though it ignored SIGTERM")

    // Quitting waits (bounded) until the child is really gone: nothing of SkyCut is there to send the SIGKILL afterwards.
    let quitting = ChildHandle()
    let last = Task.detached { () -> NeuralEngineChild.Ran in
        let ran = NeuralEngineChild.run("/bin/sh", ["-c", "trap '' TERM; echo $$; exec sleep 30"], handle: quitting)
        quitting.finish()
        return ran
    }
    try? await Task.sleep(for: .milliseconds(400))
    start = ProcessInfo.processInfo.systemUptime
    await Task.detached { quitting.end(waiting: NeuralEngineRestart.quitWait) }.value
    took = ProcessInfo.processInfo.systemUptime - start
    check(took >= NeuralEngineChild.grace * 0.8 && took <= NeuralEngineRestart.quitWait + 0.3, "quitting waits for a stubborn child's end, at most 2 s (\(took) s)")
    check(await isGone(await last.value.output), "and by then it is gone")

    // A grandchild keeps the pipes open (as a root script does once its osascript is gone): the output that came, within the bound.
    start = ProcessInfo.processInfo.systemUptime
    let left = NeuralEngineChild.run("/bin/sh", ["-c", "sleep 30 & echo $!; exit 0"])
    took = ProcessInfo.processInfo.systemUptime - start
    check(left.finished && left.status == 0, "a child that ended while a process of its own still holds its output")
    check(took < 2 * NeuralEngineChild.drain + 1, "doesn't hold whoever waits for it (\(took) s)")
    if let pid = pid_t(left.output.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 { kill(pid, SIGTERM) } else {
        check(false, "what it had printed is there (\(left.output))")
    }
}
