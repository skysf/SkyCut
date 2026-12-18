// Neural Engine plan N1, the quiet half: macOS's sound classifier's first run in a fresh binary, then twice more, as
// SoundLabelScores runs it (3 s windows, no overlap) on 60 s of synthetic sound (a tone with noise). Built fresh and run by
// hand while the compile service is idle (run-quiet.sh checks that first). Output: one JSON object a line.

import AVFoundation
import Foundation
import SoundAnalysis

final class Windows: NSObject, SNResultsObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func request(_ request: SNRequest, didProduce result: SNResult) { lock.withLock { count += 1 } }
    var total: Int { lock.withLock { count } }
}

func classify(_ samples: [Float], rate: Double) throws -> (setup: Double, total: Double, windows: Int) {
    let start = ProcessInfo.processInfo.systemUptime
    let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
    let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
    request.windowDuration = CMTime(seconds: 3, preferredTimescale: CMTimeScale(rate))
    request.overlapFactor = 0
    let analyzer = SNAudioStreamAnalyzer(format: format)
    let windows = Windows()
    try analyzer.add(request, withObserver: windows)
    let setup = ProcessInfo.processInfo.systemUptime - start
    var position = 0
    while position < samples.count {
        let count = min(16_384, samples.count - position)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress! + position, count: count) }
        analyzer.analyze(buffer, atAudioFramePosition: AVAudioFramePosition(position))
        position += count
    }
    analyzer.completeAnalysis()
    return (setup, ProcessInfo.processInfo.systemUptime - start, windows.total)
}

let rate = 16_000.0
let samples = (0..<Int(rate * 60)).map { index -> Float in
    0.2 * sinf(2 * .pi * 440 * Float(index) / Float(rate)) + Float.random(in: -0.05...0.05)
}
for run in 1...3 {
    do {
        let (setup, total, windows) = try classify(samples, rate: rate)
        print("{\"run\": \(run), \"setup_seconds\": \((setup * 1000).rounded() / 1000), \"seconds\": \((total * 1000).rounded() / 1000), \"windows\": \(windows)}")
    } catch {
        print("{\"run\": \(run), \"error\": \"\(error)\"}")
    }
}
