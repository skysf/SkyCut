import CoreGraphics
import Foundation
import SrtFlowCore

// Which inputs an export decodes in hardware (VideoEditExportPlan.swift): SkyCut's own HEVC motion movies, once per file, and nothing else —
// not footage that happens to be HEVC, not a motion movie in ProRes. Both decoders give the same 10-bit frames, and the same command without
// hardware (what VideoEditExportRun falls back to) the same film. The clips are scaled on purpose: a full-size one is only rounded to 8
// bits, and ffmpeg dithers the two decoders' layouts in different patterns there (one level, in 8 % of the samples of a dark gradient).
enum HardwareDecodingChecks {
    private static let size = CGSize(width: 320, height: 180)

    static func runAll() async {
        let hevc = ["-c:v", "libx265", "-x265-params", "keyint=1:log-level=error", "-pix_fmt", "yuv420p10le", "-tag:v", "hvc1"]
        guard let footage = make("hevc-footage.mov", hevc, graph: "testsrc2=size=320x180:rate=24:duration=3"),
              let motion = make("hevc-motion.mov", hevc, graph: "testsrc=size=320x180:rate=24:duration=3"),
              let prores = make("prores-motion.mov", ["-c:v", "prores_ks", "-profile:v", "4444", "-pix_fmt", "yuva444p10le"],
                                graph: "color=red@0.5:size=320x180:rate=24:duration=3,format=yuva444p10le") else { return }
        var state = TimelineState()
        state.frameRate = .fps24
        state.mainClips = [clip(footage, at: 0, length: 2, motion: false)]
        var first = clip(motion, at: 0.25, length: 0.5, motion: true), second = clip(motion, at: 1.25, length: 0.5, motion: true)
        first.placement = ClipPlacement(centerX: 0.25, centerY: 0.25, width: 0.5, height: 0.5)
        second.sourceStart = 1
        second.placement = first.placement
        var clear = clip(prores, at: 0.5, length: 1, motion: true)
        clear.placement = ClipPlacement(centerX: 0.75, centerY: 0.75, width: 0.5, height: 0.5)
        state.overlayTracks = [EditLane(clips: [first, second]), EditLane(clips: [clear])]

        guard let plan = await plan(state, name: "hardware") else { return }
        defer { try? FileManager.default.removeItem(at: plan.workspace) }
        let inputs = plan.arguments.indices.filter { plan.arguments[$0] == "-i" }
        let inHardware = inputs.filter { $0 >= 2 && Array(plan.arguments[($0 - 2)..<$0]) == ["-hwaccel", "videotoolbox"] }.map { plan.arguments[$0 + 1] }
        check(inHardware == [motion.path], "only the HEVC motion movie is decoded in hardware, once for both of its clips (\(inHardware))")
        check(plan.arguments.filter { $0 == "-hwaccel" }.count == 1, "no other input gets a hardware decoder")
        check(inputs.contains { plan.arguments[$0 + 1] == footage.path } && inputs.contains { plan.arguments[$0 + 1] == prores.path },
              "the HEVC footage and the ProRes motion are inputs as well")
        guard let software = plan.softwareArguments else { return check(false, "such a plan has its command without hardware") }
        check(software == plan.arguments.filter { $0 != "-hwaccel" && $0 != "videotoolbox" }, "…which is the same one minus the hardware decoder")

        let decoded = [["-hwaccel", "videotoolbox"], []].map { decoder in
            sums(decoder + ["-i", motion.path, "-vf", "format=yuv420p10le"])
        }
        check(decoded[0].count == 72 && decoded[0] == decoded[1], "hardware and software decode the motion movie to the same 10-bit frames "
            + "(\(decoded[0].count) and \(decoded[1].count))")
        let hard = film(plan, plan.arguments), soft = film(plan, software)
        check(hard?.count == 48 && hard == soft, "hardware and software decoding give the same film (\(hard?.count ?? 0) and \(soft?.count ?? 0) "
            + "frames, \(zip(hard ?? [], soft ?? []).filter { $0 != $1 }.count) differ)")

        state.overlayTracks = [EditLane(clips: [clear])]
        guard let plain = await self.plan(state, name: "software") else { return }
        defer { try? FileManager.default.removeItem(at: plain.workspace) }
        check(plain.softwareArguments == nil && !plain.arguments.contains("-hwaccel"), "a film without HEVC motion has one command, as before")
    }

    private static func clip(_ url: URL, at start: Double, length: Double, motion: Bool) -> EditClip {
        var clip = EditClip(sourceURL: url, sourceDuration: length, timelineStart: start, info: MediaInfo(
            duration: 3, displaySize: size, frameRate: 24, videoCodec: "unknown", audioCodec: nil, hasAudio: false, audioCanCopyToMP4: false, fileBytes: 1))
        if motion { clip.webMotion = WebMotionClipRecord(page: "<p>", duration: 3, width: 320, height: 180, fps: 24) }
        return clip
    }

    private static func make(_ name: String, _ codec: [String], graph: String) -> URL? {
        let url = root.appendingPathComponent(name)
        let (code, out) = run(ffmpegPath, ["-y", "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", graph] + codec + [url.path])
        check(code == 0, "hardware decoding source \(name): \(out.suffix(300))")
        return code == 0 ? url : nil
    }

    private static func plan(_ state: TimelineState, name: String) async -> VideoEditExportGraph.Plan? {
        var settings = VideoEncodeSettings()
        settings.preset = .veryfast
        do {
            return try await VideoEditExportGraph.plan(state: state, settings: settings, subtitleStyle: BurnInStyle(name: "check"),
                                                       subtitleFontURL: nil, output: root.appendingPathComponent(name + ".mp4"), watermark: nil)
        } catch {
            check(false, "hardware decoding plan \(name): \(error)")
            return nil
        }
    }

    /// Runs a command of the plan and returns each frame's checksum.
    private static func film(_ plan: VideoEditExportGraph.Plan, _ arguments: [String]) -> [String]? {
        let (code, out) = run(ffmpegPath, arguments)
        check(code == 0, "hardware decoding export: \(out.suffix(400))")
        guard code == 0 else { return nil }
        return sums(["-i", plan.tempOutput.path, "-map", "0:v"])
    }

    /// Each decoded frame's checksum.
    private static func sums(_ input: [String]) -> [String] {
        run(ffmpegPath, ["-hide_banner", "-loglevel", "error"] + input + ["-f", "framemd5", "-"]).1
            .split(separator: "\n").filter { !$0.hasPrefix("#") }.map { String($0.split(separator: ",").last ?? "") }
    }
}
