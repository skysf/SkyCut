import Foundation
import SrtFlowWebMotionKit

// The kit's pure rules for the movie formats: the 10-bit 4:2:0 conversion against exact arithmetic, what a frame's alpha becomes in a movie
// buffer, and what older receipts and requests read as. The movies themselves are FormatChecks.

enum TenBitChecks {
    static func run() {
        section("Pure rules (movie formats)")
        conversion()
        halving()
        storedAlpha()
        check(WebMotionPixels.opaqueAlpha == 254, "a frame counts as opaque from a lowest alpha of 254")
        check(WebMotionRequest.stagedPaths(for: "/a/b/.c.mov") == ["/a/b/.c-1.mov", "/a/b/.c-2.mov", "/a/b/.c-3.mov"],
              "each time a movie may be started over has a staged name of its own")
        let old = Data(#"{"alpha":null,"accepted":true,"checks":[],"pageErrors":[],"frameCount":1,"frameHashes":["a"],"blankFrames":[],"transparent":true,"timing":{"setupSeconds":0,"loadSeconds":0,"renderSeconds":0,"finishSeconds":0,"verifySeconds":0,"totalSeconds":0,"framesPerSecond":0,"slowestFrameSeconds":0},"webKitProcesses":[]}"#.utf8)
        let receipt = try? JSONDecoder().decode(WebMotionResult.self, from: old)
        check(receipt?.accepted == true && receipt?.movie == nil, "a receipt from before the formats still reads (no format = ProRes 4444)")
    }

    private static let width = 380, height = 372

    /// A frame's planes as the encoder gets them, from padded rows into padded planes; the padding must stay untouched.
    private static func converted(_ colour: (Int, Int) -> (r: Int, g: Int, b: Int)) -> (luma: [Int], chroma: [(cb: Int, cr: Int)]) {
        let stride = width * 4 + 8, lumaRow = width + 5, chromaRow = width + 3
        var pixels = [UInt8](repeating: 9, count: stride * height)
        for y in 0..<height {
            for x in 0..<width {
                let c = colour(x, y), i = y * stride + x * 4
                pixels[i] = UInt8(c.b); pixels[i + 1] = UInt8(c.g); pixels[i + 2] = UInt8(c.r); pixels[i + 3] = 255
            }
        }
        var luma = [UInt16](repeating: 7, count: lumaRow * height), chroma = [UInt16](repeating: 7, count: chromaRow * height / 2)
        var converter = WebMotionTenBit(width: width, height: height)
        pixels.withUnsafeBytes { source in
            luma.withUnsafeMutableBytes { y in
                chroma.withUnsafeMutableBytes { c in
                    converter.write(WebMotionFrameBytes(base: source.baseAddress!, width: width, height: height, bytesPerRow: stride),
                                    luma: y.baseAddress!, lumaBytesPerRow: lumaRow * 2, chroma: c.baseAddress!, chromaBytesPerRow: chromaRow * 2)
                }
            }
        }
        let clean = luma.indices.allSatisfy { luma[$0] & 63 == 0 || $0 % lumaRow >= width && luma[$0] == 7 }
            && chroma.indices.allSatisfy { chroma[$0] & 63 == 0 || $0 % chromaRow >= width && chroma[$0] == 7 }
        if !clean { check(false, "the values sit in the high 10 bits and nothing is written beside the picture") }
        return ((0..<height).flatMap { y in (0..<width).map { Int(luma[y * lumaRow + $0] >> 6) } },
                (0..<height / 2).flatMap { y in (0..<width / 2).map { (Int(chroma[y * chromaRow + $0 * 2] >> 6), Int(chroma[y * chromaRow + $0 * 2 + 1] >> 6)) } })
    }

    /// Right when it is what exact arithmetic rounds to; on a border (within a ten-thousandth of a half) either neighbour is.
    private static func matches(_ value: Int, _ numerator: Int, _ denominator: Int, offset: Int, range: ClosedRange<Int>) -> Bool {
        let exact = Double(numerator) / Double(denominator) + Double(offset)
        let nearest = min(max(Int(exact.rounded()), range.lowerBound), range.upperBound)
        return value == nearest || (abs(abs(exact - exact.rounded(.down)) - 0.5) < 0.0001 && abs(value - nearest) == 1)
    }

    /// BT.709 video range of 141,360 different colours, the luma of each and the colour of every four of them, against exact arithmetic.
    private static func conversion() {
        func colour(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
            let n = (y * width + x) * 118 + 47 + 9 << 8 + 1 << 16      // steps through the whole 2^24, starting near the hard case below
            return ((n >> 16) & 255, (n >> 8) & 255, n & 255)
        }
        let (luma, chroma) = converted(colour)
        var wrong = 0
        for y in 0..<height { for x in 0..<width {
            let c = colour(x, y)
            if !matches(luma[y * width + x], 876 * (2126 * c.r + 7152 * c.g + 722 * c.b), 255 * 10_000, offset: 64, range: 64...940) { wrong += 1 }
        } }
        check(wrong == 0, "the luma of \(width * height) colours is what exact arithmetic rounds to (\(wrong) wrong)")
        wrong = 0
        let across = [(-3, -1), (-1, 9), (0, 16), (1, 9), (3, -1)], down = [(-1, -1), (0, 9), (1, 9), (2, -1)]
        for j in 0..<height / 2 { for i in 0..<width / 2 {
            var r = 0, g = 0, b = 0
            for (dy, wy) in down { for (dx, wx) in across {
                let c = colour(min(max(2 * i + dx, 0), width - 1), min(max(2 * j + dy, 0), height - 1))
                r += wx * wy * c.r; g += wx * wy * c.g; b += wx * wy * c.b
            } }
            let got = chroma[j * width / 2 + i]
            if !matches(got.cb, 896 * (-2126 * r - 7152 * g + 9278 * b), 18_556 * 255 * 512, offset: 512, range: 64...960)
                || !matches(got.cr, 896 * (7874 * r - 7152 * g - 722 * b), 15_748 * 255 * 512, offset: 512, range: 64...960) { wrong += 1 }
        } }
        check(wrong == 0, "the colour of every four of them too (\(wrong) of \(chroma.count) wrong)")
        let hard = converted { _, _ in (1, 9, 47) }
        check(Set(hard.luma) == [98], "1,9,47 has luma 98 (97.49999 rounded in single precision goes wrong)")
    }

    /// What exact arithmetic alone doesn't say: ends of the range, greys without colour, and thin lines keeping theirs on every column.
    private static func halving() {
        let ends = converted { x, _ in x < width / 2 ? (0, 0, 0) : (255, 255, 255) }
        check(Set(ends.luma) == [64, 940], "black is 64 and white 940 (\(Set(ends.luma).sorted()))")
        let greys = converted { x, y in let v = (x * 37 + y * 91) & 255; return (v, v, v) }
        check(greys.chroma.allSatisfy { $0.cb == 512 && $0.cr == 512 }, "a picture of greys has no colour anywhere, at hard edges neither")
        func line(at column: Int) -> (total: Int, centre: Double) {
            let row = converted { x, _ in x == column ? (200, 40, 20) : (30, 30, 30) }.chroma[(width / 2 * 90)..<(width / 2 * 91)].map { $0.cr - 512 }
            let total = row.reduce(0, +)
            return (total, row.enumerated().reduce(0) { $0 + Double($1.offset * 2 * $1.element) } / Double(max(total, 1)))
        }
        let even = line(at: 100), odd = line(at: 101)
        check(even.total > 100 && abs(even.total - odd.total) <= 2 && abs(even.centre - 100) < 0.1 && abs(odd.centre - 101) < 0.1,
              "a one-pixel coloured line keeps the same colour, and its place, on an even and an odd column (\(even), \(odd))")
    }

    private static func storedAlpha() {
        let frame: [UInt8] = [10, 20, 30, 254, 40, 50, 60, 255]
        func stored(_ alpha: WebMotionPixels.StoredAlpha, _ source: [UInt8]) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: 8)
            source.withUnsafeBytes { bytes in
                out.withUnsafeMutableBytes {
                    WebMotionPixels.copy(WebMotionFrameBytes(base: bytes.baseAddress!, width: 2, height: 1, bytesPerRow: 8),
                                         to: $0.baseAddress!, bytesPerRow: 8, alpha: alpha)
                }
            }
            return out
        }
        check(stored(.kept, frame) == frame, "a frame of a movie with alpha is stored as drawn")
        check(stored(.full, frame) == [10, 20, 30, 255, 40, 50, 60, 255], "a frame of a movie without alpha is stored with alpha 255")
        check(stored(.marked, [255, 255, 255, 255, 1, 2, 3, 255]) == [254, 254, 254, 254, 1, 2, 3, 255],
              "the first frame of a movie with alpha never is all 255 (its corner pixel goes to 254)")
        check(stored(.marked, [0, 0, 0, 0, 1, 2, 3, 255]) == [0, 0, 0, 0, 1, 2, 3, 255], "…and a see-through corner stays what it is")
    }
}
