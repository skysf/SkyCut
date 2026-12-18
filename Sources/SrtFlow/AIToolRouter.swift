import Foundation
import SrtFlowMCPKit

// MARK: - 一次工具调用怎么走
//
// 管什么：从通道上收到的调用 → 核对参数名（MCPArgumentCheck）→ 查停止、记这一轮 → 排队 → 定下落在哪个工程
// （几个工程、几个会话时）→ 摆出剪辑页 → 交给对应的工具 → 结果。
// No plan is asked here: every plan runs every tool (2026-12-11; the AI gate that stood after the argument check is gone). No AI
// call waits for the Sky Studio account either (PR #603 review round 3): right after the argument check one synchronous,
// memory-only check (AIAccountStep.check) answers a call that needs the account while it is being checked with
// `account_checking` (retry_after 2), before any line, claim, round, window or quote; export_video decides the same when its
// project's line reaches it (a video only, before the claim) and when its encode starts (AIExportTools).
// switch 对 `MCPToolName` 是穷举的：清单里加了工具、这里没接，编译不过。
// 不管什么：收发（AIBridgeServer）、工具本身（AI*Tools）、落在哪 / 归谁的规矩（AIProjectTargeting / AIProjectSessions）。
//
// **排队按工程**（docs/plans/2026-10-17-multi-project-ai-editing.md C 节）：碰工程的调用按工程排（同一个工程的调用仍一个接一个，
// 「接在 V1 最后」看谁先探完素材就不会乱），不碰工程的按会话排，不同工程之间不互相等 —— 以前全 App 一条队，五个子代理的调用一个接一个，
// 谁在 await（探素材、认画面、合成配音）别人全等着。开 / 建 / 关工程按会话另一条：不带 `project` 的调用先等这个会话还没做完的
// 开 / 建 / 关（它们决定了「最后打开的那个」），再按那时落在的工程排。
// 只读、会等很久的（get_job 最多等 30 秒）和取消不排队，免得堵住后面的活、或者取消排在被取消的后面。
// **排到之后、动窗口之前**才定落在哪个工程、查归属（排队时前面可能正是别人的 open_project / close_project）。
// The lines themselves are AICallLines: a look lets its line go once it has read the project, and a look not done within about
// 25 s answers with a job (AILookCall; docs/bugfixes/2026-11-17-look-hangs-and-dropped-calls.md).
// A time outside the supported timeline (MCPTimeArguments: NaN, infinite, negative or past one day, or past the end of the
// call's project when that runs longer) is refused as soon as the call's project is known, in execute, before a round, an undo
// group or a job (docs/bugfixes/2026-11-19-huge-times-in-timeline-tools.md,
// docs/bugfixes/2026-11-19-time-bound-refuses-relative-keyframes-and-timeline-end.md).

@MainActor
final class AIToolRouter {
    static let shared = AIToolRouter()

    /// The lines (keys: "project:p2", "session:<session>", "switch:<session>").
    private let lines: AICallLines

    private convenience init() { self.init(lines: AICallLines()) }
    init(lines: AICallLines) { self.lines = lines }

    /// 一次调用的回答：结果，和这次用到（或刚开 / 建 / 关）的工程 —— 小程序据此记这个会话的一组工程（`MCPSessionProject`）。
    struct Answer {
        var result: JSONValue
        var project: MCPBridge.ProjectStamp?
    }

    /// `begin`：轮到这个调用时（排完队之后）先问一句 —— 小程序不等了（App 卡过、它放弃了）就回 false，不做（AIBridgeCalls）。
    func handle(_ request: MCPBridge.Request, begin: @escaping @Sendable () -> Bool) async -> Answer {
        // 从收到到回答（含排队）别让 App Nap 降速（AIKeepAwake）；回答之前还。checks/ai-keep-awake.sh 钉着下一行就是还。
        let awake = AIKeepAwake.shared.hold()
        defer { awake.release() }
        let note = ScreenRecordingFeedback.shared.takeNote(for: request.session ?? AIProjectSessions.anonymous)
        var answer = await handleRequest(request, begin: begin)
        if let note { answer.result = MCPBridge.addingNote(note, to: answer.result) }
        return answer
    }

    private func handleRequest(_ request: MCPBridge.Request, begin: @escaping @Sendable () -> Bool) async -> Answer {
        guard request.bridge == MCPBridge.version else {
            return Answer(result: MCPBridge.textResult(
                "This SkyCut and its AI helper come from different versions. Ask the user to restart the AI app.",
                isError: true
            ))
        }
        guard let tool = MCPToolName(rawValue: request.tool) else {
            return Answer(result: MCPBridge.textResult(
                "This SkyCut does not have the tool \(request.tool). Ask the user to update SkyCut.", isError: true
            ))
        }
        // 说明上没有的参数名：整个调用不做，告诉 AI 哪个名字不对、这里收哪些（以前直接丢掉，见 MCPArgumentCheck）。
        if let problem = MCPArgumentCheck.problem(tool: tool, arguments: request.arguments) {
            return Answer(result: MCPBridge.textResult(problem, isError: true))
        }
        // The account, from memory and at once (AIAccountStep): not ready = answered now, nothing done; never a wait.
        if let unready = AIAccountStep.check(tool, AIToolArguments(request.arguments)) {
            return Answer(result: unready.result(guide: tool))
        }
        return await routeValidated(request, tool: tool, begin: begin)
    }

    /// Routing after the protocol and argument checks (there is no plan check). Isolated checks exercise the real queue / target path here.
    func routeValidated(_ request: MCPBridge.Request, tool: MCPToolName, begin: @escaping @Sendable () -> Bool) async -> Answer {
        let arguments = AIToolArguments(request.arguments)
        let call = Call(
            tool: tool, arguments: arguments, policy: Policy(tool, arguments), request: request,
            session: request.session ?? AIProjectSessions.anonymous, client: AISession.displayName(for: request.client ?? "AI")
        )
        AIProjectSessions.shared.noteCall(session: call.session)
        // The AI's restart request goes alone, refused before any line otherwise, and runs on no line (Neural Engine plan 8.2).
        if call.tool == .setSettings, let refusal = NeuralEngineRequest.refusal(arguments) {
            return Answer(result: refusal.result(guide: call.tool))
        }
        guard call.policy.serialized else { return await execute(call, begin) }
        if call.tool == .look {
            return await AILookCall.run(in: lines, session: call.session, client: call.client, begin: begin, prepare: { waiting in
                let keys = await self.queueKeys(call, awaitingSwitch: waiting)
                return self.lines.join(keys, tool: call.tool.rawValue, session: call.session, client: call.client)
            }) { begin in await self.execute(call, begin) }
        }
        // get_timeline changes=true is timed like a look: about 25 s from arrival, then a job (EditReceiptTool).
        if EditReceiptTool.asksForChanges(call.tool, call.arguments) {
            return await AILookCall.run(in: lines, session: call.session, client: call.client, begin: begin, shape: EditReceiptTool.job,
                                        prepare: { waiting in
                let keys = await self.queueKeys(call, awaitingSwitch: waiting)
                return self.lines.join(keys, tool: call.tool.rawValue, session: call.session, client: call.client)
            }) { begin in await self.execute(call, begin) }
        }
        let keys = await queueKeys(call)
        return await enqueue(keys, call) { await self.execute(call, begin) }
    }

    /// 一次调用要用的东西，排队、定工程、执行都传它。
    private struct Call {
        let tool: MCPToolName
        let arguments: AIToolArguments
        let policy: Policy
        let request: MCPBridge.Request
        let session: String
        let client: String
        /// When the router took it: its time in the round runs from here (AIRoundTime).
        let arrived = Date()

        var explicitProject: String? { try? arguments.string("project") }
        var switchesProject: Bool { tool == .openProject || tool == .newProject || tool == .closeProject }
    }

    /// 排在哪几条队后面（C 节）。不带 `project` 的碰工程的调用，先等这个会话还没做完的开 / 建 / 关。
    private func queueKeys(_ call: Call, awaitingSwitch: (@MainActor (AICallLines.Place?) -> Void)? = nil) async -> [String] {
        if call.switchesProject {
            // 关一个工程要等它自己那条队上正在做的活做完。
            return ["switch:" + call.session] + (call.tool == .closeProject ? call.explicitProject.map { ["project:" + $0] } ?? [] : [])
        }
        guard AIProjectBinding.usesProject(call.tool, call.arguments) else { return ["session:" + call.session] }
        if let id = call.explicitProject { return ["project:" + id] }
        await lines.waitForLast(in: "switch:" + call.session, observe: awaitingSwitch)
        let sessions = AIProjectSessions.shared
        let id = sessions.ownership.current(of: call.session) ?? OpenProjects.shared.primary.shortID
        return ["project:" + id]
    }

    /// The person's own work on a project, "Fix these" (EditFixApply) and the AI banner popover's read of the round
    /// (RoundReceiptStore), waits its turn on the project's line like an AI call, so it never lands inside one; a read lets the
    /// line go once it froze what it reads (`AICallLines.letGo()`, as the AI's changes read does). No AI call: no round, no job.
    func onProjectLine<T>(_ project: VideoEditProject, tool: String, _ work: @MainActor () async -> T) async -> T {
        let place = lines.join(["project:" + project.shortID], tool: tool, session: "banner", client: "SkyCut")
        await lines.waitForTurn(place)
        defer { place.letGo() }
        return await AICallLines.$current.withValue(place) { await work() }
    }

    private func enqueue(_ keys: [String], _ call: Call, _ work: @escaping @MainActor () async -> Answer) async -> Answer {
        let place = lines.join(keys, tool: call.tool.rawValue, session: call.session, client: call.client)
        await lines.waitForTurn(place)
        defer { place.letGo() }
        return await AICallLines.$current.withValue(place) { await work() }
    }

    private func execute(_ call: Call, _ begin: @Sendable () -> Bool) async -> Answer {
        // 小程序已经不等了（App 卡住的时候它放弃了这个调用、告诉 AI「没做，以后也不会做」）：照它说的，不做。
        guard begin() else {
            return Answer(result: MCPBridge.textResult("Not done: the AI helper stopped waiting for this call.", isError: true))
        }
        let sessions = AIProjectSessions.shared
        // set_view's arguments before the project is resolved, which can claim it: a refused call claims nothing, and a focus
        // request only shows a project, never claims it (ProjectFocusRequest; docs/architecture/open-projects.md "Focus").
        if call.tool == .setView, let problem = ProjectFocusRequest.problem(call.arguments) {
            return Answer(result: AIToolError(problem).result(guide: call.tool))
        }
        let showsOnly = ProjectFocusRequest.isFocus(call.tool, call.arguments)
        // export_video: its timeline as its project's line reached it, taken once before the claim (AIExportTools.snapshot): a
        // video while the account is not ready is answered here, claiming nothing; the export uses this very snapshot.
        var exportState: TimelineState?
        if call.tool == .exportVideo, case .success(let project) = sessions.target(
            explicitID: call.explicitProject, remembered: call.request.project, session: call.session, client: call.client, claims: false
        ) {
            switch AIExportTools.snapshot(project) {
            case .failure(let unready): return Answer(result: unready.result(guide: call.tool))
            case .success(let state): exportState = state
            }
        }
        // 碰工程的：落在哪个工程上、能不能落（别的会话的不许碰、App 重启过、关掉了……一样都不做，也不摆窗口、不开一轮）。
        // 排到它这一刻才定（docs/architecture/ai-control-mcp.md 第四节第 46 条）。
        var target: VideoEditProject?
        if AIProjectBinding.usesProject(call.tool, call.arguments) {
            switch sessions.target(
                explicitID: call.explicitProject, remembered: call.request.project, session: call.session, client: call.client,
                claims: !showsOnly
            ) {
            case .failure(let refusal): return Answer(result: MCPBridge.textResult(refusal.message, isError: true))
            case .success(let project): target = project
            }
        }
        // A time outside the supported timeline (past the project's own end only when that runs longer) fails the call here,
        // before it starts a round, opens an undo group or starts a job.
        if let refusal = AIEditLimits.timeRefusal(tool: call.tool, arguments: call.request.arguments, timelineEnd: target?.state.duration) {
            return Answer(result: refusal.result(guide: call.tool))
        }
        // 用户在这个工程上按了停止（排队期间按的也算）：AI 安静下来之前落在它上面的调用都不做（AIRound）。别的工程照剪。
        if let target {
            let round = AISession.shared.round(for: target)
            if let refusal = round.refusalAfterStop() { return Answer(result: MCPBridge.textResult(refusal, isError: true)) }
            round.noteCall(client: call.request.client)
        } else {
            // 不碰工程的调用（等导出、看文件……）：这个会话还在剪，它的几个工程的这一轮都还没完。
            for project in sessions.projects(of: call.session) { AISession.shared.round(for: project).noteActivity() }
        }
        // 不碰工程的（看文件、开文件夹……）照旧要一个工程给工具读写默认值：这个会话最后打开的那个，没有就是主窗口那个。
        let project = target ?? sessions.projects(of: call.session).last ?? OpenProjects.shared.primary
        let context = AICallContext(session: call.session, client: call.client, project: target?.shortID, stopsWith: project.shortID,
                                    remembered: call.request.project)
        let outcome = await AICallContext.$current.withValue(context) {
            await run(call, project, onProject: target != nil, exportState: exportState)
        }
        // A read verifies Doubao Work only through the helper's parent (request.host), never the client's own name.
        if let verified = AIConnectClient.verifiedClient(tool: call.tool, failed: outcome.failed, host: call.request.host) {
            AIClientSetup.shared.verifiedRead(verified)
        }
        // 开 / 建 / 关回它开 / 建 / 关的那个（工具结果里带着），别的碰工程的回它落在的那个；出错的不回（小程序记的不变）。
        // A focus request returns none either: the helper must not take the shown project as its own.
        let stamp = outcome.failed || showsOnly ? nil : outcome.stamp ?? target.map(sessions.stamp)
        return Answer(result: outcome.json, project: stamp)
    }

    private struct Outcome {
        var json: JSONValue
        var stamp: MCPBridge.ProjectStamp?
        var failed = false
    }

    private func run(_ call: Call, _ project: VideoEditProject, onProject: Bool, exportState: TimelineState?) async -> Outcome {
        // SkyCut's time in the round that was working when this call got its turn, charged at its end (AIRoundTime).
        var timing: Int?
        defer { AIRoundTime.noteCall(arrived: call.arrived, round: timing, on: project) }
        do {
            // 窗口只在开工程时摆一次（方案板 3，取代 docs/plans/2026-09-27-mcp.md 第 32 条「每一轮开始摆一次」）：工程窗口开的时候
            // 摆过（OpenProjects）、开 / 建进主窗口时摆过（AIProjectOpenTools）；会话第一次在主窗口那个（这一次打开）上做要摆剪辑页的事
            // 算它的「开」。后台模式（第 7 条）一次都不摆。主窗口的工程每次照样过 prepareEditor：窗口被关了要开回来、剪辑页要出现过（撤销管理器）。
            if call.policy.presentsEditor, onProject, project === OpenProjects.shared.primary {
                let visible = AISession.shared.viewMode(for: project) == .visible
                // 正在录屏时不摆：摆到前面就盖住正在录的画面、被录进去（docs/plans/2026-10-03-screen-recording-mcp.md 第 6 条）。
                let recordingScreen = ScreenRecordingCoordinator.shared.isBusy
                // 真摆了才记下（后台、录屏中不算摆过，之后看得见了、录完了还会摆一次）。
                let firstShow = visible && !recordingScreen && AISession.shared.claimFirstShow(of: project, session: call.session)
                try await AIEditorPresenter.prepareEditor(project: project, bringForward: firstShow)
            }
            // 录屏只留文件（不入轨）也开一轮：横幅和停止键照旧出来（同以前）。「撤销这一轮」的快照在开 / 建工程时换成那个工程。
            if call.policy.startsRound { AISession.shared.round(for: project).beginIfNeeded(project: project) }
            // This call and the jobs it starts belong to the round it runs in, and only to it (AIRound.noteCommit).
            let inRound = onProject ? AICallContext.current?.within(AISession.shared.round(for: project)) : AICallContext.current
            timing = inRound?.timingRound
            var result = try await AICallContext.$current.withValue(inRound) {
                try await dispatch(call.tool, call.arguments, project, exportState: exportState)
            }
            if onProject { result.payload = Self.stamped(result.payload, with: project) }
            guard result.changedProject, onProject else { return Outcome(json: result.json, stamp: result.stamp) }
            if !call.policy.undoesRound { AISession.shared.round(for: project).noteChange() }
            // 改的是一个从来没存过的工程：马上存下来，之后交给自动保存（见那个函数）。
            let saved = await AIProjectTools.saveIfNeverSaved(project, after: result)
            // The round's first change names the saved version from before the round (AIRoundVersions).
            return Outcome(json: AIRoundVersions.reporting(project, in: saved).json, stamp: result.stamp)
        } catch let error as AIToolError {
            // 给 AI 的报错统一指到这个工具的说明书（方案 3.3，只在这一处加）。
            return Outcome(json: error.result(guide: call.tool), failed: true)
        } catch {
            return Outcome(json: MCPBridge.textResult("SkyCut could not do that: \(error.localizedDescription)", isError: true), failed: true)
        }
    }

    /// 新开 / 新建的工程摆不摆到前面：照这个会话的默认看法（方案 F 节）。
    private static var opensInFront: Bool {
        AISession.shared.defaultViewMode(session: AICallContext.current?.session ?? AIProjectSessions.anonymous) == .visible
    }

    /// 结果里带上这一步落在哪个工程（`project`: p2）：几个工程一起剪时 AI 一眼看得出来，子代理忘了带参数也看得出不对（方案 B.4）。
    private static func stamped(_ payload: JSONValue, with project: VideoEditProject) -> JSONValue {
        guard case .object(var object) = payload, object["project"] == nil else { return payload }
        object["project"] = .string(project.shortID)
        return .object(object)
    }

    /// 改工程的同步工具各包一层 `AIUndoGrouping.step`：一个工具 = 一步撤销（为什么不能靠按事件分组，见那个文件）。
    /// 异步的 add_clips 在它自己那一次 perform 外面包；edit_clip 先 await 看画面、再把同步的提交包起来；
    /// freeze_frame 抽帧转码要 await，把「提交那一下」交给定格去包（AIClipTools.freeze）；
    /// The round undo groups its own steps (AIRound.undoRound: the restore one step, a kept draft's commit another).
    private func dispatch(
        _ tool: MCPToolName, _ args: AIToolArguments, _ project: VideoEditProject, exportState: TimelineState?
    ) async throws -> AIToolResult {
        let undo = project.effectiveUndoManager
        switch tool {
        case .getStatus: return try await AIProjectTools.status(args, project)
        case .getSettings: return try await AISettingsTools.read(args)
        case .setSettings: return try await AISettingsTools.update(args)
        case .setView: return try await AIProjectTools.setView(args, project)
        case .openFolder: return try await AIProjectTools.openFolder(args, project)
        case .readDocument: return try await AIFileTools.readDocument(args, project)
        case .skycutGuide: return try AIGuideTools.guide(args)
        case .recipes: return try await AIRecipeSkyStudio.recipes(args, project)
        case .saveRecipe:
            let result = try await AIRecipeSkyStudio.save(args)
            AIRecipeLibrary.shared.refresh()
            return result
        case .craftCards: return try await AICraftCardsTool.read(args)
        case .manageFiles: return try await AIFileTools.manageFiles(args, project)
        case .openProject: return try await AIProjectOpenTools.openProject(args, inFront: Self.opensInFront)
        case .newProject: return try await AIProjectOpenTools.newProject(args, inFront: Self.opensInFront)
        case .closeProject: return try await AIProjectOpenTools.closeProject(args)
        case .saveProject: return try await AIFilmProductionTool.save(args, project)
        case .undo: return try await AIProjectTools.undo(args, project)
        case .seek: return try AIProjectTools.seek(args, project)
        case .getTimeline where EditReceiptTool.asksForChanges(tool, args): return try await EditReceiptTool.changes(args, project)
        case .getTimeline: return try await AIFilmProductionTool.timeline(project)
        case .look: return try await AILookTool.look(args, project)
        case .listen: return try await AIListenTool.listen(args, project)
        case .inspectVideo: return try await AIInspectionTool.start(args, project)
        case .findAudio: return try await AIAudioLibraryTools.findAudio(args)
        // 不改工程：只起一个任务、回任务号（成品放上时间线是 add_clips 的事）。
        case .generateMedia: return try await SkyStudioGenerateTool.generate(args, project)
        case .listCharacters, .getCharacter: return try await SkyStudioCharacterReadTool.read(tool, args)
        case .manageCharacters: return try await SkyStudioCharacterManageTool.run(args, project)
        // 声音库：服务器上的事，不改工程；设计 / 建 MiniMax 版回任务号（SkyStudioVoiceLibraryTool）。
        case .listVoices: return try await SkyStudioVoiceLibraryTool.list(args)
        case .manageVoices: return try await SkyStudioVoiceLibraryTool.manage(args, project)
        // 变声：起一个任务、回任务号；做完那一下的落地（静音 + 两条新轨）在任务里自己包一层 AIUndoGrouping.step（VoiceChangeJob.land）。
        case .changeVoice: return try await VoiceChangeTool.change(args, project)
        // 起一个任务、回任务号；做完那一下的换源在任务里自己包一层 AIUndoGrouping.step（AIUpscaleTool.land）。
        case .upscaleClip: return try await AIUpscaleTool.upscale(args, project)
        // 起一个录屏会话就回来（AI 好接着操作电脑）；入轨那一下是异步落账，会话的 landing 包一层 AIUndoGrouping.step。
        case .recordScreen: return try await AIScreenRecordingTool.run(args, project)
        case .addVoiceover:
            if let recovery = try await SkyStudioVoiceRecovery.resumeIfAsked(args, project: project) { return recovery }
            // 只是下载 SrtFlow 自己的声音：回任务号，不改工程。
            if let download = try await AIVoiceoverTool.startDownloadIfAsked(args) { return download }
            var input = try AIVoiceoverInput.read(args, project)
            // Sky Studio 的声音：整段报价、预留之后回任务号；报价之前用不了就当场换本机的声音，走下面那条路。
            if input.ask != nil {
                switch try await SkyStudioVoiceoverStart.start(input, project: project) {
                case .result(let started): return started
                case .local(let note, let catalog): input = try input.localFallback(note, catalog: catalog)
                case .macVoice(let name): input = try input.usingLocal(named: name)
                }
            }
            // 先合成（要 await），再把同步的提交包起来（同 edit_clip）。
            let plan = try await AIVoiceoverTool.plan(input, project)
            return try AIUndoGrouping.step(undo) { try AIVoiceoverTool.apply(plan, project) }
        case .syncVoiceover: return try AIVoiceoverSyncTool(args, project).start()
        case .transcribe:
            guard #available(macOS 26.0, *) else { throw AIToolError("Transcribing speech needs macOS 26 or later on this Mac.") }
            return try await AITranscribeTool.transcribe(args, project)
        case .compressVideos: return try await AIEncodeTools.compress(args, project)
        case .burnSubtitles: return try await AIEncodeTools.burnIn(args, project)
        case .convertSubtitles: return try await AIEncodeTools.convert(args, project)
        case .addClips: return try await AITimelineTools.addClips(args, project)
        case .editClip:
            // 先看画面、再校验；和批量共用提交点，通过后才开撤销组（失败不留空组）。
            let plan = try await AIClipTools.plan(args, project)
            return try AIClipTools.apply(plan, project)
        // The receipt's fixes: one path for the AI and the banner, asking first in request-approval mode (EditFixApply).
        case .editClips where args.has("apply_fixes"): return try await EditFixApply.fromAI(args, project)
        case .editClips:
            let plan = try await AIBatchEditTools.planClips(args, project)
            return try AIBatchEditTools.applyClips(plan, project)
        // 批量工具在共同的同步提交点里包一次撤销组；整批校验不登记撤销。
        case .setTexts: return try AIBatchEditTools.setTexts(args, project)
        case .setShapes: return try AIBatchEditTools.setShapes(args, project)
        case .setKeyframes: return try AITimelineTools.setKeyframes(args, project)
        // Ducking the other tracks under this one's speech: await its lines; apply opens its own step only when a curve
        // changes (no empty undo step when every dip is already in place; audio-volume-curve.md §5).
        case .setTrack where args.has("duck_others_db") || args.has("duck_tracks"):
            let plan = try await AISpeechDuckTool.plan(args, project)
            return try AISpeechDuckTool.apply(plan, project)
        case .setTrack: return try AITimelineTools.setTrack(args, project)
        case .splitClip: return try AIUndoGrouping.step(undo) { try AITimelineTools.split(args, project) }
        case .freezeFrame: return try await AIClipTools.freeze(args, project)
        case .cutSpeech:
            // 先 await 量声音、读转写，再把同步的那一下包起来（同 edit_clip）。
            let plan = try await AISpeechCutTool.plan(args, project)
            return try AIUndoGrouping.step(undo) { try AISpeechCutTool.apply(plan, project) }
        case .cutToBeat:
            let plan = try await AIBeatCutTool.plan(args, project)
            return try AIUndoGrouping.step(undo) { try AIBeatCutTool.apply(plan, project) }
        case .deleteItems: return try AIUndoGrouping.step(undo) { try AITimelineTools.delete(args, project) }
        case .duplicateItems: return try AIUndoGrouping.step(undo) { try AITimelineTools.duplicate(args, project) }
        // 声音怎么过一刀（sound）：先 await 量电平 / 找拍子，再把同步的提交包起来（同 cut_to_beat；docs/architecture/cut-sound.md）。
        case .setTransition where args.has("sound"):
            let plan = try await AICutSoundTool.plan(args, project)
            return try AIUndoGrouping.step(undo) { try AICutSoundTool.apply(plan, project) }
        case .setTransition: return try AIUndoGrouping.step(undo) { try AITimelineTools.transition(args, project) }
        case .setText: return try AIOverlayTools.setText(args, project)
        case .setMotion: return try await AIMotionTool.set(args, project)
        case .setShape: return try AIOverlayTools.setShape(args, project)
        case .setFilter: return try AIUndoGrouping.step(undo) { try AIOverlayTools.setFilter(args, project) }
        case .setCanvas: return try AIOverlayTools.setCanvas(args, project)
        case .generateSubtitles: return try await AISubtitleTools.generate(args, project)
        case .translateSubtitles: return try await AISubtitleTools.translate(args, project)
        case .getSubtitles: return try AISubtitleTools.read(args, project)
        case .editSubtitles:
            // 给了字体要先等字体表（await），再同步提交：包进撤销组的那一段不许有 await。
            let style = try await AISubtitleTools.style(args)
            return try AIUndoGrouping.step(undo) { try AISubtitleTools.edit(args, style: style, project) }
        case .exportVideo: return try await AIExportTools.export(args, project, state: exportState)
        case .exportSubtitles: return try await AISubtitleFileExport.export(args, project)
        case .getJob: return try await AIExportTools.job(args)
        case .cancelJob: return try AIExportTools.cancel(args)
        }
    }

    /// 每个工具的三件事：排不排队、要不要把剪辑页摆出来、算不算这一轮的改动。`undo round=true` takes back the round it belongs
    /// to: it starts none and is no change of its own, else after the round ended (30 s without a call) it began a new round,
    /// lost the snapshot and found nothing to undo (docs/bugfixes/2026-12-17-undo-round-after-round-ended.md).
    private struct Policy {
        private(set) var serialized: Bool
        let presentsEditor: Bool
        private(set) var startsRound: Bool
        private(set) var undoesRound: Bool

        init(_ tool: MCPToolName, _ arguments: AIToolArguments) {
            self.init(tool)
            if tool == .undo, (try? arguments.bool("round")) == true {
                (startsRound, undoesRound) = (false, true)
            }
            // The restart request on no line: a look waiting in the session's line must not hold it (Neural Engine plan 8.2).
            if tool == .setSettings, NeuralEngineRequest.asks(arguments) { serialized = false }
        }

        private init(_ tool: MCPToolName) {
            undoesRound = false
            switch tool {
            case .getStatus, .getSettings, .getJob, .cancelJob, .listCharacters, .getCharacter, .listVoices:
                (serialized, presentsEditor, startsRound) = (false, false, false)
            // 套路和说明书不碰工程：不排队、不摆窗口、不算这一轮的改动（说明书照 recipes 的路子答，docs/architecture/mcp-guide.md）。
            // craft_cards reads Sky Studio's craft cards the way recipes reads its styles (SS5 plan 5.6).
            case .recipes, .saveRecipe, .skycutGuide, .craftCards:
                (serialized, presentsEditor, startsRound) = (false, false, false)
            case .setView, .setSettings, .manageCharacters, .manageVoices:
                (serialized, presentsEditor, startsRound) = (true, false, false)
            case .openFolder, .readDocument, .manageFiles, .getTimeline, .look, .listen, .inspectVideo, .transcribe, .findAudio, .getSubtitles,
                 .saveProject, .exportVideo, .exportSubtitles, .compressVideos, .burnSubtitles, .convertSubtitles, .generateMedia:
                (serialized, presentsEditor, startsRound) = (true, false, false)
            case .seek:
                (serialized, presentsEditor, startsRound) = (true, true, false)
            // 录屏不摆剪辑页（会盖住要录的画面、被录进去）；录完入轨算这一轮的改动。
            case .recordScreen:
                (serialized, presentsEditor, startsRound) = (true, false, true)
            // 开 / 建 / 关工程：开在哪、摆不摆由它们自己定（主窗口空着装进去时摆一次，工程窗口开的时候摆一次）；不开一轮。
            case .openProject, .newProject, .closeProject:
                (serialized, presentsEditor, startsRound) = (true, false, false)
            case .undo, .addClips, .addVoiceover, .syncVoiceover, .editClip, .editClips, .setTexts, .setShapes, .setKeyframes, .setTrack, .splitClip, .deleteItems,
                 .duplicateItems, .freezeFrame, .cutSpeech, .cutToBeat,
                 .setTransition, .setText, .setMotion, .setShape, .setFilter, .setCanvas, .generateSubtitles, .translateSubtitles,
                 .editSubtitles, .upscaleClip, .changeVoice:
                (serialized, presentsEditor, startsRound) = (true, true, true)
            }
        }
    }
}
