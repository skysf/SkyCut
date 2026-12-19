import Darwin
import Foundation
@testable import SrtFlow

// Finding and reading macOS's compile service as the user (plan 3.6, 6.1), on whatever this Mac or the CI runner has: read
// only, never a signal. Whether the service runs at all differs between machines, so each answer is checked for its shape.

func runServiceChecks() {
    group("service: a remembered lookup, replaced by every fresh scan and dropped by a stop")
    let clock = ManualClock(), box = InstanceBox(), scans = Gate()
    scans.open()
    let first = box.value, second = NeuralEngineState.Instance(pid: 901, started: 5)
    let lookup = NeuralEngineLookup(scan: { scans.pass(); return box.value }, clock: clock.reading)
    checkEqual(lookup.current(), .init(instance: first, at: 1_000), "the first lookup scans, and says when")
    box.value = second
    clock.advance(NeuralEngineService.rememberedFor - 0.1)
    checkEqual(lookup.current(), .init(instance: first, at: 1_000), "within 5 s its answer is reused, with the time it is from")
    checkEqual(scans.started, 1, "without another scan")
    checkEqual(lookup.fresh().instance, second, "a reading or the click on Restart… scans now")
    checkEqual(lookup.current(), .init(instance: second, at: clock.now), "and later lookups get what it found")
    box.value = nil
    lookup.forget()
    checkEqual(lookup.current().instance, nil, "a confirmed stop drops what was remembered: the next lookup scans")

    group("service: found by path and owner, read with ps, never signalled")
    checkEqual(NeuralEngineService.path.hasSuffix("/ANECompilerService.xpc/Contents/MacOS/ANECompilerService"), true,
               "the service's executable path")
    // This process is not root: never an instance, whatever its path.
    check(NeuralEngineService.instance(of: getpid()) == nil, "a process not run by root is never the service's instance")
    check(NeuralEngineService.instance(of: 999_999) == nil, "a pid that doesn't exist is no instance")
    // A killed process stays listed until its parent has taken note of it: it doesn't run any more. A child of this check.
    var child: pid_t = 0
    var arguments: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sleep"), strdup("30"), nil]
    defer { arguments.forEach { free($0) } }
    checkEqual(posix_spawn(&child, "/bin/sleep", nil, nil, &arguments, nil), 0, "a child of this check starts")
    if child > 1 {
        check(NeuralEngineService.runningProcess(child) != nil, "a running process is found")
        kill(child, SIGKILL)
        let limit = ProcessInfo.processInfo.systemUptime + 5
        while NeuralEngineService.runningProcess(child) != nil, ProcessInfo.processInfo.systemUptime < limit { usleep(1_000) }
        check(kill(child, 0) == 0 && NeuralEngineService.runningProcess(child) == nil, "killed and still listed: it doesn't count as running")
        waitpid(child, nil, 0)
    }
    let started = ProcessInfo.processInfo.systemUptime
    let found = NeuralEngineService.scan()
    let took = ProcessInfo.processInfo.systemUptime - started
    check(took < 2, "a scan of every pid takes milliseconds, not seconds (\(took) s)")
    if let found {
        // Running here (this Mac): its record is root's, its path is the service's, and ps reads its CPU time.
        var buffer = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        check(proc_pidpath(found.pid, &buffer, UInt32(buffer.count)) > 0 && String(cString: buffer) == NeuralEngineService.path,
              "the instance found is the service's executable")
        check(found.started > 1_600_000_000, "its start time comes from the kernel (\(found.started))")
        let cpu = NeuralEngineService.cpuSeconds(of: found)
        check(cpu.map { $0 >= 0 } == true, "ps reads its CPU time as the user (setuid ps; got \(String(describing: cpu)))")
        let line = NeuralEngineService.startLine(of: found)
        check(line.map(isStartLine) == true, "its start line under TZ=UTC reads like \"Sat Dec 19 05:00:00 2026\" (got \(String(describing: line)))")
        let replaced = NeuralEngineState.Instance(pid: found.pid, started: found.started + 1)
        check(NeuralEngineService.cpuSeconds(of: replaced) == nil, "a reused pid (another start) is never read as the same instance")
    } else {
        print("    (the compile service is not running here: its instance and CPU checks are covered by the fakes below)")
    }
    // The same ps call SkyCut makes, on this check's own process: the start line's form under LC_ALL=C TZ=UTC.
    let own = NeuralEngineService.run("/bin/ps", ["-o", "lstart=", "-p", String(getpid())])?.trimmingCharacters(in: .whitespacesAndNewlines)
    check(own.map(isStartLine) == true, "ps -o lstart= reads like \"Sat Dec 19 05:00:00 2026\" (got \(String(describing: own)))")
    let time = NeuralEngineService.run("/bin/ps", ["-o", "time=", "-p", String(getpid())]).flatMap(NeuralEnginePSTime.seconds)
    check(time.map { $0 >= 0 && $0 < 3_600 } == true, "ps -o time= of this check parses (got \(String(describing: time)))")
    check(NeuralEngineService.run("/bin/ps", ["-o", "time=", "-p", "999999"]) == nil, "ps of a pid that doesn't exist reads nothing")
    let slow = ProcessInfo.processInfo.systemUptime
    check(NeuralEngineService.run("/bin/sleep", ["30"], deadline: 0.5) == nil, "a child past its deadline is ended and reads nothing")
    check(ProcessInfo.processInfo.systemUptime - slow < 3, "within its deadline, not the child's 30 s")
}

/// "Sat Dec 19 05:00:00 2026" (ps pads a one-digit day with a space).
private func isStartLine(_ text: String) -> Bool {
    text.range(of: #"^[A-Z][a-z]{2} [A-Z][a-z]{2} [ 0-9][0-9] [0-9]{2}:[0-9]{2}:[0-9]{2} [0-9]{4}$"#, options: .regularExpression) != nil
}
