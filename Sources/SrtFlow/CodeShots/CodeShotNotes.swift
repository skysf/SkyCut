import Foundation
import SrtFlowCore
import SrtFlowShared
import SrtFlowWebMotionKit

// MARK: - What the web-motion inspector says about a code shot (code-shots plan section 11)
//
// What it covers: the values and the person's words for the lines the inspector adds under a code shot's form, made from its
// clip's own records: its moments, read-only (the name, the second in the page, whether its piece shows it: SrtFlowShared's
// `MotionMomentTimes`); the spans an earlier version of the page still draws (a part render's kept parts, its recipe's parts drawn
// by an earlier page) and what Re-render does then; the simpler method the recorded render used, and why, in plain words, never
// an API's name (plan 8.4): in the past tense and never «on this Mac» (a carried movie keeps its method and reason on another
// Mac), and only a cause the render recorded (its kind; none recorded, none said). And what a render that couldn't draw at all
// says to the person (`MotionCapabilityWords`): the kind of failure, never the helper's text.
// What it doesn't: the records themselves (WebMotionClipRecord), the view (CodeShotNotesView).

struct CodeShotNotes: Equatable {
    struct Moment: Equatable {
        var name: String
        /// Seconds into the page.
        var time: Double
        /// Whether this piece of the shot shows it (false: trimmed out).
        var shown: Bool
    }

    /// Seconds into the page.
    struct Span: Equatable {
        var from: Double
        var to: Double
    }

    var moments: [Moment] = []
    /// What an earlier version of the page still draws.
    var earlier: [Span] = []
    var method: MotionMethodNote?

    var isEmpty: Bool { moments.isEmpty && earlier.isEmpty && method == nil }

    init(moments: [Moment] = [], earlier: [Span] = [], method: MotionMethodNote? = nil) {
        self.moments = moments
        self.earlier = earlier
        self.method = method
    }

    /// The lines of `clip`'s code shot, from its records: its movie's moments (shown in this piece or trimmed out), the page seconds
    /// its recipe's earlier pages still draw (neighbouring parts joined), and its recorded simpler method.
    init(clip: EditClip) {
        guard let record = clip.webMotion else { self.init(); return }
        let piece = MomentPiece(timelineStart: clip.timelineStart, sourceStart: clip.sourceStart, sourceDuration: clip.sourceDuration,
                                speed: max(clip.speed, 1e-9))
        let moments = (record.provenance?.moments ?? []).map {
            Moment(name: $0.name, time: $0.time, shown: MotionMomentTimes.shows($0.time, in: piece, epsilon: TimelineLinkage.epsilon))
        }
        var earlier: [Span] = []
        if let parts = record.parts, record.fps > 0 {
            for part in parts.parts where parts.encodes.indices.contains(part.encode) && parts.encodes[part.encode].source != 0 {
                let span = Span(from: Double(part.start) / Double(record.fps), to: Double(part.end) / Double(record.fps))
                if let last = earlier.last, abs(last.to - span.from) < 1e-9 { earlier[earlier.count - 1].to = span.to } else { earlier.append(span) }
            }
        }
        let method = record.provenance?.method.flatMap { $0.used == $0.wanted ? nil : MotionMethodNote(kind: $0.kind) }
        self.init(moments: moments, earlier: earlier, method: method)
    }

    /// «Part of this motion keeps an earlier version (0–4.96 s). Re-render draws the whole motion again.»
    func earlierLine(locale: Locale) -> String {
        let spans = earlier.map { String(format: L10n("%1$@–%2$@ s"), Self.seconds($0.from, locale), Self.seconds($0.to, locale)) }
        return String(format: L10n("Part of this motion keeps an earlier version (%@). Re-render draws the whole motion again."),
                      spans.formatted(.list(type: .and).locale(locale)))
    }

    /// A moment's second, and whether its piece shows it.
    static func time(of moment: Moment, locale: Locale) -> String {
        String(format: moment.shown ? L10n("%@ s") : L10n("%@ s, trimmed out"), seconds(moment.time, locale))
    }

    private static func seconds(_ value: Double, _ locale: Locale) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
    }
}

/// A code shot rendered with a simpler method than its page asks for, and why (plan 8.3: the recorded method's `why`, in plain
/// words, about that render, wherever the movie is opened now).
struct MotionMethodNote: Equatable {
    enum Why: Equatable {
        /// The graphics processor ran out of memory.
        case graphicsMemory
        /// The graphics drawing was lost partway (a lost device or context): not proof the processor stopped responding.
        case graphicsReset
        /// The page's best method wasn't available to that render.
        case unavailable
        /// The render recorded no cause: none is said.
        case unknown
    }

    var why: Why

    init(why: Why) {
        self.why = why
    }

    /// From the kind the render recorded (`WebMotionClipMethod.kind`: a capability failure's kind, `unavailable` for a method the
    /// calibration found missing).
    init(kind: String?) {
        switch kind.flatMap(WebMotionCapabilityFailure.Kind.init(rawValue:)) {
        case .outOfMemory?: why = .graphicsMemory
        case .deviceLost?, .contextLost?: why = .graphicsReset
        case .unavailable?, .noAdapter?: why = .unavailable
        case nil: why = .unknown
        }
    }

    var line: String {
        switch why {
        case .graphicsMemory: return L10n("Rendered with a simpler method: there wasn’t enough graphics memory.")
        case .graphicsReset: return L10n("Rendered with a simpler method: the graphics drawing was interrupted.")
        case .unavailable: return L10n("Rendered with a simpler method: its best method wasn’t available then.")
        case .unknown: return L10n("Rendered with a simpler method.")
        }
    }
}

/// What the person reads when a motion couldn't be drawn by any method its page names: the kind of failure, in their language
/// (the helper's own text names graphics APIs; it goes to the AI only).
enum MotionCapabilityWords {
    static func line(_ kind: WebMotionCapabilityFailure.Kind) -> String {
        switch kind {
        case .outOfMemory: return L10n("This motion couldn’t be drawn: there wasn’t enough graphics memory.")
        case .deviceLost, .contextLost: return L10n("This motion couldn’t be drawn: the graphics drawing was interrupted.")
        case .unavailable, .noAdapter: return L10n("This motion couldn’t be drawn: the graphics method it needs isn’t available.")
        }
    }
}
