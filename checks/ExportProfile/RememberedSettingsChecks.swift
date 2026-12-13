import Foundation
import SrtFlowCore
@testable import SrtFlow

// What a film is exported with when nobody chose anything, and settings remembered before that default changed (2026-12-13:
// docs/architecture/export-settings.md, section 6). The delivered file is read in Main: x264 writes the options it used into it.
enum RememberedSettingsChecks {
    private static let key = "videoEditExportSettings"

    /// What 0.18.84 stored once somebody had changed anything in the export panel: all of it, the default of then with it.
    private static func before(preset: String, resolution: String = "original", crf: Int = 23) -> Data {
        Data(#"{"crf":\#(crf),"resolution":"\#(resolution)","audio":{"mode":"copy","kbps":192},"preset":"\#(preset)","stripMetadata":false,"#.utf8)
            + Data(#""encoder":"softwareCRF","hardwareQuality":60,"frameRate":"original","fastStart":true}"#.utf8)
    }

    /// Before anything asks for the exporter: this run's own preferences hold what an older SkyCut left.
    static func seedOldSettings() { UserDefaults.standard.set(before(preset: "slow"), forKey: key) }

    @MainActor static func run(require: (Bool, String) -> Void) {
        let exporter = VideoEditExporter.shared
        require(exporter.settings == VideoEncodeSettings(preset: .medium) && exporter.advancedSettingsAreDefault,
                "settings remembered under the old default use the new one, in the exporter itself (\(exporter.settings.preset))")

        let empty = ScratchDefaults("export-settings-empty")
        defer { empty.remove() }
        require(ExportSettingsMemory.read(from: empty.defaults) == VideoEncodeSettings(preset: .medium), "nothing remembered: medium, the rest as ever")
        ExportSettingsMemory.write(VideoEncodeSettings(preset: .slow), to: empty.defaults)
        require(ExportSettingsMemory.read(from: empty.defaults).preset == .slow, "a slow picked on a Mac that remembered nothing stays")

        let old = ScratchDefaults("export-settings-old")
        defer { old.remove() }
        old.defaults.set(before(preset: "slow", resolution: "sd480", crf: 21), forKey: key)
        let moved = ExportSettingsMemory.read(from: old.defaults)
        require(moved == VideoEncodeSettings(crf: 21, preset: .medium, resolution: .sd480), "only the old default moves, the quality and the resolution stay (\(moved))")
        let stored = old.defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(VideoEncodeSettings.self, from: $0) }
        require(stored == moved && old.defaults.integer(forKey: key + "Defaults") == 2, "the first look writes it down, with the mark that keeps it from moving again")
        ExportSettingsMemory.write(VideoEncodeSettings(preset: .slow), to: old.defaults)
        require(ExportSettingsMemory.read(from: old.defaults).preset == .slow, "a slow picked since then stays")

        for preset in EncodePreset.allCases where preset != .slow {
            let chosen = ScratchDefaults("export-settings-chosen")
            defer { chosen.remove() }
            chosen.defaults.set(before(preset: preset.rawValue), forKey: key)
            require(ExportSettingsMemory.read(from: chosen.defaults).preset == preset, "\(preset.rawValue) was somebody's choice and stays")
        }

        require(VideoEncodeSettings.default.preset == .slow && EncodeQueue.compress.settings.preset == .slow && EncodeQueue.burnIn.settings.preset == .slow,
                "Compress and Burn In keep slow: they re-encode a finished video once to make it small")
    }

    /// The x264 options in a delivered file: how far it looked ahead tells `medium` (40 frames) from `slow` (50).
    static func lookahead(in file: URL) -> String? {
        guard let data = try? Data(contentsOf: file), let found = data.range(of: Data("rc_lookahead=".utf8)) else { return nil }
        return String(decoding: data[found.upperBound...].prefix(2), as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }
}
