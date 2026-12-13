import AVFoundation
import Foundation
import SrtFlowWebMotionKit

// Which movie a page becomes (docs/architecture/web-motion-renderer.md, section 8), through the real helper: opaque pages HEVC with every
// frame whole, see-through ones ProRes 4444 with alpha from their first frame on, also when they turn see-through late; and an HEVC encoder
// that isn't there, fails or hangs (`SRTFLOW_WEB_MOTION_TEST_HEVC`) never costs a render. Colours are read back from the decoded movies.

enum FormatChecks {
    static let breakHEVC = "SRTFLOW_WEB_MOTION_TEST_HEVC"

    static func run() async {
        section("Movie formats")
        TenBitChecks.run()
        await opaque()
        await thinLines()
        await alphaBorder()
        await turningClear()
        await forced()
        await brokenEncoder()
        await anyFrameRate()
        await neighbours()
        let left = (try? FileManager.default.contentsOfDirectory(atPath: Fixture.folder.path))?.filter { $0.hasPrefix(".skycut-web-motion") } ?? []
        check(left.isEmpty, "no staged movie is left behind (\(left))")
    }

    private static func opaque() async {
        let outcome = await render(Fixture.job(patches, name: "format-opaque"))
        guard let done = outcome.render, let file = await Movie.read(done.file),
              let frame = await MovieFrames.decode(done.file, frames: [0])[0] else {
            return check(false, "an opaque page renders (\(outcome.summary))")
        }
        check(done.result.movie == WebMotionMovieReport(format: .hevc) && !done.result.transparent, "an opaque page becomes HEVC "
            + "(\(String(describing: done.result.movie)))")
        check(file.codec == kCMVideoCodecType_HEVC && file.descriptions == 1 && file.alpha == .opaque, "…the file says so too (\(file))")
        check(file.samples == 12 && file.wholeFrames == 12, "…with 12 frames, every one whole: scrubbing needs no other frame (\(file))")
        check(await MediaKeyframeProbe.interval(of: done.file) == 0, "…so no optimized media is made from it")
        for (name, x, want, slack) in [("black", 20, (0, 0, 0), 0), ("white", 60, (255, 255, 255), 0), ("grey", 100, (128, 128, 128), 1),
                                       ("red", 140, (255, 0, 0), 2), ("green", 180, (0, 255, 0), 2), ("blue", 220, (0, 0, 255), 2),
                                       ("sand", 260, (222, 24, 176), 2)] {
            let got = frame.pixel(x: x, y: 90)
            check(abs(got.r - want.0) <= slack && abs(got.g - want.1) <= slack && abs(got.b - want.2) <= slack && got.a == 255,
                  "…\(name) plays back as drawn: \(got), expected \(want) ± \(slack)")
        }
    }

    /// One-pixel red lines on an odd and an even column and row: left to VideoToolbox, three of four colour samples are dropped and the odd
    /// ones come out grey.
    private static func thinLines() async {
        let outcome = await render(Fixture.job(lines, name: "format-lines"))
        guard let done = outcome.render, done.result.movie?.format == .hevc, let frame = await MovieFrames.decode(done.file, frames: [0])[0] else {
            return check(false, "the page of thin lines renders in HEVC (\(outcome.summary))")
        }
        for (name, x, y) in [("even column", 100, 60), ("odd column", 201, 60), ("even row", 40, 120), ("odd row", 40, 151)] {
            let got = frame.pixel(x: x, y: y)
            check(got.r - got.g > 40 && got.r - got.b > 40, "a one-pixel red line on an \(name) is still red (\(got))")
        }
    }

    /// Half-clear layers over an opaque fill round to 254 in WebKit; 253 is the first real transparency.
    private static func alphaBorder() async {
        let almost = await render(Fixture.job(sheet(alpha: 254), name: "format-254"))
        check(almost.render?.result.movie?.format == .hevc, "a page whose alpha is 254 everywhere counts as opaque "
            + "(\(almost.render.map { String(describing: $0.result.movie) } ?? almost.summary))")
        let clear = await render(Fixture.job(sheet(alpha: 253), name: "format-253"))
        check(clear.render?.result.movie == WebMotionMovieReport(format: .prores4444, clearAt: 0) && clear.render?.result.transparent == true,
              "one at 253 is see-through: ProRes 4444, from its first frame (\(clear.render.map { String(describing: $0.result.movie) } ?? clear.summary))")
        if let file = clear.render?.file { check(await Movie.read(file)?.alpha == .premultiplied, "…tagged as premultiplied alpha") }
    }

    /// Opaque until t = 0.5, then half clear. The encoder settles alpha with the first frame: started over, or the clear part is lost
    /// (docs/bugfixes/2026-12-13-web-motion-turning-clear-refused.md).
    private static func turningClear() async {
        let late = await render(Fixture.job(turningClear(at: 0.5), name: "format-late"))
        guard let done = late.render, let file = await Movie.read(done.file) else {
            return check(false, "a page that turns see-through half-way renders (\(late.summary))")
        }
        check(done.result.movie == WebMotionMovieReport(format: .prores4444, clearAt: 0.5), "a page that turns see-through at 0.5 s becomes "
            + "ProRes 4444 and says when (\(String(describing: done.result.movie)))")
        check(file.codec == kCMVideoCodecType_AppleProRes4444 && file.descriptions == 1 && file.alpha == .premultiplied && file.samples == 12,
              "…with alpha in the file from its first frame on (\(file))")
        let frames = await MovieFrames.decode(done.file, frames: [0, 11])
        check(frames[0]?.pixel(x: 160, y: 90).a == 255 && abs((frames[11]?.pixel(x: 160, y: 90).a ?? 0) - 128) <= 2,
              "…opaque at the start, half clear at the end (\(String(describing: frames[0]?.pixel(x: 160, y: 90))), "
              + "\(String(describing: frames[11]?.pixel(x: 160, y: 90))))")
        let whole = await render(Fixture.job(turningClear(at: 0), name: "format-from-start"))
        check(whole.render.map { Array($0.result.frameHashes[6...]) == Array(done.result.frameHashes[6...]) } == true,
              "…and its frames are those of the same page drawn once")
        let counting = await render(Fixture.job(countingDraws, name: "format-counting", limits: Fixture.tight))
        check(counting.rejected?.failure?.check == .sameTwice && counting.rejected?.failure?.time == 0,
              "a page that draws differently when started over fails \"same t twice\" at its first frame "
            + "(\(counting.rejected?.failure?.message.prefix(90) ?? "\(counting.summary)"))")
        // Frames 6, 7 and 8 are drawn at once; frame 6 turns the movie over, frame 8 fails, but only this first time.
        let once = await render(Fixture.job(errorOnce, name: "format-error-once", limits: Fixture.tight))
        check(once.rejected?.failure?.check == .noPageErrors && once.rejected?.failure?.message.contains("only once") == true,
              "an error drawn together with the first see-through frame isn't lost by starting over (\(once.rejected?.failure?.message ?? once.summary))")
    }

    private static func forced() async {
        var job = Fixture.job(patches, name: "format-forced")
        job.format = .prores4444
        let outcome = await render(job)
        guard let done = outcome.render, let file = await Movie.read(done.file) else { return check(false, "ProRes 4444 asked for renders (\(outcome.summary))") }
        check(done.result.movie == WebMotionMovieReport(format: .prores4444) && file.codec == kCMVideoCodecType_AppleProRes4444
              && file.alpha == .opaque, "an opaque page asked for in ProRes 4444 is that, without alpha (\(file))")
        job = Fixture.job(sheet(alpha: 128), name: "format-asked-hevc")
        job.format = .hevc
        let clear = await render(job)
        check(clear.render?.result.movie == WebMotionMovieReport(format: .prores4444, clearAt: 0),
              "a see-through page asked for in HEVC is ProRes 4444 all the same (\(clear.render.map { String(describing: $0.result.movie) } ?? clear.summary))")
    }

    private static func brokenEncoder() async {
        defer { Fixture.setEnvironment(breakHEVC, nil) }
        for (broken, says) in [("missing", "cannot write HEVC"), ("fails", "broken by the checks"), ("hangs", "took no frame for 1 s"),
                               ("unfinished", "did not finish the movie within 1 s")] {
            Fixture.setEnvironment(breakHEVC, broken)
            let outcome = await render(Fixture.job(patches, name: "format-\(broken)"))
            let movie = outcome.render?.result.movie
            check(movie?.format == .prores4444 && movie?.hevcProblem?.contains(says) == true && movie?.clearAt == nil,
                  "an HEVC encoder that's \(broken): the page renders in ProRes 4444 and says why "
                  + "(\(movie.map { String(describing: $0) } ?? outcome.summary))")
        }
        // The longest way round: HEVC not there or failing, ProRes without alpha begun, then the first see-through frame, nearly at the end.
        for broken in ["missing", "fails"] {
            Fixture.setEnvironment(breakHEVC, broken)
            let outcome = await render(Fixture.job(turningClear(at: 0.9), name: "format-three-\(broken)"))
            let file = await outcome.render.asyncMap { await Movie.read($0.file) } ?? nil
            check(outcome.render?.result.movie?.format == .prores4444 && (outcome.render?.result.movie?.clearAt ?? 0) > 0.9
                  && file?.alpha == .premultiplied && file?.samples == 12,
                  "…and a page that then turns see-through still gets its alpha (\(file.map { "\($0)" } ?? outcome.summary))")
        }
    }

    /// 1/29 s has no place among AVFoundation's usual 600 ticks a second: every frame must still sit at its own time.
    private static func anyFrameRate() async {
        for (fps, frames, page, format) in [(29, 29, patches, WebMotionMovieFormat.hevc), (29, 3, patches, .hevc), (29, 3, sheet(alpha: 128), .prores4444),
                                            (7, 7, patches, .hevc), (120, 120, patches, .hevc)] {
            let outcome = await render(Fixture.job(page, name: "format-fps-\(fps)-\(frames)-\(format)", fps: fps, duration: Double(frames) / Double(fps)))
            let file = await outcome.render.asyncMap { await Movie.read($0.file) } ?? nil
            check(outcome.render?.result.movie?.format == format && file?.samples == frames, "\(frames) frames at \(fps) a second render in \(format) "
                + "(\(file.map { "\($0)" } ?? outcome.summary))")
        }
    }

    /// Nothing beside the output is touched: started by hand with an ordinary name (numbered copies, a folder, a link whose target is gone), and
    /// through SkyCut's own call.
    private static func neighbours() async {
        let manager = FileManager.default, folder = Fixture.folder.appendingPathComponent("neighbours")
        let output = folder.appendingPathComponent("title.mov"), inside = folder.appendingPathComponent("title-2.mov/keep.txt")
        let link = folder.appendingPathComponent("title-3.mov"), gone = folder.appendingPathComponent("gone.mov")
        try? manager.createDirectory(at: inside.deletingLastPathComponent(), withIntermediateDirectories: true)
        let files = ["title-1.mov", "movie.mov", "1.mov", "2.mov"].map(folder.appendingPathComponent) + [inside]
        for file in files { try? Data("mine".utf8).write(to: file) }
        try? manager.createSymbolicLink(at: link, withDestinationURL: gone)
        let before = ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        func untouched() -> Bool {
            files.allSatisfy { (try? Data(contentsOf: $0)) == Data("mine".utf8) } && !manager.fileExists(atPath: gone.path)
                && (try? manager.destinationOfSymbolicLink(atPath: link.path)) == gone.path
                && ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() == (before + ["title.mov"]).sorted()
        }
        for (name, page) in [("an opaque page", patches), ("one that is started over", turningClear(at: 0.5))] {
            let request = Fixture.job(page, name: "neighbours").request(writingTo: output)
            let report = await WebMotionHelperProcess().run(request, helper: URL(fileURLWithPath: Fixture.helper), watch: .init())
            var accepted = false
            if case .finished(let result, _, _, _) = report.outcome { accepted = result?.accepted == true }
            check(accepted && untouched(), "the helper started by hand, \(name): everything beside the movie is as it was")
            var job = Fixture.job(page, name: "neighbours")
            job.output = output
            let outcome = await render(job)
            check(outcome.render != nil && untouched(), "the same through SkyCut's call (\(outcome.summary))")
        }
    }

    // MARK: Pages

    /// Flat patches 40 px wide over the whole height: black, white, grey, red, green, blue, a mixed colour, black.
    static let patches = page("background:linear-gradient(90deg,#000 0 40px,#fff 40px 80px,#808080 80px 120px,#f00 120px 160px,#0f0 160px 200px,"
        + "#00f 200px 240px,#de18b0 240px 280px,#000 280px)", draw: "")

    static let lines = page("background:linear-gradient(#f00,#f00) 100px 0/1px 100% no-repeat,linear-gradient(#f00,#f00) 201px 0/1px 100% no-repeat,"
        + "linear-gradient(#f00,#f00) 0 120px/100% 1px no-repeat,linear-gradient(#f00,#f00) 0 151px/100% 1px no-repeat,#000", draw: "")

    static func sheet(alpha: Int) -> String { page("background:rgba(32,64,96,\(Double(alpha) / 255))", draw: "") }

    static func turningClear(at second: Double) -> String { page("background:#204060", draw: "sheet.style.opacity = t < \(second) ? 1 : 0.5;") }

    /// Turns see-through at 0.5 s, and its colour counts the draws whatever t is.
    static let countingDraws = page("", draw: "window.n = (window.n || 0) + 1; sheet.style.background = 'rgb(' + window.n + ',64,96)'; "
        + "sheet.style.opacity = t < 0.5 ? 1 : 0.5;")

    /// Turns see-through at 0.5 s; the first time t = 0.667 s is drawn, it fails.
    static let errorOnce = page("background:#204060", draw: "if (t > 0.6 && t < 0.7 && !window.failed) { window.failed = true; throw new Error('only once'); } "
        + "sheet.style.opacity = t < 0.5 ? 1 : 0.5;")

    private static func page(_ style: String, draw: String) -> String {
        """
        <!doctype html><html><head><style>html,body{margin:0;background:transparent;overflow:hidden}
        #sheet{position:absolute;inset:0;\(style)}</style></head><body><div id="sheet"></div><script>
        const sheet = document.getElementById('sheet');
        window.motion = { duration: 1, frame(t) { \(draw) } };
        </script></body></html>
        """
    }
}

/// What a movie file says about itself, and how many of its samples are whole frames. Reads compressed samples on a plain queue.
struct Movie: CustomStringConvertible, Sendable {
    let codec: FourCharCode
    let descriptions: Int
    let alpha: SourceAlpha
    let samples: Int
    let wholeFrames: Int

    var description: String { "codec \(codec), \(descriptions) description(s), alpha \(alpha), \(samples) samples, \(wholeFrames) whole" }

    static func read(_ url: URL) async -> Movie? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let formats = try? await track.load(.formatDescriptions), let first = formats.first else { return nil }
        nonisolated(unsafe) let readerTrack = track
        let (samples, whole) = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: count(asset, readerTrack)) }
        }
        return Movie(codec: CMFormatDescriptionGetMediaSubType(first), descriptions: formats.count, alpha: SourceAlpha(format: first),
                     samples: samples, wholeFrames: whole)
    }

    private static func count(_ asset: AVAsset, _ track: AVAssetTrack) -> (Int, Int) {
        guard let reader = try? AVAssetReader(asset: asset) else { return (0, 0) }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        guard reader.startReading() else { return (0, 0) }
        var samples = 0, whole = 0
        while let sample = output.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            samples += 1
            if MediaKeyframeProbe.isSync(sample) { whole += 1 }
        }
        return (samples, whole)
    }
}

private extension Optional {
    func asyncMap<T>(_ transform: (Wrapped) async -> T) async -> T? {
        guard let self else { return nil }
        return await transform(self)
    }
}
