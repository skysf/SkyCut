import Foundation
import SrtFlowCore

// MARK: - A clip's, item's or cue's settings in canonical form, for the edit receipt (plan section 4.1)
//
// What it covers: "settings" are the fields EditSnapshotFields marks as settings, compared in canonical form (written with
// the project file's own coder, keys sorted). Sound runs leave out the picture's settings and picture runs the sound's, so
// a volume change is no picture change. Every other field is compared by the snapshot in its own way or left out for a
// reason, as the table says; scripts/check-edit-receipt.sh keeps the table complete. Also a whole-film property's canonical
// form (the subtitles' visibility, layout, style and highlight).
// What it doesn't: building the snapshot (EditSnapshotAdapter), which field is what (EditSnapshotFields).

enum EditSnapshotSettings {
    private static let clipForSound = EditSnapshotFields.notSettings(EditSnapshotFields.clip, for: .sound)
    private static let clipForPicture = EditSnapshotFields.notSettings(EditSnapshotFields.clip, for: .picture)
    private static let textFields = EditSnapshotFields.notSettings(EditSnapshotFields.text)
    private static let shapeFields = EditSnapshotFields.notSettings(EditSnapshotFields.shape)
    private static let filterFields = EditSnapshotFields.notSettings(EditSnapshotFields.filter)
    private static let cueFields = EditSnapshotFields.notSettings(EditSnapshotFields.cue)

    /// The clip's settings as one of its sound runs or picture runs sees them. A picture swapped to its upscaled file keeps its
    /// media identity (the original's) but not its settings: the tier is a picture setting.
    static func clip(_ clip: EditClip, picture: Bool) -> String {
        var extra: [String: Any] = [:]
        if picture, let upscale = clip.upscale { extra["upscaleTier"] = upscale.tier }
        // A code shot's record is the clip's media, compared there (EditSnapshotFields): its page isn't written here only to be dropped.
        var clip = clip
        clip.webMotion = nil
        return canonical(clip, dropping: picture ? clipForPicture : clipForSound, adding: extra)
    }

    static func text(_ value: TextOverlay) -> String { canonical(value, dropping: textFields) }
    static func shape(_ value: ShapeAnnotation) -> String { canonical(value, dropping: shapeFields) }
    static func filter(_ value: FilterClip) -> String { canonical(value, dropping: filterFields) }
    static func cue(_ value: SubtitleCue) -> String { canonical(value, dropping: cueFields) }

    /// A whole-film property as the output compares it: its canonical form, or "none".
    static func property<T: Encodable>(_ value: T?) -> String {
        guard let value else { return "none" }
        guard let data = try? VideoEditProjectIO.makeEncoder().encode(value),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let canonical = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .fragmentsAllowed]),
              let text = String(data: canonical, encoding: .utf8) else { return "unreadable" }
        return text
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
