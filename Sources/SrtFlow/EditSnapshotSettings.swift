import Foundation

// MARK: - A clip's or item's settings in canonical form, for the edit receipt (docs/plans/2026-12-17-edit-receipt.md 4.1)
//
// What it covers: "settings" are a clip's fields other than its id, timeline start and source window, compared in canonical
// form (written with the project file's own coder, keys sorted). Left out: what the receipt compares on its own (the media,
// speed, hiding and level, fades and transitions at the edges, links), and what is derived or temporary (re-probed `info`,
// `audioAssetDuration`, still conversion, render holds) or changes nothing seen or heard (markers, the library key). Sound
// runs leave out the picture's fields and picture runs the sound's, so a volume change is no picture change. A field added
// to EditClip later counts as a setting by default: the receipt then reports more, never less.
// What it doesn't: building the snapshot (EditSnapshotAdapter).

enum EditSnapshotSettings {
    /// Never settings: compared elsewhere, derived, temporary, or not seen or heard.
    static let excluded: Set<String> = [
        "id", "timelineStart", "sourceStart", "sourceDuration", "speed", "isAudioOnly", "isHidden",
        "sourceURL", "stillImageURL", "upscale", "webMotion", "remoteKey", "info", "audioAssetDuration", "markers", "linkGroup",
        "fadeInDuration", "fadeOutDuration", "videoFadeInDuration", "videoFadeOutDuration", "transitionAfter", "transitionDuration"
    ]
    /// Only the sound's settings.
    static let soundOnly: Set<String> = ["isMuted", "volume", "volumeCurve", "soundScene", "voiceBandDB", "soundRole"]
    /// Only the picture's settings.
    static let pictureOnly: Set<String> = [
        "placement", "rotationDegrees", "opacity", "flippedHorizontally", "flippedVertically", "crop", "animation",
        "presetAnimation", "isScreenRecording"
    ]

    /// The clip's settings as one of its sound runs or picture runs sees them. A picture swapped to its upscaled file keeps its
    /// media identity (the original's) but not its settings: the tier is a picture setting.
    static func clip(_ clip: EditClip, picture: Bool) -> String {
        var extra: [String: Any] = [:]
        if picture, let upscale = clip.upscale { extra["upscaleTier"] = upscale.tier }
        return canonical(clip, dropping: excluded.union(picture ? soundOnly : pictureOnly), adding: extra)
    }

    /// A text, shape or filter: everything but its id and timing.
    static func item<T: Encodable>(_ value: T) -> String {
        canonical(value, dropping: ["id", "timelineStart", "duration", "timelineEnd", "start", "end"])
    }

    /// The value as the project file writes it, keys sorted, without `dropping`, with `adding`.
    static func canonical<T: Encodable>(_ value: T, dropping: Set<String>, adding: [String: Any] = [:]) -> String {
        guard let data = try? VideoEditProjectIO.makeEncoder().encode(value),
              var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return "unreadable" }
        for key in dropping { object[key] = nil }
        for (key, value) in adding { object[key] = value }
        guard let canonical = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: canonical, encoding: .utf8) else { return "unreadable" }
        return text
    }
}
