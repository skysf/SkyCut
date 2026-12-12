import AppKit
import CoreGraphics
import SwiftUI
import SrtFlowCore

/// 把时间线导出成 mp4。
///
/// 整个画面走一张 filter_complex 图：每段 trim + 变速，
/// 转场用 xfade（fadeblack / fade / fadewhite，和预览的时间账一致），
/// 上层视频轨用 overlay，形状渲成整幅透明 PNG 按时间叠上去，字幕最后烧。
/// 声音不在图里：是预览那份混音离线读出来的文件（ExportAudioMixdown），图里只编码。
@MainActor
final class VideoEditExporter: ObservableObject {
    static let shared = VideoEditExporter()

    @Published private(set) var isExporting = false
    /// The encode is done and the file is being moved onto the destination (a copy when that is another drive).
    @Published private(set) var isDelivering = false
    @Published private(set) var progress: Double = 0
    @Published var errorMessage: String?
    /// Where the last export's file went (a new file may be under a later number than asked: ExportTarget.newFile).
    @Published private(set) var finishedURL: URL?
    /// What the last finished export was asked to write (the AI's job tells its own export from another one by this).
    private(set) var finishedTarget: ExportTarget?
    /// 这次导出混音的电平（封顶前的峰值、削了多久）：面板和 AI 的结果用它提醒「过 0 了」。
    @Published private(set) var finishedAudioLevels: ExportAudioMixdown.Levels?
    /// 这次导出带不带水印（AI 的结果用它说带了、为什么，SkyCutGates.watermarkNote）。
    private(set) var watermarked = false
    /// 正在导 / 刚导完的是哪个工程。导出器全 App 一个（一次只导一条），几个工程窗口都看着它：进度、停止、成片和报错
    /// 只给这个工程的窗口看（`belongs(to:)`）—— 不然 p1 的面板里显示、还能停掉 p3 的 AI 导出
    /// （docs/bugfixes/2026-10-18-export-progress-shown-in-every-project-window.md）。
    @Published private(set) var owner: Owner?

    struct Owner: Equatable {
        /// 工程代号：换了内容（新建 / 打开）就不是同一个工程了。
        let generation: Int
        let name: String
    }

    /// 正在导 / 刚导完的是不是这个工程的。
    func belongs(to project: VideoEditProject) -> Bool { owner?.generation == project.documentGeneration }

    /// 编码设置（含导出分辨率）。**记住上次的**，下次打开还是它
    /// （docs/plans/2026-09-24-export-panel.md）；设错了用「恢复默认设置」。
    @Published var settings: VideoEncodeSettings {
        didSet { Self.store(settings) }
    }

    /// 上次导出、或手动选过的文件夹。全局只记一个。Whether it is still there is checked off the main thread by the
    /// export panel (ExportDestinationState), never here: it may be on a drive that is asleep or gone.
    @Published var exportFolder: URL? {
        didSet { UserDefaults.standard.set(exportFolder?.path, forKey: Keys.folder) }
    }

    /// 用户在这个工程里改过的标题，按工程代号（`documentGeneration`）认：换了工程
    /// 就回到工程名。只放内存，不进工程文件 —— 它不是画面数据，不值得动格式版本。
    var titleOverride: (generation: Int, title: String)?

    private var process: FFmpegProcess?
    private var workspace: URL?
    private var cancellationToken: ExportCancellationToken?
    private(set) var timings: ExportTimings?

    private enum Keys {
        static let settings = "videoEditExportSettings"
        static let folder = "videoEditExportFolder"
    }

    private init() {
        let defaults = UserDefaults.standard
        settings = defaults.data(forKey: Keys.settings)
            .flatMap { try? JSONDecoder().decode(VideoEncodeSettings.self, from: $0) }
            ?? .default
        exportFolder = defaults.string(forKey: Keys.folder).map { URL(fileURLWithPath: $0) }
    }

    private static func store(_ settings: VideoEncodeSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: Keys.settings)
    }

    /// 「恢复默认设置」只管高级区里那些；分辨率在面板外面、看得见，不动它。
    func restoreDefaultAdvancedSettings() {
        settings = advancedDefaults
    }

    var advancedSettingsAreDefault: Bool { settings == advancedDefaults }

    private var advancedDefaults: VideoEncodeSettings {
        var defaults = VideoEncodeSettings.default
        defaults.resolution = settings.resolution
        return defaults
    }

    /// - Parameter project: 导的是哪个工程（面板和 AI 都传）：进度、停止、成片只给它的窗口看。
    /// - Parameter target: where the file goes: replacing what is there only when the user said Replace (ExportTarget).
    /// - Parameter settingsOverride: 这一次用的编码设置（AI 指定了分辨率时传）。nil = 面板上记住的那份。
    ///   **不写回 `settings`**：AI 导一次 720p，不该把用户记住的导出设置悄悄改掉。
    /// - Parameter licensedWatermark: the licence's half of the watermark when the caller took it already (the AI's export, from the
    ///   one licence result its encode start took: SkyStudioAccount.licenceMoment, PR #603 review round 4). nil = the licence of
    ///   this moment (the export panel).
    func export(
        for project: VideoEditProject, state: TimelineState, to target: ExportTarget, subtitleStyle: BurnInStyle, subtitleFontURL: URL?,
        settingsOverride: VideoEncodeSettings? = nil,
        timing: ExportTimings? = nil,
        licensedWatermark: Bool? = nil
    ) {
        guard !isExporting else { return }
        owner = Owner(generation: project.documentGeneration, name: project.projectName)
        let settings = settingsOverride ?? self.settings
        guard let runtime = MediaToolchain.shared.runtime else {
            errorMessage = L10n("The video engine is not ready yet.")
            return
        }
        // 加不加水印只问 WatermarkPolicy，授权那一半问 SkyStudioAccount（docs/architecture/export-watermark.md）；面板和 AI 都从这里过。
        // 只出声音（.m4a）没有画面，不带。要带却读不出 logo：不导（不然删掉包里的 logo 就能换来没水印的成片）。
        let watermark: ExportWatermark?
        do {
            watermark = VideoEditExportGraph.isAudioOnly(state)
                ? nil : try WatermarkPolicy.mark(byLicence: licensedWatermark ?? SkyStudioAccount.shared.exportsWithWatermark)
        } catch {
            errorMessage = L10n("SkyCut could not read its watermark logo, so it did not export. Reinstall SkyCut.")
            return
        }
        let measured = timing ?? ExportTimings()
        timings = measured
        measured.begin("preparation")
        errorMessage = nil
        finishedURL = nil
        finishedTarget = nil
        finishedAudioLevels = nil
        watermarked = watermark != nil
        progress = 0
        isExporting = true

        let token = ExportCancellationToken()
        cancellationToken = token

        Task {
            // The workspace is this export's own from the plan until it is removed below: a quit meanwhile stops ffmpeg and
            // removes it (FFmpegQuitStop).
            var held: FFmpegQuitStop.Ticket?
            do {
                let plan = try await VideoEditExportGraph.plan(
                    state: state,
                    settings: settings,
                    subtitleStyle: subtitleStyle,
                    subtitleFontURL: subtitleFontURL,
                    output: target.url,
                    watermark: watermark,
                    cancellation: token,
                    phase: { measured.begin($0) }
                )
                workspace = plan.workspace
                held = FFmpegQuitStop.shared.hold([.temporaryFolder(plan.workspace)])
                finishedAudioLevels = plan.audioLevels
                // 预渲染和 ffmpeg 起跑之间有条窄缝：Stop 恰好点在这中间也要认。
                if token.isCancelled { throw CancellationError() }

                let ffmpeg = FFmpegProcess()
                process = ffmpeg
                let duration = plan.totalDuration
                measured.begin("video_encode")
                try await ffmpeg.run(
                    executable: runtime.url,
                    arguments: plan.arguments,
                    workingDirectory: plan.workspace
                ) { [weak self] update in
                    guard let self else { return }
                    if let fraction = update.fraction(duration: duration) {
                        self.progress = fraction
                    }
                }
                // ffmpeg 成功返回和这里之间也有一条窄缝：ffmpeg 进程已经退出，
                // process.cancel() 这时已经不管用了，得靠 token 再认一次——
                // 不然临场点 Stop 会被吞掉，文件照样被替换。
                if token.isCancelled { throw CancellationError() }
                measured.begin("finalize")
                // 成片自己的声音的真峰值（AAC 编出来比喂给它的混音还高一点）：get_job 和面板报的「峰值」就是这个数。
                if var levels = finishedAudioLevels {
                    levels.deliveredPeak = await ExportDeliveredPeak.measure(plan.tempOutput, cancellation: token)
                    finishedAudioLevels = levels
                }
                if token.isCancelled { throw CancellationError() }
                // ffmpeg 退出码 0 之后才碰用户目标：先落到 workspace 里的临时
                // 文件，这里再原子替换过去——预渲染或 ffmpeg 中途任何失败都
                // 还没碰过 output，用户原有文件（覆盖导出场景）不会被牵连。
                // Off the main thread: onto another drive this is a full copy of the video (ExportDelivery). Only a
                // `.replacing` target replaces; a new file never does (a name taken meanwhile gets a number).
                isDelivering = true
                let delivered = try await ExportDelivery.deliver(plan.tempOutput, to: target)
                progress = 1
                finishedTarget = target
                finishedURL = delivered
            } catch is CancellationError {
                // 用户点了 Stop（预渲染或 ffmpeg 阶段）：临时产物随 workspace
                // 一起清掉，不设 errorMessage，也不碰用户原有文件。
            } catch FFmpegProcessError.cancelled {
            } catch {
                errorMessage = error.localizedDescription
            }
            measured.begin("finalize")
            if let workspace { try? FileManager.default.removeItem(at: workspace) }
            if let held { FFmpegQuitStop.shared.release(held) }
            workspace = nil
            process = nil
            cancellationToken = nil
            measured.finish()
            isDelivering = false
            isExporting = false
        }
    }

    func cancel() {
        cancellationToken?.cancel()
        process?.cancel()
    }
}
