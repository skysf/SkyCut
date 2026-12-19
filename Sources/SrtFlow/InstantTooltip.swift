import AppKit
import SwiftUI

// 全 App 的即时提示：鼠标一进控件就弹，移开就没，右边挂快捷键键帽。
//
// 为什么不用系统的 `.help()`：NSView 的 toolTip 有约 1 秒首次延迟，延迟由系统
// 私有的 NSToolTipManager 管，没有公开 API 能调。要「立刻出现」只能自己画一层。
// 长期约束见 docs/architecture/instant-tooltips.md。

// MARK: - 快捷键

/// 提示里显示的快捷键，以及要不要顺手把键盘等价符也挂上。
///
/// **显示和挂载出自同一个值**，所以「提示里写着 ⌘B、实际按 ⌘B 没反应」这种
/// 漂移在调用点就不可能发生 —— 两者只有一个来源。
struct HelpShortcut: Equatable, Sendable {
    /// 给用户看的样子，例如 `⌘B`、`⇧⌘F`、`M`。
    let display: String
    /// 要挂的键盘等价符；nil = **只显示不挂载**。
    let key: Character?
    let modifiers: EventModifiers

    private init(display: String, key: Character?, modifiers: EventModifiers) {
        self.display = display
        self.key = key
        self.modifiers = modifiers
    }

    static func command(_ label: Character) -> HelpShortcut {
        HelpShortcut(
            display: "⌘\(label.uppercased())",
            key: Character(label.lowercased()),
            modifiers: [.command]
        )
    }

    static func commandShift(_ label: Character) -> HelpShortcut {
        HelpShortcut(
            display: "⇧⌘\(label.uppercased())",
            key: Character(label.lowercased()),
            modifiers: [.command, .shift]
        )
    }

    /// ⌘⏎（压缩 / 烧录 / 批量转换那几个「开始」按钮）。
    static let commandReturn = HelpShortcut(display: "⌘⏎", key: "\r", modifiers: [.command])

    /// 对话框的默认按钮。等价符由调用点的 `.keyboardShortcut(.defaultAction)`
    /// 提供，这里**只负责显示** —— 重复挂一次会让同一个键有两个响应者。
    static let defaultAction = HelpShortcut(display: "⏎", key: nil, modifiers: [])

    /// 无修饰单键（空格、M、A、B、V、⌫）：**只显示**。
    ///
    /// 无修饰的键盘等价符会抢走文本框的输入 —— 用户在字幕里打一个 "m" 就变成
    /// 打标记。这些键一律由 `VideoEditView.handleEvent` 的事件监听接，那边会先
    /// 让开正在打字的输入框。
    static func plain(_ label: String) -> HelpShortcut {
        HelpShortcut(display: label, key: nil, modifiers: [])
    }
}

// MARK: - 修饰符

extension View {
    /// 鼠标一进来就弹提示，移开就消失。带快捷键时右边挂一个键帽，并顺手把键盘
    /// 等价符挂上（`HelpShortcut.key` 为 nil 的除外）。
    ///
    /// 全仓库不再直接用 `.help(`（那是系统的延迟提示），扫描守卫钉着。
    func instantHelp(_ text: LocalizedStringKey, shortcut: HelpShortcut? = nil) -> some View {
        modifier(InstantHelpModifier(label: Text(text), shortcut: shortcut, kept: nil))
    }

    /// 内容是运行期算出来的字符串（路径、素材名、错误文案）时用这个重载。
    /// **不**拿它当本地化键去查表 —— 拿用户的文件名去翻译是另一种事故。
    ///
    /// **参数标签 `verbatim:` 不能去掉。** 去掉就和上面那个重载只差参数类型，
    /// 而字符串字面量在重载决议里**优先选默认字面量类型 `String`** ——
    /// `.instantHelp("Close this panel")` 会静静地走进这里，永远不查表。
    /// 系统的 `.help` 靠 `@_disfavoredOverload` 压住同一个坑；这里用参数标签，
    /// 不依赖下划线属性，而且调用点自己就写着「这条不翻译」。
    /// 由来见 docs/bugfixes/2026-08-12-instant-tooltip-first-show-far-off.md。
    ///
    /// `anchor`: the control's own, when small places on it say something else (`TooltipAnchorBox.parts`, `TooltipParts`).
    func instantHelp<S: StringProtocol>(verbatim text: S, shortcut: HelpShortcut? = nil, anchor: TooltipAnchorBox? = nil) -> some View {
        modifier(InstantHelpModifier(label: Text(verbatim: String(text)), shortcut: shortcut, kept: anchor))
    }
}

private struct InstantHelpModifier: ViewModifier {
    let label: Text
    let shortcut: HelpShortcut?
    /// The control's own anchor when it keeps one, else this modifier's. Never `State(initialValue:)` with either: that makes a new box at every
    /// look, the modifier no longer compares equal, and every block redraws its bubble's plumbing with each zoom (286 at once, 2026-12-19).
    let kept: TooltipAnchorBox?

    /// 装着锚点视图的盒子。提示要按控件在**屏幕**上的位置摆，而屏幕坐标只有
    /// AppKit 那边算得准（SwiftUI 的 `.global` 是窗口坐标，还得自己去掉标题栏，
    /// 换算写错一次就是全 App 的提示都偏）。
    @State private var own = TooltipAnchorBox()

    private var anchor: TooltipAnchorBox { kept ?? own }

    func body(content: Content) -> some View {
        let _ = PerfCounters.body(Self.self)
        withShortcut(content)
            // 用 background 不用 overlay：overlay 铺在控件上面，会切走 SwiftUI
            // 侧的手势区域。
            .background(TooltipAnchorLayer(box: anchor))
            // 事件走 SwiftUI 的 hover —— 这个 App 里它是已经跑通的机制（标记
            // 帽子的气泡、裁切把手的光标、行高拖调都靠它）。
            //
            // 试过 AppKit 的 NSTrackingArea，装在 SwiftUI 的 background 里量出
            // 来的 `visibleRect` 是错的：20×18 的控件报出 1127×363。没有实证
            // 支撑的机制不进生产。
            .onHover { inside in
                if inside {
                    InstantTooltipController.shared.show(
                        label: label, shortcut: shortcut?.display, from: anchor
                    )
                    if anchor.parts != nil { TooltipParts.shared.entered(anchor) }
                } else {
                    TooltipParts.shared.left(anchor)
                    InstantTooltipController.shared.hide(owner: anchor)
                }
            }
    }

    @ViewBuilder
    private func withShortcut(_ content: Content) -> some View {
        if let shortcut, let key = shortcut.key {
            content.keyboardShortcut(KeyEquivalent(key), modifiers: shortcut.modifiers)
        } else {
            content
        }
    }
}

// MARK: - 锚点

/// 一枚身份，兼放锚点视图的弱引用。
///
/// `hide` 要按它核对归属：鼠标从 A 划到 B 时，SwiftUI 先给 B 发 hover(true)
/// 再给 A 发 hover(false)。不核对的话，A 的退出会把 B 刚弹出来的提示关掉 ——
/// 表现为快速扫过工具栏时提示随机不出现。
final class TooltipAnchorBox {
    weak var view: NSView?
    /// The small places on the control that say something else, as it is drawn now (`TooltipParts.drew` sets this, from its body).
    var parts: (() -> [TooltipPart])?

    /// 控件在屏幕上的位置。视图还没上屏时是 nil。
    var screenFrame: CGRect? {
        guard let view, let window = view.window else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
}

struct TooltipAnchorLayer: NSViewRepresentable {
    let box: TooltipAnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = TooltipAnchorView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        PerfCounters.update(Self.self)
        box.view = view
    }

    static func dismantleNSView(_ view: NSView, coordinator: ()) {
        // 视图被拆掉时提示不能留在屏幕上（切栏目、关面板都会走到这）。
        InstantTooltipController.shared.hideIfOwned(by: view)
    }
}

private final class TooltipAnchorView: NSView {
    /// 这一层只用来量位置，**绝不能吃点击**：它和控件同区域，吃了事件按钮就
    /// 按不动了。仓库里 `TimelineZoomReferenceView` 同一个写法。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - 提示面板

/// Two hover callbacks can arrive in either order. Even a cap hanging over the end of
/// a short clip owns the pointer until it leaves the cap.
struct TooltipTarget {
    let frame: CGRect
    let isMarker: Bool

    /// `ownPlace`: a named place of the very control whose bubble is up (another tick, or the same one grown by a zoom). The control knows which is
    /// under the pointer (`TooltipParts`), so the bubble always goes along.
    func canReplace(_ current: Self?, pointer: CGPoint, ownPlace: Bool = false) -> Bool {
        guard !ownPlace, let current, current.frame.contains(pointer) else { return true }
        if isMarker != current.isMarker { return isMarker }
        return frame == current.frame || !frame.contains(current.frame)
    }
}

/// 全 App 共用**一个**提示面板。
///
/// 一个控件一个面板的话，扫过工具栏会瞬间造出十几个窗口；共用一个还顺带解决了
/// 「上一个还没关、下一个已经弹出来」的重叠。
@MainActor
final class InstantTooltipController {
    static let shared = InstantTooltipController()

    private var panel: NSPanel?
    private weak var owner: TooltipAnchorBox?
    private var target: TooltipTarget?
    /// 面板可见期间装上的「全局打断」监听（收起时拆掉，平时不拦事件）。
    private var interactionMonitor: Any?
    private var resignKeyObserver: NSObjectProtocol?

    private init() {}

    func show(label: Text, shortcut: String?, from box: TooltipAnchorBox) {
        guard let frame = box.screenFrame else { return }
        show(.standard(label, shortcut), from: box, anchor: frame)
    }

    /// The strip has one AppKit anchor. Its pins are measured from the top left,
    /// while screen coordinates increase upwards.
    func showMarker(time: String, note: String, from box: TooltipAnchorBox, cap: CGRect) {
        guard let frame = screenFrame(of: cap, in: box) else { return }
        show(.marker(time, note), from: box, anchor: frame)
    }

    /// Ordinary help for one small place on a control (a moment's tick on a code shot's block), measured from the control's
    /// top left like a marker's cap; whether it is up now.
    func show(label: Text, from box: TooltipAnchorBox, target: CGRect, pointer: CGPoint) -> Bool {
        guard let frame = screenFrame(of: target, in: box) else { return false }
        return show(.standard(label, nil), from: box, anchor: frame, pointer: pointer, ownPlace: owner === box)
    }

    func isShowing(_ box: TooltipAnchorBox) -> Bool { owner === box }

    /// What another control's bubble belongs to, on the screen, while one is up.
    func shownFrame(besides box: TooltipAnchorBox) -> CGRect? {
        guard let owner, owner !== box else { return nil }
        return target?.frame
    }

    private func screenFrame(of target: CGRect, in box: TooltipAnchorBox) -> CGRect? {
        guard let strip = box.screenFrame else { return nil }
        return CGRect(x: strip.minX + target.minX, y: strip.maxY - target.maxY, width: target.width, height: target.height)
    }

    @discardableResult
    private func show(_ message: TooltipContent.Message, from box: TooltipAnchorBox, anchor: CGRect,
                      pointer: CGPoint = NSEvent.mouseLocation, ownPlace: Bool = false) -> Bool {
        guard let window = box.view?.window,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: anchor.midX, y: anchor.midY)) })
                ?? window.screen else { return false }
        let next = TooltipTarget(frame: anchor, isMarker: message.isMarker)
        guard next.canReplace(target, pointer: pointer, ownPlace: ownPlace) else { return false }
        let visible = screen.visibleFrame

        let panel = panel ?? makePanel()
        self.panel = panel
        // 浅 / 深按主题自己设：宿主视图垫在下面那层普通 NSView 里，`.preferredColorScheme` 改不到这个面板，
        // 不设就跟系统走 —— 系统深色时材质是深的、森林色的字也是深的，看不见
        //（docs/bugfixes/2026-11-11-tooltip-dark-on-dark-in-forest-theme.md）。每次弹都按此刻的主题，切了主题下一次就对。
        panel.appearance = AppThemePalette.current.windowAppearance

        // **根要裁成气泡的形状。** `.appLanguage()` 带着主题的窗口底色（森林色是整块矩形的暖白），面板又是透明的、
        // 形状全由内容决定：不裁的话暖白的直角露在圆角气泡外面，窗口服务器的影子 / 描边也按矩形算 —— 提示外面套了
        // 一圈直角方框（docs/bugfixes/2026-11-11-tooltip-square-frame-in-forest-theme.md）。裁在 `.appLanguage()` 外面，
        // 和气泡的底、描边是同一个形状（`TooltipContent.bubble`）。
        let hosting = NSHostingView(
            rootView: TooltipContent(message: message, available: visible.insetBy(dx: 4, dy: 4).size)
                .appLanguage()
                .clipShape(TooltipContent.bubble)
        )
        // 取 fittingSize 之前必须先排一次版，否则拿到的是零，面板会被摆成一个
        // 看不见的点 —— 表现为「提示根本不出现」。
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        guard size.width > 1, size.height > 1 else { return false }
        // **NSHostingView 绝不能直接当 contentView**：它会把自己的尺寸约束灌成
        // 窗口的 contentMinSize/contentMaxSize（实测一条 24pt 高的提示报出
        // minSize 高 332），AppKit 下一轮排版就把面板撑到那个高度，气泡在里面
        // 垂直居中 —— 肉眼看到的是提示掉到控件下方几百点的地方。
        // 中间垫一层普通 NSView，尺寸就只由这里的 setFrame 说了算。
        let container = NSView(frame: CGRect(origin: .zero, size: size))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        panel.contentView = container

        var origin = CGPoint(x: anchor.midX - size.width / 2, y: anchor.minY - size.height - 6)
        // 下面放不下就翻到控件上方（工具栏贴着窗口底边时会走到这）。
        if origin.y < visible.minY { origin.y = anchor.maxY + 6 }
        origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
        if message.isMarker {
            origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        }

        target = next
        owner = box
        panel.setFrame(CGRect(origin: origin, size: size), display: false)
        panel.orderFront(nil)
        installDismissTriggers()
        return true
    }

    func hide(owner box: TooltipAnchorBox) {
        guard owner === box else { return }
        dismiss()
        // It may have covered a named place of the control under it (a marker's cap over a tick).
        TooltipParts.shared.pointerMoved()
    }

    fileprivate func hideIfOwned(by view: NSView) {
        guard let owner, owner.view === view else { return }
        dismiss()
    }

    /// 收起面板并拆掉打断监听。所有隐藏路径都必须走这里，别直接 orderOut ——
    /// 监听漏拆就成了常驻的全局事件拦截。
    private func dismiss() {
        owner = nil
        target = nil
        panel?.orderOut(nil)
        if let interactionMonitor {
            NSEvent.removeMonitor(interactionMonitor)
            self.interactionMonitor = nil
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
    }

    /// 只靠控件的 `hover(false)` 是收不干净的：点按钮弹出打开文件对话框后，
    /// 模态会话里 hover 退出事件根本不派发（⌘O 触发时连点击都没有），提示会
    /// 一直悬浮在对话框上面（docs/bugfixes/2026-08-23-tooltip-survives-open-panel.md）。
    /// 所以面板可见期间：任何鼠标按下/按键/滚轮、或任何窗口失去 key（对话框
    /// 弹出、切窗口的信号）都立刻收起 —— 系统 tooltip 也是这个语义。菜单栏
    /// 触发的对话框走不到本地事件监听，靠 resignKey 那条兜住。
    private func installDismissTriggers() {
        if interactionMonitor == nil {
            interactionMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]
            ) { [weak self] event in
                MainActor.assumeIsolated { self?.dismiss() }
                return event
            }
        }
        if resignKeyObserver == nil {
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            }
        }
    }

    /// 自检读取用：提示面板当前的屏幕矩形（nil = 还没建过面板）。
    /// `checks/InstantTooltipPanel` 靠它盯住「摆好之后不许自己变尺寸」。
    var panelFrameForChecks: CGRect? { panel?.frame }

    /// 自检读取用：面板当前可见吗。「对话框弹出时提示必须收起」的回归靠它。
    var panelIsVisibleForChecks: Bool { panel?.isVisible ?? false }

    /// 自检读取用：面板最终用的是浅色还是深色（nil = 还没建过面板）。「系统深色 + 森林色 = 深底深字」的回归靠它。
    var panelAppearanceForChecks: NSAppearance.Name? {
        panel?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
    }

    /// 自检读取用：面板此刻的内容（nil = 还没建过面板）。「气泡外面露出主题底色的直角」的回归拿它离屏渲一张、量四角。
    var panelContentForChecks: NSView? { panel?.contentView }

    /// Keep the real nonactivating panel invisible to someone using this Mac.
    func prepareOffscreenCheck() {
        let panel = makePanel()
        panel.alphaValue = 0
        self.panel = panel
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        // 提示自己绝不能挡住鼠标：挡住就会立刻触发下面控件的 hover(false)，
        // 提示消失 → 鼠标回到控件 → 又弹出来，肉眼看到的是闪烁。
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = true
        // 「立刻出现」的另一半：默认的淡入动画会让它慢半拍。
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        return panel
    }
}

struct TooltipContent: View {
    /// 气泡的形状只有这一份：底、描边、面板根上的裁切都用它（`show` 里裁根，见那里的说明）。
    static let bubble = RoundedRectangle(cornerRadius: 6)

    enum Message {
        case standard(Text, String?)
        case marker(String, String)

        var isMarker: Bool {
            if case .marker = self { return true }
            return false
        }
    }

    let message: Message
    let available: CGSize

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        switch message {
        case let .standard(label, shortcut):
            standard(label: label, shortcut: shortcut)
        case let .marker(time, note):
            let displayNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
            MarkerTooltipLayout(available: available) {
                marker(time, displayNote)
            }
            .background(Color(red: 20/255, green: 24/255, blue: 21/255).opacity(0.9), in: Self.bubble)
        }
    }

    private func marker(_ time: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: time).monospacedDigit().fontWeight(.semibold).layoutPriority(1)
            if !note.isEmpty {
                Text(verbatim: note).lineLimit(nil).truncationMode(.tail)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
    }

    private func standard(label: Text, shortcut: String?) -> some View {
        HStack(spacing: 6) {
            label
                .font(.system(size: 11))
                .foregroundStyle(.primary)
            if let shortcut {
                Text(shortcut)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 3))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: 320, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: Self.bubble)
        .overlay {
            Self.bubble.strokeBorder(.primary.opacity(0.12))
        }
    }
}
