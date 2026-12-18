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
// Nothing here waits on a framework on the main actor: the readings hop to a utility queue and come back with one resume.
// It also says whether every slot of a kind is held by work that never returned (NeuralWork.noSlotLeft).
// What it doesn't: the rules (NeuralEngineState), running attempts (NeuralWork), the restart and the AI's request (plan N4), the
// words and views.

@MainActor
@Observable
final class NeuralEngineMonitor {
    static let shared = NeuralEngineMonitor(ledger: .shared)

    /// What every view and get_status read.
    private(set) var report = NeuralEngineStatusReport()

    @ObservationIgnored let ledger: NeuralEngineLedger
    /// One reading of the service (blocking: run off the main actor). Checks inject a fake service.
    @ObservationIgnored var reader: @Sendable () -> NeuralEngineState.Reading
    @ObservationIgnored var readingInterval: Duration = .seconds(60)
    @ObservationIgnored var refreshInterval: Duration = .seconds(5)
    /// The wall-clock moment the uptime clock started from, taken once so dates stay steady between refreshes.
    @ObservationIgnored private let bootDate: Date
    @ObservationIgnored private var showing = 0
    @ObservationIgnored private var sampler: Task<Void, Never>?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var askedForDevices = false
    /// Whether every slot of a kind is held by work past its deadline (NeuralWork.noSlotLeft; checks inject their own).
    @ObservationIgnored var slotsGone: @Sendable () -> Bool = { NeuralWork.shared.noSlotLeft }

    private static let readQueue = DispatchQueue(label: "SrtFlow.NeuralEngine.readings", qos: .utility)

    init(ledger: NeuralEngineLedger, reader: (@Sendable () -> NeuralEngineState.Reading)? = nil) {
        self.ledger = ledger
        let clock = ledger.clock
        self.reader = reader ?? { NeuralEngineMonitor.readService(at: clock) }
        bootDate = Date().addingTimeInterval(-ledger.clock())
        ledger.onChange { [weak self] in
            Task { @MainActor in self?.changed() }
        }
    }

    /// The real service, read once: its instance (a fresh scan) and its CPU time.
    nonisolated static func readService(at clock: @Sendable () -> Double) -> NeuralEngineState.Reading {
        guard let instance = NeuralEngineService.scan() else { return .init(at: clock(), instance: nil, cpuSeconds: nil) }
        return .init(at: clock(), instance: instance, cpuSeconds: NeuralEngineService.cpuSeconds(of: instance))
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
        next.noSlotLeft = slotsGone()
        if next != report { report = next }
        updateLoops()
        askForDevicesOnce()
    }

    /// Seconds since the latest reading, on the uptime clock (nil: never read).
    func secondsSinceReading() -> Double? {
        ledger.evaluation().readAt.map { max(0, ledger.clock() - $0) }
    }

    // MARK: Loops

    private func updateLoops() {
        let reads = showing > 0 || report.state != .normal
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
            let reader = self.reader
            let reading = await withCheckedContinuation { continuation in
                Self.readQueue.async { continuation.resume(returning: reader()) }
            }
            guard !Task.isCancelled else { return }
            ledger.record(reading)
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
