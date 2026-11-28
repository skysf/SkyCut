import Foundation
import SrtFlowCore

// Production exports of trimmed clips with 20 covers. Check the graph sent to FFmpeg,
// then use decoded frame numbers and pixel contrast to check the visible layers.
enum StackedCoverChecks {
    private static let sourceSeconds = 16

    private static func trimmedClip(_ source: URL) -> TimelineState {
        var state = TimelineState()
        state.frameRate = .fps24
        // Decoding the preroll leaves the cover chain waiting for its first input picture.
        state.mainClips = [EditClip(sourceURL: source, sourceStart: 14, sourceDuration: 1, timelineStart: 0,
                                    info: info(seconds: Double(sourceSeconds)))]
        return state
    }

    static func checkBlurs() async {
        guard let source = makeChecker(seconds: sourceSeconds) else { return }
        var state = trimmedClip(source)
        for i in 0..<20 {
            let start = i == 0 ? 0.0 : 0.5
            state.shapes.append(ShapeAnnotation(
                kind: .blur, timelineStart: start, duration: 1 - start,
                centerX: (Double(i % 5) + 0.5) / 5, centerY: (Double(i / 5) + 0.5) / 4,
                width: 0.15, height: 0.18, coverAmount: 54
            ))
        }
        guard let frames = await exportFrames(state, name: "stacked", blurs: 20, mosaics: 0) else { return }
        for (i, cover) in state.shapes.enumerated() {
            let x = Int(cover.centerX * canvas.width), y = Int(cover.centerY * canvas.height)
            // Pixels four apart are opposite checker squares. A blur smooths their contrast.
            let firstContrast = abs(frames[0].pixel(x, y).g - frames[0].pixel(x + 4, y).g)
            let lastContrast = abs(frames[23].pixel(x, y).g - frames[23].pixel(x + 4, y).g)
            check(i == 0 ? firstContrast < 30 : firstContrast > 120, "Cover \(i) has its expected state on the first frame.")
            check(lastContrast < 30, "Cover \(i) blurs its checker squares on the last frame.")
        }
    }

    static func checkGradedMix() async {
        guard let source = makeRedBlue(seconds: sourceSeconds) else { return }
        var state = trimmedClip(source)
        state.filters = [FilterClip(preset: .inkShadow, strength: 0.5, timelineStart: 0, duration: 1, layer: 0)]
        // Nine pairs cross the red/blue edge in the upper band. The last pair has its own rows for sampling.
        for _ in 0..<9 {
            for kind in [ShapeKind.blur, .mosaic] {
                state.shapes.append(ShapeAnnotation(kind: kind, timelineStart: 0, duration: 1,
                                                    centerX: 0.5, centerY: 0.15, width: 0.5, height: 0.2, coverAmount: 72))
            }
        }
        state.shapes.append(ShapeAnnotation(kind: .blur, timelineStart: 0, duration: 1,
                                            centerX: 0.5, centerY: 0.5, width: 0.5, height: 0.25, coverAmount: 36))
        // The 12-pixel cells start at x=82. The cell [154, 166) straddles the red/blue edge at x=160.
        state.shapes.append(ShapeAnnotation(kind: .mosaic, timelineStart: 0.25, duration: 0.5,
                                            centerX: 162.0 / 320, centerY: 0.6, width: 0.5, height: 0.4, coverAmount: 72))
        guard let frames = await exportFrames(state, name: "graded-stack", blurs: 10, mosaics: 10) else { return }

        let red = frames[12].pixel(100, 90)
        // Ink & Shadow is monochrome. At half strength the source red's R-B spread of 208 is halved.
        check(abs(red.r - red.b - 104) <= 18, "The overlap keeps the grade (red minus blue \(red.r - red.b)).")

        func edgeContrast(_ frame: Frame, row: Int) -> Int {
            abs(frame.pixel(156, row).r - frame.pixel(163, row).r)
        }
        for (number, frame) in frames.enumerated() {
            // Row 134 sees only the timed mosaic. Row 160 keeps the original graded step.
            let on = (6..<18).contains(number)
            let contrast = edgeContrast(frame, row: 134)
            let hardEdge = edgeContrast(frame, row: 160)
            let matchesWindow = on ? contrast <= 12 : abs(contrast - hardEdge) <= 16
            check(hardEdge > 80 && matchesWindow,
                  "Mosaic should be \(on ? "on" : "off") on frame \(number) (cell contrast \(contrast), bare edge \(hardEdge)).")
        }
        // In the overlap a blur leaves a slope. A mosaic over that blur makes the cell flat again.
        let blur = edgeContrast(frames[0], row: 90)
        let hardEdge = edgeContrast(frames[0], row: 160)
        check(blur > 18 && blur < hardEdge - 18, "Blur alone softens the edge (contrast \(blur), bare edge \(hardEdge)).")
        let both = edgeContrast(frames[12], row: 90)
        check(both <= 12, "Mosaic over blur leaves a flat cell in the overlap on frame 12 (contrast \(both)).")
    }

    private static func exportFrames(_ state: TimelineState, name: String, blurs: Int, mosaics: Int) async -> [Frame]? {
        guard let product = await export(state, name: "\(name).mp4", timeout: 15, inspectGraph: { graph in
            checkBranchOrder(graph, blurs: blurs, mosaics: mosaics)
        }) else { return nil }
        let raw = root.appendingPathComponent("\(name).rgb")
        let (code, message) = run(ffmpegPath, [
            "-v", "error", "-y", "-i", product.path, "-map", "0:v:0", "-fps_mode", "passthrough",
            "-pix_fmt", "rgb24", "-f", "rawvideo", raw.path
        ])
        guard code == 0, let data = try? Data(contentsOf: raw) else {
            check(false, "Could not decode \(name) in frame order. \(message.suffix(300))")
            return nil
        }
        let width = Int(canvas.width), height = Int(canvas.height)
        let bytesPerFrame = width * height * 3
        guard data.count == 24 * bytesPerFrame else {
            check(false, "\(name) must decode to 24 frames (got \(data.count / bytesPerFrame) whole frames and \(data.count % bytesPerFrame) trailing bytes).")
            return nil
        }
        return stride(from: 0, to: data.count, by: bytesPerFrame).map { offset in
            Frame(width: width, height: height, rgb: Array(data[offset..<(offset + bytesPerFrame)]))
        }
    }

    private static func checkBranchOrder(_ graph: String, blurs: Int, mosaics: Int) {
        let chains = graph.split(separator: ";")
        var blurCount = 0, mosaicCount = 0
        for (index, chain) in chains.enumerated() {
            guard let branch = chain.prefixMatch(of: #/\[([^\]]+)\]crop=[^,]+,(gblur|pixelize)=/#) else { continue }
            if branch.2 == "gblur" { blurCount += 1 } else { mosaicCount += 1 }
            let input = "[\(branch.1)]"
            let supplier = chains.firstIndex { candidate in
                guard let split = candidate.range(of: "]split") else { return false }
                return candidate[split.upperBound...].contains(input)
            }
            guard let supplier else {
                check(false, "Missing split supplying \(input) for \(branch.2).")
                continue
            }
            check(index < supplier, "\(input)crop + \(branch.2) must be declared before its supplying split.")
        }
        check(blurCount == blurs && mosaicCount == mosaics,
              "Expected \(blurs) crop + gblur and \(mosaics) crop + pixelize branches (found \(blurCount) and \(mosaicCount)).")
    }
}
