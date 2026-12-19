import Darwin
import Foundation

// MARK: - macOS's compile service for the Neural Engine, found and read as the user (Neural Engine plan sections 3.6, 6.1)
//
// What it covers: the service's path (defined only here), finding its running instance (every pid's path, then the kernel's
// record of it: run by root, and when it started, so a reused pid is another instance), and reading its CPU time through
// `/bin/ps` (setuid; the same-user rule refuses `proc_pid_rusage` on a root process), a child with a deadline
// (NeuralEngineChild). Each call blocks for a few milliseconds: never on the main actor (NeuralEngineMonitor reads on a utility
// queue, NeuralWork on its own threads).
// The instance lookup is remembered for a few seconds, so a 24-frame look doesn't scan every pid 24 times; every fresh scan (a
// reading, the click on Restart…) replaces it, and a confirmed stop drops it. It is the only copy of an instance outside the
// ledger (NeuralEngineState), which tells an old one apart.
// A look-up that failed (Unreadable) or an output that came in part says nothing, above all not that a process is gone; and a scan
// that no longer finds the last instance says so only once the kernel has said it of that very instance.
// What it doesn't: deciding busy or stuck (NeuralEngineState), when to read (NeuralEngineMonitor), stopping anything (only
// NeuralEngineRestart, and only on the person's click).

enum NeuralEngineService {
    /// The compile service's executable (an XPC service of aned, run by root on demand).
    static let path = "/System/Library/PrivateFrameworks/AppleNeuralEngine.framework/XPCServices/ANECompilerService.xpc/Contents/MacOS/ANECompilerService"

    /// How long a found instance (or its absence) is reused before the pids are scanned again.
    static let rememberedFor: Double = 5

    private static let lookup = NeuralEngineLookup(scan: { try scan() })

    /// The kernel gave no answer, or not all of one.
    struct Unreadable: Error {}

    /// The running instance, or none, as of the last few seconds, and when it was looked up. Blocking (about 2 ms for a full scan).
    static func current() -> NeuralEngineLookup.Look { lookup.current() }

    /// The running instance now, remembered for `current()`.
    static func fresh() throws -> NeuralEngineLookup.Look { try lookup.fresh() }

    /// The instance a remembered lookup may name was stopped.
    static func forget() { lookup.forget() }

    /// Every pid's executable path; the first that is the service and run by root, or nil when none is.
    static func scan() throws -> NeuralEngineState.Instance? {
        let room = proc_listallpids(nil, 0)
        guard room > 0 else { throw Unreadable() }
        var pids = [pid_t](repeating: 0, count: Int(room) + 64)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { throw Unreadable() }
        var buffer = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        // A pid without a path just ended, or runs a file since replaced: not the service, whose file is on the sealed system volume.
        for pid in pids.prefix(Int(count)) where pid > 0 {
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0,
                  String(cString: buffer) == path, let instance = try instance(of: pid) else { continue }
            return instance
        }
        // A list with no room to spare may leave some out.
        guard Int(count) < pids.count else { throw Unreadable() }
        return nil
    }

    /// The service's instance with this pid: only when it runs, as root.
    static func instance(of pid: pid_t) throws -> NeuralEngineState.Instance? {
        guard let info = try runningProcess(pid), info.kp_eproc.e_ucred.cr_uid == 0 else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        return NeuralEngineState.Instance(pid: pid, started: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
    }

    /// Whether this very instance still runs; nil when the kernel gave no answer.
    static func isRunning(_ instance: NeuralEngineState.Instance) -> Bool? { try? self.instance(of: instance.pid) == instance }

    /// The kernel's record of a running process; nil when it is gone, and also once it is ending (a killed process stays listed
    /// until its parent has taken note of it).
    static func runningProcess(_ pid: pid_t) throws -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        let status = sysctl(&name, 4, &info, &size, nil, 0)
        return try record(status, size, info, of: pid)
    }

    /// Pure: what the kernel's answer says. A pid that isn't there is a good answer of no bytes; anything short is none.
    static func record(_ status: Int32, _ size: Int, _ info: kinfo_proc, of pid: pid_t) throws -> kinfo_proc? {
        guard status == 0, size == 0 || (size >= MemoryLayout<kinfo_proc>.stride && info.kp_proc.p_pid == pid) else { throw Unreadable() }
        let ending = Int32(info.kp_proc.p_stat) == SZOMB || info.kp_proc.p_flag & P_WEXIT != 0
        return size == 0 || ending ? nil : info
    }

    /// The instance's CPU time in seconds (`ps -o time=`), or nil when it can't be read; nil too once the pid is gone.
    static func cpuSeconds(of instance: NeuralEngineState.Instance) -> Double? {
        guard let output = run("/bin/ps", ["-o", "time=", "-p", String(instance.pid)]) else { return nil }
        // The pid may have been reused between the scan and the read: only the same instance's time counts.
        guard isRunning(instance) == true else { return nil }
        return NeuralEnginePSTime.seconds(output)
    }

    /// When the instance started, as the restart's root-side check reads it again: `LC_ALL=C TZ=UTC ps -o lstart=`, trimmed.
    static func startLine(of instance: NeuralEngineState.Instance) -> String? {
        guard let output = run("/bin/ps", ["-o", "lstart=", "-p", String(instance.pid)]) else { return nil }
        let line = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? nil : line
    }

    /// A short child with a deadline: the whole of its standard output, or nil (it failed, it was ended at its deadline, or only
    /// part of its output came).
    static func run(_ executable: String, _ arguments: [String], deadline: Double = 5) -> String? {
        let ran = NeuralEngineChild.run(executable, arguments, environment: ["LC_ALL": "C", "TZ": "UTC", "PATH": "/usr/bin:/bin"],
                                        deadline: deadline)
        return ran.finished && ran.status == 0 && ran.whole ? ran.output : nil
    }
}

/// A scan's answer, remembered for `NeuralEngineService.rememberedFor` seconds (checks give it a fake scan, look-up and clock).
final class NeuralEngineLookup: @unchecked Sendable {
    /// What ran (nil: none), and when that was looked up (uptime): a later look may find another.
    struct Look: Equatable, Sendable {
        var instance: NeuralEngineState.Instance?
        var at: Double
    }

    private let lock = NSLock()
    private let scan: @Sendable () throws -> NeuralEngineState.Instance?
    private let stillThere: @Sendable (NeuralEngineState.Instance) -> Bool?
    private let clock: @Sendable () -> Double
    private var stored: Look?
    /// What the latest scan found; kept by `forget`.
    private var last: NeuralEngineState.Instance?

    init(scan: @escaping @Sendable () throws -> NeuralEngineState.Instance?,
         stillThere: @escaping @Sendable (NeuralEngineState.Instance) -> Bool? = { NeuralEngineService.isRunning($0) },
         clock: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.scan = scan
        self.stillThere = stillThere
        self.clock = clock
    }

    /// One that failed has no time (−∞): older than anything known, so the ledger keeps what it knew.
    func current() -> Look {
        let now = clock()
        let remembered = lock.withLock { stored.flatMap { now - $0.at < NeuralEngineService.rememberedFor && now >= $0.at ? $0 : nil } }
        return remembered ?? (try? fresh()) ?? Look(instance: nil, at: -.infinity)
    }

    func fresh() throws -> Look {
        let now = clock()
        var found = Look(instance: try scan(), at: now)
        // A scan can miss one, and macOS may run two: the last instance is gone only when the kernel says so of it. While it runs it
        // stays the answer; when it can't be looked up, this look is none.
        if let last = lock.withLock({ last }), found.instance != last {
            guard let runs = stillThere(last) else { throw NeuralEngineService.Unreadable() }
            if runs { found.instance = last }
        }
        // A slower scan that began earlier never replaces a newer one's answer.
        lock.withLock { if now >= (stored?.at ?? now) { (stored, last) = (found, found.instance) } }
        return found
    }

    func forget() { lock.withLock { stored = nil } }
}

/// `ps`'s times as seconds: CPU time (`0:01.58`, `2882:32.40`) and elapsed time (`37:56`, `05:50:02`, `09-05:50:02`), that is
/// `[[dd-]hh:]mm:ss[.cc]` with minutes unbounded when no hours are given. Pure; nil for anything else.
enum NeuralEnginePSTime {
    static func seconds(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var days = 0.0
        var clock = Substring(trimmed)
        if let dash = trimmed.firstIndex(of: "-") {
            let digits = trimmed[..<dash]
            guard !digits.isEmpty, digits.allSatisfy({ ("0"..."9").contains($0) }), let value = Double(digits) else { return nil }
            days = value
            clock = trimmed[trimmed.index(after: dash)...]
        }
        let parts = clock.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var total = 0.0
        for (index, part) in parts.enumerated() {
            let last = index == parts.count - 1
            guard !part.isEmpty, part.allSatisfy({ ("0"..."9").contains($0) || (last && $0 == ".") }),
                  let value = Double(part), value >= 0 else { return nil }
            // Seconds (and minutes under hours) stay under 60; the first field may run on (CPU minutes).
            if index > 0, value >= 60 { return nil }
            total = total * 60 + value
        }
        return days * 86_400 + total
    }
}
