import Foundation

// MARK: - The receipt's reasons as kinds: why a spot is worth watching, why a fix is held (edit receipt plan section 9)
//
// What it covers: the structured kind beside each English reason the receipt gives the AI: a spot's reasons (`SpotReason`,
// each spot's `marks` beside its `reasons`) and a held fix's reason (`HeldFix.Reason`, beside its `why`). The English text is
// made from the kind here, so the two never disagree and the AI's JSON stays as it was; the kinds themselves are not in the
// JSON. The App shows the kinds in the person's language and never the English text.
// What it doesn't: which spots and fixes there are (EditReceiptSummary, EditFixes, EditFixRules), which reason a row names and
// in what order the rows come (EditReceiptRows), the person's words (the App's strings tables).

/// Why a spot is worth watching.
public enum SpotReason: Equatable, Sendable {
    /// A track's picture or sound changed there (`track`: its name, V1, A1).
    case edited(track: String, sound: Bool)
    /// Runs on a track moved against what is around them, by `shift` seconds.
    case moved(track: String, sound: Bool, shift: Double)
    /// A cut not judged clean: the verdict kind of each side (`unverified` for a side not measured), once each, sorted by name.
    case cut(track: String, verdicts: [CutVerdict.Kind])
    /// A hard cut loud enough next to its edge to click (a hint, never proof).
    case clickHint(track: String)
    /// A word a cut splits; `maybe`: the side was not judged on speech.
    case clippedWord(String, maybe: Bool)
    /// A picture and its own sound out of step (drift), no longer linked, or not told apart (unverified).
    case sync(SyncFinding.Status)
    /// A picture whose own sound was replaced: the lips need a look (`unverified`: the replacement doesn't cover its span).
    case replacedSound(ReplacedSound.Status)
    /// A subtitle cue that no longer matches the words heard.
    case subtitle
    /// Material added at a frame rate that doesn't fit the project's.
    case frameRate(Double, project: Double)
    /// A text, shape, filter, subtitle or translation cue (`ItemChange.item`) added, removed, changed or retimed.
    case item(String, ItemChange.Kind)
    // A code shot's moments and drawing (code-shots plan section 9).
    /// A shot's moment (its name) that moved, appeared, went, or is no longer shown in its piece.
    case moment(String, MomentChange)
    /// A shot whose page didn't change, drawn again under another movie: another method, another system or a recovery.
    case drawnAgain(track: String)
    /// An item's tie to a moment (its name) made, removed or changed, whether or not anything moved.
    case tie(String, TieChange.Change)
    /// An item tied to a moment (its name), more than half a frame off it plus its offset, and why it didn't follow (nil: the
    /// receipt can't tell).
    case offMoment(String, why: OffMoment?)
    /// An untied item or a V1 cut that sat on a moment (its name) before the round and is off it now.
    case nearMoment(String)
    /// A shot drawn with a simpler method than its page asks for on this Mac.
    case steppedDown(track: String)

    /// What happened to a code shot's moment.
    public enum MomentChange: String, Sendable {
        case moved, new, gone
        /// Trimmed out of its piece.
        case hidden
    }

    /// Why a tied item isn't on its moment.
    public enum OffMoment: String, Sendable {
        /// The Linkage switch was off when it would have followed (turning it on again moves nothing back).
        case linkageOff = "linkage_off"
        /// Following would put it before 0:00.
        case beforeStart = "before_start"
        /// Following would put its voice over other heard voice.
        case voiceOverVoice = "voice_over_voice"
        /// Its shot was recovered in another rendering environment (macOS, WebKit, fonts or the graphics adapter can differ
        /// alone), with other moments.
        case otherSystem = "other_system"

        var text: String {
            switch self {
            case .linkageOff: return "the Linkage switch was off"
            case .beforeStart: return "it would start before 0:00"
            case .voiceOverVoice: return "it would put voice over voice"
            case .otherSystem: return "its shot was recovered in another rendering environment"
            }
        }
    }

    /// The English text the AI reads: each spot's `reasons` in the JSON.
    public var text: String {
        switch self {
        case .edited(let track, let sound): return "\(track) \(sound ? "sound" : "picture") edited"
        case .moved(let track, let sound, let shift):
            return "\(track) \(sound ? "sound" : "picture") moved \(EditReceiptSummary.signed(shift)) s"
        case .cut(let track, let verdicts): return "\(track): cut \(verdicts.map(\.rawValue).joined(separator: ", "))"
        case .clickHint(let track): return "\(track): click hint at a hard cut"
        case .clippedWord(let word, let maybe): return "\(maybe ? "maybe clipped" : "clipped") word “\(word)”"
        case .sync(let status):
            return "picture and sound \(status == .drift ? "out of step" : status == .unlinked ? "no longer linked" : "unverified")"
        case .replacedSound: return "replaced sound: check the lips"
        case .subtitle: return "subtitle doesn't match the words heard"
        case .frameRate(let rate, let project): return "frame rate \(rate) in a \(project) fps project"
        case .item(let item, let kind): return "\(item) \(kind.rawValue)"
        case .moment(let name, let change):
            switch change {
            case .moved: return "moment “\(name)” moved"
            case .new: return "new moment “\(name)”"
            case .gone: return "moment “\(name)” gone"
            case .hidden: return "moment “\(name)” no longer shown"
            }
        case .drawnAgain(let track): return "\(track) code shot drawn again"
        case .tie(let name, let change):
            switch change {
            case .made: return "tied to moment “\(name)”"
            case .removed: return "no longer tied to moment “\(name)”"
            case .changed: return "tie to moment “\(name)” changed"
            }
        case .offMoment(let name, let why): return "tied item off moment “\(name)”" + (why.map { ": \($0.text)" } ?? "")
        case .nearMoment(let name): return "was on moment “\(name)”, now off it"
        case .steppedDown(let track): return "\(track) code shot drawn with a simpler method"
        }
    }
}

extension HeldFix {
    /// Why a fix is held.
    public enum Reason: Equatable, Sendable {
        // A cut on speech that can't be moved into a pause (EditFixes).
        /// A fade or transition is at the cut.
        case softEdge
        /// The judge suggested no better place.
        case noBetterPlace
        /// The suggestion is not inside a measured pause.
        case noPause
        /// The nearest pause lies beyond the judge's reach (its seconds).
        case pauseTooFar(Double)
        /// No word data for the media, or none where the cut would move.
        case noWordData
        case wordsNotKnown
        /// Moving it would change the words heard (the words, when the proposal knows them).
        case wouldChangeWords(String?)
        /// Its new place would still cut this word.
        case wouldStillCut(String)
        /// What it touches was changed by the person by hand.
        case handsOff
        // A picture's sound that can't be slid back (EditFixes).
        case speedChanged
        case pairUnknown
        /// The round also trimmed the picture or its sound.
        case trimmed
        /// A J or L cut: an edge offset on purpose.
        case deliberateOffset
        // The dry run's test (EditFixes.refusal): it would change more than its own span.
        /// The whole film (what changed, as the receipt names it).
        case wholeFilm(String)
        case otherItems
        case otherTrack
        case blackGap
        /// Media beyond its own span (the file and its seconds).
        case beyondSpan(String)
        case noStateBefore
        case stillOutOfStep
        /// Applying it to a copy failed (the App's dry run): why, as edit_clip said it.
        case cantApply(String)

        /// The English text the AI reads: the held fix's `why` in the JSON.
        public var text: String {
            switch self {
            case .softEdge: return "a fade or transition is at this cut: move it by hand"
            case .noBetterPlace: return "the cut judge found no better place within reach"
            case .noPause: return "no measured pause within reach"
            case .pauseTooFar(let reach): return "the nearest pause is more than \(reach) s away"
            case .noWordData: return "no word data for this media: transcribe it first"
            case .wordsNotKnown: return "its words are not known there: transcribe it first"
            case .wouldChangeWords(let words): return "it would change the words heard" + (words.map { " (\($0))" } ?? "")
            case .wouldStillCut(let word): return "its new place would still cut “\(word)”"
            case .handsOff: return "it touches what the person changed by hand"
            case .speedChanged: return "its speed changed: moving it can't put it back"
            case .pairUnknown: return "SkyCut can't tell which clips were this pair before the round"
            case .trimmed: return "the round also trimmed the picture or its sound: put them back by hand"
            case .deliberateOffset: return "a deliberate edge offset (a J or L cut) is at this pair"
            case .wholeFilm(let what): return "it would change the whole film (\(what))"
            case .otherItems: return "it would change a text, shape, filter or subtitle"
            case .otherTrack: return "it would move a clip to another track"
            case .blackGap: return "it would open a gap in the picture (black)"
            case .beyondSpan(let detail): return "it would change more than its own span (\(detail))"
            case .noStateBefore: return "SkyCut has no state from before the round to compare the pair with"
            case .stillOutOfStep: return "the picture and its sound would still not be in step"
            case .cantApply(let why): return "SkyCut can't apply it: \(why)"
            }
        }
    }
}
