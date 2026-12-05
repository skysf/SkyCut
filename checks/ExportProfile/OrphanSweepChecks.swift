import Darwin
import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// The launch sweep on real processes (docs/bugfixes/2026-12-05-ffmpeg-outlives-skycut.md; docs/architecture/
// blocking-media-reads.md "ffmpeg never outlives SkyCut"). Every process here was started by this check: the orphans by a
// shell that starts them in the background and exits at once (launchd becomes their parent), out of a stand-in ffmpeg
// (FakeFFmpeg.c) in this check app's own Contents/Helpers and in made-up bundles. The production sweep runs over the records
// of exactly those processes (ProcessTable.record of each pid), never over a listing of this Mac, so nothing else can be
// signalled. As this check app (a test identity):
// - its own bundle's orphan ends with SIGTERM; one that ignores SIGTERM ends with SIGKILL after the grace;
// - a SkyCut test bundle's orphan, another app's bundled ffmpeg, a loose ffmpeg and a live child are left running.
// With the release's scope (every SkyCut bundle): the SkyCut test bundle's orphan ends; the other three stay.
// A record whose start time no longer matches (its pid handed to a new process) gets no signal: the process stays.
@MainActor enum OrphanSweepChecks {
    static func run(fixtures: URL, require: (Bool, String) -> Void) async {
        let ownHelper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg")
        var spawned: [ProcessRecord] = []
        var child: Process?
        defer {
            child?.terminate()
            end(spawned)
        }
        do {
            let polite = try orphan(ownHelper), stubborn = try orphan(ownHelper, ignoringTerm: true)
            let peer = try orphan(fixtures.appendingPathComponent("Peer.app/Contents/Helpers/ffmpeg"))
            let other = try orphan(fixtures.appendingPathComponent("Other.app/Contents/Helpers/ffmpeg"))
            let loose = try orphan(fixtures.appendingPathComponent("bin/ffmpeg"))
            spawned = [polite, stubborn, peer, other, loose]
            let live = Process()
            live.executableURL = ownHelper
            live.arguments = ["20"]
            try live.run()
            child = live
            guard let liveRecord = ProcessTable.record(live.processIdentifier), let scope = OrphanedFFmpeg.Scope.current() else {
                return require(false, "the live child and this check app's scope are readable")
            }
            let first = await sweep(spawned.compactMap { ProcessTable.record($0.pid) } + [liveRecord], scope: scope)
            require(first[polite.pid] == .endedByTerm && !alive(polite), "a test app's sweep ends its own bundle's orphan with SIGTERM")
            require(first[stubborn.pid] == .killed && !alive(stubborn),
                    "an orphan that ignores SIGTERM ends with SIGKILL after the grace: \(String(describing: first[stubborn.pid]))")
            require(first.count == 2 && [peer, other, loose].allSatisfy(alive) && live.isRunning,
                    "a test app's sweep leaves another SkyCut bundle's orphan, another app's ffmpeg, a loose ffmpeg and a live child: \(first)")

            let release = OrphanedFFmpeg.Scope(ownBundle: scope.ownBundle, everySkyCut: true, user: scope.user, ownPID: scope.ownPID)
            let second = await sweep([peer, other, loose].compactMap { ProcessTable.record($0.pid) } + [liveRecord], scope: release)
            require(second[peer.pid] == .endedByTerm && !alive(peer), "the release's sweep ends another SkyCut bundle's orphan")
            require(second.count == 1 && alive(other) && alive(loose) && live.isRunning,
                    "the release's sweep leaves another app's ffmpeg, a loose ffmpeg and a live child: \(second)")

            let fresh = try orphan(ownHelper)
            spawned.append(fresh)
            let stale = ProcessRecord(pid: fresh.pid, parent: 1, user: fresh.user, started: fresh.started + 1,
                                      executable: fresh.executable, name: fresh.name)
            let reused = await withCheckedContinuation { continuation in
                OrphanedFFmpegSweep.end([.end(stale, bundle: scope.ownBundle)], grace: 0.3, reread: ProcessTable.record,
                                        signal: { Darwin.kill($0, $1) }, on: .global()) { continuation.resume(returning: $0) }
            }
            require(reused.map(\.1) == [.notSignalled] && alive(fresh),
                    "a pid that now names another process (another start time) gets no signal")
        } catch {
            require(false, "the orphan sweep check's processes are started: \(error.localizedDescription)")
        }
    }

    /// The made-up bundles in the check's own folder, each with a copy of this check app's stand-in ffmpeg: a SkyCut test
    /// identity, another app, one without an Info.plist, and a loose ffmpeg outside any bundle. None is ever started as an app.
    static func makeFixtures(at fixtures: URL) throws {
        let stand = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg")
        let manager = FileManager.default
        for (name, identifier) in [("Peer.app", "com.srtflow.SrtFlow.orphanpeercheck"), ("Other.app", "com.example.ffmpegapp"),
                                   ("Empty.app", nil)] {
            let helpers = fixtures.appendingPathComponent("\(name)/Contents/Helpers", isDirectory: true)
            try manager.createDirectory(at: helpers, withIntermediateDirectories: true)
            try manager.copyItem(at: stand, to: helpers.appendingPathComponent("ffmpeg"))
            guard let identifier else { continue }
            let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": identifier], format: .xml, options: 0)
            try plist.write(to: fixtures.appendingPathComponent("\(name)/Contents/Info.plist"))
        }
        let bin = fixtures.appendingPathComponent("bin", isDirectory: true)
        try manager.createDirectory(at: bin, withIntermediateDirectories: true)
        try manager.copyItem(at: stand, to: bin.appendingPathComponent("ffmpeg"))
    }

    /// The production sweep over `records` (only processes this check started), with a short grace.
    private static func sweep(_ records: [ProcessRecord], scope: OrphanedFFmpeg.Scope) async -> [pid_t: OrphanedFFmpegSweep.Outcome] {
        let home = MCPBridge.realHomeDirectory()
        let outcomes = await withCheckedContinuation { continuation in
            OrphanedFFmpegSweep.sweep(records, scope: scope, identity: { OrphanedFFmpeg.identity(ofBundle: $0, home: home) },
                                      grace: 0.3) { continuation.resume(returning: $0) }
        }
        var byPID: [pid_t: OrphanedFFmpegSweep.Outcome] = [:]
        for (decision, outcome) in outcomes {
            switch decision {
            case .end(let record, _), .leave(let record, _): byPID[record.pid] = outcome
            }
        }
        return byPID
    }

    /// Starts `executable` (the stand-in) in the background of a shell that exits at once: launchd becomes its parent.
    /// `ignoringTerm`: the subshell ignores SIGTERM before it execs, so the stand-in ignores it from its first instruction
    /// (an ffmpeg stuck in its filter graph); it is ready once its executable is the stand-in.
    private static func orphan(_ executable: URL, ignoringTerm: Bool = false) throws -> ProcessRecord {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        let ignore = ignoringTerm ? "trap '' TERM; " : ""
        shell.arguments = ["-c", "( \(ignore)exec \"$0\" 20 ) </dev/null >/dev/null 2>&1 & echo $!", executable.path]
        let output = Pipe()
        shell.standardOutput = output
        shell.standardInput = FileHandle.nullDevice
        try shell.run()
        let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        shell.waitUntilExit()
        let path = OrphanSelectionChecks.resolved(executable)
        guard let pid = pid_t(printed.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw CocoaError(.executableLoad, userInfo: [NSLocalizedDescriptionKey: "no pid from the shell: \(printed)"])
        }
        let deadline = Date(timeIntervalSinceNow: 5)
        while Date() < deadline {
            if let found = ProcessTable.record(pid), found.parent == 1, found.executable == path { return found }
            usleep(10_000)
        }
        throw CocoaError(.executableLoad, userInfo: [NSLocalizedDescriptionKey: "\(path) (\(pid)) never had launchd as its parent"])
    }

    private static func alive(_ record: ProcessRecord) -> Bool {
        OrphanedFFmpeg.isSame(ProcessTable.record(record.pid), as: record)
    }

    /// Ends whatever this check started and is still running, each only while it is still that process.
    private static func end(_ records: [ProcessRecord]) {
        for record in records where alive(record) { _ = Darwin.kill(record.pid, SIGKILL) }
    }
}
