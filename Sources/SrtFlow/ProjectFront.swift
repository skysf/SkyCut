import AppKit
import Foundation

// MARK: - What is in front right now: SkyCut active or not, its key window, which project a window shows
//
// What: reads AppKit into ProjectFocusFacts for set_view focus=true's check and get_status's frontmost; which project a
// window shows (a project's own window, or the main window while it shows the editor); a project's window by its own
// identity. Reads only: it never moves a window or activates anything.
// Not: what is reported (AIProjectFocusReport, pure); bringing a window forward (AIProjectFocus).
//
// The main window is only ever the window that is it (`AIEditorPresenter.isMainWindow`), never AIEditorPresenter.mainWindow()'s
// fallback: with the main window closed that fallback is another project's window, which must never count as the main
// window's project (Codex CXFOCUS1 finding 3).

@MainActor
enum ProjectFront {
    /// `target`: the project set_view focus=true brings forward (nil for get_status).
    static func facts(target: VideoEditProject?) -> ProjectFocusFacts {
        let targetWindow = target.flatMap(window(of:))
        let actualKey = NSApp.keyWindow
        let key = actualKey.map(owner)
        return ProjectFocusFacts(
            skycutActive: NSApp.isActive,
            skycutHidden: NSApp.isHidden,
            frontmostApp: NSWorkspace.shared.frontmostApplication?.localizedName,
            key: key.map(describe),
            keyPanel: actualKey.flatMap { $0 === key ? nil : $0.title },
            keyIsTarget: actualKey != nil && actualKey === targetWindow,
            targetProject: target?.shortID,
            target: targetWindow.map(describe),
            front: frontProjectWindow().map(describe)
        )
    }

    /// The main window, by its own identity only, open or minimized (not `canBecomeMain`: that needs a visible window, and a
    /// minimized one is not visible); nil once it is really gone (MainWindowPresence).
    static func mainWindow() -> NSWindow? {
        NSApp.windows.first { window in
            AIEditorPresenter.isMainWindow(window) && window.contentView != nil
                && MainWindowPresence.of(listed: true, visible: window.isVisible, miniaturized: window.isMiniaturized) != .gone
        }
    }

    /// A project's window: the main window for the main window's project, otherwise its own project window.
    static func window(of project: VideoEditProject) -> NSWindow? {
        let registry = OpenProjects.shared
        return project === registry.primary ? mainWindow() : registry.window(of: project)
    }

    /// The project a window shows: a project's own window, or the main window while it shows the editor (its other pages
    /// show no project).
    static func project(showing window: NSWindow) -> VideoEditProject? {
        let registry = OpenProjects.shared
        if let own = registry.others.first(where: { registry.window(of: $0) === window }) { return own }
        guard AIEditorPresenter.isMainWindow(window), MainWindowState.shared.section == .videoEdit else { return nil }
        return registry.primary
    }

    /// A sheet or a child window (a popover, a panel) counts as the window it belongs to.
    private static func owner(_ window: NSWindow) -> NSWindow {
        var owner = window
        while let up = owner.sheetParent ?? owner.parent { owner = up }
        return owner
    }

    /// SkyCut's front-most project window the user can see on this Space (front to back).
    private static func frontProjectWindow() -> NSWindow? {
        NSApp.orderedWindows.first { window in
            window.isVisible && !window.isMiniaturized && window.isOnActiveSpace && project(showing: window) != nil
        }
    }

    private static func describe(_ window: NSWindow) -> ProjectFocusFacts.Window {
        ProjectFocusFacts.Window(
            project: project(showing: window)?.shortID, title: window.title, visible: window.isVisible,
            miniaturized: window.isMiniaturized, onActiveSpace: window.isOnActiveSpace,
            fullScreen: window.styleMask.contains(.fullScreen)
        )
    }
}
