import Foundation

// MARK: - The one record of SkyCut's Neural Engine attempts and the service's readings, shared across threads
//
// What it covers: NeuralEngineState behind a lock, so NeuralWork's threads (an attempt's start with the instance it looked up,
// its return) and the monitor's utility queue (readings) feed it in the order things happened, and the monitor reads what the
// rules say on the main actor without waiting on anything but this lock (never held across a call into a framework). Every
// change pokes the monitor once (coalesced) so the report follows within a main-actor turn.
// It is the one source of an attempt's instance: NeuralWork keeps an attempt's id and asks which ones hold only their slots.
// What it doesn't: the rules (NeuralEngineState), slots (NeuralWork), the report (NeuralEngineMonitor).

final class NeuralEngineLedger: @unchecked Sendable {
    static let shared = NeuralEngineLedger()

    private let lock = NSLock()
    private var state = NeuralEngineState()
    private var nextID: UInt64 = 0
    private var poke: (@Sendable () -> Void)?
    private var poked = false

    /// The uptime clock everything here runs on; checks inject their own (plan 9: no stuck service on a CI runner).
    let clock: @Sendable () -> Double

    init(clock: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock
    }

    /// Who hears about changes (the monitor; checks may listen instead). Called at most once per drained poke.
    func onChange(_ handler: @escaping @Sendable () -> Void) {
        lock.withLock { poke = handler }
    }

    /// Called by the listener once it has read the change, so the next change pokes again.
    func drained() {
        lock.withLock { poked = false }
    }

    /// An attempt starts now with the instance looked up for it (nil: none running), at `seenAt` (nil: now). Returns its id.
    func begin(_ kind: NeuralEngineState.Kind, instance: NeuralEngineState.Instance?, seenAt: Double? = nil) -> UInt64 {
        let id = lock.withLock { () -> UInt64 in
            nextID += 1
            state.begin(nextID, kind: kind, at: clock(), instance: instance, seenAt: seenAt)
            return nextID
        }
        changed()
        return id
    }

    /// The attempt returned (with its answer, or an error).
    func end(_ id: UInt64, succeeded: Bool) {
        lock.withLock { state.end(id, at: clock(), succeeded: succeeded) }
        changed()
    }

    func record(_ reading: NeuralEngineState.Reading) {
        lock.withLock { state.record(reading) }
        changed()
    }

    /// A quick reading, for the service's own line alone.
    func glance(_ reading: NeuralEngineState.Reading) {
        lock.withLock { state.glance(reading) }
        changed()
    }

    /// The person's restart (NeuralEngineRestart, on its thread) found this instance, then stopped it: `gone`, or still ending.
    func see(_ instance: NeuralEngineState.Instance, at time: Double) {
        lock.withLock { state.see(instance, at: time) }
        changed()
    }

    func stop(_ instance: NeuralEngineState.Instance, gone: Bool) {
        lock.withLock { state.stop(instance, gone: gone, at: clock()) }
        changed()
    }

    func evaluation() -> NeuralEngineState.Evaluation {
        lock.withLock { state.evaluation(at: clock()) }
    }

    /// The latest running instance seen.
    var instance: NeuralEngineState.Instance? { lock.withLock { state.instance } }

    /// The open attempts that hold their slots and nothing else: NeuralWork lets new work of their kind start beside them.
    var slotHolders: Set<UInt64> { lock.withLock { state.slotHolders } }

    /// The ones of them no restart can help (NeuralWork.noSlotLeft).
    var lostAttempts: Set<UInt64> { lock.withLock { state.lostAttempts(at: clock()) } }

    /// The kinds whose new attempts would wait behind a late one still running.
    var waitingKinds: Set<NeuralEngineState.Kind> { lock.withLock { state.waitingKinds(at: clock()) } }

    /// The rules' whole record as of now (checks, and the monitor's questions below).
    func snapshot() -> NeuralEngineState {
        lock.withLock {
            var copy = state
            copy.advance(to: clock())
            return copy
        }
    }

    /// A kind with a late attempt still running that new ones would wait behind starts none (plan 7).
    func isWaiting(_ kind: NeuralEngineState.Kind) -> Bool {
        lock.withLock { state.waitingKinds(at: clock()).contains(kind) }
    }

    /// Anything open or late: the monitor keeps its clock running only then.
    var isActive: Bool {
        let state = snapshot()
        return !state.open.isEmpty || !state.lateKinds.isEmpty
    }

    private func changed() {
        let handler = lock.withLock { () -> (@Sendable () -> Void)? in
            guard !poked, let poke else { return nil }
            poked = true
            return poke
        }
        handler?()
    }
}
