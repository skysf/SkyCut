import Foundation

// MARK: - Every stored field the edit receipt sees, and how (docs/architecture/edit-receipt.md, "Every stored field")
//
// What it covers: one table per stored type of a timeline (TimelineState, EditClip, EditLane, the subtitle cue, document and
// companion with each line's meta, texts, shapes, filters, a code shot's record and what its movie records, a tie). Each field is a
// setting (compared in the clip's or item's canonical form), compared by the snapshot in its own way (named), or left out with
// the reason. The settings' canonical forms are built from these
// tables, and scripts/check-edit-receipt.sh fails while any stored field is missing from its table (a new field is reported
// once someone says how it shows), or a table names a field that no longer exists: a field can't be skipped by accident, so
// a change to it can't read as "unchanged".
// What it doesn't: building the snapshot (EditSnapshotAdapter), the canonical form itself (EditSnapshotSettings).

enum EditSnapshotFields {
    /// How the receipt sees one stored field.
    enum Use: Equatable, Sendable {
        /// Part of the clip's or item's canonical settings (a clip's: on both its runs, or only on its sound's or picture's).
        case setting(Runs)
        /// Compared by the snapshot in its own way: where.
        case compared(String)
        /// Not compared: why (derived, temporary, or not seen or heard).
        case excluded(String)
    }

    enum Runs: Equatable, Sendable {
        case both, sound, picture
    }

    private static let notes = "notes for people and the AI: not seen or heard"

    static let timeline: [String: Use] = [
        "mainClips": .compared("V1's picture and sound tracks"),
        "mainHidden": .compared("V1's lane: hidden, and its pieces neither shown nor heard"),
        "mainMagnet": .excluded("a switch for later edits: the positions it gives are compared"),
        "mainVolume": .compared("V1's lane fader"),
        "masterVolume": .compared("the master fader (output master_volume)"),
        "overlayTracks": .compared("V2…: picture and sound tracks, lane faders, hiding and layer order"),
        "audioTracks": .compared("A1…: sound tracks, lane faders, hiding and layer order"),
        "subtitle": .compared("the original subtitle track: its cues and styles"),
        "subtitleHidden": .compared("output property subtitle_visible"),
        "translationHidden": .compared("output property translation_visible"),
        "subtitleLayout": .compared("output property subtitle_layout"),
        "translationLayout": .compared("output property translation_layout"),
        "projectSubtitleStyle": .compared("output property subtitle_style"),
        "subtitleHighlight": .compared("output property subtitle_highlight"),
        "subtitleMaxLines": .excluded("how subtitles generated later are cut: the cues there are are compared"),
        "subtitleURL": .excluded("where the subtitles were imported from: the cues are compared"),
        "subtitleCompanion": .compared("the translation track and hidden cues (EditSnapshotFields.companion)"),
        "shapes": .compared("items: shapes"),
        "textOverlays": .compared("items: texts"),
        "filters": .compared("items: filters"),
        "rulerMarkers": .excluded(notes),
        "canvasRatio": .compared("output canvas"),
        "frameRate": .compared("output frame_rate"),
        "production": .excluded("the film's public plan and status: not seen or heard"),
        "deliveryIntentions": .excluded("reviewed delivery findings: not seen or heard"),
        "minimumDuration": .compared("output ending and length"),
        "editingStyle": .excluded("which editing style the AI followed: not seen or heard")
    ]

    static let clip: [String: Use] = [
        "id": .compared("the runs' clips: lineage and ties"),
        "sourceURL": .compared("asset identity: the content hash, never the path"),
        "isAudioOnly": .compared("the run's kind of media"),
        "sourceStart": .compared("the run's source range"),
        "sourceDuration": .compared("the run's source range"),
        "speed": .compared("the run's speed"),
        "timelineStart": .compared("the run's position: moves and gaps"),
        "isMuted": .setting(.sound),
        "volume": .setting(.sound),
        "fadeInDuration": .compared("the sound's head edge"),
        "fadeOutDuration": .compared("the sound's tail edge"),
        "linkGroup": .compared("link relations and picture-sound pairs"),
        "transitionAfter": .compared("the transition's kind on both edges"),
        "transitionDuration": .compared("the transition's length on both edges"),
        "videoFadeInDuration": .compared("the picture's head edge"),
        "videoFadeOutDuration": .compared("the picture's tail edge"),
        "placement": .setting(.picture),
        "rotationDegrees": .setting(.picture),
        "opacity": .setting(.picture),
        "flippedHorizontally": .setting(.picture),
        "flippedVertically": .setting(.picture),
        "crop": .setting(.picture),
        "animation": .setting(.picture),
        "presetAnimation": .compared("the picture's edges: the entrance at the head, the exit at the tail"),
        "markers": .excluded(notes),
        "isHidden": .compared("the run's level: a hidden piece is neither shown nor heard"),
        "isScreenRecording": .setting(.picture),
        "volumeCurve": .setting(.sound),
        "soundScene": .setting(.sound),
        "voiceBandDB": .setting(.sound),
        "soundRole": .setting(.sound),
        "upscale": .compared("asset identity is the original's (with its offset); the tier is a picture setting"),
        "webMotion": .compared("asset identity: the record without its provenance (motionRecord); its movie: motionProvenance"),
        "info": .excluded("probed from the file: the file's content hash covers it"),
        "audioAssetDuration": .excluded("probed from the file: the file's content hash covers it"),
        "stillImageURL": .compared("a still's asset identity: its picture file"),
        "remoteKey": .excluded("the audio library's key: where to fetch the file again, not what plays"),
        "needsStillConversion": .excluded("temporary: a still still being converted"),
        "renderHoldHead": .excluded("only in the render copy, which the snapshot reads its pieces from"),
        "renderHoldTail": .excluded("only in the render copy, which the snapshot reads its pieces from"),
        "cutFrom": .excluded("which clip an edit cut this one from, for that edit's linkage; never saved"),
        "momentTie": tie
    ]

    /// A tie to a code shot's moment (code-shots plan 6.3): where the item plays is compared as always; the tie itself (`momentTie`), and
    /// whether the item is on its moment, followed it or was left off it, in the moments section.
    private static let tie: Use = .compared("the moments section: ties, followed, off_moment, near_moment (EditSnapshotFields.momentTie)")

    /// One tie's own values (`MomentTie`): another of any is another tie (EditMomentTies).
    static let momentTie: [String: Use] = [
        "shot": .compared("the shot it names; another piece of the same placement is the same shot"),
        "moment": .compared("the moment it names"),
        "anchor": .compared("the item's second tied to it"),
        "offset": .compared("how far from the moment that second sits")
    ]

    /// A code shot's record (`EditClip.webMotion`): everything but its provenance is its asset identity (the page, its parameters, its
    /// recipe and earlier pages), so another value is another render of the shot; its provenance is the movie's (`motionProvenance`).
    static let motionRecord: [String: Use] = {
        var table: [String: Use] = ["provenance": .compared("the shot's movie: EditSnapshotFields.motionProvenance")]
        for field in ["templateID", "name", "page", "parametersJSON", "parameterFields", "fonts", "duration", "hitTime", "width",
                      "height", "fps", "forcedFormat", "parts", "earlier"] {
            table[field] = .compared("the shot's asset identity: the record without its provenance (parts: motionParts)")
        }
        return table
    }()

    /// The recipe of a shot drawn in parts (`WebMotionClipRecord.parts`), and one of its parts.
    static let motionParts: [String: Use] = {
        var table: [String: Use] = [:]
        for field in ["frameCount", "encodes", "parts", "base", "format", "hasAlpha"] { table[field] = .compared("the shot's asset identity: its recipe") }
        return table
    }()
    static let motionPart: [String: Use] = [
        "start": .compared("the shot's asset identity: its recipe"),
        "end": .compared("the shot's asset identity: its recipe"),
        "encode": .compared("the shot's asset identity: its recipe"),
        "drawn": .excluded("what the part looked like as drawn: its movie's, whose key says when it was drawn elsewhere")
    ]

    /// What a code shot's movie records (`WebMotionClipRecord.provenance`): its key and where and how it was drawn are compared in
    /// the moments section (drawn again, a simpler drawing), its moments too.
    static let motionProvenance: [String: Use] = [
        "fingerprint": .compared("the movie's key: another under the same page is the shot drawn again"),
        "renderer": .compared("where it was drawn: another rendering environment"),
        "macOS": .compared("where it was drawn: another rendering environment"),
        "macOSBuild": .compared("where it was drawn: another rendering environment"),
        "webKit": .compared("where it was drawn: another rendering environment"),
        "fonts": .excluded("the fonts it drew with: part of the movie's key, which is compared"),
        "renderedAt": .excluded("when it was drawn: not what it shows"),
        "moments": .compared("the moments section: moved, new, gone, not shown (EditSnapshotFields.motionMoment)"),
        "method": .compared("the moments section: drawn with another or a simpler method (EditSnapshotFields.motionMethod)")
    ]

    /// How a code shot's movie was drawn (`WebMotionClipProvenance.method`).
    static let motionMethod: [String: Use] = [
        "used": .compared("another method under the same page is drawn again; a simpler one than wanted needs a look"),
        "wanted": .compared("the method the page asks for first: a simpler drawing than it needs a look"),
        "why": .excluded("what the render said about a simpler method: told with it (its reason), not what the film shows"),
        "kind": .excluded("that cause as a kind, for the person's words in the inspector: not what the film shows")
    ]

    /// One of a code shot's moments as its movie has it (`WebMotionClipProvenance.moments`).
    static let motionMoment: [String: Use] = [
        "name": .compared("which moment it is"),
        "frame": .excluded("the frame its time is: the time is compared"),
        "time": .compared("where it is in the page")
    ]

    static let lane: [String: Use] = [
        "id": .compared("the lane's identity: its tracks, fader, hiding and place in the layer order"),
        "clips": .compared("the lane's picture and sound tracks"),
        "isHidden": .compared("output hidden, and its pieces neither shown nor heard"),
        "colorIndex": .excluded("the lane's colour on the timeline: not in the film"),
        "volume": .compared("output fader")
    ]

    static let cue: [String: Use] = [
        "id": .compared("the cue's identity"),
        "index": .excluded("its number in a subtitle file, given again whenever one is written"),
        "start": .compared("the cue's span"),
        "end": .compared("the cue's span"),
        "text": .compared("the cue's text"),
        "styleName": .setting(.both),
        "layer": .setting(.both),
        "name": .setting(.both),
        "marginL": .setting(.both),
        "marginR": .setting(.both),
        "marginV": .setting(.both),
        "effect": .setting(.both),
        "rawOverride": .setting(.both),
        "words": .setting(.both)
    ]

    static let subtitleDocument: [String: Use] = [
        "cues": .compared("each cue, by id (EditSnapshotFields.cue)"),
        "styles": .compared("output property subtitle_styles / translation_styles"),
        "format": .excluded("the subtitle file's format: not drawn on the film"),
        "title": .excluded("the subtitle file's header: not drawn on the film"),
        "scriptInfo": .excluded("the subtitle file's header: not drawn on the film"),
        "eventsFormat": .excluded("the subtitle file's header: not drawn on the film"),
        "stylesFormat": .excluded("the subtitle file's header: not drawn on the film"),
        "associatedVideoPath": .excluded("which video the subtitle file came with: not drawn on the film")
    ]

    static let companion: [String: Use] = [
        "translation": .compared("the translation track: its cues and styles"),
        "targetLanguage": .excluded("a label for the translation's language: its cues are compared"),
        "sourceLanguage": .excluded("a label for the original's language: its cues are compared"),
        "origin": .excluded("where the subtitles came from: not drawn"),
        "generation": .excluded("how they were generated: the cues are compared"),
        "cueMeta": .compared("each line's place among the lines drawn with it (its source's lane orders them: the cue's stack)"),
        "translationLinks": .excluded("which original line a translated line comes from: not drawn"),
        "hiddenCueIDs": .compared("each cue's hidden flag")
    ]

    /// Each original line's meta (`SubtitleCompanion.cueMeta`, keyed by the line): a table of its own, so a new field of it is
    /// classified too (code-shots plan 6.3; it used to be one entry, where a new field would pass unseen).
    static let cueMeta: [String: Use] = [
        "recognitionConfidence": .excluded("how sure recognition was: not drawn"),
        "translationStale": .excluded("an old project's mark, read once when it opens: not drawn"),
        "origin": .excluded("whether a line was generated or edited by hand: the line's text is compared"),
        "readingSpeedWarning": .excluded("a warning for people and the AI: not drawn"),
        "provenance": .compared("which clip a line came from: its source's lane orders the lines drawn with it (the cue's stack)"),
        "tie": tie
    ]

    static let text: [String: Use] = item([
        "text", "centerX", "centerY", "boxWidth", "rotationDegrees", "style", "animation", "number", "row", "isHidden",
        "motionPreset"
    ])

    static let shape: [String: Use] = item([
        "kind", "color", "lineWidth", "centerX", "centerY", "width", "height", "rotationDegrees", "arcSweep", "isHidden",
        "isFilled", "coverAmount", "animation", "motionPreset"
    ])

    static let filter: [String: Use] = item(["preset", "strength", "layer", "isHidden"])

    /// A text's, shape's or filter's table: its id and timing compared on their own, its markers left out, the rest settings.
    private static func item(_ settings: [String]) -> [String: Use] {
        var table: [String: Use] = [
            "id": .compared("the item's identity"),
            "timelineStart": .compared("the item's span"),
            "duration": .compared("the item's span"),
            "markers": .excluded(notes),
            "momentTie": tie
        ]
        for field in settings { table[field] = .setting(.both) }
        return table
    }

    /// The fields of `table` its canonical settings leave out: everything that isn't a setting for these runs.
    static func notSettings(_ table: [String: Use], for runs: Runs = .both) -> Set<String> {
        Set(table.compactMap { field, use in
            if case .setting(let only) = use, only == .both || only == runs || runs == .both { return nil }
            return field
        })
    }
}
