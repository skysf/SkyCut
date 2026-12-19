import AVFoundation
import Foundation
import SrtFlowShared
import SrtFlowWebMotionKit

// Drawing part of a shot (docs/plans/2026-12-18-code-shots.md, sections 7.3–7.8): frames 8..<16 of a 24-frame shot drawn
// with a new page, the rest kept from the movie that was there. The kept samples come out byte for byte (read here, not
// taken from the helper's word), retimed, under one format description; the seams are drawn and decoded; the moments are
// each part's. Refused, with the reason: a seam that differs, a see-through frame into HEVC, another format description, a
// replaced base, one moment name twice, past the caps. Recovery draws every encode from its source and gets the same
// frames, with each encode's boundary (and its alpha mark) where it was, also when a first frame was drawn over (lead-in).

enum PartChecks {
    static let range = 8..<16

    static func run() async {
        section("Drawing part of a shot")
        guard let base = await render(job(name: "part-base", parameters: ["moments": ["start": 0.25, "land": 1.5]])).render else {
            return check(false, "the whole shot renders")
        }
        await joined(base)
        await keepsSendingProgress()
        await refusals(base)
        await recovered(base)
        await alphaMarks()
        await transparencyFromTheFrames()
    }

    /// Codex CXSHOTS3 B8: a composite's transparency comes from its frames, never from the channel. A ProRes base whose only
    /// see-through frames are 8..<16 (its ground cleared there), with that range drawn opaque: the composite has alpha, yet no
    /// see-through frame; and without the kept movie's record it says so: unmeasured.
    private static func transparencyFromTheFrames() async {
        guard let base = await render(job(name: "clear-base", parameters: ["clear": [0.6, 1.3]])).render else {
            return check(false, "a shot see-through in frames 8..<16 renders")
        }
        check(base.result.seeThroughFrames == Array(range) && base.result.movie?.format == .prores4444,
              "its receipt keeps the see-through frames: \(base.result.seeThroughFrames.map { "\($0)" } ?? "none")")
        let run = await render(job(name: "clear-filled", composite: rangeOver(base)))
        guard let part = run.render else { return check(false, "the range drawn opaque is accepted: \(run.summary)") }
        check(!part.result.transparent && part.result.seeThroughFrames == [] && part.result.movie?.clearAt == nil,
              "the composite with alpha but no see-through frame left is not transparent and has no first clear frame")
        var unrecorded = rangeOver(base)
        unrecorded.base?.seeThroughFrames = nil
        let unknown = await render(job(name: "clear-unrecorded", composite: unrecorded))
        // A failed render has no fields at all: it must render before its nils mean "unmeasured" (Codex CXSHOTS4 C13).
        guard let measured = unknown.render else { return check(false, "the range over a kept movie with no record of its frames renders: \(unknown.summary)") }
        check(measured.result.seeThroughFrames == nil && measured.result.movie?.clearAt == nil,
              "…and with no record of the kept frames, its transparency is unmeasured (nil), never guessed: \(unknown.summary)")
    }

    /// 2 s at 12 fps, 128 × 128: a box moving over a ground; amber inside `amber` (seconds), clear inside `clear`.
    static let page = """
        <!doctype html><html><body style="margin:0;background:transparent"><canvas id="c"></canvas><script>
        const P = MOTION_PARAMS, c = document.getElementById('c'), W = MOTION_RENDER.pixelWidth, H = MOTION_RENDER.pixelHeight;
        c.width = W; c.height = H; c.style.width = '100%'; c.style.height = '100%';
        const ctx = c.getContext('2d');
        const inside = (t, r) => !!r && t >= r[0] && t < r[1];
        window.motion = { moments: P.moments || {}, frame(t) {
          // A frame's own work (a fixed count: the clock's time doesn't pass inside a frame).
          let work = 0;
          for (let i = 0; i < (P.work || 0); i += 1) work += Math.sqrt(i);
          ctx.clearRect(0, 0, W + (work < 0 ? 1 : 0), H);
          if (!inside(t, P.clear)) { ctx.fillStyle = P.ground || '#204060'; ctx.fillRect(0, 0, W, H); }
          if (P.corner) { ctx.clearRect(0, 0, 8, 8); ctx.fillStyle = '#ffffff'; ctx.fillRect(0, 0, 8, 8); }
          ctx.fillStyle = inside(t, P.amber) ? '#ffbf00' : '#e0e0e0';
          ctx.fillRect(10 + t * 40, 40, 30, 30);
        } };
        </script></body></html>
        """

    static func job(name: String, parameters: [String: Any] = [:], composite: WebMotionComposite? = nil,
                    format: WebMotionFormatRequest = .auto) -> WebMotionJob {
        var job = Fixture.job(page, name: name, width: 128, height: 128, fps: 12, duration: 2, parameters: parameters)
        job.composite = composite
        job.format = format
        return job
    }

    static func base(of render: WebMotionRender) -> WebMotionBase {
        WebMotionBase(path: render.file.path, file: WebMotionFileIdentity.of(render.file)!, sha256: render.result.movieSHA256 ?? "",
                      frameHashes: render.result.frameHashes, blankFrames: render.result.blankFrames, moments: render.result.moments ?? [],
                      seeThroughFrames: render.result.seeThroughFrames)
    }

    static func rangeOver(_ render: WebMotionRender) -> WebMotionComposite {
        WebMotionComposite(encodes: [WebMotionEncodePlan(source: 0, firstFrame: range.lowerBound, frames: [range])], base: base(of: render))
    }

    private static func joined(_ base: WebMotionRender) async {
        let amber: [String: Any] = ["amber": [0.6, 1.3], "moments": ["glow": 1.0, "land": 1.5]]
        let run = await render(job(name: "part-joined", parameters: amber, composite: rangeOver(base)))
        guard let part = run.render, let report = part.result.part else { return check(false, "a range render is accepted: \(run.summary)") }
        check(part.result.passedEveryCheck && report.keptByteForByte == true && report.seamFramesDrawn == 4 && report.seamFramesDecoded == 8
                && report.drawn == [range] && report.base == base.result.movieSHA256,
              "frames 8..<16 drawn, the rest kept byte for byte, seams drawn at 4 frames and decoded at 8: \(report)")
        let kept = (0..<24).filter { !range.contains($0) }
        check(kept.allSatisfy { part.result.frameHashes[$0] == base.result.frameHashes[$0] }
                && range.allSatisfy { part.result.frameHashes[$0] != base.result.frameHashes[$0] },
              "the receipt keeps the kept frames' hashes and has the new frames' own")
        let samples = await Samples.read(part.file), original = await Samples.read(base.file)
        check(samples.count == 24 && kept.allSatisfy { samples[$0].bytes == original[$0].bytes }
                && samples.enumerated().allSatisfy { $0.element.time == CMTime(value: Int64($0.offset), timescale: 12) },
              "read here: every kept sample has the base's bytes, and every sample sits at its frame's time")
        check(await Samples.descriptions(part.file) == 1 && part.result.movie?.format == base.result.movie?.format,
              "one format description, the kept movie's format (\(part.result.movie?.format.rawValue ?? "?"))")
        let decoded = await MovieFrames.decode(part.file, frames: [7, 8, 15, 16])
        let amberAt = { (frame: Int) in decoded[frame]?.pixel(x: Int(10 + Double(frame) / 12 * 40) + 15, y: 55).r ?? 0 }
        check(amberAt(8) > 200 && amberAt(15) > 200 && amberAt(7) < 240 && decoded[7]?.pixel(x: 64, y: 110).b ?? 0 > 80,
              "the new frames are the new page's, the kept ones the old page's")
        check(part.result.moments == [WebMotionMoment(name: "start", frame: 3, time: 0.25), WebMotionMoment(name: "glow", frame: 12, time: 1),
                                      WebMotionMoment(name: "land", frame: 18, time: 1.5)],
              "moments: the kept frames' from the kept movie, the range's from the new page: \(part.result.moments ?? [])")
        check(part.result.movieSHA256 != nil, "the composite's movie is hashed for its receipt")
    }

    /// A long composite under a watch that stops a helper silent for 4 s: it keeps sending progress while it draws, joins, proves and hashes
    /// (SkyCut's stall backstop would otherwise stop a real range render of a long shot). Only the watch is impatient (its grace is below
    /// zero): each frame has the limits every render has, so one slow capture on a busy runner isn't what fails (2026-12-19: 1 s wasn't
    /// enough on GitHub's).
    private static func keepsSendingProgress() async {
        let silence = 4.0, limits = WebMotionLimits.standard(frames: 120)
        // About 60 ms of work a frame: 104 frames on three page instances take a few seconds. A Mac that draws the whole shot faster gets more
        // work in the range (work changes no pixel), so the range outlasts the watch's patience there too.
        var long = job(name: "part-long-base", parameters: ["work": 40_000_000])
        long.duration = 10
        let whole = ProcessInfo.processInfo.systemUptime
        guard let base = await render(long).render else { return check(false, "a 10 s shot renders") }
        let work = Int(40_000_000 * max(1, min(8, 2.5 * silence / (ProcessInfo.processInfo.systemUptime - whole))))
        var part = job(name: "part-long", parameters: ["amber": [0.6, 9.3], "work": work], composite: WebMotionComposite(
            encodes: [WebMotionEncodePlan(source: 0, firstFrame: 8, frames: [8..<112])], base: Self.base(of: base)))
        part.duration = 10
        part.limits = limits
        var watch = WebMotionHelperProcess.Watch()
        watch.grace = silence - max(limits.load, limits.script + 2 * limits.snapshot)
        let started = ProcessInfo.processInfo.systemUptime
        let run = await render(part, watch: watch)
        let seconds = ProcessInfo.processInfo.systemUptime - started
        check(run.render?.result.part?.drawn == [8..<112] && seconds > silence,
              "a 104-frame range taking " + String(format: "%.1f", seconds) + " s keeps sending progress (never stopped as stalled): \(run.summary)")
    }

    private static func refusals(_ base: WebMotionRender) async {
        let seam = await render(job(name: "part-seam", parameters: ["amber": [0.55, 1.3]], composite: rangeOver(base)))
        if case .failed(.partRefused(let refusal)) = seam {
            check(refusal.reason == .seamsDiffer && refusal.message.contains("frame 7") && refusal.time.map { abs($0 - 7.0 / 12) < 1e-9 } == true,
                  "a change reaching a kept frame is refused at that seam, by frame and time: \(refusal.message)")
        } else { check(false, "a seam that differs is refused: \(seam.summary)") }
        let clear = await render(job(name: "part-clear", parameters: ["clear": [0.6, 1.3]], composite: rangeOver(base)))
        if case .failed(.partRefused(let refusal)) = clear { check(refusal.reason == .seeThrough, "a see-through frame into HEVC is refused: \(refusal.message)") }
        else { check(false, "a see-through range in an opaque movie is refused: \(clear.summary)") }
        let twice = await render(job(name: "part-twice", parameters: ["amber": [0.6, 1.3], "moments": ["land": 1.0]], composite: rangeOver(base)))
        if case .failed(.partRefused(let refusal)) = twice { check(refusal.reason == .momentTwice, "one moment name in the kept frames and the range is refused") }
        else { check(false, "one moment name twice is refused: \(twice.summary)") }
        await otherDescription()
        await replacedBase(base)
        var tooMany = rangeOver(base)
        tooMany.earlier = Array(repeating: WebMotionSource(html: page, parametersJSON: "{}"), count: 4)
        let caps = await render(job(name: "part-caps", composite: tooMany))
        check(caps.summary.contains("at most 3 earlier pages"), "past the caps (4 earlier pages) is refused before anything renders: \(caps.summary)")
    }

    /// A ProRes base without alpha, and new frames tagged BT.601: one movie can't hold both descriptions.
    private static func otherDescription() async {
        guard let prores = await render(job(name: "part-prores", format: .prores4444)).render else { return check(false, "a ProRes base renders") }
        Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_COLOUR", "601")
        let run = await render(job(name: "part-601", parameters: ["amber": [0.6, 1.3]], composite: rangeOver(prores)))
        Fixture.setEnvironment("SRTFLOW_WEB_MOTION_TEST_COLOUR", nil)
        if case .failed(.partRefused(let refusal)) = run { check(refusal.reason == .formatDiffers, "another format description is refused: \(refusal.message)") }
        else { check(false, "new frames with another format description are refused: \(run.summary)") }
    }

    private static func replacedBase(_ base: WebMotionRender) async {
        let copy = Fixture.folder.appendingPathComponent("part-replaced.mov")
        try? FileManager.default.removeItem(at: copy)
        try? FileManager.default.copyItem(at: base.file, to: copy)
        var composite = rangeOver(base)
        composite.base?.path = copy.path
        let run = await render(job(name: "part-replaced", parameters: ["amber": [0.6, 1.3]], composite: composite))
        if case .failed(.partRefused(let refusal)) = run { check(refusal.reason == .baseChanged, "a base that isn't the receipt's file is refused: \(refusal.message)") }
        else { check(false, "a replaced base is refused: \(run.summary)") }
    }

    /// The composite's recipe drawn again encode by encode (recovery): the same frames drawn, no frame kept.
    private static func recovered(_ base: WebMotionRender) async {
        let amber: [String: Any] = ["amber": [0.6, 1.3], "moments": ["glow": 1.0]]
        guard let part = await render(job(name: "part-for-recovery", parameters: amber, composite: rangeOver(base))).render,
              case .success(let overlay) = MotionRecipe.whole(frameCount: 24).overlay(range) else { return check(false, "a composite to recover") }
        let earlier = WebMotionSource(html: page, parametersJSON: String(data: try! JSONSerialization.data(withJSONObject: ["moments": ["start": 0.25, "land": 1.5]]), encoding: .utf8)!)
        let plans = overlay.recipe.encodePlans().map { WebMotionEncodePlan(source: $0.source, firstFrame: $0.firstFrame, frames: $0.frames) }
        let again = await render(job(name: "part-recovered", parameters: amber,
                                     composite: WebMotionComposite(earlier: [earlier], encodes: plans, base: nil,
                                                                   format: base.result.movie?.format ?? .hevc, hasAlpha: false)))
        guard let recovered = again.render else { return check(false, "a composite is drawn again from its recipe: \(again.summary)") }
        check(recovered.result.frameHashes == part.result.frameHashes && recovered.result.part?.keptByteForByte == nil
                && recovered.result.moments == part.result.moments,
              "recovery draws every encode from its source: the same frames drawn and the same moments, nothing kept")
        check(recovered.result.part?.firstFrames == [8, 0] && recovered.result.part?.seamFramesDecoded == 8,
              "…each encode starting where it did, the joins decoded: \(String(describing: recovered.result.part))")
    }

    /// With alpha (ProRes 4444): a range over a base, then a range over frame 0 and into the first range, so two encodes start
    /// on frames drawn over (lead-ins). Recovery reproduces every boundary and its mark: the decoded frames are the composite's.
    private static func alphaMarks() async {
        // See-through, with an opaque white corner: the mark (the corner at most 254) shows in exactly the frames an encode began with.
        let ground: [String: Any] = ["ground": "rgba(32,64,96,0.5)", "corner": true]
        guard let base = await render(job(name: "alpha-base", parameters: ground)).render else { return check(false, "a see-through shot renders") }
        var first = ground
        first["amber"] = [0.6, 1.3]
        guard let one = await render(job(name: "alpha-one", parameters: first, composite: rangeOver(base))).render else {
            return check(false, "a range over a see-through shot is accepted")
        }
        check(one.result.transparent && one.result.seeThroughFrames == Array(0..<24) && one.result.movie?.clearAt == 0,
              "a see-through range over a see-through shot: every frame see-through, the first at 0 s")
        var second = ground
        second["amber"] = [0.0, 1.3]
        let over = WebMotionComposite(encodes: [WebMotionEncodePlan(source: 0, firstFrame: 0, frames: [0..<12])], base: Self.base(of: one))
        guard let two = await render(job(name: "alpha-two", parameters: second, composite: over)).render else {
            return check(false, "a second range over the composite is accepted")
        }
        guard case .success(let a) = MotionRecipe.whole(frameCount: 24).overlay(range), case .success(let b) = a.recipe.overlay(0..<12) else {
            return check(false, "the recipe of two ranges")
        }
        let plans = b.recipe.encodePlans()
        check(plans.map(\.leadIn) == [false, true, true], "two encodes start on frames drawn over: \(plans.map(\.leadIn))")
        let earlier = [first, ground].map { WebMotionSource(html: page, parametersJSON: String(data: try! JSONSerialization.data(withJSONObject: $0), encoding: .utf8)!) }
        let again = await render(job(name: "alpha-recovered", parameters: second, composite: WebMotionComposite(
            earlier: earlier, encodes: plans.map { WebMotionEncodePlan(source: $0.source, firstFrame: $0.firstFrame, frames: $0.frames) },
            base: nil, format: .prores4444, hasAlpha: true)))
        guard let recovered = again.render else { return check(false, "the two-range composite is drawn again: \(again.summary)") }
        check(recovered.result.frameHashes == two.result.frameHashes, "recovery draws the same frames, lead-ins kept out")
        let boundaries: Set<Int> = [0, 11, 12, 15, 16, 23]
        let a1 = await MovieFrames.decode(two.file, frames: boundaries), b1 = await MovieFrames.decode(recovered.file, frames: boundaries)
        check(boundaries.allSatisfy { frame in a1[frame].flatMap { x in b1[frame].map { x.difference(to: $0).maximum == 0 } } == true },
              "…and every boundary decodes exactly as in the composite, alpha marks included")
    }
}

/// A movie's compressed samples, read here (passthrough), to check the helper's claims for ourselves.
enum Samples {
    struct Sample { let bytes: Data; let time: CMTime }

    static func read(_ url: URL) async -> [Sample] {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return [] }
        let job = Job(asset: asset, track: track)
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: job.read()) }
        }
    }

    private struct Job: @unchecked Sendable {
        let asset: AVAsset
        let track: AVAssetTrack
        func read() -> [Sample] { Samples.readBlocking(asset, track) }
    }

    private static func readBlocking(_ asset: AVAsset, _ track: AVAssetTrack) -> [Sample] {
        guard let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        guard reader.startReading() else { return [] }
        var samples: [Sample] = []
        while let buffer = output.copyNextSampleBuffer() {
            for index in 0..<CMSampleBufferGetNumSamples(buffer) {
                var single: CMSampleBuffer?
                guard CMSampleBufferCopySampleBufferForRange(allocator: nil, sampleBuffer: buffer, sampleRange: CFRange(location: index, length: 1),
                                                             sampleBufferOut: &single) == noErr, let sample = single,
                      let block = CMSampleBufferGetDataBuffer(sample) else { continue }
                var data = Data(count: CMBlockBufferGetDataLength(block))
                _ = data.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
                samples.append(Sample(bytes: data, time: CMSampleBufferGetPresentationTimeStamp(sample)))
            }
        }
        return samples
    }

    static func descriptions(_ url: URL) async -> Int {
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first else { return 0 }
        return (try? await track.load(.formatDescriptions).count) ?? 0
    }
}
