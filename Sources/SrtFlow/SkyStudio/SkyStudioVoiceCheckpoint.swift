import Foundation
import SrtFlowCore
import SrtFlowMCPKit

// MARK: - 旁白可恢复的进度（纯值）
// 管什么：原文 / 批次 / 原单身份 / 完整音频 / 本地分析 / 成句文件 / 入轨回执；恢复只对 missing 批次允许付费。
// version 2（2026-11-10，声音 PR 3）：记整段报价时服务器的选择（`plan.voicePlan`，每批 `params.plan` 带回它）和每批实际跑的模型、
// 有没有换备用；恢复永远只 GET 原单、补没生成的批次也照这份选择（SkyCut 声音方案 8.4）。中途有一批换了备用（声音 PR 4）：还没交的批的
// 请求改带备用的选择，`pendingSelection` 照记下的 `fallback_used` 现算（不加字段、不升版本）。**只认 version 2**：只有用户本人在用，
// 升级前没做完的配音先做完或放弃（用户 2026-11-09 定，方案风险第 15 条）。
// 声音 PR 5 加的几样都是可选的（版本号不变）：怎么读（`plan.reading`）、每批的词从哪来（`Analysis.timing`）、每句的字幕时间（`Output.timing`）。
// 不管什么：HTTP、音频处理、工程；磁盘读写在 SkyStudioVoiceRecoveryStore，App 适配在 SkyStudioVoiceRecovery。

struct SkyStudioVoiceCheckpoint: Codable, Sendable {
    struct Line: Codable, Sendable {
        var text: String
        var start: Double?
    }

    struct Input: Codable, Sendable {
        var lines: [Line]
        var language: String
        /// `params.voice`：预设 id（`gemini:Charon`）或 `voice_…`。
        var voice: String
        /// add_voiceover 点名的模型；nil = auto。
        var model: String?
        var note: String?
        var speed: Double
        var audioTrack: Int?
        var subtitles: Bool
        var maxLines: Int?
        var folder: URL
        var playhead: Double
    }

    struct Analysis: Codable, Sendable {
        var words: [TimedWord]
        var slices: [SkyStudioVoiceSplit.Slice]
        /// 这批的词从哪来：provider（模型报的）、aligned（本机转写）；没有词是 nil。
        var timing: AIVoiceoverTiming?
        /// 这一批几句的句界是按字数估的（没有词可对、这台 Mac 又转写不了，SkyStudioVoiceSplitEstimate）；不是就不写。
        var estimatedSplit: Bool?
    }

    struct Output: Codable, Sendable {
        var url: URL
        var duration: Double
        var words: [TimedWord]
        /// 这一句的字幕时间从哪来。
        var timing: AIVoiceoverTiming?
    }

    enum Stage: String, Codable, Sendable {
        case cloudGeneration = "cloud_generation"
        case download, checkpoint
        case localSplit = "local_split"
        case subtitleAlignment = "subtitle_alignment"
        case fileWrite = "file_write"
        case insertion
    }

    struct Issue: Codable, Sendable {
        var stage: Stage
        var batch: Int?
        var message: String
    }

    struct Batch: Codable, Sendable {
        var submitted = false
        var serverID: String?
        var remote: JSONValue?
        var rawFile: URL?
        var analysis: Analysis?
        var charged: Double = 0
        var uncertain: Double = 0
        /// 仅明确未扣费 / 全退且没有成品时允许重新生成。未知结果绝不变成 missing。
        var retryable = false
        /// 这一批实际跑的模型、服务器有没有在这一批里换备用（做完时服务器报的）。
        var model: String?
        var fallbackUsed: Bool?
        /// 这一批在本机切句没切成过几次（转写得了的 Mac 上；没失败过不写）。第二次还切不开就按字数估（SkyStudioVoiceRender）：
        /// 同一段音频、同一个转写模型，重试多少次结果都一样，一直报 local_split 就是把付过钱的声音卡死。
        var splitFailures: Int?
        var generated: Bool { remote != nil || rawFile != nil }
        var missing: Bool { !generated && (!submitted || retryable) }
    }

    var version = 2
    var id = UUID()
    var input: Input
    var projectPath: String?
    var projectToken: String
    var plan: SkyStudioVoicePlan
    var batches: [Batch]
    var outputs: [Int: Output] = [:]
    var landingIDs: [UUID] = []
    /// 一旦入轨成功，即使用户随后撤销，也不能因重试自动再加。
    var applied: JSONValue?
    var issue: Issue?
    /// 某批以 `fallback_needs_one_time` 结束、还在等用户答的那一笔一次性费用（补好价、声音和语言，SkyStudioVoiceFallbackFee）：
    /// resume 带 confirm_token 建、带 skip_one_time 不建，答了就清掉。老记录没有这个键 = 没有在等的。
    var fallbackFee: SkyStudioVoiceOneTime?

    init(input: Input, projectPath: String?, projectToken: String, plan: SkyStudioVoicePlan) {
        self.input = input
        self.projectPath = projectPath
        self.projectToken = projectToken
        self.plan = plan
        batches = plan.batches.map { _ in Batch() }
    }

    var missing: [Int] { batches.indices.filter { batches[$0].missing } }
    var unresolved: [Int] { batches.indices.filter { !batches[$0].generated && !batches[$0].missing } }
    var ready: Bool { input.lines.indices.allSatisfy { outputs[$0] != nil } }

    /// 还没交的批该带哪份 `params.plan`：整段报价时的选择；有一批已经在服务器上换了备用（`fallback_used`），后面的就都带备用的那份
    /// （`voice_plan.fallback.selection`，SkyCut 声音方案 8.4）。恢复补批次也照它，不重新选模型。
    var pendingSelection: [String: JSONValue] {
        guard batches.contains(where: { $0.fallbackUsed == true }), let fallback = plan.voicePlan.fallback?.selection else {
            return plan.voicePlan.selection
        }
        return fallback
    }

    /// 各句不全是同一个模型读的（中途换了备用）：每句是哪个模型读的、有没有用备用；都一样是 nil（SkyCut 声音方案 4.2、8.4）。
    /// 只报服务器说了是哪个模型读的那几批（还没读的不猜）；一句跨了几批（太长拆开的）报第一片的模型，几片里有一片用了备用就算用了。
    var lineModels: [(line: Int, model: String, fallbackUsed: Bool)]? {
        guard Set(batches.compactMap(\.model)).count > 1 || batches.contains(where: { $0.fallbackUsed == true }) else { return nil }
        var models: [Int: (model: String, fallbackUsed: Bool)] = [:]
        for (index, batch) in plan.batches.enumerated() {
            guard let model = batches[index].model else { continue }
            for part in batch.speech.parts {
                let earlier = models[part.line]
                models[part.line] = (earlier?.model ?? model, (earlier?.fallbackUsed ?? false) || batches[index].fallbackUsed == true)
            }
        }
        return models.keys.sorted().map { ($0, models[$0]!.model, models[$0]!.fallbackUsed) }
    }

    /// 句界是按字数估的那几句（这一批没有词可对、这台 Mac 又转写不了）：落地时叫 AI 转告用户听一下头尾。没有是 nil。
    var estimatedSplitLines: [Int]? {
        let lines = Set(plan.batches.indices.filter { batches[$0].analysis?.estimatedSplit == true }
            .flatMap { plan.batches[$0].speech.parts.map(\.line) }).sorted()
        return lines.isEmpty ? nil : lines
    }

    /// Lines read in one request with no pause where they meet (`SkyStudioVoiceSplit.Slice.startsWithoutPause`): both lines of
    /// each such seam, so the AI tells the user to listen there. Two pieces of one long line are joined back sample for sample, so
    /// a seam between them is no seam. nil when every seam had a pause.
    var unclearSeamLines: [Int]? {
        let lines = Set(batches.compactMap(\.analysis).flatMap { analysis in
            analysis.slices.indices.dropFirst().filter {
                analysis.slices[$0].startsWithoutPause == true && analysis.slices[$0 - 1].part.line != analysis.slices[$0].part.line
            }.flatMap { [analysis.slices[$0 - 1].part.line, analysis.slices[$0].part.line] }
        }).sorted()
        return lines.isEmpty ? nil : lines
    }

    /// The AI's next step once the lines are in: listening where lines met with no pause stays asked for on every later resume.
    static let unclearSeamStep = "Lines in unclear_seam_line_indices run into each other with no pause: tell the user to listen where they meet."

    /// 在 POST 之前先写 submitted，崩溃 / 断网也不会把可能付过费的批次当成未生成。
    mutating func willSubmit(_ index: Int) {
        batches[index].submitted = true
        batches[index].retryable = false
        batches[index].serverID = nil
    }

    mutating func received(_ result: SkyStudioJobStatus, at index: Int) {
        batches[index].serverID = result.jobID
        if let remote = result.result { batches[index].remote = .object(remote.metadata) }
        if let outcome = result.voiceOutcome {
            batches[index].model = outcome.model ?? outcome.plan?.model
            batches[index].fallbackUsed = outcome.fallbackUsed
        }
        // Only a final charge (SkyStudioJobStatus.finalCharge): a bill under review keeps the batch's unknown amount, never its
        // top-level figure as the charge (a recovered batch once booked 0.1 and cleared the unknown 2.5, CXD5 on PR #554).
        if let charge = result.finalCharge {
            batches[index].charged = charge
            batches[index].uncertain = 0
        }
    }

    func detail(recoveryFile: String) -> [String: JSONValue] {
        func list(_ indices: [Int]) -> JSONValue { .array(indices.map { .number(Double($0)) }) }
        let completed = input.lines.indices.filter { outputs[$0] != nil }
        let generatedLines = Set(plan.batches.indices.filter { batches[$0].generated }.flatMap { plan.batches[$0].speech.parts.map(\.line) })
        let pending = generatedLines.subtracting(completed).sorted()
        let missingBatches = missing.filter { plan.batches[$0].speech.parts.contains { outputs[$0.line] == nil } }
        let missingLines = Set(missingBatches.flatMap { plan.batches[$0].speech.parts.map(\.line) }).subtracting(completed).sorted()
        // 结果不明的那几批（交上去了、没成品也不算没生成：停的时候已经开始了、或者没拿到任务号）的句子：不列出来，按句子读的 AI 以为它们不存在
        // （docs/bugfixes/2026-11-10-voiceover-stop-reports-one-batch.md）。
        let unknownLines = Set(unresolved.flatMap { plan.batches[$0].speech.parts.map(\.line) }).subtracting(completed).sorted()
        let batchDetails: [JSONValue] = batches.indices.map { index in
            let batch = batches[index]
            let locallyCompleted = plan.batches[index].speech.parts.allSatisfy { outputs[$0.line] != nil }
            var value: [String: JSONValue] = [
                "batch_index": .number(Double(index)),
                "state": .string(batch.generated ? "generated" : (locallyCompleted ? "completed_locally" : (batch.missing ? "not_generated" : "cloud_outcome_unknown"))),
                "parts": .array(plan.batches[index].speech.parts.map { ["line_index": .number(Double($0.line)), "text": .string($0.text)] }),
                "submission_key": .string(plan.batches[index].request.idempotencyKey)
            ]
            if let id = batch.serverID { value["skystudio_job_id"] = .string(id) }
            if let model = batch.model { value["model"] = .string(model) }
            if let fallback = batch.fallbackUsed { value["fallback_used"] = .bool(fallback) }
            if let file = batch.rawFile { value["complete_batch_file"] = .string(file.path) }
            if let remote = batch.remote { value["remote_result"] = remote }
            return .object(value)
        }
        var result: [String: JSONValue] = [
            "recovery_file": .string(recoveryFile), "batches": .array(batchDetails),
            "completed_line_indices": list(completed), "pending_recovery_line_indices": list(pending),
            "not_generated_line_indices": list(missingLines), "not_generated_batch_indices": list(missingBatches),
            "unknown_batch_indices": list(unresolved), "unknown_line_indices": list(unknownLines), "list_indices_are_zero_based": true,
            "files": .array(completed.compactMap { outputs[$0].map { .string($0.url.path) } }),
            "credits_charged": .number(batches.reduce(0) { $0 + $1.charged }),
            "credits_unknown": .number(batches.reduce(0) { $0 + $1.uncertain }),
            "voice_plan": plan.voicePlan.json,
            "inserted": .bool(applied != nil),
            "recovery_state": .string(applied != nil ? "complete" : (!unresolved.isEmpty ? "cloud_outcome_unknown" : (ready ? "ready_to_insert" : (pending.isEmpty ? "generation_needed" : "local_processing_needed")))),
            "recovery": ["tool": "add_voiceover", "arguments": ["resume": .string(recoveryFile)],
                         "generate_missing_arguments": ["resume": .string(recoveryFile), "generate_missing": true]]
        ]
        if let issue {
            result["failure_stage"] = .string(issue.stage.rawValue)
            result["recovery_issue"] = .string(issue.message)
        }
        // 入轨之前报定下的字幕时间（入轨的结果里换成每句实际的，可能是 mixed）。
        if input.subtitles, let timing = plan.reading?.timing { result["subtitle_timing"] = .string(timing.rawValue) }
        if let estimatedSplitLines { result["estimated_split_line_indices"] = list(estimatedSplitLines) }
        if let unclearSeamLines { result["unclear_seam_line_indices"] = list(unclearSeamLines) }
        if let lineModels {
            result["line_models"] = .array(lineModels.map {
                ["line_index": .number(Double($0.line)), "model": .string($0.model), "fallback_used": .bool($0.fallbackUsed)]
            })
        }
        result["next_step"] = .string(applied != nil
            ? "Already inserted. Do not add these lines again; repeating resume will not insert audio or subtitles."
                + (unclearSeamLines != nil ? " " + Self.unclearSeamStep : "")
            : "Call add_voiceover with resume=recovery_file. Default recovery only processes existing audio / original jobs and never pays to generate; "
                + "the one thing it can pay for is a fallback fee still open, in full access with the standing voice consent. "
                + "When local recovery succeeds, set generate_missing=true to generate only not_generated batches. Unknown outcomes only query original jobs; never resubmit them. Wait with get_job.")
        return result
    }
}

enum SkyStudioVoiceRecoveryStore {
    static func write(_ checkpoint: SkyStudioVoiceCheckpoint, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(checkpoint).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func read(_ url: URL) throws -> SkyStudioVoiceCheckpoint {
        let checkpoint = try JSONDecoder().decode(SkyStudioVoiceCheckpoint.self, from: Data(contentsOf: url))
        guard checkpoint.version == 2, !checkpoint.input.lines.isEmpty, checkpoint.input.lines.count <= 50,
              !checkpoint.plan.batches.isEmpty, checkpoint.input.folder.isFileURL,
              SkyStudioVoiceKind.reading.contains(checkpoint.plan.kind), !checkpoint.plan.voice.isEmpty,
              checkpoint.input.audioTrack.map({ $0 >= 0 }) ?? true,
              checkpoint.input.speed.isFinite, (0.5...2).contains(checkpoint.input.speed),
              checkpoint.batches.count == checkpoint.plan.batches.count,
              checkpoint.outputs.allSatisfy({ checkpoint.input.lines.indices.contains($0.key) && $0.value.url.isFileURL && $0.value.duration.isFinite && $0.value.duration > 0 }),
              checkpoint.landingIDs.isEmpty || (checkpoint.landingIDs.count == checkpoint.input.lines.count && Set(checkpoint.landingIDs).count == checkpoint.landingIDs.count),
              checkpoint.plan.batches.allSatisfy({ !$0.speech.parts.isEmpty && $0.speech.parts.allSatisfy { checkpoint.input.lines.indices.contains($0.line) } }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return checkpoint
    }
}
