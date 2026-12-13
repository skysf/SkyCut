import Foundation
import Observation

// MARK: - An open project's motion files in three words: cleaned up, rendering again, something failed
//
// Owns: the small state behind the bar over the preview (`WebMotionFilesBar`) and the AI's restore job, one per open project. It changes
// only when one of the three does, so nothing is drawn again while a movie renders.
// Does not own: finding out and rendering (WebMotionRecovery), deleting (WebMotionCleanup), whether an export may start
// (WebMotionReadiness asks the drive, never this).
// Long-term rules: docs/architecture/web-motion-renderer.md, section 17.

@MainActor @Observable
final class WebMotionFilesStatus {
    /// Movies cleaned up on purpose that the timeline still uses, each counted once, and about what rendering them takes.
    struct Cleaned: Equatable, Sendable {
        var movies: Int
        var seconds: Double
        var bytes: Int64
        /// No motion of the timeline has its picture.
        var isEveryMotion: Bool
    }

    /// «Render Again» at work.
    struct Run: Equatable, Sendable {
        var done: Int
        var total: Int
        var secondsLeft: Double
    }

    /// What the last run could not render; the others are done.
    struct Failure: Equatable, Sendable {
        var movies: Int
        var reason: String
    }

    private(set) var cleaned: Cleaned?
    private(set) var run: Run?
    private(set) var failure: Failure?

    /// The bar is there. Stored, so that the editor around it is drawn again only when the bar comes or goes.
    private(set) var isShown = false
    /// The timeline has web motions: there is something to clean up. Asked by the project menu instead of the timeline itself, which changes
    /// with every edit.
    private(set) var hasMotions = false

    /// One per open project (short id); forgotten when the project closes.
    @ObservationIgnored private static var all: [String: WebMotionFilesStatus] = [:]

    static func of(_ project: VideoEditProject) -> WebMotionFilesStatus {
        if let status = all[project.shortID] { return status }
        let status = WebMotionFilesStatus()
        all[project.shortID] = status
        return status
    }

    static func forget(_ project: VideoEditProject) { all[project.shortID] = nil }

    func show(cleaned value: Cleaned?) { set(\.cleaned, value) }
    func show(run value: Run?) { set(\.run, value) }
    func show(failure value: Failure?) { set(\.failure, value) }

    private func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<WebMotionFilesStatus, Value>, _ value: Value) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
        let shown = cleaned != nil || run != nil || failure != nil
        if isShown != shown { isShown = shown }
    }

    func show(hasMotions value: Bool) {
        if hasMotions != value { hasMotions = value }
        guard !value else { return }
        show(cleaned: nil)
        show(run: nil)
        show(failure: nil)
    }
}
