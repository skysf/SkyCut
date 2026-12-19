import Foundation

// MARK: - What SkyCut shows about the Neural Engine (Neural Engine plan sections 6.2, 8.2 and 8.3)
//
// What it covers: one value for the Settings row, the toolbar pill and its popover: SkyCut's own state (normal, slow, stuck,
// unknown), since when, what SkyCut can't do meanwhile and its longest wait; apart from it, what macOS's compile service is
// doing (not read yet, not running, unreadable, idle, busy for how long); the restart's progress and outcome; and whether the
// AI asked for a restart. SkyCut's delay and macOS's activity stay apart (plan 6.2).
// What it doesn't: measuring (NeuralEngineMonitor makes this value from NeuralEngineState) or restarting anything
// (NeuralEngineRestart), the words (NeuralEngineWords), the views, the AI's JSON (NeuralEngineStatusJSON). The Settings row,
// the pill, get_status and get_settings all read the one value the monitor publishes (plan 8.2); the pictures
// (scripts/render-neural-engine.sh) pass sample values.

struct NeuralEngineStatusReport: Equatable, Sendable {
    /// SkyCut's own state: nothing of SkyCut's late; an attempt late under 10 minutes; late 10 minutes or more with the service
    /// proven busy; late as long, without that proof.
    enum State: String, Sendable {
        case normal, slow, stuck, unknown
    }

    /// What SkyCut can't do while its Neural Engine work waits (plan section 5).
    enum Ability: String, CaseIterable, Sendable {
        case pictureRecognition = "picture_recognition"
        case soundLabels = "sound_labels"
        case voices
    }

    /// macOS's compile service, read apart from SkyCut's waits (plan 6.1). Only that service: its absence says nothing about the
    /// rest of the Neural Engine's work.
    enum Service: Equatable, Sendable {
        /// Nothing to say yet: busy or idle needs two readings, a few seconds apart while it shows.
        case notRead
        case notRunning
        /// Running, but its activity can't be read.
        case unreadable
        case idle
        /// Busy in its latest reading, and for this long without an idle one (0: seen over a few seconds only, or under a minute).
        case busy(minutes: Int)

        var isRunning: Bool {
            switch self {
            case .unreadable, .idle, .busy: return true
            case .notRead, .notRunning: return false
            }
        }
    }

    /// The restart, only ever started by the person's click (plan 8.1).
    enum Restart: Equatable, Sendable {
        case none
        /// From the click to its outcome: the service is looked up, macOS asks for the password (or doesn't), the root script runs, and
        /// the stop has its few seconds. SkyCut isn't told when macOS's dialog comes up or goes, so no words say that it is up.
        case inProgress
        /// The service ended; `checking` until SkyCut's next Neural Engine work succeeds.
        case stopped(checking: Bool)
        /// The stop was sent, but the service hasn't ended yet.
        case stillEnding
        case cancelled
        /// SkyCut can't say whether it was stopped: the stop was sent, or the script came back with an error that doesn't say, and the
        /// service can't be looked up; or any error, and the service is gone.
        case cannotTell
        /// Nothing was stopped: the service had already ended or been replaced (and is seen to be gone).
        case targetGone
        /// Nothing was stopped: what would have been stopped couldn't be confirmed as the service.
        case notVerified
        case failed
    }

    var state: State = .normal
    /// When SkyCut's longest wait began: that attempt's start, not when an ability became unavailable.
    var since: Date?
    /// The abilities with a late attempt; each may have waited less than `longestWait`, so the words never give them its length.
    var unavailable: [Ability] = []
    /// SkyCut's longest wait, in seconds.
    var longestWait: Double = 0
    var service: Service = .notRead
    var restart: Restart = .none
    /// The AI asked the person to restart it (set_settings restart_neural_engine=true: plan 8.2).
    var requestedByAI = false
    /// Whether the latest reading found the service running (nil: never read), and when it was taken.
    var serviceRunning: Bool?
    var readAt: Date?
    /// When the restart's state last changed, and what macOS said (only for the log and get_status's `restart.detail`, never
    /// shown to the person: plan 8.1).
    var restartAt: Date?
    var restartDetail: String?
    /// The abilities that had waited for a service since stopped or replaced and haven't worked since: not said to work before they
    /// do, however long that takes.
    var unproven: [Ability] = []
    /// Whether this Mac has a Neural Engine at all (nil until read once, off the main actor); not a health measure.
    var available: Bool?
    /// SkyCut has no room left to try its Neural Engine work again until it is reopened: every slot is held by work that
    /// never returned (plan 8.1).
    var noSlotLeft = false

    /// The toolbar pill: only while stuck, or once the AI asked (plan 8.3).
    var showsPill: Bool { state == .stuck || requestedByAI }

    /// Restart… is offered while the latest reading found the service running, even before its busy verdict (which needs a second
    /// one); the sample reports of the pictures say it through `service` alone.
    var canRestart: Bool { serviceRunning ?? service.isRunning }

    /// The person has clicked and it isn't over: the request is in progress, or the stop was sent and the service hasn't ended yet.
    var restartUnderway: Bool { restart == .inProgress || restart == .stillEnding }
}
