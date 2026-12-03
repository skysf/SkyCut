import Foundation
import SrtFlowCore
import SrtFlowMCPKit

// MARK: - generate_media 的一次生成怎么跑：（已记账）→ 取 Key → 传首帧 → 交给 Sky Studio、等 → 下载 → 结局
//
// 管什么：`generate_media` 起的那个任务从头到尾（`AIJobs` 里的一条，`get_job` 看得到）。2026-10-28 起送 Sky Studio（收费方案第 6 刀 6b），之前送 fal。
// 1. 花积分的把关在起任务之前（`SkyStudioJobGate.decide`，和 upscale_clip 同一处），任务拿到已经记上的那一笔（`SkyStudioHeldCredits`）。
// 2. 取 Key：AI 起的，不弹钥匙串授权框（读不到就请用户去设置里点「允许…」）。
// 3. 图生视频先把首帧 `/uploads` 上去；交任务、照 poll_after_seconds 等（`SkyStudioJobRun`：满了等着再交、停的规矩）；成品下载到「生成」文件夹。
//    阶段（上传、排队带位置、处理、下载带字节比例）记在 `progress`：编辑器顶上的状态行订阅它，`get_job` 跑着时并进 phase 那几个字段，
//    交上了还带 skystudio_job_id。
// 4. 账：没交上、排队中取消了、只有 billing 明确全退 / 未扣才退；按最终净实收换；交上之后停不下来的、下载出错的不退（积分花了，成品在作品库里）。
// 5. A download that gave up or was stopped (SkyStudioDownloadFailure, after SkyStudioAPI.download's own resume / retries) ends the
//    job failed (stopped: cancelled) with its code and the localized line, and keeps the result until it has come down: Download again
//    (the row's button, or generate_media with this job's own idempotency_key) downloads this same result under the same job id.
//    Nothing is submitted again; a call without that key is a new request and a new paid job.
// 不管什么：参数怎么读、问价、把关（SkyStudioGenerateTool）；HTTP（SkyStudioAPI）；等的规矩（SkyStudioJobRun）。

@MainActor
final class SkyStudioGenerationRun: ObservableObject, Identifiable {
    let id = UUID()
    private(set) var generation: SkyStudioGeneration
    private(set) var modelTitle: String
    /// 用户同意的价（`/quote` 报的，交任务时当 max_credits）；状态行上「72 credits」。
    private(set) var credits: Double
    private var modelID: String
    private var typicalSeconds: Double
    /// 图生视频的首帧（要先传上去）。
    private let references: SkyStudioReferencePlan
    private let selectedModel: SkyStudioModel
    private let idempotencyKey: String
    private let characterStamp: String?
    private var characterUsage: SkyStudioCharacterUsage?
    private let official: SkyStudioOfficialOperation?
    private let folder: URL
    private let stem: String
    /// 起它的时候这个会话在剪的工程（做出来的文件能不能不问就读，看它的家）。**弱引用**：几个工程同时开着时，工程可能先关、任务后回来
    /// （docs/plans/2026-10-17-multi-project-ai-editing.md 事实第 12 条）；关闭后只保存文件。
    private weak var project: VideoEditProject?

    /// 跑到哪一步了：状态行订阅它，`get_job` 从 `liveDetail` 读同一份；还没开始跑是 nil。
    private let status: SkyStudioMediaStatus
    var progress: CloudJobProgress? { status.progress }
    private var job: AIJobs.Job?
    private var task: Task<Void, Never>?
    private var held: SkyStudioHeldCredits?
    private var submitted = SkyStudioSubmission()
    private var requestSent = false
    private var requestKeys: [String] = []
    private var lastFailure: SkyStudioJobFailure?
    /// The last failure when it was Sky Studio's balance refusal, with whether it came before admission (SkyStudioBalanceRefusal).
    private var lastBalance: SkyStudioBalanceRefusal.Refusal?
    private var creditsUnconfirmed = false
    private var serverFinished = false
    private var billing: SkyStudioBilling?
    private var generationStatus: String?
    private var deliveryStatus: String?
    private var remoteResult: SkyStudioJobResult?
    private var savedOriginal: URL?
    /// A reference's upload did not happen (interrupted, could not connect, refused): nothing was submitted (the task row and get_job
    /// say so).
    private var uploadFailure: SkyStudioUploadFailure?
    /// What a finished, paid job needs to be delivered again: its result and the net charge.
    private struct Delivery {
        let result: SkyStudioJobResult
        let charged: Double?
    }
    /// The paid result whose download gave up or was stopped, kept for Download again until it has come down.
    private var undelivered: Delivery?
    /// Why the last download did not finish (get_job's code, GET count and next step); nil while a Download again runs.
    private var downloadFailure: SkyStudioDownloadFailure?

    private func settle(_ value: SkyStudioBilling) {
        billing = value
        if let charged = value.netCharged { held?.settle(charged: charged) }
        creditsUnconfirmed = value.netCharged == nil
    }

    private func applyBilling(_ server: SkyStudioJobStatus) {
        generationStatus = server.generationStatus
        deliveryStatus = server.deliveryStatus
        if let usage = server.characterUsage { characterUsage = usage }
        if let result = server.result { remoteResult = result }
        if let billing = server.billing { settle(billing) }
    }

    static var workFolder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("SrtFlowGenerate", isDirectory: true) }

    init(
        generation: SkyStudioGeneration, model: SkyStudioModel, quote: SkyStudioQuote, references: SkyStudioReferencePlan, folder: URL, stem: String,
        project: VideoEditProject, reservation: SkyStudioJobGate.Reservation, idempotencyKey: String,
        official: SkyStudioOfficialOperation? = nil, characterStamp: String? = nil
    ) {
        self.generation = generation
        modelID = model.id
        modelTitle = model.title
        credits = quote.credits
        typicalSeconds = quote.typicalSeconds ?? generation.typicalSeconds
        self.references = references
        self.selectedModel = model
        self.idempotencyKey = idempotencyKey
        self.characterStamp = characterStamp
        characterUsage = quote.characterUsage
        self.official = official
        self.folder = folder
        self.stem = stem
        self.project = project
        held = SkyStudioHeldCredits(reservation)
        let label: String
        let mediaKind: CloudTaskMediaKind
        switch generation.kind {
        case .image: label = L10n("Image"); mediaKind = .image
        case .imageToVideo, .textToVideo, .lipsync: label = L10n("Video"); mediaKind = .video
        case .music: label = L10n("Music"); mediaKind = .audio
        case .soundEffect: label = L10n("Sound effect"); mediaKind = .audio
        }
        status = SkyStudioMediaStatus(kindLabel: label, modelTitle: model.title, credits: quote.credits,
            uploads: official == nil && references.uploads, title: stem, owner: CloudTasksActivity.owner(of: project), mediaKind: mediaKind)
    }

    /// 图生视频要先传首帧（状态行上多一个「上传」）。
    var uploads: Bool { official == nil && references.uploads }

    func start() -> AIJobs.Job {
        let job = AIJobs.shared.start(
            .generate, progress: { nil },
            liveDetail: { [weak self] in
                guard let self else { return [:] }
                var detail = self.progress?.json() ?? [:]
                if self.status.waitingForRefund { detail["phase"] = "waiting_for_refund" }
                if let id = self.submitted.jobID { detail["skystudio_job_id"] = .string(id) }
                if let usage = self.characterUsage { detail["character_usage"] = usage.json }
                return detail
            },
            cancel: { [weak self] in self?.cancel() }
        )
        self.job = job
        job.refresh = { [self] in await refreshOriginal() }
        status.aiJobID = job.id
        status.onCancel = { [weak self] in self?.cancel() }
        SkyStudioGenerationActivity.shared.add(status)
        // 强引用：调用它的工具回了任务号就不再拿着它，任务自己得把它撑到跑完（跑完这个闭包放掉，环就解开了）。
        task = Task { @MainActor in await self.execute() }
        return job
    }

    /// 停止 / cancel_job：任务取消（排着队的替它向 Sky Studio 取消、退钱；开始了的取消不了）。
    func cancel() {
        task?.cancel()
    }

    // MARK: 过程

    private func execute() async {
        // 怎么结束都从状态行上拿掉：结局 AI 会从 get_job 读到并告诉用户。
        defer { SkyStudioGenerationActivity.shared.remove(status) }
        advance(to: .preparing)
        guard !Task.isCancelled else {
            await recordRejection()
            held?.refund()
            return finish(.cancelled, "The generation was stopped before it started; no credits were spent.")
        }
        let key: String
        switch await SkyStudioJobKey.key(.silent) {
        case .success(let found): key = found
        case .failure(let problem):
            await recordRejection()
            held?.refund()
            return finish(.failed, problem.message)
        }

        let api = SkyStudioAPI()
        do {
            if let characterStamp, SkyStudioCharacterAccess.stamp(key) != characterStamp { throw SkyStudioJobError.notSubmitted("The Sky Studio account/key changed; obtain a fresh character quote. No new POST was sent.") }
            let uploaded: (inputs: [String: String], references: [JSONValue])
            if let official {
                guard let project else { throw AIToolError("The official project was closed before submission; no request was sent.") }
                try await SkyStudioOfficialGenerateTool.validateScope(official.scope, project: project, key: official.key)
                guard key == official.key else { throw AIToolError("The account key changed before official submission; no request was sent.") }
                uploaded = (official.request.inputs, official.request.references)
            } else {
                if uploads { advance(to: .uploading(fraction: nil)) }
                uploaded = try await SkyStudioReferenceFiles.upload(references, model: selectedModel, api: api, key: key) { [weak self] fraction in
                    Task { @MainActor in self?.advance(to: .uploading(fraction: CloudJobPhase.quantized(fraction))) }
                }
            }
            try Task.checkCancellation()
            let done = try await attempt(api: api, key: key, uploaded: uploaded)
            guard let result = done.result else { throw SkyStudioJobError.badAnswer("a finished job without a result") }
            applyBilling(done)
            if done.billing?.netCharged != nil { try? await official?.recovery.observedSettlement() }
            let charged = done.billing?.netCharged
            if done.billing == nil { creditsUnconfirmed = true }
            serverFinished = true
            try await deliver(Delivery(result: result, charged: charged), api: api, key: key)
        } catch let error as SkyStudioJobError {
            await recordRejection(error)
            switch error {
            case .notSubmitted:
                if error.canRefund(beforeAccepted: !submitted.value) { held?.refund() }
                creditsUnconfirmed = false
                finish(Task.isCancelled ? .cancelled : .failed, error.message)
            case .stopped(let stop):
                if stop == .nothingCharged { held?.refund() }
                creditsUnconfirmed = stop == .unknown
                let message = "The generation was stopped. " + error.message
                if stop != .nothingCharged { status.issue = message }
                finish(.cancelled, message)
            case .failed:
                if error.canRefund(beforeAccepted: !submitted.value) { held?.refund() } else { creditsUnconfirmed = requestSent }
                finish(.failed, error.message)
            case .request, .badAnswer, .timedOut:
                // 交上之前出的错没花钱；交上之后断了的，活在服务器上照做、做完进作品库。
                if error.canRefund(beforeAccepted: !submitted.value) { held?.refund() } else { creditsUnconfirmed = requestSent }
                finish(.failed, error.message)
            }
        } catch is CancellationError {
            await recordRejection()
            // 传首帧的时候停的没花钱；下载的时候停的，活已经做完了（积分花了，成品在作品库里）。
            if requestSent {
                creditsUnconfirmed = !serverFinished && lastFailure?.creditsReturned != true
                finish(.cancelled, serverFinished ? "The generation was stopped while downloading; it was already made and is in the Sky Studio library."
                    : "Stopped waiting for the original job. No replacement was submitted; check its task and refund status before regenerating.")
            } else {
                held?.refund()
                finish(.cancelled, "The generation was stopped before Sky Studio got it; no credits were spent.")
            }
        } catch let problem as SkyStudioGenerationFrame.Problem {
            await recordRejection()
            held?.refund()
            finish(.failed, problem.message)
        } catch let failure as SkyStudioReferenceFitFailure {
            // A reference image could not be fitted before upload: nothing left this Mac. get_job keeps the AI's English;
            // the task row shows the user's words (reference-image-fitting.md).
            await recordRejection()
            held?.refund()
            finish(.failed, failure.message)
            status.issue = SkyStudioReferenceFitWords.shown(failure)
        } catch let failure as SkyStudioFailure {
            await recordRejection(SkyStudioJobError.request(failure))
            if !requestSent { held?.refund() }
            creditsUnconfirmed = requestSent && !serverFinished && lastFailure?.creditsReturned != true
            uploadFailure = SkyStudioUploadFailure.from(failure)
            finish(.failed, SkyStudioJobError.request(failure).message)
        } catch {
            await recordRejection()
            if !requestSent { held?.refund() }
            creditsUnconfirmed = requestSent && !serverFinished && lastFailure?.creditsReturned != true
            finish(.failed, (error as? AIToolError)?.message ?? "SkyCut could not save the result: \(error.localizedDescription)")
        }
    }

    private func recordRejection(_ error: SkyStudioJobError? = nil) async {
        guard let official, !submitted.value else { return }
        if !requestSent { try? await official.recovery.rejectedBeforeAdmission("local_not_sent") }
        else if let code = error?.rejectedBeforeAdmissionCode {
            try? await official.recovery.rejectedBeforeAdmission(code)
        }
    }

    private func attempt(api: SkyStudioAPI, key: String, uploaded: (inputs: [String: String], references: [JSONValue])) async throws -> SkyStudioJobStatus {
        let request = official?.request ?? generation.job(model: modelID, maxCredits: credits, uploaded: uploaded.inputs, references: uploaded.references, idempotencyKey: idempotencyKey)
        try SkyStudioOfficialRequest.validate(request, submitting: true)
        requestKeys.append(request.idempotencyKey)
        let submitted = self.submitted
        var runner = SkyStudioJobRun(api: api, key: key)
        if let official {
            runner.checkpoint = { status in try await official.recovery.received(status) }
            runner.beforeSubmit = { [weak self] in
                guard let self else { throw SkyStudioJobError.notSubmitted("The original official task is no longer available; no POST was sent.") }
                try await self.beforeOfficialSubmit(official)
            }
        } else if let characterStamp {
            runner.beforeSubmit = { [weak self] in
                guard let self else { throw SkyStudioJobError.notSubmitted("The original character request is unavailable.") }
                try await self.beforeCharacterSubmit(characterStamp, key: key)
            }
        } else { requestSent = true }
        do {
            return try await runner.run(request) { [weak self] update in
                let next: CloudJobPhase?
                switch update {
                case .waitingForSlot: next = .queued(position: nil)
                case .status(let server):
                    submitted.mark(server.jobID)
                    switch server.state {
                    case .queued?: next = .queued(position: server.queuePosition)
                    case .running?: next = .processing
                    default: next = nil
                    }
                }
                Task { @MainActor in
                    if case .status(let server) = update { self?.applyBilling(server) }
                    if let next { self?.advance(to: next) }
                }
            }
        } catch let error as SkyStudioJobError {
            lastFailure = error.failure
            lastBalance = SkyStudioBalanceRefusal.refusal(of: error, accepted: submitted.jobID != nil)
            if let billing = lastFailure?.billing { settle(billing) }
            if let id = error.failure?.jobID { submitted.mark(id) }
            throw error
        }
    }

    private func beforeOfficialSubmit(_ official: SkyStudioOfficialOperation) async throws {
        try await SkyStudioOfficialSubmission.validate(official, references: references, project: project)
        requestSent = true
    }

    private func beforeCharacterSubmit(_ expected: String, key: String) async throws {
        guard case .success(let current) = await SkyStudioJobKey.key(.silent), current == key,
              SkyStudioCharacterAccess.stamp(current) == expected else {
            throw SkyStudioJobError.notSubmitted("The Sky Studio account/key changed; quote the character again. No new POST was sent.")
        }
        requestSent = true
    }

    // MARK: Delivery (download and finish; Download again)

    /// Downloads the paid result and finishes the job (SkyStudioGenerationDelivery). A download that gave up or was stopped holds the
    /// result for Download again instead of ending it for good; once it has come down nothing is held for it any more; an SRT that did
    /// not come down holds a caption-only retry.
    private func deliver(_ delivery: Delivery, api: SkyStudioAPI, key: String?) async throws {
        let delivered: SkyStudioGenerationDelivery.Delivered
        do {
            delivered = try await delivering(api: api, key: key).deliver(delivery.result, api: api) { [weak self] file in
                self?.savedOriginal = file
                self?.arrived()
            }
        } catch let failure as SkyStudioDownloadFailure {
            return hold(delivery, failure)
        }
        succeed(delivered, delivery)
    }

    /// The paid result is on this Mac: nothing is held for it any more (whatever the steps after the download do).
    private func arrived() {
        undelivered = nil
        status.releaseDownload()
    }

    private func delivering(api: SkyStudioAPI, key: String?) -> SkyStudioGenerationDelivery {
        var current: (@Sendable () async throws -> SkyStudioJobResult?)?
        if let id = submitted.jobID, let key { current = { try await api.job(id, key: key).result } }
        return SkyStudioGenerationDelivery(generation: generation, model: selectedModel, folder: folder, stem: stem, official: official,
                                           project: project, advance: { [weak self] in self?.advance(to: $0) }, current: current)
    }

    /// The download gave up after SkyStudioAPI.download's own tries, or was stopped: the job ends failed (stopped: cancelled) with the
    /// code and the localized line, and the result is kept for Download again. Nothing more was charged.
    private func hold(_ delivery: Delivery, _ failure: SkyStudioDownloadFailure) {
        undelivered = delivery
        downloadFailure = failure
        finish(failure.kind == .stopped ? .cancelled : .failed, failure.message)
        // Strong: the row's button and the job's own key keep this run until its result has come down.
        status.holdDownload(failure) { [self] in retryDownload() }
    }

    /// Download again: this job's result under the same job id, nothing quoted, uploaded or submitted (the row's button; generate_media
    /// again with this job's idempotency_key). The original job's current result is read first, so an address that expired is
    /// replaced. While it runs, asking again starts nothing more; it stays held until the result has come down.
    func retryDownload() {
        guard let delivery = undelivered, let job, job.status != .running else { return }
        downloadFailure = nil
        status.beginDownloadAgain()
        AIJobs.shared.reopen(job)
        task = Task { @MainActor in
            defer { SkyStudioGenerationActivity.shared.remove(status) }
            let (api, key, current) = await currentResult(delivery.result)
            do {
                try await deliver(Delivery(result: current, charged: delivery.charged), api: api, key: key)
            } catch is CancellationError {
                finish(.cancelled, "The generation was stopped while saving; it was already made and is in the Sky Studio library.")
            } catch {
                finish(.failed, (error as? AIToolError)?.message ?? "SkyCut could not save the result: \(error.localizedDescription)")
            }
        }
    }

    /// The key (read without asking) and the original job's current result, or `held` when it cannot be read.
    private func currentResult(_ held: SkyStudioJobResult) async -> (SkyStudioAPI, String?, SkyStudioJobResult) {
        let api = SkyStudioAPI()
        guard case .success(let key) = await SkyStudioJobKey.key(.silent) else { return (api, nil, held) }
        guard let id = submitted.jobID, let fresh = try? await api.job(id, key: key).result else { return (api, key, held) }
        return (api, key, fresh)
    }

    /// The optional SRT that did not come down: generate_media again with this job's own idempotency_key fetches only it, under the
    /// same job id, and the job's result gains it.
    private func holdCaption(_ url: URL, delivered: SkyStudioGenerationDelivery.Delivered, delivery: Delivery) {
        guard let job else { return }
        SkyStudioHeldDownloads.hold(job.id) { [self] in
            guard job.status != .running else { return }
            AIJobs.shared.reopen(job)
            task = Task { @MainActor in
                let (api, key, current) = await currentResult(delivery.result)
                var updated = delivered
                (updated.caption, updated.captionIssue) = await delivering(api: api, key: key).caption(current.captionFile ?? url, api: api)
                succeed(updated, delivery)
            }
        }
    }

    // MARK: 结局

    private func succeed(_ delivered: SkyStudioGenerationDelivery.Delivered, _ delivery: Delivery) {
        let (file, result, charged, localImage) = (delivered.file, delivery.result, delivery.charged, delivered.localImage)
        if let job { SkyStudioHeldDownloads.release(job.id) }   // held again below only for an SRT that is still missing
        // SkyCut 自己做的文件：AI 接着把它放上时间线时不该再问「读点名文件夹以外的文件」。
        if project.map({ AIWorkspace.shared.allowsReading(file, project: $0) }) != true { AIReadGrants.shared.remember([file]) }
        let store = SkyStudioSpendStore.shared
        var detail: [String: JSONValue] = [
            "file": .string(AIWorkspace.shared.display(file)),
            "kind": .string(generation.kind.rawValue),
            "model": .string(modelTitle),
            "spent_today_credits": .number(SkyStudioCredits.number(store.spentToday())),
            "daily_limit_credits": .number(store.dailyLimit),
            "next_step": .string("Put it on the timeline with add_clips using file" + (generation.kind.isSound ? " (track new_audio)." : ".")
                + " It is also kept in the user's Sky Studio library.")
        ]
        if let id = submitted.jobID { detail["skystudio_job_id"] = .string(id) }
        if let width = result.width, let height = result.height {
            detail["width"] = .number(width.rounded())
            detail["height"] = .number(height.rounded())
        }
        if let localImage { detail.merge(localImage.dimensions) { _, actual in actual } }
        if let charged { detail["credits_charged"] = .number(SkyStudioCredits.number(charged)) }
        if let caption = delivered.caption {
            AIReadGrants.shared.remember([caption])
            detail["caption_file"] = .string(caption.path)
            detail["caption_next_step"] = "Optional SRT: add_clips with this caption_file only if the user wants subtitles. Captions may be returned even when enable_caption=false."
        }
        switch delivered.captionIssue {
        case .missing(let url)?:
            // Only this job's own key fetches it: generate_media again with it downloads the SRT alone, under this job id.
            holdCaption(url, delivered: delivered, delivery: delivery)
            detail["caption_issue"] = .string("Video saved; the optional SRT did not download. To fetch it, call generate_media again with "
                + "the same arguments and idempotency_key \"\(idempotencyKey)\": SkyCut then downloads only the SRT, under this job id, with "
                + "no new generation and no new charge. " + Self.otherCall(film: official != nil))
        case .tooLarge?:
            detail["caption_issue"] = "Video saved; the optional SRT is larger than the model's catalog allows, so it was not kept."
        case nil: break
        }
        if let music = delivered.music { detail["music"] = music }
        for key in ["content_type", "fps", "seed", "billing_duration_seconds", "has_alpha", "has_transparency", "caption_status", "caption_retry_after_seconds"] {
            if let value = result.metadata[key] { detail[key] = value }
        }
        detail["result_url"] = .string(result.url.absoluteString)
        if let localImage { detail["file_content_type"] = .string(localImage.contentType) }
        if let original = savedOriginal, original != file {
            AIReadGrants.shared.remember([original])
            detail["original_file"] = .string(original.path)
            detail["file_content_type"] = "video/mp4"
            detail["import_note"] = "Original WebM bytes are preserved. file is an H.264/AAC editing copy because macOS cannot play this WebM; import the copy using its measured geometry/duration."
        }
        // Sky Studio's `audio` block and what to do before laying narration over it (MCP-42); the general note without one.
        if generation.kind.isVideo { detail.merge(SkyStudioVideoSound.resultDetail(result)) { _, sound in sound } }
        finish(.done, "Made \(file.lastPathComponent).", detail: .object(detail))
    }

    private func finish(_ status: AIJobs.Status, _ message: String, detail: JSONValue? = nil) {
        guard let job else { return }
        if status == .failed || creditsUnconfirmed {
            self.status.issue = uploadFailure.map(SkyStudioUploadWords.shown) ?? message
        }
        // Sky Studio refused the reference images as too large together (a character's views count there): the user's words.
        let together = lastFailure?.reason == "too_large_together"
        if together, let limit = lastFailure?.limit { self.status.issue = SkyStudioReferenceFitWords.together(limit: limit) }
        var payload = detail?.objectValue ?? [:]
        payload.merge(SkyStudioGenerationDuration.fields(for: generation, result: remoteResult)) { _, current in current }
        // 交上了就带任务号（停不下来的那单、没做成的那单也说得出是哪一单）。
        if let id = submitted.jobID { payload["skystudio_job_id"] = .string(id) }
        payload["model_id"] = .string(modelID)
        payload["operation"] = .string(generation.operation)
        payload["submission_keys"] = .array(requestKeys.map(JSONValue.string))
        payload["idempotency_key"] = .string(idempotencyKey)
        if let code = official?.recovery.value.submissionRejection {
            payload["recovery_state"] = "confirmed_not_submitted"; payload["rejection_code"] = .string(code); payload["charged"] = false
        }
        if let saved = official?.recovery.rejectionEvidenceSaved {
            payload["recovery_evidence_saved"] = .bool(saved)
            if !saved { payload["recovery_note"] = "Known rejection could not be persisted. This process has no-charge evidence; a restart will conservatively retain unknown outcome and block replay." }
        }
        if let billing { payload["billing"] = billing.json; payload["billing_note"] = .string(billing.message) }
        if let generationStatus { payload["generation_status"] = .string(generationStatus) }
        if let deliveryStatus { payload["delivery_status"] = .string(deliveryStatus) }
        if let remoteResult { payload["remote_result"] = .object(remoteResult.metadata) }
        if let usage = characterUsage { payload["character_usage"] = usage.json }
        if let savedOriginal { payload["original_file"] = .string(savedOriginal.path) }
        if let lastFailure { payload["failure"] = lastFailure.json }
        if billing?.netCharged == nil && creditsUnconfirmed { payload["credits_unknown"] = true }
        if status != .done {
            payload["next_step"] = .string("Query this original job with get_job and preserve idempotency_key. Unknown or delivery failures must recover the original operation, never regenerate. A terminal generation failure with confirmed refund/no-charge evidence may use a new operation under the current approval mode and hard budget" + (official == nil ? "" : ": " + Self.newRequest(film: true)) + ". " + SkyStudioBilling.policyMessage)
        }
        // Nothing left this Mac (an upload, the key, a frame, a check before submitting): there is no original job to query.
        if status != .done, !requestSent {
            payload["next_step"] = .string("Nothing was submitted to Sky Studio and nothing was charged, so there is no original job to query. Tell the user what stopped it (message); once that is fixed, " + Self.newRequest(film: official != nil) + ".")
        }
        if let code = lastFailure?.code, code.hasPrefix("character_") || code == "price_changed" || code == "not_found" {
            payload["next_step"] = .string(SkyStudioCharacterError.nextStep(code) + (official == nil ? "" : " An official film then needs a new request: " + Self.newRequest(film: true) + "."))
        }
        if together { payload["next_step"] = .string(SkyStudioReferenceFitFailure.togetherNextStep(limit: lastFailure?.limit, film: official != nil)) }
        // The Sky Studio balance (not SkyCut's daily limit): the numbers, where only the user adds credits, and the row in the app's
        // language (MSG1, SkyStudioBalanceRefusal).
        if let balance = lastBalance {
            payload.merge(SkyStudioBalanceRefusal.fields(balance, retry: Self.newRequest(film: official != nil))) { _, new in new }
            self.status.issue = SkyStudioBalanceRefusal.shown(balance)
        }
        // Last, over the generic next step: an upload that did not happen was never submitted, so there is no original job to query.
        if let uploadFailure {
            payload.merge(uploadFailure.fields(retry: Self.newRequest(film: official != nil) + ".")) { _, upload in upload }
        }
        // A paid result whose download gave up: this job's own key or row downloads it again at no charge; anything else is a new job.
        if let downloadFailure {
            payload.merge(downloadFailure.fields(retry: Self.downloadRetry(key: idempotencyKey, film: official != nil))) { _, download in download }
        }
        AIJobs.shared.finish(job, status, message: message, detail: .object(payload))
    }

    /// The way back to a held result: this job's own key, or its row.
    static func downloadRetry(key: String, film: Bool) -> String {
        "call generate_media again with the same " + (film ? "film " : "") + "arguments and idempotency_key \"\(key)\": SkyCut then only "
            + "downloads this result again under this job id. Or " + SkyStudioDownloadFailure.taskListRetry + " " + otherCall(film: film)
    }

    /// A new request after this one was not submitted or was refused for the balance. An official film's quote is claimed by this job's
    /// key and a film call without a key is refused, so it needs a new quote, seam review and key (MCP-41 fix round 4, Codex CXE4).
    static func newRequest(film: Bool) -> String {
        film ? "get a new official quote (generate_media with film and quote_only=true; prepare the references again first if the account, "
                + "project or files changed), review its seams again, then submit with the new quote_token, seam_review and a new "
                + "idempotency_key (this one stays bound to this failed job)"
            : "call generate_media again without idempotency_key or with a new one (this one stays bound to this failed job)"
    }

    /// What a call without this job's own key does. A film submission without a key is refused before anything is sent, so it is never
    /// said to be charged (CXD3 on PR #554).
    static func otherCall(film: Bool) -> String {
        film ? "A film call with another idempotency_key is a new generation and is charged again; one without an idempotency_key is refused "
            + "before anything is sent."
            : "A call without that idempotency_key, or with another one, is a new generation and is charged again."
    }

    private var refreshing = false
    private func refreshOriginal() async {
        guard !refreshing, let job, job.status != .running, let id = submitted.jobID else { return }
        refreshing = true
        defer { refreshing = false }
        guard case .success(let key) = await SkyStudioJobKey.key(.silent),
              official == nil || official?.key == key,
              characterStamp == nil || SkyStudioCharacterAccess.stamp(key) == characterStamp else { return }
        guard let server = try? await SkyStudioAPI().job(id, key: key) else { return }
        try? await official?.recovery.received(server)
        applyBilling(server)
        var detail: [String: JSONValue] = [:]
        if let billing { detail["billing"] = billing.json; detail["billing_note"] = .string(billing.message); detail["credits_unknown"] = .bool(billing.netCharged == nil) }
        if let charged = billing?.netCharged { detail["credits_charged"] = .number(charged) }
        if let state = server.state { detail["skystudio_status"] = .string(state.rawValue) }
        if let billing = server.billing { lastFailure?.billing = billing }
        if let lastFailure { detail["failure"] = lastFailure.json }
        detail["spent_today_credits"] = .number(SkyStudioCredits.number(SkyStudioSpendStore.shared.spentToday()))
        if let generationStatus { detail["generation_status"] = .string(generationStatus) }
        if let deliveryStatus { detail["delivery_status"] = .string(deliveryStatus) }
        if let result = server.result { detail["remote_result"] = .object(result.metadata) }
        detail.merge(SkyStudioGenerationDuration.fields(for: generation, result: server.result)) { _, current in current }
        if let usage = characterUsage { detail["character_usage"] = usage.json }
        AIJobs.shared.updateDetail(job, detail)
    }

    // MARK: 给状态行看的

    /// 「图片」「视频」「音乐」「音效」：状态行上「Generating <什么> with <模型>」。
    var kindLabel: String {
        switch generation.kind {
        case .image: return L10n("Image")
        case .imageToVideo, .textToVideo, .lipsync: return L10n("Video")
        case .music: return L10n("Music")
        case .soundEffect: return L10n("Sound effect")
        }
    }

    /// 换阶段：同一阶段同一比例不重发（状态行和 get_job 读的是同一份）。
    private func advance(to phase: CloudJobPhase) {
        status.advance(to: phase, typicalSeconds: typicalSeconds)
    }
}
