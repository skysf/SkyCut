import Foundation
import SrtFlowCore

// MARK: - 一批配音按原来的几句切开（纯值）
// 管什么：复用 SubtitleCueWords 的字符对齐，把词（本机转写的、或读的模型报的）映回原文，认出每句是哪几个词，在两句之间的停顿里切；不能对上就明确失败。
// 对字不计较繁简（和 SpeechWordAlignment 同一个口径）：稿子是繁体、转写写成简体（或反过来）时同一个字照样算对上 ——
// 2026-11-10 之前这里没折叠，繁体稿的一批每句只对上一半的字、整批切不开（docs/bugfixes/2026-11-10-traditional-chinese-batch-split-fails.md）。
// Where a cut goes (since 2026-12-10, docs/bugfixes/2026-12-10-voiceover-batch-cut-inside-words.md): the words only say which line
// is which; the cut comes from the audio. The recognizer folds the pause before a sentence into that sentence's first word and
// often ends the sentence before it 0.1–0.5 s early, so the gap between the two lines' word times is 0–0.12 s wide, before the
// real pause and often inside the last word (until then 79% of the cuts on the user's Mac fell inside a word). So the pause is
// searched from the start of the earlier line's last word to the end of the later line's first word, and the cut goes in the
// middle of its longest quiet run; with no quiet run of `minimumPause`, at the quietest spot there, and the slice says so
// (`startsWithoutPause`) so the user is told to listen. cut_speech learned the same (AISpeechCutPoints, 2026-10-14).
// Each slice also lists its line's words by text (`words`): a first word that starts before the cut still belongs to its line.
// 不管什么：转写、解码、写文件（SkyStudioVoiceAudio）；不因此重新花积分生成。这里不按字数猜时间 —— 没有词可对、这台 Mac 又转写不了时
// 的兜底在 SkyStudioVoiceSplitEstimate（调用方 SkyStudioVoiceRender 决定什么时候用）。

enum SkyStudioVoiceSplit {
    struct Slice: Sendable, Codable {
        let part: SkyStudioVoiceBatch.Part
        let start: Double
        let end: Double
        /// This line's words, as indices into the words given to `slices`, matched by text, not by time. nil: a batch of one line,
        /// an estimated split, or a record written before 2026-12-10 (then the words overlapping the slice are used, as before).
        var words: [Int]? = nil
        /// true: the cut at `start` found no pause between this line and the one before (no quiet run of `minimumPause`), so it is
        /// at the quietest spot between their words and may clip a sound. nil when there is a pause, and for a batch's first line.
        var startsWithoutPause: Bool? = nil
    }

    struct Problem: LocalizedError {
        var errorDescription: String? {
            "SkyCut could not align the cloned speech with the lines. The complete audio and line mapping were kept; resume this voiceover from its recovery_file without generating it again."
        }
    }

    /// The shortest quiet run that counts as the pause between two lines (seconds): longer than a stop's closure, shorter than a
    /// sentence pause; the same 0.1 s as cut_speech's `AISpeechCutPoints.minPause`.
    static let minimumPause = 0.1

    static func slices(
        _ batch: SkyStudioVoiceBatch, words: [TimedWord], samples: [Float], sampleRate: Double
    ) throws -> [Slice] {
        guard sampleRate > 0, !samples.isEmpty, !batch.parts.isEmpty else { throw Problem() }
        let duration = Double(samples.count) / sampleRate
        if batch.parts.count == 1 { return [Slice(part: batch.parts[0], start: 0, end: duration)] }
        let lines = try lineWords(batch, words: words, duration: duration)
        var slices: [Slice] = []
        var start = 0.0
        var startsWithoutPause: Bool?
        for index in batch.parts.indices {
            var end = duration
            var nextWithoutPause: Bool?
            if index + 1 < lines.count {
                let cut = try seam(between: lines[index], and: lines[index + 1], after: start, linesLeft: lines.count - index - 1,
                                   duration: duration, samples: samples, sampleRate: sampleRate)
                end = cut.time
                nextWithoutPause = cut.pause < minimumPause ? true : nil
            }
            slices.append(Slice(part: batch.parts[index], start: start, end: end, words: lines[index].indices,
                                startsWithoutPause: startsWithoutPause))
            start = end
            startsWithoutPause = nextWithoutPause
        }
        return slices
    }

    /// A line's words in its slice: the ones `slices` matched to it by text (its first word may start before the cut, inside the
    /// pause the recognizer folded into it); for a slice without that list (see `Slice.words`), the words overlapping it, as before.
    static func words(of slice: Slice, in words: [TimedWord]) -> [TimedWord] {
        guard let own = slice.words else { return words.filter { $0.end > slice.start && $0.start < slice.end } }
        return own.filter(words.indices.contains).map { words[$0] }
    }

    /// One line's words: their indices in the words given to `slices`, and when its first and last word were heard.
    private struct LineWords {
        var indices: [Int]
        var first: (start: Double, end: Double)
        var last: (start: Double, end: Double)
    }

    /// Each line's words, matched to the script character by character; a line has to cover 65% of its letters and digits.
    private static func lineWords(_ batch: SkyStudioVoiceBatch, words: [TimedWord], duration: Double) throws -> [LineWords] {
        var recognized = ""
        var timed: [SubtitleCueWord] = []
        var source: [Int] = []
        for (index, word) in words.enumerated() where word.end > word.start && word.start >= 0 && word.start < duration {
            timed.append(SubtitleCueWord(location: recognized.utf16.count, length: word.text.utf16.count,
                                         start: word.start, end: min(word.end, duration)))
            source.append(index)
            recognized += word.text
        }
        guard let aligned = SubtitleCueWords.realigned(timed, from: recognized, to: batch.prompt, foldsChineseScript: true) else { throw Problem() }
        // `realigned` keeps the words' order and times and only drops a word with no matching character: walk forward to find each.
        var origin: [Int?] = []
        var cursor = 0
        for word in aligned {
            while cursor < timed.count, timed[cursor].start != word.start || timed[cursor].end != word.end { cursor += 1 }
            origin.append(cursor < timed.count ? cursor : nil)
            cursor += 1
        }
        var offset = 0
        var result: [LineWords] = []
        for part in batch.parts {
            let end = offset + part.text.utf16.count
            let own = aligned.indices.filter { aligned[$0].location >= offset && aligned[$0].location + aligned[$0].length <= end }
            let ownRecognized = own.compactMap { origin[$0] }.map {
                (recognized as NSString).substring(with: NSRange(location: timed[$0].location, length: timed[$0].length))
            }.joined()
            let covered = SubtitleCueWords.matchingCharacterCount(ownRecognized, to: part.text, foldsChineseScript: true)
            guard let first = own.first, let last = own.last,
                  Double(covered) >= Double(part.text.filter { $0.isLetter || $0.isNumber }.count) * 0.65 else {
                throw Problem()
            }
            result.append(LineWords(indices: own.compactMap { origin[$0].map { source[$0] } },
                                    first: (aligned[first].start, aligned[first].end), last: (aligned[last].start, aligned[last].end)))
            offset = end + 1 // join 的换行只有一个 UTF-16 单元。
        }
        return result
    }

    /// The cut between two lines and how long a quiet run it sits in: searched from the start of the earlier line's last word to
    /// the end of the later line's first word, after the previous cut and leaving every line still to come its minimum piece.
    private static func seam(between earlier: LineWords, and later: LineWords, after previousCut: Double, linesLeft: Int,
                             duration: Double, samples: [Float], sampleRate: Double) throws -> (time: Double, pause: Double) {
        // Words out of order across the boundary: the transcription is not these lines.
        guard later.first.start >= earlier.last.end else { throw Problem() }
        let piece = SkyStudioVoiceSplitEstimate.minimumPiece
        let lower = max(earlier.last.start, previousCut + piece)
        let upper = min(later.first.end, duration - piece * Double(linesLeft))
        guard upper > lower else { throw Problem() }
        let near = min(max((earlier.last.end + later.first.start) / 2, lower), upper)
        return quietest(from: lower, to: upper, near: near, samples: samples, sampleRate: sampleRate)
    }

    /// The middle of the longest quiet run between `lower` and `upper` (10 ms windows under `AIVoiceWords.silenceRMS`) and its
    /// length; with no quiet window at all, the middle of the quietest window (the one nearest `near` among equals) and 0.
    static func quietest(from lower: Double, to upper: Double, near: Double, samples: [Float], sampleRate: Double)
        -> (time: Double, pause: Double) {
        let scanned = windows(from: lower, to: upper, samples: samples, sampleRate: sampleRate)
        if let run = longestQuietRun(scanned) {
            return (Double(run.lowerBound + run.count / 2) / sampleRate, Double(run.count) / sampleRate)
        }
        let middle = { (window: (range: Range<Int>, rms: Float)) in Double(window.range.lowerBound + window.range.count / 2) / sampleRate }
        guard let quietest = scanned.min(by: { $0.rms != $1.rms ? $0.rms < $1.rms : abs(middle($0) - near) < abs(middle($1) - near) }) else {
            return ((lower + upper) / 2, 0) // shorter than one sample
        }
        return (middle(quietest), 0)
    }

    /// 估的句界附近（SkyStudioVoiceSplitEstimate）：优先切在其中最长的安静窗正中；没有静音就切在 `fallback`（不给就是正中）。
    static func quietBoundary(from lower: Double, to upper: Double, samples: [Float], sampleRate: Double,
                              fallback: Double? = nil) -> Double {
        if let run = longestQuietRun(windows(from: lower, to: upper, samples: samples, sampleRate: sampleRate)) {
            return Double(run.lowerBound + run.count / 2) / sampleRate
        }
        return fallback ?? (lower + upper) / 2
    }

    /// 10 ms windows between `lower` and `upper` (sample ranges) with their RMS.
    private static func windows(from lower: Double, to upper: Double, samples: [Float], sampleRate: Double)
        -> [(range: Range<Int>, rms: Float)] {
        let chunk = max(1, Int(sampleRate * 0.01))
        let begin = min(samples.count, max(0, Int(ceil(lower * sampleRate))))
        let end = min(samples.count, max(begin, Int(floor(upper * sampleRate))))
        var result: [(range: Range<Int>, rms: Float)] = []
        var cursor = begin
        while cursor < end {
            let stop = min(end, cursor + chunk)
            var power: Float = 0
            for index in cursor..<stop { power += samples[index] * samples[index] }
            result.append((cursor..<stop, (power / Float(stop - cursor)).squareRoot()))
            cursor = stop
        }
        return result
    }

    /// The longest run of windows under the silence gate (sample range); the first of equally long ones.
    private static func longestQuietRun(_ windows: [(range: Range<Int>, rms: Float)]) -> Range<Int>? {
        var best: Range<Int>?
        var run: Range<Int>?
        for window in windows + [(range: Int.max..<Int.max, rms: Float.infinity)] {
            if window.rms < AIVoiceWords.silenceRMS {
                run = (run?.lowerBound ?? window.range.lowerBound)..<window.range.upperBound
            } else if let finished = run {
                if finished.count > (best?.count ?? 0) { best = finished }
                run = nil
            }
        }
        return best
    }
}
