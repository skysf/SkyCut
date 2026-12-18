import Foundation

// MARK: - NeuralWork: the only place SkyCut runs Neural Engine work, and no caller waits past its deadline (plan section 7)
//
// What it covers: running one piece of Vision, sound-classifier or Kokoro work outside Swift's pool and outside
// MediaReadQueue (a concurrent GCD queue of its own for Vision and the classifier; Kokoro's one serial queue, where its engine lives),
// registering each attempt in the ledger with the compile service's instance at its start, and handing the caller exactly one
// reply: the first of the work's return, its deadline (the kind's soft deadline or what is left of the operation's budget,
// whichever is sooner, timed on a queue of its own) and cancellation (the task's, or the job's stop flag). Never a task group,
// which would wait for every child.
// Slots (plan 7): at most `inTime` attempts running within their deadline and `total` outstanding in all, late ones and stale
// ones (from an instance since replaced) included, and per kind Vision 2, the classifier 1, Kokoro 1. Only a return frees a slot;
// nothing resets a count. A kind with a late attempt still running starts no new ones, queued ones included (late by the
// ledger's clock, or past a soft deadline its caller waited out here), and a kind whose slots are all held by
// attempts past their deadline answers at once: N1 measured that one Vision request waiting for a compile holds up every other
// Vision request in the process, whatever its device or kind (docs/reports/2026-12-19-neural-engine-probes.md), so waiting
// behind it can't help. Queued work is dropped unstarted at its deadline.
// What it doesn't: what the work is (the adapters: AIVision, SoundLabelScores' caller, KokoroVoiceSpeech), the rules for slow and
// stuck (NeuralEngineState), the words.

final class NeuralWork: @unchecked Sendable {
    typealias Kind = NeuralEngineState.Kind

    static let shared = NeuralWork(ledger: .shared)

    /// Why a call has no answer from its work.
    enum Miss: Error, Equatable, Sendable {
        /// Its deadline came before the work returned (or before a slot freed up).
        case late
        /// Its kind has an attempt still running past its soft deadline: nothing new was started.
        case waiting
        /// Every slot of its kind is held by work that hasn't returned past its deadline.
        case full
        case cancelled
        /// The work returned an error: its own text, and the error itself for callers that pass it on.
        case failed(Failure)

        /// In the AI's terms, after "not checked: ".
        var why: String {
            switch self {
            case .late: return Miss.lateWhy
            case .waiting, .full: return Miss.waitingWhy
            case .cancelled: return "cancelled"
            case .failed(let failure): return "it failed (\(failure.message))"
            }
        }

        static let lateWhy = "the Neural Engine didn't answer in time"
        static let waitingWhy = "SkyCut's earlier Neural Engine work is still waiting for macOS"

        /// Whether a reason (a Miss's `why`, or a spent budget) means the Neural Engine kept SkyCut waiting, not an error.
        static func saysBusy(_ why: String) -> Bool { why == lateWhy || why == waitingWhy || why == NeuralBudget.spent }
    }

    /// An error the work returned, compared by its text.
    struct Failure: Error, Equatable, @unchecked Sendable {
        let message: String
        let error: Error

        init(_ error: Error) {
            self.error = error
            if let tool = error as? AIToolError {
                message = tool.message
            } else if let described = (error as? LocalizedError)?.errorDescription, !described.isEmpty {
                message = described
            } else {
                message = String(describing: error)
            }
        }

        static func == (lhs: Failure, rhs: Failure) -> Bool { lhs.message == rhs.message }
    }

    /// How often a job's stop flag is read while its call waits.
    static let stopPoll: Double = 0.2

    struct Limits: Sendable {
        var inTime = 2
        var total = 4
        var perKind: [Kind: Int] = [.vision: 2, .classifier: 1, .voice: 1]
    }

    /// Runs `action` after `seconds` on a queue of its own (checks inject one they fire by hand).
    typealias Schedule = @Sendable (_ seconds: Double, _ action: @escaping @Sendable () -> Void) -> Void

    let ledger: NeuralEngineLedger
    let limits: Limits
    /// The compile service's instance at an attempt's start (checks inject a fake).
    let instance: @Sendable () -> NeuralEngineState.Instance?
    private let schedule: Schedule

    private let lock = NSLock()
    private var queued: [Item] = []
    private var running: [Item] = []
    /// Kokoro's one serial executor: its engine is touched only here, so its box needs no lock (plan 7.5).
    let voice = DispatchQueue(label: "SrtFlow.NeuralWork.voice", qos: .userInitiated)
    /// Vision's and the classifier's attempts: GCD threads (never Swift's pool), reused between attempts, a blocked one replaced
    /// by GCD; the slots cap how many run at once (a thread per attempt measured about 34 ms slower on a 12-frame look).
    private let workers = DispatchQueue(label: "SrtFlow.NeuralWork.workers", qos: .userInitiated, attributes: .concurrent)

    private static let timers = DispatchQueue(label: "SrtFlow.NeuralWork.timers", qos: .userInitiated)

    init(ledger: NeuralEngineLedger, limits: Limits = Limits(),
         instance: @escaping @Sendable () -> NeuralEngineState.Instance? = { NeuralEngineService.current() },
         schedule: @escaping Schedule = { seconds, action in timers.asyncAfter(deadline: .now() + max(0, seconds), execute: action) }) {
        self.ledger = ledger
        self.limits = limits
        self.instance = instance
        self.schedule = schedule
    }

    /// Runs `work` as one attempt of `kind` and answers within `seconds` (at most the kind's soft deadline).
    func run<T: Sendable>(_ kind: Kind, within seconds: Double, stop: (@Sendable () -> Bool)? = nil,
                          _ work: @escaping @Sendable () throws -> T) async -> Result<T, Miss> {
        guard !Task.isCancelled else { return .failure(.cancelled) }
        let item = Item(kind: kind, deadline: ledger.clock() + min(seconds, kind.softDeadline), waitsOut: seconds >= kind.softDeadline) {
            do { return .success(try work()) } catch { return .failure(error) }
        }
        let outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                item.reply.attach(continuation)
                submit(item, within: min(seconds, kind.softDeadline), stop: stop)
            }
        } onCancel: {
            self.abandon(item, .cancelled)
        }
        switch outcome {
        case .success(let value):
            guard let typed = value as? T else { return .failure(.failed(Failure(AIToolError("unexpected result")))) }
            return .success(typed)
        case .failure(let miss):
            return .failure(miss)
        }
    }

    /// For checks and the report: how many attempts are outstanding, per kind and in all, and how many still count as in time.
    func counts() -> (perKind: [Kind: Int], total: Int, inTime: Int) {
        lock.withLock {
            var perKind: [Kind: Int] = [:]
            for item in running { perKind[item.kind, default: 0] += 1 }
            return (perKind, running.count, running.filter(\.inTime).count)
        }
    }

    /// After a replacement, every slot of some kind still held by attempts of the old instance that never returned: SkyCut can't
    /// try that kind again until it is reopened (plan 8.1). Attempts on the current instance don't count: a restart is for them.
    var noSlotLeft: Bool {
        let current = ledger.instance
        return lock.withLock {
            Kind.allCases.contains { kind in
                let held = running.filter { $0.kind == kind }
                return held.count >= (limits.perKind[kind] ?? 1) && held.allSatisfy { !$0.inTime && $0.isStale(current) }
            }
        }
    }

    // MARK: Inside

    private func submit(_ item: Item, within seconds: Double, stop: (@Sendable () -> Bool)?) {
        let waiting = ledger.isWaiting(item.kind), current = ledger.instance
        enum Admission { case answered, refused(Miss), queued }
        let admission: Admission = lock.withLock {
            guard !item.reply.isDone else { return .answered }
            if waiting || hasOverdue(item.kind, current) { return .refused(.waiting) }
            let held = running.filter { $0.kind == item.kind }
            if held.count >= (limits.perKind[item.kind] ?? 1), held.allSatisfy({ !$0.inTime }) { return .refused(.full) }
            queued.append(item)
            return .queued
        }
        switch admission {
        case .answered: return
        case .refused(let miss):
            item.reply.resolve(.failure(miss))
            return
        case .queued: break
        }
        schedule(seconds) { [weak self] in self?.expire(item) }
        if let stop { watch(item, stop) }
        pump()
    }

    /// A kind's attempt still running past the whole soft deadline its caller waited out (not a shorter rest of a budget), on the
    /// current instance. The ledger's clock starts at the attempt's start, a moment later, and would let the next one in between.
    /// Call with the lock held.
    private func hasOverdue(_ kind: Kind, _ current: NeuralEngineState.Instance?) -> Bool {
        running.contains { $0.kind == kind && $0.overdue && !$0.isStale(current) }
    }

    /// Start what may start: in order, within the in-time, total and per-kind slots; a queued item whose kind has gone late since
    /// is answered instead (it would wait behind the late one).
    private func pump() {
        let waiting = ledger.waitingKinds, current = ledger.instance
        var refused: [Item] = []
        let starting: [Item] = lock.withLock {
            var started: [Item] = []
            for item in queued {
                if waiting.contains(item.kind) || hasOverdue(item.kind, current) {
                    refused.append(item)
                    continue
                }
                let inTime = running.filter(\.inTime).count
                guard inTime < limits.inTime, running.count < limits.total else { break }
                guard running.filter({ $0.kind == item.kind }).count < (limits.perKind[item.kind] ?? 1) else { continue }
                item.inTime = true
                running.append(item)
                started.append(item)
            }
            queued.removeAll { item in started.contains { $0 === item } || refused.contains { $0 === item } }
            return started
        }
        refused.forEach { $0.reply.resolve(.failure(.waiting)) }
        starting.forEach(launch)
    }

    private func launch(_ item: Item) {
        let body: @Sendable () -> Void = { [self] in
            let found = instance()
            lock.withLock { item.instance = found }
            let id = ledger.begin(item.kind, instance: found)
            let result = item.work()
            if case .success = result { ledger.end(id, succeeded: true) } else { ledger.end(id, succeeded: false) }
            finish(item, result)
        }
        (item.kind == .voice ? voice : workers).async(execute: body)
    }

    /// The work returned: only this frees its slot.
    private func finish(_ item: Item, _ result: Result<any Sendable, Error>) {
        lock.withLock {
            running.removeAll { $0 === item }
            item.inTime = false
        }
        item.reply.resolve(result.mapError { .failed(Failure($0)) })
        pump()
    }

    /// The deadline: the caller is answered; queued work is dropped unstarted; running work stops counting as in time, and a
    /// caller that waited out the whole soft deadline makes its kind overdue until the work returns.
    private func expire(_ item: Item) {
        lock.withLock {
            if item.waitsOut, running.contains(where: { $0 === item }) { item.overdue = true }
        }
        abandon(item, .late)
    }

    private func abandon(_ item: Item, _ miss: Miss) {
        lock.withLock {
            queued.removeAll { $0 === item }
            item.inTime = false
        }
        item.reply.resolve(.failure(miss))
        pump()
    }

    /// Reads the job's stop flag until the call is answered.
    private func watch(_ item: Item, _ stop: @escaping @Sendable () -> Bool) {
        schedule(Self.stopPoll) { [weak self] in
            guard let self, !item.reply.isDone else { return }
            if stop() { abandon(item, .cancelled) } else { watch(item, stop) }
        }
    }

    /// One piece of work: its kind, deadline (uptime), the type-erased work and its one reply.
    private final class Item: @unchecked Sendable {
        let kind: Kind
        let deadline: Double
        let work: @Sendable () -> Result<any Sendable, Error>
        let reply = Reply()
        /// Its caller waits the kind's whole soft deadline, not a shorter rest of a budget.
        let waitsOut: Bool
        /// Running and still within its deadline (these and below: guarded by NeuralWork's lock).
        var inTime = false
        /// Still running past the soft deadline its caller waited out.
        var overdue = false
        /// The compile service's instance when it started (nil: none running, or not started).
        var instance: NeuralEngineState.Instance?

        /// Started on an instance since replaced.
        func isStale(_ current: NeuralEngineState.Instance?) -> Bool { instance != nil && instance != current }

        init(kind: Kind, deadline: Double, waitsOut: Bool, work: @escaping @Sendable () -> Result<any Sendable, Error>) {
            self.kind = kind
            self.deadline = deadline
            self.waitsOut = waitsOut
            self.work = work
        }
    }

    /// The caller's continuation, resumed exactly once by whichever comes first.
    private final class Reply: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Result<any Sendable, Miss>, Never>?
        private var early: Result<any Sendable, Miss>?
        private var done = false

        var isDone: Bool { lock.withLock { done } }

        func attach(_ continuation: CheckedContinuation<Result<any Sendable, Miss>, Never>) {
            let ready: Result<any Sendable, Miss>? = lock.withLock {
                if let early { return early }
                self.continuation = continuation
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }

        func resolve(_ outcome: Result<any Sendable, Miss>) {
            let waiting: CheckedContinuation<Result<any Sendable, Miss>, Never>? = lock.withLock {
                guard !done else { return nil }
                done = true
                if let continuation {
                    self.continuation = nil
                    return continuation
                }
                early = outcome
                return nil
            }
            waiting?.resume(returning: outcome)
        }
    }
}
