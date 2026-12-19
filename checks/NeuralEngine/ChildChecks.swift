import Darwin
import Foundation
@testable import SrtFlow

// The children the Neural Engine part starts (`ps`, osascript; NeuralEngineChild): each one ends for certain and whoever waits
// for it goes on within a bound, also when it ignores SIGTERM or when a process it started keeps its output open. Only shells
// this check starts are ever signalled.

/// A shell that ignores SIGTERM, prints its pid and waits 30 s; `ready` exists once it ignores it.
private func stubborn(_ ready: URL) -> [String] { ["-c", "trap '' TERM; echo $$; : > \"$1\"; exec sleep 30", "sh", ready.path] }

private func marker() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("SkyCut-child-\(UUID().uuidString)") }

private func exists(_ ready: URL) async -> Bool { await eventually(10) { FileManager.default.fileExists(atPath: ready.path) } }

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
    let polite = NeuralEngineChild.run("/bin/sh", ["-c", "echo $$; exec sleep 30"], deadline: 2)
    var took = ProcessInfo.processInfo.systemUptime - start
    check(!polite.finished && took < 10, "past its deadline it is ended, with no status of its own (\(took) s)")
    check(await isGone(polite.output), "and gone")
    let first = marker(), second = marker(), third = marker()
    defer { for ready in [first, second, third] { try? FileManager.default.removeItem(at: ready) } }
    start = ProcessInfo.processInfo.systemUptime
    let ignoring = NeuralEngineChild.run("/bin/sh", stubborn(first), deadline: 2)
    took = ProcessInfo.processInfo.systemUptime - start
    check(FileManager.default.fileExists(atPath: first.path) && !ignoring.finished && took < 2 + 2 * NeuralEngineChild.grace + 6,
          "one that ignores SIGTERM is killed after the grace period (\(took) s)")
    check(await isGone(ignoring.output), "and gone")

    let handle = ChildHandle()
    let asked = Task.detached { NeuralEngineChild.run("/bin/sh", stubborn(second), handle: handle) }
    check(await exists(second), "a child that ignores SIGTERM runs")
    start = ProcessInfo.processInfo.systemUptime
    handle.end()
    check(ProcessInfo.processInfo.systemUptime - start < 0.2, "asking a child to end (Cancel) returns at once")
    let ended = await asked.value
    check(!ended.finished && handle.ended, "the runner comes back without an answer of the child's")
    check(await isGone(ended.output), "and the child is gone, though it ignored SIGTERM")

    let before = ChildHandle()
    before.end()
    let never = NeuralEngineChild.run("/bin/sh", ["-c", "exit 0"], deadline: 20, handle: before)
    check(never.status == -1 && !never.finished, "a child whose end was asked for before its start never starts (\(never))")

    // Quitting waits (bounded) until the child is really gone: nothing of SkyCut is there to send the SIGKILL afterwards.
    let quitting = ChildHandle()
    let last = Task.detached { () -> NeuralEngineChild.Ran in
        return NeuralEngineChild.run("/bin/sh", stubborn(third), handle: quitting)
    }
    check(await exists(third), "another one runs")
    start = ProcessInfo.processInfo.systemUptime
    await Task.detached { quitting.endForQuitting() }.value
    took = ProcessInfo.processInfo.systemUptime - start
    check(took >= NeuralEngineChild.grace * 0.8 && took <= 2 * NeuralEngineChild.grace + 0.3, "quitting waits for a stubborn child's end, at most 2 s (\(took) s)")
    check(await isGone(await last.value.output), "and by then it is gone")

    // A grandchild keeps the pipes open (as a root script does once its osascript is gone): the output that came, within the bound.
    // The bound is one for both pipes: the shortest of three runs, so that a Mac slow to start a shell once doesn't count.
    var shortest = Double.infinity
    for _ in 0 ..< 3 {
        start = ProcessInfo.processInfo.systemUptime
        let left = NeuralEngineChild.run("/bin/sh", ["-c", "sleep 30 & echo $!; exit 0"])
        shortest = min(shortest, ProcessInfo.processInfo.systemUptime - start)
        check(left.finished && left.status == 0 && !left.whole, "a child that ended while a process of its own still holds its output: not the whole of it")
        if let pid = pid_t(left.output.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 { kill(pid, SIGTERM) } else {
            check(false, "what it had printed is there (\(left.output))")
        }
    }
    check(shortest < NeuralEngineChild.drain + 0.8, "doesn't hold whoever waits for it longer than that bound (\(shortest) s, not its 30)")
}
