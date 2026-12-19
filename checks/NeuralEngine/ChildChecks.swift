import Darwin
import Foundation
@testable import SrtFlow

// The children the Neural Engine part starts (`ps`; NeuralEngineChild): each one ends for certain and whoever waits for it goes on
// within a bound, also when it ignores SIGTERM, when macOS never tells of its end, or when a process it started keeps its output
// open. Only shells this check starts are ever signalled.

/// A shell that ignores SIGTERM, prints its pid and waits 30 s; `ready` exists once it ignores it.
private func stubborn(_ ready: URL) -> [String] { ["-c", "trap '' TERM; echo $$; : > \"$1\"; exec sleep 30", "sh", ready.path] }

/// A child whose end macOS is slow to tell of (`endsAfter` seconds after the SIGKILL; nil: never): a harmless `sleep` of this check
/// stands behind it, so its pid is real and the SIGKILL ends only that.
private final class SlowProcess: Process, @unchecked Sendable {
    private let real = Process(), lock = NSLock()
    private let endsAfter: Double?
    private var told: (@Sendable (Process) -> Void)?
    private var isOver = false

    init(endsAfter: Double?) {
        self.endsAfter = endsAfter
        super.init()
    }

    var hasEnded: Bool { lock.withLock { isOver } }
    override var terminationHandler: (@Sendable (Process) -> Void)? {
        get { lock.withLock { told } }
        set { lock.withLock { told = newValue } }
    }
    override var processIdentifier: Int32 { real.processIdentifier }
    override var isRunning: Bool { !hasEnded && real.processIdentifier > 0 }
    override func terminate() {}   // SIGTERM doesn't end it

    override func run() throws {
        real.executableURL = URL(fileURLWithPath: "/bin/sleep")
        real.arguments = ["30"]
        real.terminationHandler = { [self] _ in
            guard let endsAfter else { return }
            DispatchQueue.global().asyncAfter(deadline: .now() + endsAfter) { [self] in
                let told = lock.withLock { () -> (@Sendable (Process) -> Void)? in
                    isOver = true
                    return self.told
                }
                told?(self)
            }
        }
        try real.run()
    }
}

/// A child's pid as it printed it, gone (no such process) within a moment.
private func isGone(_ text: String) async -> Bool {
    guard let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 else { return false }
    return await eventually(2) { kill(pid, 0) == -1 && errno == ESRCH }
}

func runChildChecks() async {
    group("child: its own end, its output and its status")
    let said = NeuralEngineChild.run("/bin/sh", ["-c", "echo out; echo err >&2; exit 3"])
    checkEqual(said, .init(status: 3, output: "out\n", error: "err\n"), "a child that ends by itself: its status, its output, its errors")
    let never = NeuralEngineChild.run("/nonexistent/tool", [])
    check(never.status == -1 && !never.finished && !never.whole && !never.error.isEmpty, "one that can't start says so (\(never))")
    let long = NeuralEngineChild.run("/bin/sh", ["-c", "i=0; while [ $i -lt 4000 ]; do echo 0123456789012345678901234567890123456789; i=$((i+1)); done"],
                                     deadline: 20)
    checkEqual(long.output.utf8.count, 4_000 * 41, "more output than a pipe holds (164 KB) comes through whole, and doesn't block it")

    group("child: past its deadline SIGTERM, then SIGKILL of that child only; its output within a bound")
    var start = ProcessInfo.processInfo.systemUptime
    let polite = NeuralEngineChild.run("/bin/sh", ["-c", "echo $$; exec sleep 30"], deadline: 2)
    var took = ProcessInfo.processInfo.systemUptime - start
    check(!polite.finished && took < 10, "past its deadline it is ended, with no status of its own (\(took) s)")
    check(await isGone(polite.output), "and gone")
    let ready = FileManager.default.temporaryDirectory.appendingPathComponent("SkyCut-child-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: ready) }
    start = ProcessInfo.processInfo.systemUptime
    let ignoring = NeuralEngineChild.run("/bin/sh", stubborn(ready), deadline: 2)
    took = ProcessInfo.processInfo.systemUptime - start
    check(FileManager.default.fileExists(atPath: ready.path) && !ignoring.finished && took < 2 + 2 * NeuralEngineChild.grace + 6,
          "one that ignores SIGTERM is killed after the grace period (\(took) s)")
    check(await isGone(ignoring.output), "and gone")

    // macOS tells of its end only a while after the SIGKILL, or never: waited for within the bound, and said as it is.
    for (endsAfter, known) in [(0.3, true), (nil, false)] as [(Double?, Bool)] {
        let slow = SlowProcess(endsAfter: endsAfter), gone = DispatchSemaphore(value: 0)
        slow.terminationHandler = { _ in gone.signal() }
        do { try slow.run() } catch { check(false, "a harmless child started: \(error)") }
        start = ProcessInfo.processInfo.systemUptime
        let ended = NeuralEngineChild.stop(slow, gone)
        took = ProcessInfo.processInfo.systemUptime - start
        check(ended == known && took >= NeuralEngineChild.grace * 0.8 && took < 2 * NeuralEngineChild.grace + 0.5,
              known ? "its end, told of late, is waited for (\(took) s)" : "an end never told of holds nobody longer than that, and isn't called one (\(took) s)")
    }

    // A grandchild keeps the pipes open: the output that came, within the bound. The bound is one for both pipes: the shortest of
    // three runs, so that a Mac slow to start a shell once doesn't count.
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
