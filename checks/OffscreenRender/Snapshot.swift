import AppKit
import SwiftUI
@testable import SrtFlow

// 离屏出图共用的一件：把一个视图放进屏幕外的窗口、等它排好、用系统的 screencapture 按窗口号拍成 PNG。
// 声音库（scripts/render-voice-library.sh）和动效预设（scripts/render-motion-presets.sh）的出图都用它；只是出图，不判对错。
// 2026-11-16 从 checks/VoiceLibraryUI/Render.swift 搬出来（第二个用处）：多了固定尺寸和指定浅 / 深两个可选参数，不给时和原来一样。

@MainActor
enum Snapshot {
    /// `size` = nil 按视图自己要的大小；`appearance` = nil 照真 App 的规矩（森林色固定浅色、经典色跟系统）。
    /// `looksKey`: the window answers "key and main", so its controls draw as in the App's front window (tinted buttons, a filled
    /// prominent button) although it stays behind everything and the app is never activated (2026-12-11, the Connect renders).
    static func take<Content: View>(
        _ view: Content, to file: URL, size: CGSize? = nil, appearance: NSAppearance? = nil, looksKey: Bool = false
    ) async throws {
        let root = view.appLanguage().background(AppThemePalette.current.window)
        let host = looksKey ? NSHostingView(rootView: AnyView(root.environment(\.controlActiveState, .key))) : NSHostingView(rootView: AnyView(root))
        // 系统截不到整个在屏幕外的窗口：摆在主屏左下角、排在所有窗口的最底下（不抢前台、不成为 key）。
        let origin = NSScreen.main?.visibleFrame.origin ?? .zero
        let frame = NSRect(x: origin.x, y: origin.y, width: size?.width ?? 600, height: size?.height ?? 400)
        let window = looksKey ? KeyLookingWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            : NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        // Keep snapshots idle while the user works: real pointer movement must not start hover previews or tooltips.
        window.ignoresMouseEvents = true
        // 真 App 里 sheet 的浅 / 深外观由 `.preferredColorScheme` 给（森林色固定浅色）；自建的窗口够不着它，照同一条规矩自己设。
        window.appearance = appearance ?? (AppThemePalette.current.isForest ? NSAppearance(named: .aqua) : nil)
        let container = NSView(frame: window.contentLayoutRect)
        window.contentView = container
        container.addSubview(host)
        window.orderBack(nil)
        // 等 `.task` 里的取数、布局各走完几轮（假服务当场回答）。
        for _ in 0..<12 {
            try await Task.sleep(nanoseconds: 80_000_000)
            let fitted = size ?? host.fittingSize
            host.frame = NSRect(origin: .zero, size: fitted)
            window.setContentSize(fitted)
            container.frame = NSRect(origin: .zero, size: fitted)
            host.layoutSubtreeIfNeeded()
        }
        window.displayIfNeeded()
        // AppKit 的控件（输入框、分段、下拉、勾选框）`cacheDisplay` 画不对（黑底、发白）：按窗口号用系统的 screencapture 拍，
        // 窗口在屏幕外也拍得到；它用的是起这个脚本的终端的录屏权限。
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-l", String(window.windowNumber), "-o", "-x", file.path]
        try capture.run()
        capture.waitUntilExit()
        if capture.terminationStatus != 0 || !FileManager.default.fileExists(atPath: file.path) {
            // No Screen Recording permission for the process that started the script (an agent's shell): with
            // SRTFLOW_RENDER_DRAW_FALLBACK=1 the view is drawn with cacheDisplay instead. Text, shapes and buttons come out right;
            // text fields and pickers may not (see above), so it says so. Added 2026-11-17 for scripts/render-project-versions.sh.
            guard ProcessInfo.processInfo.environment["SRTFLOW_RENDER_DRAW_FALLBACK"] == "1",
                  let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw AIToolError("screencapture could not capture \(file.lastPathComponent); the terminal needs Screen Recording permission "
                    + "(or set SRTFLOW_RENDER_DRAW_FALLBACK=1 to draw it without)")
            }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { throw AIToolError("could not encode \(file.lastPathComponent)") }
            try png.write(to: file)
            print("drew \(file.lastPathComponent) without screencapture (SRTFLOW_RENDER_DRAW_FALLBACK)")
        }
        window.orderOut(nil)
        window.close()
        print("rendered \(file.lastPathComponent) \(Int(host.bounds.width))x\(Int(host.bounds.height))")
    }

    /// An AppKit window as it is (an NSAlert's, laid out), the same way: behind every window at the main screen's
    /// bottom-left, captured by its number; drawn with cacheDisplay under SRTFLOW_RENDER_DRAW_FALLBACK=1. Added 2026-11-27
    /// for scripts/render-app-updates.sh (the move-to-Applications render keeps its own copy).
    static func takeWindow(_ window: NSWindow, to file: URL, appearance: NSAppearance? = NSAppearance(named: .aqua)) async throws {
        window.appearance = appearance
        window.ignoresMouseEvents = true
        window.setFrameOrigin(NSScreen.main?.visibleFrame.origin ?? .zero)
        window.orderBack(nil)
        for _ in 0..<4 {
            try await Task.sleep(nanoseconds: 80_000_000)
            window.displayIfNeeded()
        }
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-l", String(window.windowNumber), "-o", "-x", file.path]
        try shot.run()
        shot.waitUntilExit()
        if shot.terminationStatus != 0 || !FileManager.default.fileExists(atPath: file.path) {
            guard ProcessInfo.processInfo.environment["SRTFLOW_RENDER_DRAW_FALLBACK"] == "1",
                  let view = window.contentView?.superview ?? window.contentView,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw AIToolError("screencapture could not capture \(file.lastPathComponent); the terminal needs Screen Recording "
                    + "permission (or set SRTFLOW_RENDER_DRAW_FALLBACK=1 to draw it without)")
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { throw AIToolError("could not encode \(file.lastPathComponent)") }
            try png.write(to: file)
            print("drew \(file.lastPathComponent) without screencapture (SRTFLOW_RENDER_DRAW_FALLBACK)")
        }
        window.orderOut(nil)
        print("rendered \(file.lastPathComponent) \(Int(window.frame.width))x\(Int(window.frame.height))")
    }
}

/// Answers "key and main" without ever being made key: AppKit and SwiftUI draw its controls in their active look. Never ordered
/// front; the render's app is an accessory that is never activated.
private final class KeyLookingWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}
