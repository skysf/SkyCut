import AppKit
import Foundation
@testable import SrtFlow

// Full-App integration checks for the project, AI call and recoverable web-motion cache.
// The fixture is an isolated bundle with synthetic HTML, never the installed app or a user's project.
// One process per group, each with its own 360 s (scripts/check-motion-placement.sh). GitHub's runners take three to six times an M1's
// time, the slowest half as much again: keep a group under 40 s on an M1, and put new checks where there is room, or in a new group.
private enum MotionCheckGroup: String {
    case core, cache, official, formats, cleanup, again, shots
    case shotsWhole = "shots-whole", shotsRepair = "shots-repair"
}

@main enum MotionPlacementChecks {
    @MainActor static func main() async {
        KeychainNative.lockForChecks()   // first: the real keychain is unreachable from this process (checks/keychain-unreachable-from-checks.sh)
        setbuf(stdout, nil)
        guard CommandLine.arguments.count == 2, let group = MotionCheckGroup(rawValue: CommandLine.arguments[1]) else {
            fputs("Usage: MotionPlacementCheck <core|cache|official|formats|cleanup|again|shots|shots-whole|shots-repair>\n", stderr)
            exit(2)
        }
        print("motion checks \(group.rawValue): isolated setup")
        let domain = Bundle.main.bundleIdentifier ?? ""
        guard domain.hasPrefix("com.srtflow.SrtFlow.motionplacementcheck.") else {
            fatalError("Motion placement checks require their isolated test bundle")
        }
        UserDefaults.standard.removePersistentDomain(forName: domain)
        _ = NSApplication.shared
        do {
            let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SRTFLOW_MOTION_PLACEMENT_DIR"]!)
            switch group {
            case .core: try await runCoreChecks(root)
            case .cache: try await runCacheChecks(root)
            case .official: try await runMotionOfficialChecks(root)
            case .formats: try await runMotionFormatChecks(root)
            case .cleanup: try await runMotionCleanupChecks(root, renderingAgain: false)
            case .again: try await runMotionCleanupChecks(root, renderingAgain: true)
            case .shots: try await runMotionShotChecks(root)
            case .shotsWhole: try await withMotionShotFixture(root, runMotionShotWholeChecks)
            case .shotsRepair: try await withMotionShotFixture(root, runMotionShotRepairChecks)
            }
        } catch {
            motionRequire(false, "motion placement \(group.rawValue) checks stopped: \(error)")
        }
        motionRequire(AIJobs.shared.running.filter { $0.kind == .motion }.isEmpty, "no motion job is left running")
        motionRequire(AIKeepAwake.shared.holders == 0, "motion jobs returned every keep-awake lease")
        UserDefaults.standard.removePersistentDomain(forName: domain)
        if MotionCheckLog.failures > 0 {
            print("FAIL: \(MotionCheckLog.failures) of \(MotionCheckLog.assertions) motion placement \(group.rawValue) checks")
            exit(1)
        }
        print("PASS: \(MotionCheckLog.assertions) motion placement \(group.rawValue) checks: real helper, timeline and AI calls; no page question "
              + "in either mode, one-step undo, immutable cache keys, template reuse, failure atomicity and automatic recovery")
        exit(0)
    }

    @MainActor private static func runCoreChecks(_ root: URL) async throws {
        print("motion checks: fingerprints")
        try runMotionFingerprintChecks()
        print("motion checks: project fixture")
        let fixture = try MotionFixture(root: root)
        defer { _ = OpenProjects.shared.close(fixture.project) }
        print("motion checks: placement and editing")
        try await runMotionActionChecks(fixture)
        print("motion checks: new pages render without a question in both permission modes")
        try await runMotionApprovalChecks(fixture)
        print("motion checks: duration and frame-rate bounds")
        try await runMotionDurationBoundsChecks(fixture)
        print("motion checks: failure and recovery")
        try await runMotionFailureRecoveryChecks(fixture)
        print("motion checks: recovery asks the drive off the main thread")
        try await runMotionRecoveryOffMainChecks(fixture)
    }

    /// The movies on disk and what holds on to them: each part makes a project of its own.
    @MainActor private static func runCacheChecks(_ root: URL) async throws {
        print("motion checks: cache commits")
        try await runMotionCacheCommitChecks(root)
        print("motion checks: a movie and its receipt as a pair")
        try await runMotionReceiptPairChecks(root)
        print("motion checks: a pair against legacy receipts, Save As and other writers")
        try await runMotionReceiptRaceChecks(root)
        print("motion checks: saved versions")
        try await runMotionVersionChecks(root)
        print("motion checks: editor drafts, add and drop")
        try await runMotionEditorChecks(root)
    }
}

@MainActor enum MotionCheckLog {
    static var assertions = 0
    static var failures = 0
}

@MainActor func motionRequire(_ condition: Bool, _ message: String) {
    MotionCheckLog.assertions += 1
    if !condition { MotionCheckLog.failures += 1; print("FAIL: \(message)") }
}
