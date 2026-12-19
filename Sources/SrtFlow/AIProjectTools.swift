import Foundation
import ImageIO
import SrtFlowCore
import SrtFlowMCPKit

// MARK: - 工具：状态、打开文件夹、保存工程、撤销、播放头
//
// 管什么：这几样工具在 App 里真正怎么做。都在主线程上跑（`AIToolRouter` 排好队交过来）。
// 不管什么：参数表和说明（SrtFlowMCPKit/MCPProjectTools.swift）、时间线上的活（AITimelineTools）、
// 打开 / 新建 / 关掉工程（AIProjectOpenTools，2026-10-17 起几个工程可以同时开着）。
//
// AI 这条路**不许弹模态框**（用户在对话框那边，看不见也点不着，调用就一直挂着），也不问（方案第 34 条：只有删文件才问）：
// 没存过的工程改了就马上存进 `<起点>/SrtFlow/工程`（撞名加编号），另存撞了同名文件同样加编号，从不覆盖。

@MainActor
enum AIProjectTools {
    static func status(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        let workspace = AIWorkspace.shared
        let session = AISession.shared
        let cloudTasks = CloudTaskStatusSnapshot.read()
        var projectInfo: [String: JSONValue] = [
            "id": .string(project.shortID),
            "name": .string(project.projectName),
            "saved_to_disk": .bool(project.documentURL != nil),
            "unsaved_changes": .bool(project.hasUnsavedChanges),
            "duration": AIFormat.seconds(project.state.duration),
            "clips": .number(Double(project.state.allClips.count)),
            "empty": .bool(project.state.isEmpty)
        ]
        if let url = project.documentURL { projectInfo["path"] = .string(url.path) }
        if !project.missingMedia.isEmpty {
            projectInfo["missing_media"] = .array(project.missingMedia.map { .string($0.path) })
        }
        projectInfo.merge(AIRoundVersions.statusJSON(project)) { current, _ in current }  // saved versions, newest first
        projectInfo.merge(AIRoundTime.statusJSON(project)) { current, _ in current }  // the latest round and SkyCut's time in it
        var result: [String: JSONValue] = [
            "app_version": .string(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"),
            "mcp_catalog": MCPCatalogSync.statusJSON,
            "project": .object(projectInfo),
            "projects": AIProjectStatus.openProjects(session: AICallContext.current?.session, cloudTasks: cloudTasks),
            "cloud_tasks": cloudTasks.json(),
            // What this Mac was measured to draw code shots with: read from what is kept, never measured here (code-shots plan 8.4).
            "motion_rendering": WebMotionCapabilities.summary(await WebMotionCapabilities.shared.known()),
            // SkyCut's Neural Engine work and macOS's compile service: the monitor's last report, never a probe (Neural Engine plan 8.2).
            "neural_engine": NeuralEngineStatusJSON.current(),
            "folders": .array(workspace.folders.map { .string($0.path) }),
            "output_folder": .string(workspace.outputFolder(.exports, project: project).path),
            "jobs": .array(AIJobs.shared.running.map { AIJobs.shared.json($0) }),
            "stopped_by_user": .bool(session.round(for: project).phase == .stopped),
            "view": .string(session.viewMode(for: project).rawValue)
        ]
        result.merge(AIProjectFocus.statusJSON(context: AICallContext.current)) { current, _ in current }  // editing_target, frontmost
        // SrtFlow 自己的声音（本机的 Kokoro）下没下（方案第 50 条：让 AI 知道有这回事）。
        switch KokoroVoicePack.shared.state {
        case .installed: result["skycut_voices"] = "downloaded"
        case .downloading(let fraction): result["skycut_voices"] = .string("downloading \(Int(fraction * 100))%")
        case .notInstalled, .failed: result["skycut_voices"] = .string("not downloaded (add_voiceover download_voices=true, \(AIVoiceRole.kokoroDownloadSize))")
        }
        if #available(macOS 26.0, *) {
            result["subtitle_generation"] = .bool(SpeechTranscriptionService.isAvailable)
        } else {
            result["subtitle_generation"] = false
        }
        // 存了 Sky Studio 的 Key：告诉 AI 花的是积分、今天还剩多少（2026-10-28 起；之前是 fal 的美元）。花钱的工具 2026-10-30 起始终在清单里。
        if let generation = SkyStudioGenerateTool.statusJSON() { result["generation"] = generation }
        result["app_update"] = try? JSONValue.decode(AppUpdater.shared.statusReport.encoded())  // read only (app-updates.md §7)
        if try args.bool("models") == true {
            // Sky Studio's models are read with the key: while the account is being checked they are flagged, never waited for.
            result["generation_models"] = SkyStudioAccount.shared.aiReadiness() == .checking
                ? SkyCutGates.checkingJSON() : await SkyStudioModelStatus.read(model: try args.string("model"))
        }
        if try args.bool("film_contract") == true { result["film_contract"] = MCPFilmSchema.contract }
        // 录屏：状态、授权、上次没收完的；screen=true 再列能录的屏幕 / 窗口 / 麦克风（record_screen 用）。
        result["screen_recording"] = AIScreenSources.statusJSON(listSources: try args.bool("screen") ?? false)
        // What this Mac's plan includes (the export watermark, Sky Studio's styles; never AI editing, which every plan has): SkyCutGates.
        if SkyCutGates.enforced() {
            result["skycut_plan"] = SkyStudioAccount.shared.planJSONForAI()
        }
        return .ok(.object(result))
    }

    // MARK: 文件夹

    static func openFolder(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        // 用户说的文件夹（path），或者访达里此刻选中的东西（from_finder，方案第 22 条）。
        var selected: [URL]?
        let folder: URL
        if try args.bool("from_finder") ?? false {
            let items: [URL]
            do {
                items = try await AIFinderSelection.read()
            } catch let failure as AIFinderSelection.Failure {
                throw AIToolError(failure.message)
            }
            let pick = AIFinderSelection.workspace(for: items) { url in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
            }
            folder = pick.folder
            selected = pick.only
        } else {
            guard let path = try args.string("path") else { throw AIToolError("Pass path (the folder the user named), or from_finder=true.") }
            folder = AIFormat.url(fromPath: path, relativeTo: AIWorkspace.shared.current)
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw AIToolError("\(folder.path) is not a folder on this Mac.")
        }
        let maxFiles = min(max(try args.int("max_files") ?? 400, 1), 2000)
        AIWorkspace.shared.register(folder)
        // 只列选中的时先扫全（上限放宽），再挑出选中的：不然大文件夹里选中的可能在上限之外。
        var scan = AIMediaScan.scan(folder, maxFiles: selected == nil ? maxFiles : 20_000)
        if let selected {
            let picked = scan.entries.filter { AIFinderSelection.isSelected($0.url, among: selected) }
            scan.truncated = picked.count > maxFiles
            scan.entries = Array(picked.prefix(maxFiles))
        }
        var files: [JSONValue] = []
        var counts: [String: Int] = [:]
        for entry in scan.entries {
            counts[entry.kind.rawValue, default: 0] += 1
            files.append(await describe(entry, relativeTo: folder, project: project))
        }
        var result: [String: JSONValue] = [
            "folder": .string(folder.path),
            "output_folder": .string(AIWorkspace.shared.outputFolder(.exports, project: project)
                .deletingLastPathComponent().path),
            "counts": .object(counts.mapValues { .number(Double($0)) }),
            "files": .array(files)
        ]
        if scan.truncated { result["truncated"] = .string("Only the first \(maxFiles) files are listed.") }
        if let selected {
            result["from_finder"] = .string("\(selected.count) item(s) selected in Finder; only those are listed.")
        }
        if scan.hasOutputFolder { result["note"] = "The SkyCut subfolder (SrtFlow in folders from before the rename: earlier exports and projects) is not listed." }
        return .ok(.object(result))
    }

    /// 一个文件的样子：视频给时长、尺寸、帧率、有没有声音；音频给时长；图片给尺寸。
    private static func describe(_ entry: AIMediaScan.Entry, relativeTo folder: URL, project: VideoEditProject) async -> JSONValue {
        var object: [String: JSONValue] = [
            "path": .string(AIFormat.path(entry.url, relativeTo: folder)),
            "kind": .string(entry.kind.rawValue),
            "size_mb": .number((Double(entry.bytes) / 1_048_576 * 10).rounded() / 10)
        ]
        switch entry.kind {
        case .video:
            if let info = await project.mediaProbes.probeVideo(entry.url) {
                object["duration"] = AIFormat.seconds(info.duration)
                object["width"] = .number(Double(info.width))
                object["height"] = .number(Double(info.height))
                object["fps"] = .number((info.frameRate * 100).rounded() / 100)
                object["has_audio"] = .bool(info.hasAudio)
            } else {
                object["unreadable"] = true
            }
        case .audio:
            if let duration = await project.mediaProbes.audioDuration(entry.url) {
                object["duration"] = AIFormat.seconds(duration)
            } else {
                object["unreadable"] = true
            }
        case .image:
            if let source = CGImageSourceCreateWithURL(entry.url as CFURL, nil),
               let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                if let width = properties[kCGImagePropertyPixelWidth] as? Int { object["width"] = .number(Double(width)) }
                if let height = properties[kCGImagePropertyPixelHeight] as? Int { object["height"] = .number(Double(height)) }
            }
        case .subtitle, .project, .document:
            break
        }
        return .object(object)
    }

    // MARK: 工程

    static func saveProject(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        let requested = try args.string("path").map { path -> URL in
            var url = AIWorkspace.shared.resolve(path)
            if !VideoEditProjectFile.isProjectFile(url) {
                url = url.appendingPathExtension(VideoEditProjectFile.fileExtension)
            }
            return url
        }
        guard requested != nil || project.isUntitled else {
            guard await project.flushToFile() == .saved else { throw AIToolError(project.notice ?? "SkyCut could not save the project.") }
            return .ok(["saved": .string(project.documentURL?.path ?? "")])
        }
        var url = requested ?? AIWorkspace.shared.outputFolder(.projects, project: project)
            .appendingPathComponent(defaultStem(project))
            .appendingPathExtension(VideoEditProjectFile.fileExtension)
        let ownFile = url.standardizedFileURL.path == project.documentURL?.standardizedFileURL.path
        // 撞了别的文件就加编号，从不覆盖（存回它自己原来的位置不算撞）。
        if !ownFile {
            url = ExportFileName.unoccupied(
                in: url.deletingLastPathComponent(), stem: url.deletingPathExtension().lastPathComponent,
                pathExtension: url.pathExtension
            ) { FileManager.default.fileExists(atPath: $0.path) }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // A file that appeared under the picked name meanwhile is not replaced either (only the project's own file is).
        guard await project.saveAs(url, replacing: ownFile) else {
            throw AIToolError(project.notice ?? "SkyCut could not save the project to \(url.path).")
        }
        return .ok(["saved": .string(url.path)])
    }

    /// AI 改了一个**从来没存过**的工程：马上存进 `<起点>/SrtFlow/<工程>`，之后交给自动保存。
    /// 不然 App 一崩，AI 这一轮的活全丢（2026-09-27 实测：Claude 在开着的 Untitled 上改了九处，一直没存盘；
    /// 用户同意改成自动存）。撞名就换个名字、不覆盖也不问：这一步是兜底，不该打断 AI。
    static func saveIfNeverSaved(_ project: VideoEditProject, after result: AIToolResult) async -> AIToolResult {
        guard project.isUntitled, !project.state.isEmpty, case .object(var payload) = result.payload else { return result }
        if let url = await saveUntitled(project) {
            payload["project_saved_to"] = .string(url.path)
        } else {
            payload["warning"] = .string(
                "SkyCut could not save this never-saved project: \(project.notice ?? "unknown error"). "
                    + "Call save_project with a path the user agrees on, or the edits are lost if SkyCut quits."
            )
        }
        var saved = result
        saved.payload = .object(payload)
        return saved
    }

    /// 从没存过的工程存进 `<起点>/SrtFlow/<工程>`，撞名加编号。存不下回 nil（原因在 `project.notice`）。close_project 关主窗口那个之前也用它。
    static func saveUntitled(_ project: VideoEditProject) async -> URL? {
        let folder = AIWorkspace.shared.outputFolder(.projects, project: project)
        let url = ExportFileName.unoccupied(
            in: folder, stem: defaultStem(project), pathExtension: VideoEditProjectFile.fileExtension
        ) { FileManager.default.fileExists(atPath: $0.path) }
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
              await project.saveAs(url, replacing: false) else { return nil }
        return url
    }

    /// 没存过的工程叫什么：主轨第一段素材的名字（和手动「存储为」建议的一样），没有就 Untitled。
    private static func defaultStem(_ project: VideoEditProject) -> String {
        ExportFileName.stem(from: project.state.mainClips.first?.name ?? L10n("Untitled"),
                            droppingExtension: "", fallback: L10n("Untitled"))
    }

    // MARK: 撤销、播放头

    static func undo(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        // version=<id>: the whole project back to a saved version (AIRoundVersions, docs/architecture/project-versions.md).
        if args.has("version") { return try await AIRoundVersions.goBack(args, project) }
        if try args.bool("round") == true {
            let round = AISession.shared.round(for: project)
            // What the person is still typing is settled first, as theirs (Codex CXRCPT5 finding 5), as an undo step of its own
            // that leaves no group open behind this call (CXRCPT6 finding 4); a draft typed over a change since it began is left
            // pending (settling would drop it): the round's starting point either puts back the text it began on, so it commits
            // afterwards, or the round is refused (CXRCPT6 finding 3). Changed by someone else during the round (B139) or since
            // the AI's last change (CXRCPT1 finding 1): the snapshot would take that back too.
            project.settleTypingBeforeRestore()
            if let refusal = round.undoRefusal(project, byAI: true) {
                throw AIToolError(refusal.message, details: ["status": .string(refusal.status), "retryable": false])
            }
            // Its restore is one undo step and a kept draft's commit another, after it (AIRound.undoRound): no group around both.
            guard round.undoRound(project: project) else {
                throw AIToolError("There is nothing from this round of AI edits to undo.")
            }
            return .ok(["undone": "round"], changed: true)
        }
        let steps = min(max(try args.int("steps") ?? 1, 1), 50)
        guard let manager = project.effectiveUndoManager else { throw AIToolError("SkyCut has nothing to undo.") }
        var undone = 0
        while undone < steps, manager.canUndo {
            manager.undo()
            undone += 1
        }
        guard undone > 0 else { throw AIToolError("SkyCut has nothing to undo.") }
        return .ok(["undone_steps": .number(Double(undone))], changed: true)
    }

    /// 看得见还是后台（方案第 7 条；2026-10-17 起按工程，docs/plans/2026-10-17-multi-project-ai-editing.md F 节）：带 project 只改那一个
    /// （路由已经核对过是这个会话的）；不带改这个会话的默认，它开着的工程也都照它 —— 老用法是先 open_project、问过用户再 set_view，
    /// 只管「之后新开的」的话，用户说了后台，开着的那个窗口还摆在前面。
    static func setView(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        guard let raw = try args.choice("mode", from: ["visible", "background"]),
              let mode = AISession.ViewMode(rawValue: raw) else { throw AIToolError("mode is required: visible or background.") }
        if try args.bool("focus") == true { return try await AIProjectFocus.setView(args, mode: mode, project: project) }
        let session = AICallContext.current?.session ?? AIProjectSessions.anonymous
        let projects: [VideoEditProject]
        if try args.string("project") != nil {
            projects = [project]
        } else {
            AISession.shared.setDefaultViewMode(mode, session: session)
            projects = AIProjectSessions.shared.projects(of: session)
        }
        for target in projects {
            AISession.shared.setViewMode(mode, for: target)
            try await AIViewPlacement.place(target, mode)
        }
        return .ok([
            "view": .string(mode.rawValue),
            "projects": .array(projects.map { .string($0.shortID) }),
            "note": .string(mode == .visible
                ? "Each project's window came forward once; SkyCut then shows each change but does not jump forward again."
                : "SkyCut stays where it is and does not follow your edits; they still land in the project and can be undone.")
        ])
    }

    static func seek(_ args: AIToolArguments, _ project: VideoEditProject) throws -> AIToolResult {
        let time = min(max(try args.requiredDouble("time"), 0), project.state.duration)
        AIEditorPresenter.reveal(.init(time: time), project: project, always: true)
        return .ok(["playhead": AIFormat.seconds(time)])
    }
}
