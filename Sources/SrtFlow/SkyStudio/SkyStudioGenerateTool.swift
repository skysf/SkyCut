import Foundation
import SrtFlowCore
import SrtFlowMCPKit

// MARK: - 工具：生成素材（generate_media），送 Sky Studio、花积分
//
// 管什么：AI 的参数读成一次生成（`SkyStudioGeneration`：图 / 视频 / 音乐 / 音效），按 kind 挑 `/models` 里的模型，问 `/quote` 多少积分，
// 在起任务之前过 `SkyStudioJobGate`（先守每日硬上限：超了回 daily_budget_exceeded、什么都不起；请求批准模式下超出低成本草稿回确认码），
// 然后**回任务号**：一次生成要几秒到几分钟，客户端对一次调用
// 大多只等一分钟。真正的活在 `SkyStudioGenerationRun` 里跑。成品放在用户的「生成」文件夹（点名的文件夹 → 工程的家 → 下载，撞名加编号），
// 也长期留在用户的 Sky Studio 作品库里。2026-10-28 起（收费方案第 6 刀 6b）；之前送 fal、花美元。
// 不管什么：参数怎么换成 Sky Studio 的写法（SkyStudioGeneration）；跑、等、下载（SkyStudioGenerationRun）；配旁白（add_voiceover）。
//
// 不改工程：放上时间线是 add_clips 的事（一个工具一件事，撤销也各是各的）。所以这里不进撤销分组、不算这一轮的改动。

@MainActor
enum SkyStudioGenerateTool {
    static func generate(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        try SkyStudioImageOperation.validateRoute(args)
        // The key, the account and its job slots, settled first: the router no longer waits for every call
        // (SkyStudioAccount.settledForAI).
        await SkyStudioAccount.shared.settledForAI()
        if SkyStudioOfficialGenerateTool.applies(args) { return try await SkyStudioOfficialGenerateTool.generate(args, project) }
        // 工具始终可发现；Key、授权和积分必须在调用时核对，不能把列清单当成已经获准消费。
        guard SkyStudioAccount.shared.hasKey else { throw AIToolError(SkyStudioJobKey.Problem.noKey.message) }
        guard let kindName = try args.choice("kind", from: MCPVocabulary.generationKinds), let kind = SkyStudioGeneration.Kind(rawValue: kindName) else {
            throw AIToolError("kind is required: \(MCPVocabulary.generationKinds.joined(separator: ", ")).")
        }
        let projectGeneration = project.documentGeneration
        let quoteOnly = try args.bool("quote_only") ?? false
        _ = try args.choice("approval_scope", from: ["once", "project"])
        _ = try args.bool("user_requested_overrides")
        _ = try args.string("user_request")
        var ask = try SkyStudioGenerationControls.ask(args)
        let prompt = try args.string("prompt") ?? ""
        if try args.string("model") == "ideogram-remove-background", !args.has("operation") { ask.operation = "remove_background" }
        if kind != .image, ask.operation != "generate" { throw AIToolError("operation=\(ask.operation) requires kind=image; upscale_clip is video-only.") }
        let idempotencyKey = try args.string("idempotency_key")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? UUID().uuidString.lowercased()
        let requestIdentity = SkyStudioGenerationRequests.identity(arguments: args.raw, key: idempotencyKey,
            project: String(describing: ObjectIdentifier(project)), generation: project.documentGeneration,
            account: SkyStudioAccount.shared.stored?.me.account.id ?? "")
        // This key's own job holds a paid result that did not come down: Download again of that result, never a new job. Without
        // this key (or with another one) it is a new request, charged again.
        if let cached = try SkyStudioGenerationRequests.begin(idempotencyKey, identity: requestIdentity) {
            return SkyStudioGenerationRequests.heldAnswer(for: cached) ?? cached
        }
        defer { SkyStudioGenerationRequests.abandonPreparation(idempotencyKey) }
        let picked = try SkyStudioReferenceFiles.picks(args, kind: kind)
        if let approval = try AIWorkspace.shared.confirmReading(picked.files.map(\.file), verb: "send to Sky Studio", args: args, project: project) { return approval }
        if !quoteOnly && (kind.isVideo || kind == .image) { _ = try await SkyStudioGeneratedVideo.engine() }
        var references = try await SkyStudioReferenceFiles.measure(picked, project: project)
        references.character = try SkyStudioCharacterReference.read(args)
        let explicitMode = try args.string("input_mode")
        let frame = references.firstFrame
        let canvas = project.renderSize
        let canvasRatio = canvas.width / max(canvas.height, 1)
        let frameRatio = frame.flatMap(SkyStudioGenerationFrame.aspect(of:))
        let requested = try args.string("model")
        let imageContext = try args.choice("image_context", from: ["asian", "other"]) ?? "other"
        let quality = try args.choice("quality", from: ["standard", "highest"]) ?? "standard"

        // Sky Studio：Key（不弹框）、这一种用哪个模型、多少积分。
        let key: String
        switch await SkyStudioJobKey.key(.silent) {
        case .success(let found): key = found
        case .failure(let problem): throw AIToolError(problem.message)
        }
        let accountStamp = SkyStudioCharacterAccess.stamp(key)
        let api = SkyStudioAPI()
        let model: SkyStudioModel
        let catalog: SkyStudioCatalog
        var generation: SkyStudioGeneration
        let quote: SkyStudioQuote
        do {
            catalog = try await SkyStudioCatalogCache.shared.catalog(key: key, api: api)
            let measured = references
            let reason: (SkyStudioModel) -> String? = { candidate in
                let plan = SkyStudioCharacterGeneration.references(measured, model: candidate, explicitMode: explicitMode)
                return SkyStudioCharacterGeneration.problem(plan, model: candidate) ?? SkyStudioModelPolicy.problem(model: candidate, ask: ask, references: plan) ?? SkyStudioGenerationControls.problem(model: candidate, ask: ask, prompt: prompt, references: plan)
            }
            let accepts: (SkyStudioModel) -> Bool = { reason($0) == nil }
            guard let offered = SkyStudioModelPolicy.select(catalog: catalog, kind: kind.rawValue, requested: requested, imageContext: imageContext, quality: quality,
                accepts: accepts) else {
                if let requested, let model = catalog.model(requested, kind: kind.rawValue) {
                    let plan = SkyStudioCharacterGeneration.references(references, model: model, explicitMode: explicitMode)
                    throw AIToolError(SkyStudioCharacterGeneration.problem(plan, model: model) ?? SkyStudioModelPolicy.problem(model: model, ask: ask, references: plan) ?? SkyStudioGenerationControls.problem(model: model, ask: ask, prompt: prompt, references: references) ?? "This model cannot accept the request.")
                }
                if requested == nil, kind == .music, let refusal = SkyStudioMusicLength.refusal(catalog.models(kind: kind.rawValue), ask: ask) { throw AIToolError(refusal) }
                // Each candidate's own reason, with its limit (15 images: Nano Banana 2 takes at most 14, Seedream 10).
                throw AIToolError(SkyStudioModelPolicy.refusal(catalog: catalog, kind: kind.rawValue, operation: ask.operation, imageContext: imageContext,
                                                               quality: quality, reason: reason))
            }
            model = offered
            // The sound mode is checked on the chosen model only: none never buys a pricier model (muting the clip is free; MCP-42).
            if let problem = SkyStudioVideoSound.problem(model: model, ask: ask) { throw AIToolError(problem) }
            references = SkyStudioCharacterGeneration.references(references, model: model, explicitMode: explicitMode)
            references.fit = SkyStudioReferenceFit.strictest(SkyStudioModelPolicy.chain(catalog: catalog, kind: kind.rawValue, requested: requested,
                imageContext: imageContext, quality: quality, chosen: model, accepts: accepts), mode: references.mode)
            generation = SkyStudioGeneration.make(kind, prompt: prompt, ask: ask, canvas: canvasRatio, frame: frameRatio,
                                                  model: model, inputMode: references.mode, references: references)
            generation.notes += SkyStudioReferenceFit.notes(references)
            quote = try await api.quote(generation.job(model: model.id), key: key)
            try SkyStudioCharacterGeneration.accept(quote, generation: &generation, references: &references, model: model)
            guard SkyStudioCharacterAccess.stamp(key) == accountStamp else { throw SkyStudioCharacterError.changed }
        } catch let error as AIToolError {
            throw error
        } catch {
            throw SkyStudioCharacterError.tool(error, beforeSubmission: true)
        }

        // 每一项越档连同用户点名它时会说的写法（user_requested_overrides 要 user_request 里找得到，AIOverrideQuote）。
        var overrides = AIDraftPolicy.overrides(generation, model: model)
        let modelNames = [model.id, model.title]
        if quality == "highest" {
            overrides.append(.init(reason: "Highest-quality model selection exceeds the low-cost draft policy.", names: AIOverrideQuote.highestQualityNames))
        }
        // 换模型比较相同输入的草稿报价；这里只报价，绝不上传或发生成任务。
        var draftAsk = ask
        draftAsk.resolution = nil
        draftAsk.duration = nil
        draftAsk.exactLength = false
        if let preferred = SkyStudioModelPolicy.select(catalog: catalog, kind: kind.rawValue, requested: nil, imageContext: imageContext,
            accepts: { candidate in
                let plan = SkyStudioCharacterGeneration.references(references, model: candidate, explicitMode: explicitMode)
                return SkyStudioCharacterGeneration.problem(plan, model: candidate) == nil && SkyStudioModelPolicy.problem(model: candidate, ask: draftAsk, references: plan) == nil && SkyStudioGenerationControls.problem(model: candidate, ask: draftAsk, prompt: prompt, references: plan) == nil
            }), preferred.id != model.id {
            let draftReferences = SkyStudioCharacterGeneration.references(references, model: preferred, explicitMode: explicitMode)
            let draft = SkyStudioGeneration.make(kind, prompt: prompt, ask: draftAsk, canvas: canvasRatio, frame: frameRatio,
                model: preferred, inputMode: draftReferences.mode, references: draftReferences)
            if let baseline = try? await api.quote(draft.job(model: preferred.id), key: key) {
                if quote.credits > baseline.credits {
                    overrides.append(.init(reason: "Selected model costs \(SkyStudioCredits.text(quote.credits)) credits; preferred draft \(preferred.title) costs \(SkyStudioCredits.text(baseline.credits)).", names: modelNames))
                }
            } else { overrides.append(.init(reason: "The preferred draft model's price could not be verified before switching models.", names: modelNames)) }
        }
        guard SkyStudioCharacterAccess.stamp(key) == accountStamp else { throw SkyStudioCharacterError.changed }
        let deviations = overrides.map(\.reason)
        if quoteOnly {
            return .ok(["status": "quoted", "model_id": .string(model.id), "params": .object(generation.params),
                "operation": .string(generation.operation), "character_usage": quote.characterUsage?.json ?? .null,
                "credits": .number(quote.credits), "approval_reasons": .array(deviations.map(JSONValue.string)),
                "ai_access_mode": .string(AIAccessStore.shared.mode.rawValue), "charged": false,
                // A price-only question never orders (MCP-41 fix round 2): the same sentence as the character quote and the paid topic.
                "next_step": "No generation, upload or reservation was started. Present the specification and quote in the conversation language. Submit (quote_only=false) only if the user asked for it to be made; if they only asked what it costs, stop after telling the price. Submitting follows permissions and hard budgets."])
        }
        // What is sent, local files by their bytes: identical requests in a row are counted and the 5th asks (SkyStudioRepeatGuard).
        let sent = try await SkyStudioRequestDigest.identity(generation.job(model: model.id),
            files: references.files.map { .init(role: $0.role, url: $0.file) }, extra: references.webURL.map { ["web_url": .string($0)] } ?? [:])
        guard project.documentGeneration == projectGeneration, SkyStudioCharacterAccess.stamp(key) == accountStamp else {
            throw AIToolError("The project changed while SkyCut checked the price; nothing was started or reserved. Read the current project before retrying.")
        }
        let scope = (SkyStudioAccount.shared.stored?.me.account.id ?? "") + ":" + (project.documentURL?.standardizedFileURL.path ?? "unsaved:\(project.documentGeneration)")

        let folder = AIWorkspace.shared.outputFolder(.generated, project: project)
        let identity = SkyStudioApproval.identity(job: generation.job(model: model.id), credits: quote.credits, context: [
            "frame": try frame.map(SkyStudioApproval.file) ?? .null,
            "references": .array(try references.files.map { try SkyStudioApproval.file($0.file) }),
            "auto_fallback": false, "project_scope": .string(scope), "account_stamp": .string(accountStamp),
            "folder": .string(folder.standardizedFileURL.path), "name": .string(try args.string("name") ?? "")
        ])
        let repeated = SkyStudioRepeatGuard.shared.check(.generateMedia, project: project.documentGeneration, identity: sent, credits: quote.credits)
        let reservation: SkyStudioJobGate.Reservation
        switch try SkyStudioJobGate.decide(credits: quote.credits, summary: generation.summary(modelTitle: model.title), identity: identity, args: args,
            reason: deviations.isEmpty ? nil : deviations.joined(separator: " "), overrides: overrides, project: scope,
            profile: generation.character == nil ? AIDraftPolicy.profile(generation.job(model: model.id)) : "character:" + SkyStudioCharacterCache.digest(identity),
            repeated: repeated) {
        case .needsConfirmation(let ask): return ask
        case .reserved(let reserved): reservation = reserved
        }

        let stem = SkyStudioGenerationName.stem(name: try args.string("name"), generation: generation,
            source: references.files.first(where: { $0.type == "image" })?.file, fallback: fallbackStem(kind))
        let run = SkyStudioGenerationRun(
            generation: generation, model: model, quote: quote, references: references, folder: folder, stem: stem, project: project, reservation: reservation, idempotencyKey: idempotencyKey, characterStamp: references.character == nil ? nil : accountStamp
        )
        let job = run.start()
        SkyStudioRepeatGuard.shared.started(repeated)
        let store = SkyStudioSpendStore.shared
        let minutes = CloudJobProgress.minutes(quote.typicalSeconds ?? generation.typicalSeconds)
        var result: [String: JSONValue] = [
            "status": "started", "job_id": .string(job.id), "kind": .string(kind.rawValue), "model": .string(model.title), "model_id": .string(model.id),
            "params": .object(generation.params), "idempotency_key": .string(idempotencyKey),
            "operation": .string(generation.operation),
            "ai_access_mode": .string(AIAccessStore.shared.mode.rawValue),
            "approval_reasons": .array(deviations.map(JSONValue.string)),
            "notification": "Notify the user in their conversation language of the model, source specification and reserved credits. Report actual billing at completion. Keep source, canvas and export sizes distinct; explain any downscale before delivery.",
            "billing_policy": catalog.billingPolicy ?? model.metadata["billing_policy"] ?? .null,
            "billing_note": .string(SkyStudioBilling.policyMessage), "reference_files": .number(Double(references.files.count)),
            "credits": .number(SkyStudioCredits.number(quote.credits)),
            "typical_minutes": .number(Double(minutes)),
            "daily_limit_credits": .number(store.dailyLimit),
            "spent_today_credits": .number(SkyStudioCredits.number(store.spentToday())),
            "next_step": .string(
                "Tell the user the reservation is \(SkyStudioCredits.amount(quote.credits)). Explain billing_note before waiting. Wait with get_job (usually about "
                    + "\(minutes) min); when it is done, put the file on the timeline with add_clips"
                    + (kind.isSound ? " (track new_audio)." : ".")
            )
        ]
        if let usage = quote.characterUsage { result["character_usage"] = usage.json }
        if !generation.notes.isEmpty { result["notes"] = .array(generation.notes.map { .string($0) }) }
        let response = SkyStudioRepeatWords.adding(repeated, to: AIToolResult.ok(.object(result)))
        SkyStudioGenerationRequests.complete(idempotencyKey, result: response)
        return response
    }

    /// 给 get_status 的一段：存了 Sky Studio 的 Key 才有。AI 看了就知道生成和 upscale 花的是积分、今天还剩多少。
    static func statusJSON() -> JSONValue? {
        guard SkyStudioAccount.shared.hasKey else { return nil }
        let store = SkyStudioSpendStore.shared
        return .object([
            "provider": "Sky Studio", "daily_limit_credits": .number(store.dailyLimit),
            "spent_today_credits": .number(SkyStudioCredits.number(store.spentToday())),
            "models_hint": "Call get_status models=true (optionally model=<id>) for current models, defaults and reference input limits."
        ])
    }

    // MARK: 参数

    private static func fallbackStem(_ kind: SkyStudioGeneration.Kind) -> String {
        switch kind {
        case .image: return "Image"
        case .imageToVideo, .textToVideo, .lipsync: return "Video"
        case .music: return "Music"
        case .soundEffect: return "Sound effect"
        }
    }

    private static func message(_ error: Error) -> String {
        if let failure = error as? SkyStudioFailure { return SkyStudioJobError.request(failure).message }
        return error.localizedDescription
    }
}
