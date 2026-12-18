import Foundation
import SrtFlowMCPKit

// MARK: - How many frames Vision described in one look, and why not the rest (Neural Engine plan section 7.1)
//
// What it covers: the count a look (timeline, file, files, shots, text_scan) and subject focus keep while they describe frames
// one by one within their budget, and `vision_coverage` {described, of, why} in their answers: `why` (the first reason a frame
// was not checked) only when some weren't. SkyCut's own measures are reported for every frame either way.
// What it doesn't: describing (AIVision, AIFrameDescription), the budget (NeuralBudget).

struct AIVisionCoverage: Sendable, Equatable {
    private(set) var described = 0
    private(set) var of = 0
    private(set) var why: String?

    mutating func count(_ answer: AIVision.Answer) {
        of += 1
        switch answer {
        case .described: described += 1
        case .notChecked(let reason): if why == nil { why = reason }
        }
    }

    var complete: Bool { described == of }

    /// At least half the frames described (text_scan draws its conclusions only then).
    var mostlyDescribed: Bool { described * 2 >= of && described > 0 }

    var json: JSONValue {
        var object: [String: JSONValue] = ["described": .number(Double(described)), "of": .number(Double(of))]
        if !complete, let why { object["why"] = .string(why) }
        return .object(object)
    }
}
