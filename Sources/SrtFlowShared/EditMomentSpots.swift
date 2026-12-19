import Foundation

// MARK: - The moments section in the receipt's spots, summary line and JSON rounding (code-shots plan section 9)
//
// What it covers: the spots each entry of the moments section marks, with its kind (a moment that moved, appeared, went or is no
// longer shown, at its own time; a shot drawn again or drawn with a simpler method, over its piece; a tie made, removed or changed, at
// its item's tied second; a tied item off its moment, at its anchor; an item no longer on one, at the moment), the part the summary
// line says about them, and the section as the JSON shows it (seconds to the millisecond). Followed items mark nothing: like what V1's picture carries, their moves are explained. Part renders
// mark nothing here: the edit's own spot is narrowed to the frames they drew (EditReceiptSummary).
// What it doesn't: finding them (EditMoments, EditNearMoments), the counts (EditReceiptCounts).

enum EditMomentSpots {
    static func marks(_ moments: ReceiptMoments?) -> [(SourceSpan, SpotReason)] {
        guard let moments else { return [] }
        func at(_ time: Double) -> SourceSpan { SourceSpan(start: time, end: time) }
        var marks: [(SourceSpan, SpotReason)] = []
        marks += moments.moved.map { (at($0.to), .moment($0.moment, .moved)) }
        marks += moments.appeared.map { (at($0.at), .moment($0.moment, .new)) }
        marks += moments.gone.map { (at($0.at), .moment($0.moment, .gone)) }
        marks += moments.notShown.map { (at($0.at), .moment($0.moment, .hidden)) }
        marks += moments.drawnAgain.map { ($0.at, .drawnAgain(track: $0.track)) }
        marks += moments.steppedDown.map { ($0.at, .steppedDown(track: $0.track)) }
        marks += moments.ties.map { (at($0.at), .tie($0.moment, $0.change)) }
        marks += moments.offMoment.map { (at($0.at), .offMoment($0.moment, why: $0.why.flatMap(SpotReason.OffMoment.init(rawValue:)))) }
        marks += moments.nearMoment.map { (at($0.now), .nearMoment($0.moment)) }
        return marks
    }

    /// The summary line's part about code shots (nothing without the section).
    static func summary(_ moments: ReceiptMoments?) -> [String] {
        guard let moments else { return [] }
        var parts: [String] = []
        func count(_ number: Int, _ text: String) { if number > 0 { parts.append("\(number) \(text)") } }
        count(moments.moved.count, "moment(s) moved")
        count(moments.appeared.count, "new moment(s)")
        count(moments.gone.count, "moment(s) gone")
        count(moments.notShown.count, "moment(s) trimmed out")
        count(moments.drawnAgain.count, "code shot(s) drawn again")
        count(moments.steppedDown.count, "code shot(s) drawn with a simpler method")
        count(moments.partRenders.count, "code shot(s) drawn again only in part")
        count(moments.ties.count, "tie(s) to a moment made, removed or changed")
        let along = moments.followed.filter { $0.with != nil }.count
        count(moments.followed.count - along, "tied item(s) moved with their moment" + (along > 0 ? ", \(along) subtitle line(s) with them" : ""))
        count(moments.offMoment.count, "tied item(s) off their moment")
        count(moments.nearMoment.count, "item(s) no longer on a moment")
        return parts
    }

    /// The section as the JSON shows it: seconds to the millisecond.
    static func rounded(_ moments: ReceiptMoments) -> ReceiptMoments {
        let ms = EditReceiptRounding.ms, span = EditReceiptRounding.span
        var copy = moments
        copy.moved = moments.moved.map { var item = $0; item.from = ms(item.from); item.to = ms(item.to); return item }
        for list in [\ReceiptMoments.appeared, \.gone, \.notShown] {
            copy[keyPath: list] = moments[keyPath: list].map { var item = $0; item.at = ms(item.at); return item }
        }
        copy.drawnAgain = moments.drawnAgain.map { var item = $0; item.at = span(item.at); return item }
        copy.steppedDown = moments.steppedDown.map { var item = $0; item.at = span(item.at); return item }
        copy.partRenders = moments.partRenders.map { var item = $0; item.redrawn = item.redrawn.map(span); item.kept = item.kept.map(span); return item }
        copy.ties = moments.ties.map { var item = $0; item.at = ms(item.at); return item }
        copy.followed = moments.followed.map { var item = $0; item.shift = ms(item.shift); return item }
        copy.offMoment = moments.offMoment.map { var item = $0; item.offBy = ms(item.offBy); item.at = ms(item.at); return item }
        copy.nearMoment = moments.nearMoment.map { var item = $0; item.was = ms(item.was); item.now = ms(item.now); return item }
        return copy
    }
}
