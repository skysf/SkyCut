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
// What it doesn't: deciding busy or stuck (NeuralEngineState), when to read (NeuralEngineMonitor), stopping anything (only
// NeuralEngineRestart, and only on the person's click).

enum NeuralEngineService {
    /// The compile service's executable (an XPC service of aned, run by root on demand).
    static let path = "/System/Library/PrivateFrameworks/AppleNeuralEngine.framework/XPCServices/ANECompilerService.xpc/Contents/MacOS/ANECompilerService"

    /// How long a found instance (or its absence) is reused before the pids are scanned again.
    static let rememberedFor: Double = 5

    private static let lookup = NeuralEngineLookup(scan: { scan() })

    /// The running instance, or none, as of the last few seconds, and when it was looked up. Blocking (about 2 ms for a full scan).
    static func current() -> NeuralEngineLookup.Look { lookup.current() }

    /// The running instance now, remembered for `current()`.
    static func fresh() -> NeuralEngineLookup.Look { lookup.fresh() }

    /// The instance a remembered lookup may name was stopped.
    static func forget() { lookup.forget() }

    /// Every pid's executable path; the first that is the service and run by root.
    static func scan() -> NeuralEngineState.Instance? {
        let room = proc_listallpids(nil, 0)
        guard room > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(room) + 64)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        for pid in pids.prefix(Int(count)) where pid > 0 {
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0,
                  String(cString: buffer) == path, let instance = instance(of: pid) else { continue }
            return instance
        }
        return nil
    }

    /// The service's instance with this pid: only when it runs, as root.
    static func instance(of pid: pid_t) -> NeuralEngineState.Instance? {
        guard let info = runningProcess(pid), info.kp_eproc.e_ucred.cr_uid == 0 else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        return NeuralEngineState.Instance(pid: pid, started: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
    }

    /// The kernel's record of a running process; nil when it is gone, and also once it is ending (a killed process stays listed
    /// until its parent has taken note of it).
    static func runningProcess(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size >= MemoryLayout<kinfo_proc>.stride, info.kp_proc.p_pid == pid,
              Int32(info.kp_proc.p_stat) != SZOMB, info.kp_proc.p_flag & P_WEXIT == 0 else { return nil }
        return info
    }

    /// The instance's CPU time in seconds (`ps -o time=`), or nil when it can't be read; nil too once the pid is gone.
    static func cpuSeconds(of instance: NeuralEngineState.Instance) -> Double? {
        guard let output = run("/bin/ps", ["-o", "time=", "-p", String(instance.pid)]) else { return nil }
        // The pid may have been reused between the scan and the read: only the same instance's time counts.
        guard self.instance(of: instance.pid) == instance else { return nil }
        return NeuralEnginePSTime.seconds(output)
    }

    /// When the instance started, as the restart's root-side check reads it again: `LC_ALL=C TZ=UTC ps -o lstart=`, trimmed.
    static func startLine(of instance: NeuralEngineState.Instance) -> String? {
        guard let output = run("/bin/ps", ["-o", "lstart=", "-p", String(instance.pid)]) else { return nil }
        let line = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? nil : line
    }

    /// A short child with a deadline: its standard output, or nil (failed, timed out: ended).
    static func run(_ executable: String, _ arguments: [String], deadline: Double = 5) -> String? {
        let ran = NeuralEngineChild.run(executable, arguments, environment: ["LC_ALL": "C", "TZ": "UTC", "PATH": "/usr/bin:/bin"],
                                        deadline: deadline)
        return ran.finished && ran.status == 0 ? ran.output : nil
    }
}

/// A scan's answer, remembered for `NeuralEngineService.rememberedFor` seconds (checks give it a fake scan and clock).
final class NeuralEngineLookup: @unchecked Sendable {
    /// What ran (nil: none), and when that was looked up (uptime): a later look may find another.
    struct Look: Equatable, Sendable {
        var instance: NeuralEngineState.Instance?
        var at: Double
    }

    private let lock = NSLock()
    private let scan: @Sendable () -> NeuralEngineState.Instance?
    private let clock: @Sendable () -> Double
    private var stored: Look?

    init(scan: @escaping @Sendable () -> NeuralEngineState.Instance?,
         clock: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.scan = scan
        self.clock = clock
    }

    func current() -> Look {
        let now = clock()
        let remembered = lock.withLock { stored.flatMap { now - $0.at < NeuralEngineService.rememberedFor && now >= $0.at ? $0 : nil } }
        return remembered ?? fresh()
    }

    func fresh() -> Look {
        let now = clock()
        let found = Look(instance: scan(), at: now)
        // A slower scan that began earlier never replaces a newer one's answer.
        lock.withLock { if now >= (stored?.at ?? now) { stored = found } }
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
