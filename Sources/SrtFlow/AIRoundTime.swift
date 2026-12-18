import Foundation
import SrtFlowMCPKit

// MARK: - SkyCut's own time in a round of AI edits (edit receipt plan section 10)
//
// What it covers: how long SkyCut itself worked on a project's round, as wall time: each AI call on the project that got its
// turn on the project's line (AICallLines) while the round was working, from that turn to its result, and each job such a call
// started (AIJobs, start to finish, whenever it lands before the next round starts); overlapping calls and jobs count once. A call's
// wait for its turn is kept apart: the seconds in which the round's calls only waited (behind another session's call, the
// person's "Fix these" or popover read) and nothing of the round ran. The AI's thinking between calls and the idle tail that
// ends a round count nowhere. get_status shows the project's latest round (`round`), kept until the next one starts.
// Cost: two timestamps per call (its arrival, its end; its turn is the line's own) and a few disjoint spans per round, nothing
// that grows with the timeline.
// What it doesn't: the receipt's own timing (EditReceiptTool: freeze, analysis, waiting for inputs), the round itself (AIRound).

/// Wall time a round took SkyCut: unions of intervals, so overlapping calls and jobs count once.
struct RoundTime: Equatable {
    /// Each call from its turn to its result, each job from start to finish.
    private var working = Spans()
    /// The same, with each call's wait from its arrival to its turn.
    private var busy = Spans()

    mutating func call(arrived: Date, turn: Date, done: Date) {
        busy.add(arrived, done)
        working.add(min(max(turn, arrived), done), done)
    }

    mutating func job(started: Date, finished: Date) {
        busy.add(started, finished)
        working.add(started, finished)
    }

    /// SkyCut's own seconds for the round.
    var seconds: Double { working.total }
    /// Seconds in which the round's calls only waited for their turn and nothing of the round ran.
    var queued: Double { max(0, busy.total - working.total) }

    /// Disjoint intervals, in order.
    private struct Spans: Equatable {
        private var spans: [ClosedRange<Date>] = []

        mutating func add(_ start: Date, _ end: Date) {
            guard end > start else { return }
            var merged = start...end
            var apart: [ClosedRange<Date>] = []
            for span in spans {
                if span.upperBound < merged.lowerBound || span.lowerBound > merged.upperBound {
                    apart.append(span)
                } else {
                    merged = min(span.lowerBound, merged.lowerBound)...max(span.upperBound, merged.upperBound)
                }
            }
            spans = (apart + [merged]).sorted { $0.lowerBound < $1.lowerBound }
        }

        var total: Double { spans.reduce(0) { $0 + $1.upperBound.timeIntervalSince($1.lowerBound) } }
    }
}

@MainActor
enum AIRoundTime {
    /// An AI call on `project` ended (the router, after the tool ran): its time counts for `round`, the round that was working
    /// when it got its turn (`AICallContext.timingRound`; none after a round finished, so a read that began before a round never
    /// counts for it), and only while that is still the project's round. `arrived`: when the router took it; its turn is the
    /// line's (AICallLines.current), none for a call that doesn't queue.
    static func noteCall(arrived: Date, round id: Int?, on project: VideoEditProject) {
        guard let id, let round = AISession.shared.existingRound(for: project), round.id == id else { return }
        round.time.call(arrived: arrived, turn: AICallLines.current?.startedAt ?? arrived, done: Date())
    }

    /// A job ended (AIJobs.finish): it adds this attempt's time (a download tried again counts from its own start) to the round
    /// that was working when the call that started it got its turn (`timingRound`), whenever it lands while that is still the
    /// project's round.
    static func noteJob(_ job: AIJobs.Job) {
        guard let id = job.timingRound, let shortID = job.project, let finished = job.finishedAt,
              let project = OpenProjects.shared.project(shortID: shortID),
              let round = AISession.shared.existingRound(for: project), round.id == id else { return }
        round.time.job(started: job.attemptStartedAt, finished: finished)
    }

    /// get_status: the project's latest round that began (of the document open now), kept until the next one begins; none before.
    static func statusJSON(_ project: VideoEditProject) -> [String: JSONValue] {
        guard let round = AISession.shared.existingRound(for: project), round.began, round.belongs(to: project) else { return [:] }
        let phase: String
        switch round.phase {
        case .idle: phase = "idle"
        case .working: phase = "working"
        case .finished: phase = "finished"
        case .stopped: phase = "stopped"
        }
        return ["round": [
            "phase": .string(phase), "edits": .number(Double(round.changeCount)), "fixes": .number(Double(round.fixedCount)),
            "skycut_seconds": .number((round.time.seconds * 10).rounded() / 10),
            "queued_seconds": .number((round.time.queued * 10).rounded() / 10)
        ]]
    }
}
