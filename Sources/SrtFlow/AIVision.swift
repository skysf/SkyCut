import CoreGraphics
import Foundation
import Vision

// MARK: - 用 macOS 自带的 Vision 看一帧
//
// 管什么：一张 CGImage → 认出来的人脸、人（上半身）、显眼的东西、这是什么（标签）、画面上的字（连同它在哪）。
// 框一律换成**左上原点**的归一化值（Vision 给的是左下原点）。edit_clip 铺满时对准主体、look 给不能看图的
// 模型写文字描述，都从这里拿。
// 不管什么：拿这些结果干什么（AISubjectFocus、AIFrameDescription）、帧从哪来（AIFrameSampler / AIFrameComposer）。
//
// Vision's `perform` blocks its thread, and it can block for hours: a request whose network isn't compiled waits for macOS's
// compile service, and while one waits every other Vision request in the process waits too, whatever its kind or device
// (2026-12-18/19, docs/bugfixes/2026-12-18-vision-hangs-behind-neural-engine-compiles.md). So it runs only through NeuralWork
// (its own threads, never MediaReadQueue): the caller gets the findings or, past its deadline (15 s a frame, or what is left of
// the operation's budget), "not checked" with why; Vision's own errors come back the same way, never swallowed by `try?`.
// Default devices only: N1 found no GPU / CPU placement that answers while a default request waits.

enum AIVision {
    struct Options: OptionSet, Sendable {
        let rawValue: Int
        static let subject = Options(rawValue: 1)
        static let labels = Options(rawValue: 2)
        /// 画面上的字，认准（accurate、自动判语言）：look 写给 AI 的、扫字幕带和水印用。
        static let text = Options(rawValue: 4)
        /// 只要字在哪（fast，快十来倍，字认得粗）：铺满时按字对准用。和 `text` 一起给时按 `text`。
        static let textRegions = Options(rawValue: 8)
    }

    /// 画面上的一块字：认出来的原文和它的框（归一化、左上原点）。
    struct Text: Equatable, Sendable {
        var string: String
        var box: CGRect
    }

    struct Label: Equatable, Sendable {
        var name: String
        var confidence: Double
    }

    struct Findings: Sendable {
        var subject = AISubjectFocus.FrameFindings()
        var labels: [Label] = []
        var texts: [Text] = []
    }

    /// 标签：Vision 的分类是一棵很宽的树（「动物」「鸟」「企鹅」都会有），只留够把握的前几个。
    static let labelConfidence = 0.3
    static let maxLabels = 6

    /// One frame's findings, or why Vision didn't describe it (in the AI's terms, after "not checked: ").
    enum Answer: Sendable {
        case described(Findings)
        case notChecked(String)

        var findings: Findings? {
            if case .described(let findings) = self { return findings }
            return nil
        }
    }

    /// Within `budget`: this frame waits at most Vision's soft deadline or what is left of the operation's budget.
    static func analyze(_ image: CGImage, _ options: Options, budget: NeuralBudget) async -> Answer {
        guard let seconds = budget.deadline(for: .vision) else { return .notChecked(NeuralBudget.spent) }
        let perform = performer
        switch await NeuralWork.shared.run(.vision, within: seconds, { try perform(image, options) }) {
        case .success(let findings): return .described(findings)
        case .failure(let miss): return .notChecked(miss.why)
        }
    }

    /// What runs Vision's requests: the real requests; checks put a Vision that never answers here (scripts/check-neural-engine.sh).
    nonisolated(unsafe) static var performer: @Sendable (CGImage, Options) throws -> Findings = { try perform($0, $1) }

    /// Runs every request asked for, synchronously. **Only inside NeuralWork** (its own thread): it may block for hours.
    private static func perform(_ image: CGImage, _ options: Options) throws -> Findings {
        let faces = VNDetectFaceRectanglesRequest()
        let people = VNDetectHumanRectanglesRequest()
        let salient = VNGenerateAttentionBasedSaliencyImageRequest()
        let classify = VNClassifyImageRequest()
        let text = VNRecognizeTextRequest()
        let wantsText = options.contains(.text) || options.contains(.textRegions)
        if options.contains(.text) {
            text.recognitionLevel = .accurate
            text.automaticallyDetectsLanguage = true
            text.usesLanguageCorrection = true
        } else {
            text.recognitionLevel = .fast
            text.usesLanguageCorrection = false
        }
        var requests: [VNRequest] = []
        if options.contains(.subject) { requests += [faces, people, salient] }
        if options.contains(.labels) { requests.append(classify) }
        if wantsText { requests.append(text) }
        guard !requests.isEmpty else { return Findings() }
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        try handler.perform(requests)

        var findings = Findings()
        if options.contains(.subject) {
            findings.subject.faces = (faces.results ?? []).map { topLeft($0.boundingBox) }
            findings.subject.people = (people.results ?? []).map { topLeft($0.boundingBox) }
            findings.subject.salient = (salient.results?.first?.salientObjects ?? []).map { topLeft($0.boundingBox) }
        }
        if options.contains(.labels) {
            findings.labels = (classify.results ?? [])
                .filter { Double($0.confidence) >= labelConfidence }
                .sorted { $0.confidence > $1.confidence }
                .prefix(maxLabels)
                .map { Label(name: $0.identifier.replacingOccurrences(of: "_", with: " "), confidence: Double($0.confidence)) }
        }
        if wantsText {
            findings.texts = (text.results ?? []).compactMap { observation in
                guard let best = observation.topCandidates(1).first, best.confidence >= 0.5,
                      !best.string.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                return Text(string: best.string, box: topLeft(observation.boundingBox))
            }
            // 铺满时按字对准（AISubjectFocus）要的是字在哪。
            findings.subject.texts = findings.texts.map(\.box)
        }
        return findings
    }

    /// Vision 的归一化框是左下原点，换成左上原点。
    static func topLeft(_ box: CGRect) -> CGRect {
        CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }
}
