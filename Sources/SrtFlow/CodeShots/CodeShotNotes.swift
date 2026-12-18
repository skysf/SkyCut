import Foundation

// MARK: - What the web-motion inspector says about a code shot (code-shots plan section 11)
//
// What it covers: the values and the person's words for the lines the inspector adds under a code shot's form: its moments,
// read-only (the name, the second in the page, whether its piece shows it); the spans an earlier version of the page still
// draws (a part render's kept parts) and what Re-render does then; the simpler method the recorded render used, and why, in
// plain words, never an API's name (plan 8.4): in the past tense and never «on this Mac» (a carried movie keeps its method and
// reason on another Mac), and only a cause the render recorded.
// What it doesn't: where the values come from (the stored moments, recipe and method: plan commits 8 and 12; until then only
// the pictures pass them, scripts/render-code-shots.sh), the view (CodeShotNotesView).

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
    }

    var why: Why

    var line: String {
        switch why {
        case .graphicsMemory: return L10n("Rendered with a simpler method: there wasn’t enough graphics memory.")
        case .graphicsReset: return L10n("Rendered with a simpler method: the graphics drawing was interrupted.")
        case .unavailable: return L10n("Rendered with a simpler method: its best method wasn’t available then.")
        }
    }
}
