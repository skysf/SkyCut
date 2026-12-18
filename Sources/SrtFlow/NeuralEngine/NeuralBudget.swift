import Foundation

// MARK: - One operation's shared time for its Neural Engine work (Neural Engine plan section 7)
//
// What it covers: the budget a whole operation shares (a look, look files, shots or text_scan 60 s; subject focus 15 s, inside
// an edit; listen's words 60 s; a Kokoro line 60 s: each at least three times N1's normal time), and each attempt's deadline
// inside it: the kind's soft deadline or what is left, whichever is sooner. Once it is spent no more frames go in.
// What it doesn't: running anything (NeuralWork), coverage (the callers say what was described and why not).

struct NeuralBudget: Sendable {
    // Variables only so checks can shorten them (no stuck service on a CI runner: plan 9); the App never changes them.
    nonisolated(unsafe) static var look: Double = 60
    nonisolated(unsafe) static var subjectFocus: Double = 15
    nonisolated(unsafe) static var words: Double = 60
    nonisolated(unsafe) static var voiceLine: Double = 60

    /// The AI's words for a frame or a part skipped because the budget ran out.
    static let spent = "the time SkyCut allows its Neural Engine work for this call ran out"

    let seconds: Double
    private let started: Double
    private let clock: @Sendable () -> Double

    init(seconds: Double, clock: @escaping @Sendable () -> Double = NeuralWork.shared.ledger.clock) {
        self.seconds = seconds
        self.clock = clock
        started = clock()
    }

    var remaining: Double { seconds - (clock() - started) }

    /// The deadline for one attempt of `kind`, or nil once the budget is spent (under a tenth of a second left).
    func deadline(for kind: NeuralEngineState.Kind) -> Double? {
        let left = remaining
        return left > 0.1 ? min(kind.softDeadline, left) : nil
    }
}
