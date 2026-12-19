import Foundation

// MARK: - SkyCut's Neural Engine state, from its own attempts and the service's readings (Neural Engine plan section 6.2)
//
// What it covers: a pure record, fed on an uptime clock (seconds, never wall time), of SkyCut's Neural Engine attempts (each with
// its kind, its start and the compile service's instance at its start) and of the readings of that service (its instance and CPU
// time); from them SkyCut's state: normal (nothing of SkyCut's late), slow (late under 10 minutes), stuck (late 10 minutes or
// more with the same instance busy in at least 7 of the last 10 readings) or unknown (late as long, without that proof), what is
// unavailable, since when and the longest wait; apart from it, the service's own line (not read, not running, unreadable, idle,
// busy for how long). That line alone also takes quick readings (`glance`), a few seconds apart, so it doesn't take a minute to say
// busy or idle once it shows; no rule below counts them.
// The rules (plan 6.2): only attempts of the current instance count (a replacement, or a stop by the person's restart, makes
// older ones stale); an attempt begun with no instance running belongs to the first one seen; a late attempt keeps new ones of its
// kind from starting only while it can still be waiting for the service (else it holds its slot and nothing more: NeuralWork asks
// here which those are); looks at the service count in the order they were taken, not the one they arrive in; a kind is back
// only when a current-instance attempt of that kind succeeds (a late one included), never on errors or on time alone (hysteresis:
// nothing leaves slow by waiting, and stuck stays stuck through the service's idle gaps until that success or a replacement, so
// the pill doesn't flap); a replacement or a stop ends the wait, but not the doubt: what had waited is unproven until then;
// busy only from the CPU delta of two readings of one instance at least 60 s apart, and for how long from the stretch of such
// readings without an idle one or a pause in the ones that could be read, never from the CPU time of its whole life; cold start is
// normal with no busy check before a first attempt.
// What it doesn't: running attempts or their slots (NeuralWork), reading the service (NeuralEngineService), when to read it and
// the report's other parts (NeuralEngineMonitor), words and views.

struct NeuralEngineState: Sendable {
    /// What SkyCut runs on the Neural Engine (plan section 5).
    enum Kind: String, CaseIterable, Sendable {
        case vision, classifier, voice

        /// Past this, an attempt is late (plan 6.1): Vision 15 s a frame (four first compiles took 4 s), the classifier at
        /// least 180 s (its first run in a fresh binary, under load minutes), a Kokoro line 60 s.
        var softDeadline: Double { Kind.softDeadlines[self] ?? 60 }

        /// A variable only so checks can shorten it; the App never changes it.
        nonisolated(unsafe) static var softDeadlines: [Kind: Double] = [.vision: 15, .classifier: 180, .voice: 60]

        var ability: NeuralEngineStatusReport.Ability {
            switch self {
            case .vision: return .pictureRecognition
            case .classifier: return .soundLabels
            case .voice: return .voices
            }
        }
    }

    /// One run of the compile service: its pid and its start (seconds since 1970, from the kernel), so a new process with a
    /// reused pid is another instance.
    struct Instance: Hashable, Sendable {
        var pid: Int32
        var started: Double
    }

    /// One reading of the service: not running (`instance` nil), running but unreadable (`cpuSeconds` nil), or its CPU time.
    struct Reading: Equatable, Sendable {
        var at: Double
        var instance: Instance?
        var cpuSeconds: Double?
    }

    struct Attempt: Equatable, Sendable {
        var kind: Kind
        var start: Double
        var instance: Instance?
    }

    /// A kind's wait: the attempt that went late, from its start; `until` once it returned without succeeding.
    struct Lateness: Equatable, Sendable {
        var attempt: UInt64
        var instance: Instance?
        var since: Double
        var until: Double?
    }

    enum Busy: Equatable, Sendable { case busy, idle }

    /// What the rules say now.
    struct Evaluation: Equatable, Sendable {
        var state: NeuralEngineStatusReport.State = .normal
        /// The longest wait's start (uptime).
        var since: Double?
        var unavailable: [Kind] = []
        var longestWait: Double = 0
        var service: NeuralEngineStatusReport.Service = .notRead
        /// Whether the latest reading found the service running (nil: never read).
        var running: Bool?
        /// When the latest reading was taken (uptime).
        var readAt: Double?
    }

    static let stuckAfter: Double = 600
    static let busyShare = 0.5
    static let readingGap: Double = 60
    /// For the service's own line alone, until readings a minute apart say it: two looks at least this far apart.
    static let glanceGap: Double = 3
    /// Readings further apart than this don't continue each other (they stop while nothing needs them, or come late while SkyCut is
    /// hidden): what the service did meanwhile says nothing about now, so its line says neither busy nor idle.
    static let longestPause: Double = 180
    static let window = 10
    static let busyNeeded = 7

    private(set) var open: [UInt64: Attempt] = [:]
    private(set) var late: [Kind: Lateness] = [:]
    private(set) var readings: [Reading] = []
    /// The last two quick readings: the service's own line reads them, and nothing else does.
    private(set) var glances: [Reading] = []
    /// The latest running instance seen (by a reading or an attempt's lookup); nil until one is seen.
    private(set) var instance: Instance?
    /// When a current-instance attempt of each kind last succeeded: attempts started before it no longer make it late.
    private(set) var succeeded: [Kind: Double] = [:]
    /// The kinds that succeeded on the current instance: none again once it is replaced or stopped.
    private(set) var proven: Set<Kind> = []
    /// The kinds late when their instance was replaced, or late or still out when it was seen that the person's restart had ended it,
    /// that haven't succeeded since: not known to work yet (a restart's "checking" ends once this is empty). Each leaves only by a
    /// success of its own kind. Empty when nothing waited: such a restart has nothing to prove.
    private(set) var unproven: Set<Kind> = []
    /// When the latest look at the service found none running (nil: the latest one found it, or there was none).
    private(set) var dormantSince: Double?
    /// When the service was last looked at, by a reading, an attempt's start or a restart. An older look can arrive after a newer
    /// one (its `ps` took a moment, its thread came late): naming another instance then, it is old news.
    private var lookedAt = -Double.infinity
    /// Stuck since it was proven, until nothing of the current instance is late any more (a success or a replacement).
    private(set) var stuckProven = false
    /// The instance the person's restart ended: gone for good, so a reading or a lookup that still names it is an old one.
    private(set) var stopped: Instance?
    /// One sent a stop that it hadn't ended from yet: the first reading without it ends it here too (there is none before the kernel
    /// has said so of it: NeuralEngineLookup).
    private(set) var ending: Instance?
    /// The start of the service's current stretch of busy readings (nil: none).
    private(set) var busySince: Double?

    // MARK: Feeding it

    /// `seen`: the service found running for its start (looked up at `seenAt`, a few seconds earlier at most); nil when none ran:
    /// it then belongs to the first one seen after.
    mutating func begin(_ id: UInt64, kind: Kind, at time: Double, instance seen: Instance?, seenAt: Double? = nil) {
        var seen = seen == stopped ? nil : seen
        if !look(seen, at: seenAt ?? time) { seen = running }
        open[id] = Attempt(kind: kind, start: time, instance: seen)
    }

    /// The attempt returned: with its answer (`succeeded`) or an error. Only a return ends an attempt (NeuralWork's deadline only
    /// stops its caller waiting).
    mutating func end(_ id: UInt64, at time: Double, succeeded didSucceed: Bool) {
        advance(to: time)
        guard let attempt = open.removeValue(forKey: id) else { return }
        let current = isCurrent(attempt.instance)
        if didSucceed, current {
            succeeded[attempt.kind] = time
            proven.insert(attempt.kind)
            unproven.remove(attempt.kind)
            late[attempt.kind] = nil
        } else if late[attempt.kind]?.attempt == id {
            late[attempt.kind]?.until = time
        }
    }

    mutating func record(_ reading: Reading) {
        if let seen = reading.instance, seen == stopped { return }
        if reading.at >= lookedAt, let ending, reading.instance != ending { retire(ending, at: reading.at) }
        guard look(reading.instance, at: reading.at) else { return }
        // A stretch goes on only from reading to reading that gave its CPU time: what nobody measured isn't counted as busy.
        let measured = readings.last { $0.cpuSeconds != nil }?.at ?? -.infinity
        if reading.instance != readings.last?.instance || reading.at - measured > Self.longestPause { busySince = nil }
        readings.append(reading)
        switch recentVerdict {
        case .busy: busySince = busySince ?? basis(of: readings.count - 1)?.at
        case .idle: busySince = nil
        case nil: break   // no verdict ends nothing: the next one covers this reading's time too
        }
        if readings.count > Self.window + 1 { readings.removeFirst(readings.count - Self.window - 1) }
    }

    /// A quick reading, between the ones a minute apart. It changes the service's own line and whether it runs (so whether Restart…
    /// shows), and nothing else: not stuck, not how long the service has been busy, not which instance SkyCut's attempts wait for.
    mutating func glance(_ reading: Reading) {
        if let seen = reading.instance, seen == stopped { return }
        glances = glances.suffix(1) + [reading]
    }

    /// The person's restart found this instance running (as a reading would).
    mutating func see(_ seen: Instance, at time: Double) {
        if seen != stopped { look(seen, at: time) }
    }

    /// The person's restart stopped `target`: it ended (`gone`), or it will (the first reading without it says so).
    mutating func stop(_ target: Instance, gone: Bool, at time: Double) {
        if gone { retire(target, at: time) } else { ending = target }
    }

    /// What the latest look at the service found running.
    private var running: Instance? { dormantSince == nil ? instance : nil }

    /// One look at the service: what ran then, or none. False when a newer look has found something else: nothing changes.
    @discardableResult
    private mutating func look(_ seen: Instance?, at time: Double) -> Bool {
        guard time >= lookedAt || seen == running else { return false }
        lookedAt = max(lookedAt, time)
        if let seen {
            dormantSince = nil
            observe(seen, at: time)
        } else {
            dormantSince = lookedAt
        }
        return true
    }

    /// `target` is gone for good: its attempts are stale at once, before another instance runs, and what was read of it or
    /// proven on it says nothing about the next one. An attempt begun since with none running belongs to that next one.
    private mutating func retire(_ target: Instance, at time: Double) {
        stopped = target
        ending = nil
        glances = []
        let waited = open.values.filter { $0.instance == target }.map(\.kind) + late.filter { $0.value.instance == target }.keys
        guard instance == target else {   // another one was seen already: observe made the old attempts stale
            unproven.formUnion(Set(waited).subtracting(proven))
            return
        }
        unproven.formUnion(waited)
        lookedAt = max(lookedAt, time)
        dormantSince = lookedAt
        instance = nil
        late = late.filter { isCurrent($0.value.instance) }
        stuckProven = false
        proven = []
        readings = []
        busySince = nil
    }

    /// The current instance, or none when it began (nil: it belongs to the first one seen after).
    private func isCurrent(_ attempted: Instance?) -> Bool { attempted == nil || attempted == instance }

    /// A current-instance attempt past its soft deadline makes its kind late, from its start, unless the kind succeeded since;
    /// and stuck is proven once the longest wait reaches 10 minutes with the instance busy in 7 of the last 10 readings.
    mutating func advance(to now: Double) {
        for (id, attempt) in open where isCurrent(attempt.instance) && now - attempt.start >= attempt.kind.softDeadline {
            if let success = succeeded[attempt.kind], attempt.start < success { continue }
            // The kind keeps its longest wait: an ended one until a still open one has waited longer.
            if let known = late[attempt.kind], (known.until ?? now) - known.since >= now - attempt.start { continue }
            late[attempt.kind] = Lateness(attempt: id, instance: attempt.instance, since: attempt.start, until: nil)
        }
        let waits = late.values.filter { isCurrent($0.instance) }.map { waited($0, now) }
        if waits.isEmpty {
            stuckProven = false
        } else if let instance, (waits.max() ?? 0) >= Self.stuckAfter, busyReadings(of: instance) >= Self.busyNeeded {
            stuckProven = true
        }
    }

    /// A running instance seen. A different one than before is a replacement: what was late on the old one by then is stale, and
    /// unproven on this one. Attempts begun with none running belong to the first one seen.
    private mutating func observe(_ seen: Instance, at time: Double) {
        guard seen != instance else { return }
        let old = instance
        if old != nil { advance(to: time) }
        for (id, attempt) in open where attempt.instance == nil { open[id]?.instance = seen }
        for (kind, lateness) in late where lateness.instance == nil { late[kind]?.instance = seen }
        instance = seen
        guard old != nil else { return }
        unproven.formUnion(late.filter { $0.value.instance == old }.keys)
        late = late.filter { $0.value.instance == seen }
        stuckProven = false
        proven = []
    }

    // MARK: Reading it

    /// The kinds SkyCut can't use now: late on the current instance.
    var lateKinds: Set<Kind> { Set(late.filter { isCurrent($0.value.instance) }.map(\.key)) }

    /// The kinds with an attempt still running past its soft deadline that new ones would wait behind: NeuralWork starts no new
    /// attempts of them (plan 7).
    func waitingKinds(at now: Double) -> Set<Kind> {
        let beside = slotHolders
        return Set(open.filter { now - $0.value.start >= $0.value.kind.softDeadline && !beside.contains($0.key) }.map(\.value.kind))
    }

    /// The open attempts that hold their slots and nothing else, so new work of their kind may start beside them: of an instance
    /// since replaced or stopped, older than a success of their kind (it works), or begun before a look at the service that found
    /// none running, with none seen since (there is nothing they could be waiting for; the state still counts them, so it doesn't
    /// say SkyCut works). One begun after that look may be what wakes the service, and wait for it.
    var slotHolders: Set<UInt64> { Set(open.filter { isPast($0.value) || waitsForNothing($0.value) }.keys) }

    /// The ones of them no restart can help: with no service running, only once late for ten minutes (before, they may just be
    /// slow).
    func lostAttempts(at now: Double) -> Set<UInt64> {
        Set(open.filter { isPast($0.value) || (waitsForNothing($0.value) && now - $0.value.start >= Self.stuckAfter) }.keys)
    }

    private func waitsForNothing(_ attempt: Attempt) -> Bool { dormantSince.map { attempt.start < $0 } ?? false }

    /// Of an instance since replaced or stopped, or older than a success of its kind.
    private func isPast(_ attempt: Attempt) -> Bool {
        !isCurrent(attempt.instance) || (succeeded[attempt.kind].map { attempt.start < $0 } ?? false)
    }

    /// What the rules say at `now` (marking lateness and a proven stuck on the way).
    mutating func evaluation(at now: Double) -> Evaluation {
        advance(to: now)
        return evaluate(at: now)
    }

    private func evaluate(at now: Double) -> Evaluation {
        var result = Evaluation(service: service(), running: latest.map { $0.instance != nil }, readAt: latest?.at)
        let current = late.filter { isCurrent($0.value.instance) }
        guard let longest = current.max(by: { waited($0.value, now) < waited($1.value, now) }) else { return result }
        result.unavailable = Kind.allCases.filter { current[$0] != nil }
        result.longestWait = waited(longest.value, now)
        result.since = longest.value.since
        if result.longestWait < Self.stuckAfter {
            result.state = .slow
        } else if stuckProven {
            result.state = .stuck
        } else {
            result.state = .unknown
        }
        return result
    }

    private func waited(_ lateness: Lateness, _ now: Double) -> Double { (lateness.until ?? now) - lateness.since }

    /// How many of the last `window` readings found this instance busy.
    func busyReadings(of instance: Instance) -> Int {
        readings.indices.suffix(Self.window).filter { verdict(at: $0) == .busy && readings[$0].instance == instance }.count
    }

    /// The reading's verdict over the time since its basis: busy at half a core or more; nil with no basis (one reading says
    /// nothing), when not running, or when unreadable.
    func verdict(at index: Int) -> Busy? { basis(of: index).flatMap { Self.busy(from: $0, to: readings[index]) } }

    private static func busy(from earlier: Reading, to later: Reading) -> Busy? {
        guard let before = earlier.cpuSeconds, let cpu = later.cpuSeconds else { return nil }
        return (cpu - before) / (later.at - earlier.at) >= busyShare ? .busy : .idle
    }

    /// The latest reading's verdict, unless it spans a pause in the readings: then it says nothing about now.
    private var recentVerdict: Busy? {
        let last = readings.count - 1
        guard last >= 0, let basis = basis(of: last), readings[last].at - basis.at <= Self.longestPause else { return nil }
        return verdict(at: last)
    }

    /// What a reading is measured from: the latest earlier one of the same instance that could be read, at least `readingGap`
    /// before it.
    private func basis(of index: Int) -> Reading? {
        guard let instance = readings[index].instance else { return nil }
        return readings[..<index].last { $0.instance == instance && $0.cpuSeconds != nil && readings[index].at - $0.at >= Self.readingGap }
    }

    /// The latest look at the service, a quick one or not.
    private var latest: Reading? { (readings.suffix(1) + glances.suffix(1)).max { $0.at < $1.at } }

    /// The service's own line: never derived from SkyCut's waits. Readings a minute apart say busy, and for how long; until they can,
    /// two looks a few seconds apart say busy or idle, and no more.
    private func service() -> NeuralEngineStatusReport.Service {
        guard let last = latest else { return .notRead }
        guard last.instance != nil else { return .notRunning }
        guard last.cpuSeconds != nil else { return .unreadable }
        if last.instance == readings.last?.instance, let verdict = recentVerdict {
            return verdict == .idle ? .idle : .busy(minutes: Int((last.at - (busySince ?? last.at)) / 60))
        }
        let earlier = (readings + glances).filter {
            $0.instance == last.instance && $0.cpuSeconds != nil && (Self.glanceGap ... Self.longestPause).contains(last.at - $0.at)
        }.max { $0.at < $1.at }
        switch earlier.flatMap({ Self.busy(from: $0, to: last) }) {
        case .busy: return .busy(minutes: 0)
        case .idle: return .idle
        case nil: return .notRead
        }
    }
}
