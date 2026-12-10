import Foundation
import SrtFlowCore

// MARK: - 一批配音按原来的几句切开（纯值）
// 管什么：复用 SubtitleCueWords 的字符对齐，把词（本机转写的、或读的模型报的）映回原文，认出每句是哪几个词，在两句之间的停顿里切；不能对上就明确失败。
// 对字不计较繁简（和 SpeechWordAlignment 同一个口径）：稿子是繁体、转写写成简体（或反过来）时同一个字照样算对上 ——
// 2026-11-10 之前这里没折叠，繁体稿的一批每句只对上一半的字、整批切不开（docs/bugfixes/2026-11-10-traditional-chinese-batch-split-fails.md）。
// Since 2026-12-10 (docs/bugfixes/2026-12-10-voiceover-batch-cut-inside-words.md) the words only say which line is which, and where
// in the audio to look: the cut itself comes from the audio (SkyStudioVoiceSeam). Until then it went between the recognizer's word
// times, inside a word in 79% of the cuts on the user's Mac. Each slice lists its line's words by text (`words`): the later line's
// first word starts before the cut (the recognizer folds the pause into it) and must not land in the earlier line's subtitles.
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
        /// true: no pause where this line and the one before meet (`SkyStudioVoiceSeam.withoutPause`), so the cut at `start` is at
        /// the quietest spot between them and may clip a sound. nil when there is a pause, and for a batch's first line.
        var startsWithoutPause: Bool? = nil
    }

    struct Problem: LocalizedError {
        var errorDescription: String? {
            "SkyCut could not align the cloned speech with the lines. The complete audio and line mapping were kept; resume this voiceover from its recovery_file without generating it again."
        }
    }

    /// - Parameter exactTimes: the words come with the voice model's own times (Eleven's characters), not this Mac's transcription.
    static func slices(
        _ batch: SkyStudioVoiceBatch, words: [TimedWord], samples: [Float], sampleRate: Double, exactTimes: Bool = false
    ) throws -> [Slice] {
        guard sampleRate > 0, !samples.isEmpty, !batch.parts.isEmpty else { throw Problem() }
        let duration = Double(samples.count) / sampleRate
        if batch.parts.count == 1 { return [Slice(part: batch.parts[0], start: 0, end: duration)] }
        let lines = try lineWords(batch, words: words, duration: duration)
        // Each line keeps at least this much audio; a very short batch shrinks it, so a paid batch splits whenever its words do.
        let piece = min(SkyStudioVoiceSplitEstimate.minimumPiece, duration / Double(2 * lines.count))
        var slices: [Slice] = []
        var start = 0.0
        var searchFrom = 0.0
        var startsWithoutPause: Bool?
        for index in lines.indices {
            var end = duration
            var nextWithoutPause: Bool?
            if index + 1 < lines.count {
                let earlier = lines[index], later = lines[index + 1]
                // Words out of order across the boundary: the transcription is not these lines. Overlapping is fine: the audio decides.
                guard later.first.start >= earlier.last.start, later.first.end >= earlier.last.end else { throw Problem() }
                // A batch too short for the usual piece gets one sample per line instead (CXVO2): never stuck while its words split.
                let seam = [piece, 1 / sampleRate].lazy.compactMap { piece in
                    SkyStudioVoiceSeam.find(lastWord: earlier.last, firstWord: later.first, from: max(start + piece, searchFrom),
                                            to: duration - piece * Double(lines.count - index - 1), exactTimes: exactTimes,
                                            samples: samples, sampleRate: sampleRate)
                }.first
                guard let seam else { throw Problem() }
                end = seam.cut
                searchFrom = seam.pauseEnd ?? seam.cut
                nextWithoutPause = seam.withoutPause ? true : nil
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

    /// 估的句界附近（SkyStudioVoiceSplitEstimate）：优先切在其中最长的安静窗正中；没有静音就切在 `fallback`（不给就是正中）。
    static func quietBoundary(from lower: Double, to upper: Double, samples: [Float], sampleRate: Double,
                              fallback: Double? = nil) -> Double {
        let runs = SkyStudioVoiceSeam.quietRuns(SkyStudioVoiceSeam.windows(from: lower, to: upper, samples: samples, sampleRate: sampleRate))
        if let run = runs.reduce(nil, { (best: Range<Int>?, run) in run.count > (best?.count ?? 0) ? run : best }) {
            return Double(run.lowerBound + run.count / 2) / sampleRate
        }
        return fallback ?? (lower + upper) / 2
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
        let prompt = batch.prompt as NSString
        guard let aligned = SubtitleCueWords.realigned(timed, from: recognized, to: batch.prompt, foldsChineseScript: true) else { throw Problem() }
        let spoken = { (text: String) in text.contains { $0.isLetter || $0.isNumber } }
        // `realigned` keeps the words' order and times and drops a word with nothing to match: walk forward to find each one's
        // source. Of the words heard at exactly its times, the one that spells it best: a lone "!" or a stray "zzz" heard at the
        // same moment never takes its place (CXVO1, CXVO2).
        var origin: [Int?] = []
        var cursor = 0
        for word in aligned {
            let wanted = text(of: word, in: prompt)
            guard spoken(wanted) else { origin.append(nil); continue }
            let same = { (index: Int) in timed[index].start == word.start && timed[index].end == word.end }
            var candidates: [Int] = []
            var probe = cursor
            while probe < timed.count, candidates.isEmpty || same(probe) {
                if same(probe) { candidates.append(probe) }
                probe += 1
            }
            let score = { (index: Int) -> Int in
                let heard = words[source[index]].text
                return spoken(heard) ? SubtitleCueWords.matchingCharacterCount(heard, to: wanted, foldsChineseScript: true) : -1
            }
            guard let best = candidates.max(by: { score($0) < score($1) }) else { origin.append(nil); continue }
            origin.append(best)
            cursor = best + 1
        }
        var offset = 0
        var result: [LineWords] = []
        for part in batch.parts {
            let end = offset + part.text.utf16.count
            // A word belongs to the line its letters are in: one heard as "\nGo" starts on the newline before the line.
            let own = aligned.indices.filter {
                let core = trimmed(aligned[$0], in: prompt)
                return core.location >= offset && core.location + core.length <= end && core.length > 0
            }
            let ownRecognized = own.compactMap { origin[$0] }.map {
                (recognized as NSString).substring(with: NSRange(location: timed[$0].location, length: timed[$0].length))
            }.joined()
            let covered = SubtitleCueWords.matchingCharacterCount(ownRecognized, to: part.text, foldsChineseScript: true)
            // A line's first and last word for the search are ones with letters or digits: a lone "!" timed after "Ready" is not (CXVO4).
            let said = own.filter { spoken(text(of: aligned[$0], in: prompt)) }
            guard let first = said.first ?? own.first, let last = said.last ?? own.last,
                  Double(covered) >= Double(part.text.filter { $0.isLetter || $0.isNumber }.count) * 0.65 else {
                throw Problem()
            }
            result.append(LineWords(indices: own.compactMap { origin[$0].map { source[$0] } },
                                    first: (aligned[first].start, aligned[first].end), last: (aligned[last].start, aligned[last].end)))
            offset = end + 1 // join 的换行只有一个 UTF-16 单元。
        }
        return result
    }

    /// A matched word's place in the script, kept inside it: ranges handed back for another text must never reach past this one.
    private static func range(of word: SubtitleCueWord, in prompt: NSString) -> NSRange {
        let lower = min(max(0, word.location), prompt.length)
        return NSRange(location: lower, length: min(prompt.length, lower + max(0, word.length)) - lower)
    }

    private static func text(of word: SubtitleCueWord, in prompt: NSString) -> String {
        prompt.substring(with: range(of: word, in: prompt))
    }

    /// A matched word's place in the script without the spaces and newlines at its ends.
    private static func trimmed(_ word: SubtitleCueWord, in prompt: NSString) -> NSRange {
        let whole = range(of: word, in: prompt)
        var lower = whole.location, upper = whole.location + whole.length
        let blank = { (unit: unichar) in Unicode.Scalar(unit).map(CharacterSet.whitespacesAndNewlines.contains) ?? false }
        while lower < upper, blank(prompt.character(at: lower)) { lower += 1 }
        while upper > lower, blank(prompt.character(at: upper - 1)) { upper -= 1 }
        return NSRange(location: lower, length: upper - lower)
    }
}
