import AppKit
import Foundation

// MARK: - What is in front right now: SkyCut active or not, its key window, which project a window shows
//
// What: reads AppKit into ProjectFocusFacts for set_view focus=true's check and get_status's frontmost; which project a
// window shows (a project's own window, or the main window while it shows the editor). Reads only: it never moves a
// window or activates anything.
// Not: what is reported (AIProjectFocusReport, pure); bringing a window forward (AIProjectFocus).

@MainActor
enum ProjectFront {
    /// `target`: the project set_view focus=true brings forward (nil for get_status).
    static func facts(target: VideoEditProject?) -> ProjectFocusFacts {
        let targetWindow = target.flatMap { OpenProjects.shared.window(of: $0) }
        let key = NSApp.keyWindow.map(owner)
        return ProjectFocusFacts(
            skycutActive: NSApp.isActive,
            skycutHidden: NSApp.isHidden,
            frontmostApp: NSWorkspace.shared.frontmostApplication?.localizedName,
            key: key.map(describe),
            keyIsTarget: key != nil && key === targetWindow,
            target: targetWindow.map(describe),
            front: frontProjectWindow().map(describe)
        )
    }

    /// The project a window shows: a project's own window, or the main window while it shows the editor (its other pages
    /// show no project). Project windows are matched first: with the main window closed, AIEditorPresenter.mainWindow()
    /// falls back to another window.
    static func project(showing window: NSWindow) -> VideoEditProject? {
        let registry = OpenProjects.shared
        if let own = registry.others.first(where: { registry.window(of: $0) === window }) { return own }
        guard window === AIEditorPresenter.mainWindow(), MainWindowState.shared.section == .videoEdit else { return nil }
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
