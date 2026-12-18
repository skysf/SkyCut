import Foundation
import SrtFlowShared

// MARK: - The receipt in the person's words (edit receipt plan section 9)
//
// What it covers: what the AI banner's popover says for the receipt's kinds, in the app's language (L10n): why a spot is worth
// watching (SpotReason; a row shows the one that matters most, its help lists them all), why a fix is held (HeldFix.Reason),
// and what "Fix these" ended with (EditFixApply.BannerRefusal). The receipt's English text is for the AI and is never shown.
// What it doesn't: which kinds there are (SrtFlowShared's EditReceiptKinds), the popover itself (AIRoundReceiptView).

enum ReceiptWords {
    /// The reason a spot's row shows: the one that matters most.
    static func spot(_ kinds: [SpotReason]) -> String {
        kinds.min { rank($0) < rank($1) }.map(reason) ?? L10n("Edited here")
    }

    /// Every reason of a spot, the one that matters most first (the row's help).
    static func reasons(_ kinds: [SpotReason]) -> String {
        kinds.sorted { rank($0) < rank($1) }.map(reason).joined(separator: "\n")
    }

    static func reason(_ kind: SpotReason) -> String {
        switch kind {
        case .clippedWord(let word, let maybe):
            return String(format: maybe ? L10n("Word “%@” may be clipped") : L10n("Word “%@” clipped"), word)
        case .cut(_, let verdicts):
            switch worst(verdicts) {
            case .onSpeech: return L10n("Cut on speech")
            case .onSound: return L10n("Cut on other sound")
            case .unverified: return L10n("Cut not measured")
            case .quietSpot: return L10n("Cut in a quiet spot, not a pause")
            case .fileEdge: return L10n("Cut at the file’s own edge")
            case .inPause: return L10n("Cut in a pause")
            }
        case .sync(let status):
            switch status {
            case .drift: return L10n("Picture and sound out of step")
            case .unlinked: return L10n("Picture no longer linked to its sound")
            case .unverified: return L10n("Picture and sound not verified")
            }
        case .replacedSound: return L10n("Sound replaced: check the lips")
        case .subtitle: return L10n("Subtitle doesn’t match the words heard")
        case .clickHint: return L10n("Possible click at a hard cut")
        case .frameRate(let rate, let project):
            return String(format: L10n("%1$@ fps clip in a %2$@ fps project"), number(rate), number(project))
        case .moved(let track, let sound, _):
            return String(format: sound ? L10n("Sound moved on %@") : L10n("Picture moved on %@"), track)
        case .edited(let track, let sound):
            return String(format: sound ? L10n("Sound edited on %@") : L10n("Picture edited on %@"), track)
        case .item(let item, _):
            switch item {
            case "text": return L10n("Text edited")
            case "shape": return L10n("Shape edited")
            case "filter": return L10n("Filter edited")
            case "translation": return L10n("Translated subtitle edited")
            default: return L10n("Subtitle edited")
            }
        }
    }

    /// Why a fix was held.
    static func held(_ reason: HeldFix.Reason) -> String {
        switch reason {
        case .softEdge: return L10n("A fade or transition is at the cut")
        case .noBetterPlace, .noPause, .pauseTooFar: return L10n("No pause close enough to move the cut into")
        case .noWordData, .wordsNotKnown: return L10n("Its words aren’t known yet")
        case .wouldChangeWords, .wouldStillCut: return L10n("Moving it would change the words heard")
        case .handsOff: return L10n("You changed this part by hand")
        case .speedChanged: return L10n("The sound’s speed changed")
        case .pairUnknown, .noStateBefore: return L10n("SkyCut can’t tell which picture this sound belongs to")
        case .trimmed: return L10n("The picture or its sound was also trimmed")
        case .deliberateOffset: return L10n("The sound starts or ends apart on purpose (a J or L cut)")
        case .stillOutOfStep: return L10n("It still wouldn’t be in step")
        case .wholeFilm, .otherItems, .otherTrack, .blackGap, .beyondSpan: return L10n("It would change more than this spot")
        case .cantApply: return L10n("SkyCut can’t apply it here")
        }
    }

    /// What "Fix these" ended with when nothing was applied.
    static func refusal(_ refusal: EditFixApply.BannerRefusal) -> String {
        switch refusal {
        case .staleRevision: return L10n("The project changed since this check. Checking again…")
        case .busy: return L10n("Not now: a job or an edit is still running on this project.")
        case .stopped: return L10n("Nothing was fixed: the AI was stopped on this project.")
        case .nothingToFix: return L10n("Nothing left to fix.")
        case .nothingApplied: return L10n("Nothing was fixed:")
        case .failed: return L10n("SkyCut couldn’t apply the fixes.")
        }
    }

    // MARK: Order and numbers

    /// What matters most comes first: a word cut, then sync and sound, subtitles, clicks, then where things only changed.
    private static func rank(_ kind: SpotReason) -> Int {
        switch kind {
        case .clippedWord(_, let maybe): return maybe ? 2 : 0
        case .cut(_, let verdicts):
            switch worst(verdicts) {
            case .onSpeech: return 1
            case .onSound: return 8
            default: return 9
            }
        case .sync(let status): return status == .drift ? 3 : status == .unlinked ? 4 : 10
        case .replacedSound: return 5
        case .subtitle: return 6
        case .clickHint: return 7
        case .frameRate: return 11
        case .moved: return 12
        case .edited: return 13
        case .item: return 14
        }
    }

    /// The side that matters most: on speech, on other sound, not measured, a quiet spot, the file's edge, a pause.
    private static func worst(_ verdicts: [CutVerdict.Kind]) -> CutVerdict.Kind {
        let order: [CutVerdict.Kind] = [.onSpeech, .onSound, .unverified, .quietSpot, .fileEdge, .inPause]
        return order.first { verdicts.contains($0) } ?? .unverified
    }

    /// 25, 29.97, 23.976: no trailing zeros.
    private static func number(_ value: Double) -> String { String(format: "%g", value) }
}
