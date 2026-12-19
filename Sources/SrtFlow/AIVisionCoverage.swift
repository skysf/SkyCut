import Foundation
import SrtFlowMCPKit

// MARK: - How many frames Vision described in one look, and why not the rest (Neural Engine plan section 7.1)
//
// What it covers: the count a look (timeline, file, files, shots, text_scan) and subject focus keep while they describe frames
// one by one within their budget, and `vision_coverage` {described, of, not_read, why} in their answers. `of` counts the frames
// asked for, read or not; `not_read` the ones whose picture SkyCut couldn't read (Vision never saw those, nothing was measured
// on them either), only when there are some; `why` the first reason Vision didn't check a frame it was given. SkyCut's own
// measures are reported for every frame that was read.
// What it doesn't: describing (AIVision, AIFrameDescription), the budget (NeuralBudget).

struct AIVisionCoverage: Sendable, Equatable {
    private(set) var described = 0
    private(set) var of = 0
    private(set) var notRead = 0
    private(set) var why: String?

    mutating func count(_ answer: AIVision.Answer) {
        of += 1
        switch answer {
        case .described: described += 1
        case .notChecked(let reason): if why == nil { why = reason }
        }
    }

    /// Frames asked for whose picture couldn't be read.
    mutating func count(missed frames: Int) {
        of += frames
        notRead += frames
    }

    /// Every frame asked for was read and described: only then is "nothing there" an answer.
    var complete: Bool { described == of }

    /// At least half of them: enough to compare the text that was seen with the subtitles, never to say that there is none.
    var mostlyDescribed: Bool { described * 2 >= of && described > 0 }

    /// Why some frames have no description, for a sentence: Vision's first reason, how many couldn't be read.
    var reasons: String {
        let unread = notRead == 0 ? nil : "SkyCut could not read \(notRead) of them"
        let all = [why, unread].compactMap { $0 }
        return all.isEmpty ? "no answer" : all.joined(separator: "; ")
    }

    var json: JSONValue {
        var object: [String: JSONValue] = ["described": .number(Double(described)), "of": .number(Double(of))]
        if notRead > 0 { object["not_read"] = .number(Double(notRead)) }
        if let why { object["why"] = .string(why) }
        return .object(object)
    }
}
