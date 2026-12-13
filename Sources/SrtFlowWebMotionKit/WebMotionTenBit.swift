import Foundation

// MARK: - A page's frame as the HEVC encoder takes it (pure)
//
// Owns: turning 8-bit BGRA into 10-bit 4:2:0 video range BT.709 (`x420`: a plane of luma, a plane of Cb Cr pairs half as wide and high, each
// value in the high 10 bits of 16). Both steps are done here because the system's own lose colour (measured 2026-12-13):
//   - the conversion goes through 8-bit YUV and repeats bits: white 943 instead of 940, colour 513 instead of 512, so black came back 1,0,1;
//   - given full colour, VideoToolbox keeps one colour sample of four and drops the others: a one-pixel coloured line on an odd column turned
//     grey, and thin coloured letters got a fringe. Here the four are averaged, with the usual filter for this, where players expect them:
//     on the left column of each pair, between its two rows. That is as close to the page as what an export makes of a ProRes movie.
// Does not own: buffers and encoding (the helper's `FrameEncoder`). docs/architecture/web-motion-renderer.md, section 8.

public struct WebMotionTenBit {
    /// The weights × 2^20. Each colour row sums to 0 (a grey has no colour, exactly) and the luma row to 876 / 255 (black 64, white 940).
    /// Against exact arithmetic every one of the 2^24 colours rounds to the same value; only where the exact value lies on a half, to
    /// within a ten-thousandth, may it go to the other neighbour.
    private static let luma: (r: Int32, g: Int32, b: Int32) = (765_821, 2_576_270, 260_076)
    private static let blue: (r: Int64, g: Int64, b: Int64) = (-422_130, -1_420_074, 1_842_204)
    private static let red: (r: Int64, g: Int64, b: Int64) = (1_842_204, -1_673_285, -168_919)

    private let width: Int
    private let height: Int
    /// One row in separate channels, each with three more pixels at either end (the edge repeated): the filter's reach.
    private var line: [Int16]
    /// Every row with its colours halved across, × 32: R, G and B of the even columns.
    private var halved: [Int16]

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
        line = [Int16](repeating: 0, count: 3 * (width + 6))
        halved = [Int16](repeating: 0, count: 3 * height * (width / 2))
    }

    /// Writes `frame` into the two planes of an `x420` buffer of the same size (even, as every request's). Alpha is left out: only opaque
    /// frames come here, and at alpha 254 a premultiplied colour is at most one 8-bit level darker.
    public mutating func write(_ frame: WebMotionFrameBytes, luma lumaBase: UnsafeMutableRawPointer, lumaBytesPerRow: Int,
                               chroma chromaBase: UnsafeMutableRawPointer, chromaBytesPerRow: Int) {
        let width = width, height = height, half = width / 2
        line.withUnsafeMutableBufferPointer { line in
            halved.withUnsafeMutableBufferPointer { halved in
                let r = line.baseAddress! + 3, g = r + width + 6, b = g + width + 6
                for y in 0..<height {
                    let source = frame.row(y)
                    for x in 0..<width {
                        b[x] = Int16(source[x &* 4])
                        g[x] = Int16(source[x &* 4 &+ 1])
                        r[x] = Int16(source[x &* 4 &+ 2])
                    }
                    for channel in [r, g, b] {
                        for k in 1...3 {
                            channel[-k] = channel[0]
                            channel[width - 1 + k] = channel[width - 1]
                        }
                    }
                    WebMotionTenBit.writeLuma(r, g, b, width, to: lumaBase.advanced(by: y * lumaBytesPerRow).assumingMemoryBound(to: UInt16.self))
                    for (index, channel) in [r, g, b].enumerated() {
                        WebMotionTenBit.halve(channel, half, into: halved.baseAddress! + (3 * y + index) * half)
                    }
                }
                for y in 0..<(height / 2) {
                    let rows = [max(2 * y - 1, 0), 2 * y, 2 * y + 1, min(2 * y + 2, height - 1)].map { UnsafePointer(halved.baseAddress! + 3 * $0 * half) }
                    WebMotionTenBit.writeChroma(rows, half, to: chromaBase.advanced(by: y * chromaBytesPerRow).assumingMemoryBound(to: UInt16.self))
                }
            }
        }
    }

    private static func writeLuma(_ r: UnsafePointer<Int16>, _ g: UnsafePointer<Int16>, _ b: UnsafePointer<Int16>, _ width: Int,
                                  to out: UnsafeMutablePointer<UInt16>) {
        let weights = luma
        for x in 0..<width {
            let value = weights.r &* Int32(r[x]) &+ weights.g &* Int32(g[x]) &+ weights.b &* Int32(b[x])
            out[x] = UInt16(truncatingIfNeeded: (value &+ 1 << 19) >> 20 &+ 64) &<< 6
        }
    }

    /// Half as many columns: −1 0 9 16 9 0 −1 (of 32) around each even one.
    private static func halve(_ channel: UnsafePointer<Int16>, _ half: Int, into out: UnsafeMutablePointer<Int16>) {
        for i in 0..<half {
            let x = i &* 2
            out[i] = channel[x] &* 16 &+ (channel[x &- 1] &+ channel[x &+ 1]) &* 9 &- channel[x &- 3] &- channel[x &+ 3]
        }
    }

    /// Half as many rows: −1 9 9 −1 (of 16) over four, then the matrix. The whole is × 2^29. The negative weights can overshoot at hard
    /// edges: held inside video range.
    private static func writeChroma(_ rows: [UnsafePointer<Int16>], _ half: Int, to out: UnsafeMutablePointer<UInt16>) {
        let (above, first, second, below) = (rows[0], rows[1], rows[2], rows[3]), blue = blue, red = red
        for i in 0..<half {
            func column(_ k: Int) -> Int64 {
                Int64((Int32(first[k]) &+ Int32(second[k])) &* 9 &- Int32(above[k]) &- Int32(below[k]))
            }
            let r = column(i), g = column(i &+ half), b = column(i &+ 2 &* half)
            let cb = (blue.r &* r &+ blue.g &* g &+ blue.b &* b &+ 1 << 28) >> 29 &+ 512
            let cr = (red.r &* r &+ red.g &* g &+ red.b &* b &+ 1 << 28) >> 29 &+ 512
            out[i &* 2] = UInt16(truncatingIfNeeded: min(max(cb, 64), 960)) &<< 6
            out[i &* 2 &+ 1] = UInt16(truncatingIfNeeded: min(max(cr, 64), 960)) &<< 6
        }
    }
}
