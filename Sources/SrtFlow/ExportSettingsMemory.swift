import Foundation
import SrtFlowCore

// MARK: - The film export's own default settings, and how the remembered ones are read and written
//
// Owns: what a film is exported with when nobody chose anything (`standard`), the two UserDefaults keys, and the one-time move of settings that
// were remembered under the old default. Doesn't own: what the settings mean (SrtFlowCore), the panel (VideoEditExportSheet), one AI export's
// own settings (AIExportOptions), Compress and Burn In (EncodeQueueMemory): those re-encode a finished video once to make it small, and keep `slow`.
enum ExportSettingsMemory {
    /// x264 `medium` instead of `slow` (the user, 2026-12-13: exports as fast as possible): the same film minute took 31 s instead of 45, the
    /// file 1 to 2 % bigger, the picture within 0.25 dB (docs/architecture/export-settings.md, section 6).
    static let standard = VideoEncodeSettings(preset: .medium)

    private static let settingsKey = "videoEditExportSettings"
    /// Which default the stored settings were written under. Absent: before `medium`.
    private static let defaultsKey = "videoEditExportSettingsDefaults"
    private static let current = 2

    /// The remembered settings, or the default. Changing anything in the panel stored all of it, the old default `slow` with it, so a new default
    /// alone would never reach whoever once picked a resolution: such a `slow` becomes `medium` once. Every other preset was somebody's choice and
    /// stays, and so does a `slow` picked since. A `slow` picked by hand before looks the same and moves too: it costs 1 to 2 % of the file's size.
    static func read(from defaults: UserDefaults = .standard) -> VideoEncodeSettings {
        guard let data = defaults.data(forKey: settingsKey), var settings = try? JSONDecoder().decode(VideoEncodeSettings.self, from: data) else {
            return standard
        }
        if defaults.integer(forKey: defaultsKey) < current, settings.preset == .slow {
            settings.preset = standard.preset
            write(settings, to: defaults)
        }
        return settings
    }

    static func write(_ settings: VideoEncodeSettings, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: settingsKey)
        defaults.set(current, forKey: defaultsKey)
    }
}
