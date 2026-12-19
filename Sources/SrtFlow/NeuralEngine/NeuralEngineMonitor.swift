import CoreML
import Foundation
import Observation

// MARK: - The Neural Engine's status, as the Settings row, the pill and the AI read it (Neural Engine plan sections 6, 8.2, 8.3)
//
// What it covers: the one NeuralEngineStatusReport SkyCut shows and get_status / get_settings answer with, made from the
// ledger's rules (NeuralEngineState) on the main actor; reading the compile service every 60 s on a utility queue, only while
// SkyCut has something late or the Settings row is on screen (nothing at launch, nothing in normal times); a 5 s refresh only
// while an attempt is open or a kind is late, so waits grow on screen; whether this Mac has a Neural Engine at all, read once
// off the main actor when first asked. Views subscribe only to this object.
// Nothing here waits on a framework on the main actor: a reading is made and recorded on a utility queue, one after another.
// It also keeps what the report says about the restart (its state, when, macOS's detail; "still ending" until a reading no
// longer finds the stopped instance; "checking" after a stop until an attempt begun since succeeds, of a kind that had waited),
// one reading right after a restart ended, so macOS's line and Restart… follow at once, the AI's request (pending until the
// person clicks Restart…, presses Later, or SkyCut is normal again), Later (hides the pill until stuck starts again or the AI
// asks), a restart started from the pill (the pill stays through it and its outcome, so «Waiting for the password…», Cancel and
// the outcome are seen, until Later or until what had waited has succeeded since), and whether every slot of a kind is held by
// work that never returned and that no restart can help (NeuralWork.noSlotLeft).
// What it doesn't: the rules (NeuralEngineState), running attempts (NeuralWork), running the restart (NeuralEngineRestart) or
// answering the AI (NeuralEngineRequest), the words and views.

@MainActor
@Observable
final class NeuralEngineMonitor {
    static let shared = NeuralEngineMonitor(ledger: .shared)

    /// What every view and get_status read.
    private(set) var report = NeuralEngineStatusReport()
    /// The pill: stuck or asked for, unless Later hid it since.
    private(set) var showsPill = false

    @ObservationIgnored let ledger: NeuralEngineLedger
    /// One reading of the service (blocking: run off the main actor), or nil when it couldn't be looked up: then nothing is known
    /// that wasn't before. Checks inject a fake service.
    @ObservationIgnored var reader: @Sendable () -> NeuralEngineState.Reading?
    @ObservationIgnored var readingInterval: Duration = .seconds(60)
    @ObservationIgnored var refreshInterval: Duration = .seconds(5)
    /// The wall-clock moment the uptime clock started from, taken once so dates stay steady between refreshes.
    @ObservationIgnored private let bootDate: Date
    @ObservationIgnored private var showing = 0
    @ObservationIgnored private var sampler: Task<Void, Never>?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var askedForDevices = false
    @ObservationIgnored private var restart: NeuralEngineStatusReport.Restart = .none
    @ObservationIgnored private var restartAt: Date?
    @ObservationIgnored private var restartDetail: String?
    @ObservationIgnored private var requested = false
    @ObservationIgnored private var laterHidden = false
    /// A restart started while the pill showed: the pill stays through it and its outcome.
    @ObservationIgnored private var restartFromPill = false
    @ObservationIgnored private var wasStuck = false
    /// Whether every slot of a kind is held by work past its deadline (NeuralWork.noSlotLeft; checks inject their own).
    @ObservationIgnored var slotsGone: @Sendable () -> Bool = { NeuralWork.shared.noSlotLeft }

    private static let readQueue = DispatchQueue(label: "SrtFlow.NeuralEngine.readings", qos: .utility)

    init(ledger: NeuralEngineLedger, reader: (@Sendable () -> NeuralEngineState.Reading?)? = nil) {
        self.ledger = ledger
        self.reader = reader ?? { NeuralEngineMonitor.readService() }
        bootDate = Date().addingTimeInterval(-ledger.clock())
        ledger.onChange { [weak self] in
            Task { @MainActor in self?.changed() }
        }
    }

    /// The real service, read once: its instance (a fresh scan, whose time is the reading's) and its CPU time.
    nonisolated static func readService() -> NeuralEngineState.Reading? {
        guard let look = try? NeuralEngineService.fresh() else { return nil }
        return .init(at: look.at, instance: look.instance, cpuSeconds: look.instance.flatMap(NeuralEngineService.cpuSeconds))
    }

    // MARK: Inputs

    /// The ledger changed (an attempt began or ended, a reading came).
    func changed() {
        ledger.drained()
        refresh()
    }

    /// The Settings row appeared / disappeared: readings run while it shows (plan 6.1).
    func settingsAppeared() {
        showing += 1
        refresh()
    }

    func settingsDisappeared() {
        showing = max(0, showing - 1)
        refresh()
    }

    /// The restart's progress or outcome (NeuralEngineRestart, on the main actor).
    func restartChanged(_ state: NeuralEngineStatusReport.Restart, detail: String?) {
        restart = state
        restartAt = Date()
        restartDetail = detail
        switch state {
        case .waitingForPassword:
            restartFromPill = showsPill
            requested = false
        case .none: break
        default:
            // It ended: what runs now may be another instance, or none.
            let reader = self.reader, ledger = self.ledger
            Self.readQueue.async { reader().map(ledger.record) }
        }
        refresh()
    }

    /// The AI asked the person to restart it (NeuralEngineRequest): the pill shows, even after Later.
    func aiRequested() {
        requested = true
        laterHidden = false
        refresh()
    }

    /// Later: the pill hides until stuck starts again or the AI asks again.
    func later() {
        laterHidden = true
        requested = false
        restartFromPill = false
        refresh()
    }

    /// Recompute the report now.
    func refresh() {
        let evaluation = ledger.evaluation()
        var next = report
        next.state = evaluation.state
        next.since = evaluation.since.map(date)
        next.unavailable = evaluation.unavailable.map(\.ability)
        next.longestWait = evaluation.longestWait
        next.service = evaluation.service
        next.serviceRunning = evaluation.running
        next.readAt = evaluation.readAt.map(date)
        let rules = ledger.snapshot()
        if restart == .stillEnding, rules.ending == nil {   // it ended since
            restart = .stopped(checking: true)
            restartAt = Date()
        }
        if restart == .stopped(checking: true), rules.unproven.isEmpty { restart = .stopped(checking: false) }
        if evaluation.state == .normal {
            requested = false
            // Nothing waits: the pill goes once the restart is over and what had waited has succeeded since.
            if rules.unproven.isEmpty, restart != .waitingForPassword, restart != .stillEnding { restartFromPill = false }
        }
        next.unproven = evaluation.state == .normal && !rules.unproven.isEmpty
        if restart == .stopped(checking: false) { restartFromPill = false }
        let stuck = evaluation.state == .stuck
        if stuck, !wasStuck { laterHidden = false }
        wasStuck = stuck
        next.restart = restart
        next.restartAt = restartAt
        next.restartDetail = restartDetail
        next.requestedByAI = requested
        next.noSlotLeft = slotsGone()
        if next != report { report = next }
        let pill = (report.showsPill || restartFromPill) && !laterHidden
        if pill != showsPill { showsPill = pill }
        updateLoops()
        askForDevicesOnce()
    }

    /// Seconds since the latest reading, on the uptime clock (nil: never read).
    func secondsSinceReading() -> Double? {
        ledger.evaluation().readAt.map { max(0, ledger.clock() - $0) }
    }

    // MARK: Loops

    private func updateLoops() {
        let reads = showing > 0 || report.state != .normal || restart == .stillEnding
        if reads, sampler == nil {
            sampler = Task { @MainActor [weak self] in await self?.sample() }
        } else if !reads, let sampler {
            sampler.cancel()
            self.sampler = nil
        }
        let ticks = ledger.isActive
        if ticks, ticker == nil {
            ticker = Task { @MainActor [weak self] in await self?.tick() }
        } else if !ticks, let ticker {
            ticker.cancel()
            self.ticker = nil
        }
    }

    private func sample() async {
        while !Task.isCancelled {
            let reader = self.reader, ledger = self.ledger
            // Recorded where it was read, one after another: no reading waits for the main actor while a newer one goes ahead.
            await withCheckedContinuation { continuation in
                Self.readQueue.async {
                    reader().map(ledger.record)
                    continuation.resume()
                }
            }
            guard !Task.isCancelled else { return }
            try? await Task.sleep(for: readingInterval)
        }
    }

    /// Refreshes until nothing is open or late (refresh's updateLoops then cancels this task).
    private func tick() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: refreshInterval)
            guard !Task.isCancelled else { return }
            refresh()
        }
    }

    /// Whether this Mac has a Neural Engine: read once, off the main actor, the first time the report is refreshed.
    private func askForDevicesOnce() {
        guard !askedForDevices else { return }
        askedForDevices = true
        Self.readQueue.async { [weak self] in
            let found = MLComputeDevice.allComputeDevices.contains { if case .neuralEngine = $0 { true } else { false } }
            Task { @MainActor in self?.deviceFound(found) }
        }
    }

    private func deviceFound(_ found: Bool) {
        guard report.available != found else { return }
        report.available = found
    }

    private func date(_ uptime: Double) -> Date { bootDate.addingTimeInterval(uptime) }
}
