import AppKit
import SwiftUI

// MARK: - 进程内的 GUI 冒烟驱动：不接管鼠标、不抢焦点
//
// 环境变量：
//   SRTFLOW_SMOKE_SCRIPT=<json>   步骤表（格式见 SmokeScript.swift）。设了才跑，也才记性能计数。
//   SRTFLOW_SMOKE_OUT=<json>      结果：每一步的日志、`perf` 的计数快照、`state` 的工程样子。
//                                 不设就写在脚本旁边（同名 .out.json）。
// 驱动它的脚本：scripts/gui-smoke/in-process/run.sh（装 SrtFlowDev.app、起进程、替它拍截图）。
//
// ## 为什么要它
//
// 人在用这台机器时，CGEvent 注入会抢走真鼠标、激活 App 会抢走键盘（docs/testing/
// gui-smoke-testing.md）。这里把合成事件直接交给自己的窗口，指针一下不动、App 不到前台。
// 窗口不是 key 时 AppKit 只把「第一下」交给肯收的视图（`acceptsFirstMouse`），所以
// 按下之前把指针下那个视图的类改成肯收（`SmokeEvents.allowFirstMouse`，只在这个进程里）。
//
// 2026-09-24 实测：不这么做，非 key 窗口上一个手势都收不到（假装 `isKeyWindow`、直接调
// `mouseDown`、根视图挂 `.allowsWindowActivationEvents(true)` 都不行 —— 编辑器的几块面板
// 各是一个 AppKit 视图，挂在根上够不着）；改了之后窗口始终不是 key，前台一直是用户那个
// App。键盘事件投进事件队列，编辑器的本地监听（⌫、M、⌘A）收得到。
//
// ## 截图
//
// App 自己拍不了（没有录屏权限）。`snapshot` 这一步在输出目录里写一个
// `<名字>.request`（内容是窗口号），等外面拍好 `<名字>.png` 再往下走 —— 终端有权限，
// run.sh 在旁边盯着这些请求。最多等 15 秒，等不到记一笔接着跑。

@MainActor
enum SmokeDriver {
    static let outputKey = "SRTFLOW_SMOKE_OUT"

    /// 冒烟脚本开着没有。键放在 `PerfCounters` 里（它要据此决定记不记账）。
    static let isRequested = ProcessInfo.processInfo.environment[PerfCounters.smokeScriptKey] != nil

    private static var started = false
    private static var log: [String] = []
    private static var perf: [String: [String: Int]] = [:]
    private static var cpu: [String: Double] = [:]
    /// 两次快照之间过了多少墙钟毫秒：重建预览的活大半在别的线程上、还有一截是等 I/O，
    /// 只看进程 CPU 看不出「预览多久才回来」。
    private static var wall: [String: Double] = [:]
    private static var wallStartedAt = Date()
    private static var states: [String: Any] = [:]
    private static var perfStartedAt = 0.0
    /// 上次 `perfReset` 的时刻：`perf` 快照里带上这一窗口里主线程卡了几次、最长一次多少毫秒
    /// （MainThreadWatchdog；卡顿次数不稳，只进冒烟结果，不进性能 ratchet 的账）。
    private static var stallsResetAt = Date()
    /// 结果里要报引擎的欠载和对表次数（VideoEditProjectAudioMix.swift / PlayerClock）。
    private static weak var project: VideoEditProject?

    /// 编辑器出现时调（`DevHooks.editorAppeared`）。没设脚本就什么都不做。
    static func startIfRequested(project: VideoEditProject) {
        guard isRequested, !started else { return }
        started = true
        Self.project = project
        let env = ProcessInfo.processInfo.environment
        let script = URL(fileURLWithPath: env[PerfCounters.smokeScriptKey] ?? "")
        let output = env[outputKey].map { URL(fileURLWithPath: $0) }
            ?? script.deletingPathExtension().appendingPathExtension("out.json")
        // 看门狗在别的线程上：主线程卡死也叫得醒，别让外面的 run.sh 干等。
        DispatchQueue.global().asyncAfter(deadline: .now() + 900) {
            FileHandle.standardError.write(Data("SmokeDriver: 900 秒还没跑完，退出\n".utf8))
            exit(3)
        }
        Task {
            do {
                let steps = try SmokeStep.load(from: script)
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else {
                    throw SmokeScriptError("没有可见的窗口")
                }
                note("窗口号 \(window.windowNumber)")
                // 真鼠标从这个窗口上穿过去：人还在用这台机器，指针扫过这个窗口的话，悬停扫帧、
                // 提示这些都会被真事件叫醒，量出来的数就不是脚本的了（2026-09-24 一次拖动多出
                // 两千多次重算，就是这么来的）。合成事件是直接交给窗口的，不受影响。
                window.ignoresMouseEvents = true
                // 工程的哪个属性变了几轮（`event:project.changed.<属性>`，见 SmokeProjectChanges.swift）。
                try SmokeProjectChanges.start(project)
                for (index, step) in steps.enumerated() {
                    note("第 \(index + 1) 步：\(step.action.rawValue)\(step.project.map { "（\($0)）" } ?? "")")
                    let (stepProject, stepWindow) = try target(of: step, main: (project, window))
                    if try await run(step, project: stepProject, window: stepWindow, output: output) { break }
                }
                write(to: output, error: nil)
                exit(0)
            } catch {
                write(to: output, error: String(describing: error))
                exit(1)
            }
        }
    }

    // MARK: - 一步

    /// 返回 true = 脚本要求就此收工。
    private static func run(
        _ step: SmokeStep, project: VideoEditProject, window: NSWindow, output: URL
    ) async throws -> Bool {
        let events = SmokeEvents(window: window)
        switch step.action {
        case .wait:
            try await Task.sleep(for: .seconds(step.seconds ?? 1))
        case .settle:
            try await PreviewBench.settle(project, quietFor: step.quiet ?? 0.6, timeout: step.timeout ?? 30)
        case .window:
            // 摆在**主屏**（有菜单栏的那块）：多显示器时窗口可能落在小屏上被夹窄，
            // 布局一变，脚本里写死的坐标就全偏了。摆完把实际大小写进日志。
            let visible = (NSScreen.screens.first ?? window.screen)?.visibleFrame ?? window.frame
            let size = CGSize(width: step.width ?? window.frame.width, height: step.height ?? window.frame.height)
            window.setFrame(NSRect(origin: visible.origin, size: size), display: true)
            try await Task.sleep(for: .milliseconds(300))
            note("窗口 \(Int(window.frame.width))×\(Int(window.frame.height))，主屏可用 \(Int(visible.width))×\(Int(visible.height))")
        case .seek:
            project.clock.seek(to: step.time ?? 0, precise: true)
        case .play:
            let started = ProcessInfo.processInfo.systemUptime
            project.clock.play()
            // 开播这一句自己占了主线程多久（引擎的图停着时不许等声卡：docs/architecture/audio-engine.md 第二节第 11 条）。
            note(String(format: "play() 用了 %.1f ms，图 %@", (ProcessInfo.processInfo.systemUptime - started) * 1000, project.audioEngineHost.graphStateName))
        case .pause:
            project.clock.pause()
        case .userInput:
            AppUserPresence.shared.note(at: ProcessInfo.processInfo.systemUptime)
        case .audioSuspend:
            project.audioEngineHost.suspendNow()
        case .hideApp:
            NSApp.hide(nil)
        case .click:
            try await events.click(SmokeStep.point(step.at, "click.at"), count: step.count ?? 1,
                                   flags: SmokeEvents.flags(step.flags))
        case .drag:
            try await events.drag(
                from: SmokeStep.point(step.from, "drag.from"), to: SmokeStep.point(step.to, "drag.to"),
                steps: step.steps ?? 20, hold: step.hold ?? 0, flags: SmokeEvents.flags(step.flags)
            )
        case .scroll:
            try await events.scroll(at: SmokeStep.point(step.at, "scroll.at"),
                                    dx: step.dx ?? 0, dy: step.dy ?? 0, steps: step.steps ?? 1)
        case .key:
            try await events.key(code: step.code ?? 0, chars: step.chars ?? "", flags: SmokeEvents.flags(step.flags))
        case .hit:
            note(events.describeHit(at: try SmokeStep.point(step.at, "hit.at")))
        case .zoom:
            note(try await SmokeTimelineSteps.zoom(step, project: project, window: window))
        case .copy, .cut, .paste:
            note(try SmokeTimelineSteps.clipboard(step, project: project, window: window))
        case .add:
            note(try SmokeUISteps.add(step, project: project))
        case .show:
            note(try SmokeUISteps.show(step, project: project))
        case .voice:
            note(try await SmokeVoiceSteps.run(step, project: project))
        case .toggles:
            // 脚本里直接拨；冒烟里起手是默认值、拨了也不落盘（EditorToggles）。磁吸跟着工程走（`state.mainMagnet`），只走 setMagnet。
            if let magnet = step.magnet { project.setMagnet(magnet) }
            if let snapping = step.snapping { project.snappingEnabled = snapping }
            if let linkage = step.linkage { project.linkageEnabled = linkage }
            if let follows = step.followPlayhead { project.timelineFollowsPlayhead = follows }
            note("开关：磁吸 \(project.magnetEnabled) 吸附 \(project.snappingEnabled) 链接 \(project.linkageEnabled) "
                 + "播放跟随 \(project.timelineFollowsPlayhead)")
        case .open:
            guard case .file(let file) = step.path else { throw SmokeScriptError("open 要写 \"path\": \"/绝对路径\"") }
            let copy = try madeCopy(file)
            await project.openProject(at: copy)
            note("打开了 \(project.documentURL?.lastPathComponent ?? "nil")")
        case .menu:
            guard case .titles(let titles) = step.path else { throw SmokeScriptError("menu 要写 \"path\": [\"File\", …]") }
            note(describeMenu(titles))
        case .focus:
            // 排查「⌫ 被谁吃了」：编辑器的按键监听在第一响应者是 NSTextView 时让路。
            let keyWindow = NSApp.keyWindow.map { "\(type(of: $0)) #\($0.windowNumber)" } ?? "nil"
            let responder = NSApp.keyWindow?.firstResponder.map { "\(type(of: $0))" } ?? "nil"
            let windows = NSApp.windows.filter(\.isVisible).map { "\(type(of: $0)) #\($0.windowNumber)" }
            note("keyWindow=\(keyWindow) firstResponder=\(responder) 可见窗口=\(windows)")
        case .perfReset:
            PerfCounters.reset()
            perfStartedAt = PreviewBench.cpuTimeMs()
            wallStartedAt = Date()
            stallsResetAt = Date()
            SmokeProjectChanges.reset()
        case .perf:
            let label = step.label ?? "perf\(perf.count + 1)"
            var counts = PerfCounters.snapshot()
            counts.merge(SmokeProjectChanges.snapshot()) { $1 }
            let stalls = MainThreadWatchdog.shared.recentStalls.filter { $0.startedAt >= stallsResetAt }
            counts["stall:count"] = stalls.count
            counts["stall:maxMs"] = stalls.map(\.milliseconds).max() ?? 0
            perf[label] = counts
            cpu[label] = (PreviewBench.cpuTimeMs() - perfStartedAt).rounded()
            wall[label] = (Date().timeIntervalSince(wallStartedAt) * 1000).rounded()
        case .state:
            states[step.label ?? "state\(states.count + 1)"] = SmokeStateDump.make(project)
        case .snapshot:
            try await requestSnapshot(step.name ?? "snapshot", window: try SmokeUISteps.window(for: step, main: window), output: output)
        case .projectWindow:
            guard case .file(let file) = step.path else { throw SmokeScriptError("projectWindow 要写 \"path\": \"/绝对路径\"") }
            let copy = try madeCopy(file)
            guard let opened = await OpenProjects.shared.open(copy),
                  let projectWindow = OpenProjects.shared.window(of: opened) else {
                throw SmokeScriptError("projectWindow：没开成（\(OpenProjects.shared.failure ?? "?")）")
            }
            projectWindow.ignoresMouseEvents = true   // 同主窗口：真鼠标扫过去不算数
            note("工程窗口 \(opened.shortID) 开了 \(opened.documentURL?.lastPathComponent ?? "nil")，窗口号 \(projectWindow.windowNumber)")
        case .undo:
            // 先让输入框辞职（等于点一下时间线：刚加的文字会开着就地编辑框，⌘Z 落到它身上撤的是打字），再沿响应链发 undo:。
            window.makeFirstResponder(nil)
            // 窗口的撤销管理器得是工程在用的那一个（工程窗口：delegate 交出工程自己的；主窗口：交给工程的就是窗口的）。
            note("窗口的撤销管理器就是工程在用的：\(window.undoManager === project.effectiveUndoManager)")
            let before = project.effectiveUndoManager?.undoActionName ?? ""
            let handled = (window.firstResponder ?? window).tryToPerform(Selector(("undo:")), with: nil)
            note("undo: \(handled ? "有人接了" : "没人接")（窗口 #\(window.windowNumber)，撤的是「\(before)」，"
                 + "之后还能撤：\(project.effectiveUndoManager?.canUndo ?? false)）")
        case .closeWindow:
            window.performClose(nil)
            try await Task.sleep(for: .milliseconds(300))
            note("关了窗口 #\(window.windowNumber)，开着的工程：\(OpenProjects.shared.all.map(\.shortID))")
        case .quit:
            return true
        }
        return false
    }

    /// 这一步作用在哪个工程、哪个窗口：带了 `project` 就是那个工程和它的窗口，不带是主窗口那个。
    private static func target(
        of step: SmokeStep, main: (VideoEditProject, NSWindow)
    ) throws -> (VideoEditProject, NSWindow) {
        guard let id = step.project else { return main }
        guard let project = OpenProjects.shared.project(shortID: id), let window = OpenProjects.shared.window(of: project) else {
            throw SmokeScriptError("\(id) 没开着、或者没有窗口（先 projectWindow）")
        }
        return (project, window)
    }

    /// A step opens only a project in a finished copy that scripts/gui-smoke/in-process/copy-project.sh made, never the user's
    /// own: the smoke auto-saves what it opens. The copy's folder carries the mark test_folder_made checks (scripts/
    /// test-app-cleanup.sh, rule 1): a real folder holding a non-empty regular `.skycut-test-session` (lstat: no symlinks).
    private static func madeCopy(_ file: String) throws -> URL {
        let project = URL(fileURLWithPath: file)
        let folder = project.deletingLastPathComponent()
        let manager = FileManager.default
        let folderType = (try? manager.attributesOfItem(atPath: folder.path))?[.type] as? FileAttributeType
        let mark = try? manager.attributesOfItem(atPath: folder.appendingPathComponent(".skycut-test-session").path)
        guard folderType == .typeDirectory, mark?[.type] as? FileAttributeType == .typeRegular,
              ((mark?[.size] as? NSNumber)?.intValue ?? 0) > 0 else {
            throw SmokeScriptError("\(file) is not in a copy made by scripts/gui-smoke/in-process/copy-project.sh "
                                   + "(the smoke saves what it opens): copy it first")
        }
        return project
    }

    /// 请外面（run.sh）按窗口号拍一张，拍好了再往下走。
    private static func requestSnapshot(_ name: String, window: NSWindow, output: URL) async throws {
        // The picture of that name is deleted first: only a plain file name, so nothing outside the results folder is reached.
        guard !name.isEmpty, !name.contains("/"), !name.contains("..") else {
            throw SmokeScriptError("A snapshot's name is a plain file name, without \"/\" or \"..\": \(name)")
        }
        let folder = output.deletingLastPathComponent()
        let picture = folder.appendingPathComponent("\(name).png")
        try? FileManager.default.removeItem(at: picture)
        // 拍照的那一边没有录屏权限时（`screencapture -l` 回 could not create image）：App 自己把窗口画成一张（只画得到自己的窗口，
        // 不要录屏权限；视频画面这类图层画不出来，设置、sheet 这种表单够用）。
        if ProcessInfo.processInfo.environment["SRTFLOW_SMOKE_SELF_SNAPSHOT"] != nil {
            note(SmokeSelfSnapshot.write(window, to: picture) ? "截图 \(name)：App 自己画的" : "截图 \(name)：自己画不出来，跳过")
            return
        }
        try Data("\(window.windowNumber)".utf8).write(to: folder.appendingPathComponent("\(name).request"))
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: picture.path) { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        note("截图 \(name) 等了 15 秒没等到，跳过")
    }

    /// 顺着标题一层层往下找，写出最后那一层的每一项（标题 + 亮不亮）。每一层先让菜单的代理更新一遍
    /// （`menuNeedsUpdate`，AppKit 在菜单要打开时做的就是这个）：SwiftUI 的 `Commands` 是那时才把
    /// 内容填进 `NSMenu` 的，直接读拿到的是上一次打开时的样子（2026-09-25 实测）。
    private static func describeMenu(_ titles: [String]) -> String {
        var menu = NSApp.mainMenu
        for title in titles {
            if let menu { menu.delegate?.menuNeedsUpdate?(menu) }
            guard let item = menu?.items.first(where: { $0.title == title }) else {
                return "菜单 \(titles)：找不到「\(title)」"
            }
            menu = item.submenu
        }
        if let menu { menu.delegate?.menuNeedsUpdate?(menu) }
        let items = (menu?.items ?? []).map { $0.isSeparatorItem ? "—" : "\($0.title)\($0.isEnabled ? "" : "（灰）")" }
        return "菜单 \(titles.joined(separator: " ▸ "))：\(items)"
    }

    // MARK: - 结果

    private static func note(_ line: String) {
        log.append(line)
        FileHandle.standardError.write(Data("SmokeDriver: \(line)\n".utf8))
    }

    private static let stallTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    private static func write(to output: URL, error: String?) {
        var body: [String: Any] = ["log": log, "perf": perf, "cpuMs": cpu, "wallMs": wall, "state": states]
        body["audioEngine"] = [
            "enabled": true,
            "underrunFrames": project?.audioEngineHost.underrunFrames ?? 0,
            "videoDriftCorrections": project?.clock.driftCorrections ?? 0,
        ] as [String: Any]
        body["optimizedMedia"] = [
            "mode": project?.optimizedMedia.mode.rawValue ?? "",
            "pending": project?.optimizedMedia.pendingCount ?? 0,
        ] as [String: Any]
        body["stalls"] = MainThreadWatchdog.shared.recentStalls.map { stall -> [String: Any] in
            ["at": stallTime.string(from: stall.startedAt), "ms": stall.milliseconds,
             "context": stall.context, "stack": Array(stall.stack.prefix(12))]
        }
        if let error { body["error"] = error }
        if let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: output)
        }
    }
}
