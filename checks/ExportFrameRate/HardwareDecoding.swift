import CoreGraphics
import Foundation
import SrtFlowCore

// Which inputs an export decodes in hardware (VideoEditExportPlan.swift): SkyCut's own HEVC motion movies, once per file, and nothing else —
// not footage that happens to be HEVC, not a motion movie in ProRes. Both decoders give the same 10-bit frames, and the same command without
// hardware (what VideoEditExportRun falls back to) the same film. The clips are scaled on purpose: a full-size one is only rounded to 8
// bits, and ffmpeg dithers the two decoders' layouts in different patterns there (one level, in 8 % of the samples of a dark gradient).
// And the motion's colour must reach the film exactly, also over footage without colour tags, where ffmpeg converts it.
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
        // A Mac without the decoder (a CI machine may be one) lets ffmpeg fall back by itself: the two runs are then the same one twice.
        let log = run(ffmpegPath, ["-hide_banner", "-loglevel", "verbose", "-hwaccel", "videotoolbox", "-i", motion.path, "-frames:v", "1", "-f", "null", "-"]).1
        print("    the motion was decoded in \(log.contains("pixfmt:p010le") ? "hardware" : "software only: this Mac has no HEVC decoder for it")")
        let hard = film(plan, plan.arguments), soft = film(plan, software)
        check(hard?.count == 48 && hard == soft, "hardware and software decoding give the same film (\(hard?.count ?? 0) and \(soft?.count ?? 0) "
            + "frames, \(zip(hard ?? [], soft ?? []).filter { $0 != $1 }.count) differ)")

        state.overlayTracks = [EditLane(clips: [clear])]
        guard let plain = await self.plan(state, name: "software") else { return }
        defer { try? FileManager.default.removeItem(at: plain.workspace) }
        check(plain.softwareArguments == nil && !plain.arguments.contains("-hwaccel"), "a film without HEVC motion has one command, as before")
        await colour()
    }

    /// A flat dark BT.709 colour as a motion over footage without tags. The film then has no tags either, ffmpeg takes it for BT.601 and turns the
    /// motion into that: 54, 138, 116 becomes 53, 140, 116. ffmpeg's usual conversion gave 50, 140, 115.
    private static func colour() async {
        let hevc = ["-c:v", "libx265", "-x265-params", "keyint=1:log-level=error:qp=4", "-pix_fmt", "yuv420p10le", "-tag:v", "hvc1"]
        let flat = "color=black:size=320x180:rate=24:duration=1,format=yuv420p10le,geq=lum=216:cb=552:cr=464,"
            + "setparams=colorspace=bt709:color_primaries=bt709:color_trc=bt709:range=tv"
        guard let footage = make("untagged.mp4", ["-c:v", "libx264", "-pix_fmt", "yuv420p"], graph: "testsrc2=size=320x180:rate=24:duration=1"),
              let motion = make("flat-motion.mov", hevc, graph: flat) else { return }
        func isTagged(_ url: URL) -> Bool { run(ffmpegPath, ["-hide_banner", "-i", url.path]).1.contains("bt709") }
        check(isTagged(motion) && !isTagged(footage), "the colour case has a tagged motion over untagged footage")
        // Cropped at odd pixels a picture turns into RGBA first, which is a conversion of its own.
        let odd = ClipCrop(top: 23.0 / 180, bottom: 30.0 / 180, leading: 39.0 / 320, trailing: 40.0 / 320)
        for (name, scale, crop) in [("full size", 1.0, nil), ("half size", 0.5, nil), ("full size, cropped at odd pixels", 1.0, odd)] as [(String, Double, ClipCrop?)] {
            var state = TimelineState()
            state.frameRate = .fps24
            state.mainClips = [clip(footage, at: 0, length: 1, motion: false)]
            var over = clip(motion, at: 0, length: 1, motion: true)
            over.placement = ClipPlacement(centerX: 0.5, centerY: 0.5, width: scale, height: scale)
            over.crop = crop
            state.overlayTracks = [EditLane(clips: [over])]
            guard let plan = await plan(state, name: "colour") else { return }
            defer { try? FileManager.default.removeItem(at: plan.workspace) }
            guard run(ffmpegPath, plan.arguments).0 == 0 else { return check(false, "the colour film exports") }
            let spot = bytes(["-i", plan.tempOutput.path, "-vf", "select=eq(n\\,12),crop=2:2:iw/2:ih/2,format=yuv444p", "-frames:v", "1", "-f", "rawvideo", "-"])
            let got = spot.count == 12 ? [spot[0], spot[4], spot[8]].map(Int.init) : []
            check(got.count == 3 && zip(got, [53, 140, 116]).allSatisfy { abs($0 - $1) <= 1 }, "a motion at \(name) keeps its colour over untagged "
                + "footage: \(got), exact 53, 140, 116")
        }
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

    /// Each decoded frame's checksum; empty when ffmpeg failed.
    private static func sums(_ input: [String]) -> [String] {
        String(decoding: bytes(input + ["-f", "framemd5", "-"]), as: UTF8.self)
            .split(separator: "\n").filter { !$0.hasPrefix("#") }.map { String($0.split(separator: ",").last ?? "") }
    }

    /// What ffmpeg writes to stdout alone: its log may have lines of its own (no hardware decoder here) and is no picture.
    private static func bytes(_ input: [String]) -> Data {
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: ffmpegPath)
        process.arguments = ["-hide_banner", "-loglevel", "error", "-nostdin"] + input
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return Data() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : Data()
    }
}
