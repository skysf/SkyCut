import Darwin
import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// Which processes the launch sweep ends (docs/bugfixes/2026-12-05-ffmpeg-outlives-skycut.md;
// docs/architecture/blocking-media-reads.md "ffmpeg never outlives SkyCut"), as pure decisions over made-up process records
// (nothing on this Mac is listed or signalled here):
// - an orphaned ffmpeg of its own bundle is ended by any identity, without reading anything;
// - the release and the beta also end an orphaned ffmpeg of another SkyCut bundle; a test identity never does;
// - never: a live parent, another user, this process, an ffmpeg outside an app bundle's Helpers (Homebrew's, vendor/), the
//   app's own executable, another app's bundle; unsure ones (unreadable executable, unreadable Info.plist, a folder macOS may
//   ask about) are left running with their reason;
// - right before a signal, only the very process chosen (same start time, executable, user, parent still launchd);
// - Info.plists are read only in the Applications and temporary folders, and only a com.srtflow.… identity is SkyCut;
// - the release and the beta sweep every SkyCut bundle, any other identity only its own, a bare executable nothing.
// The fixture bundles are made by OrphanSweepChecks.makeFixtures in the check's own folder (`orphans`).
enum OrphanSelectionChecks {
    static func run(fixtures: URL, require: (Bool, String) -> Void) {
        decisions(require: require)
        recheck(require: require)
        places(fixtures: fixtures, require: require)
        scopes(fixtures: fixtures, require: require)
    }

    private static let user = getuid()
    private static let own = "/private/var/folders/xy/T/Check/Own.app"
    private static func record(_ executable: String?, pid: pid_t = 4242, parent: pid_t = 1, user: uid_t = user,
                               started: UInt64 = 1_000, name: String = "ffmpeg") -> ProcessRecord {
        ProcessRecord(pid: pid, parent: parent, user: user, started: started, executable: executable, name: name)
    }

    private static func decisions(require: (Bool, String) -> Void) {
        let test = OrphanedFFmpeg.Scope(ownBundle: own, everySkyCut: false, user: user, ownPID: 777)
        let release = OrphanedFFmpeg.Scope(ownBundle: own, everySkyCut: true, user: user, ownPID: 777)
        var asked: [String] = []
        let identities: [String: OrphanedFFmpeg.Identity] = [
            "/Applications/SkyCut Beta.app": .skyCut, "/Applications/Other.app": .other,
            "/Applications/Locked.app": .unreadable("its app's Info.plist can't be read"),
        ]
        func decide(_ record: ProcessRecord, _ scope: OrphanedFFmpeg.Scope) -> OrphanedFFmpeg.Decision? {
            OrphanedFFmpeg.decide(record, scope: scope) { asked.append($0); return identities[$0] ?? .other }
        }
        let mine = record(own + "/Contents/Helpers/ffmpeg")
        for scope in [test, release] {
            require(decide(mine, scope) == .end(mine, bundle: own), "an orphaned ffmpeg of its own bundle is ended (\(scope.everySkyCut))")
        }
        require(asked.isEmpty, "its own bundle is known without reading its Info.plist: \(asked)")
        let beta = record("/Applications/SkyCut Beta.app/Contents/Helpers/ffmpeg")
        require(decide(beta, release) == .end(beta, bundle: "/Applications/SkyCut Beta.app"),
                "the release and the beta end an orphaned ffmpeg of another SkyCut bundle")
        asked = []
        require(decide(beta, test) == nil && asked.isEmpty,
                "a test identity never ends another bundle's ffmpeg, and reads nothing to decide that")
        let never: [(ProcessRecord, String)] = [
            (record(mine.executable, parent: 555), "an ffmpeg whose SkyCut is alive"),
            (record(mine.executable, user: user + 1), "another user's process"),
            (record(mine.executable, pid: 777), "this process"),
            (record(mine.executable, pid: 1), "launchd"),
            (record("/opt/homebrew/Cellar/ffmpeg/9.0.2_1/bin/ffmpeg"), "Homebrew's ffmpeg"),
            (record("/Users/someone/SkyCut/vendor/ffmpeg"), "the repository's vendor/ffmpeg"),
            (record(own + "/Contents/MacOS/SrtFlow", name: "SrtFlow"), "the app itself"),
            (record(own + "/Contents/Helpers/ffmpeg2"), "another helper"),
            (record("/Applications/Other.app/Contents/Helpers/ffmpeg"), "another app's bundled ffmpeg"),
            (record("/Contents/Helpers/ffmpeg"), "a helper outside any bundle"),
            (record("/somewhere/.app/Contents/Helpers/ffmpeg"), "a folder named only .app"),
            (record("Relative.app/Contents/Helpers/ffmpeg"), "a relative path"),
            (record(nil, name: "SrtFlow"), "an unreadable process that is not ffmpeg"),
        ]
        for (candidate, what) in never {
            require(decide(candidate, release) == nil && decide(candidate, test) == nil, "the sweep never touches \(what)")
        }
        let deleted = record(nil)
        guard case .leave(_, let why)? = decide(deleted, release), case .leave? = decide(deleted, test) else {
            return require(false, "an orphaned ffmpeg whose executable can't be read is left running and logged")
        }
        require(why.contains("can't be read"), "…with its reason: \(why)")
        let locked = record("/Applications/Locked.app/Contents/Helpers/ffmpeg")
        require(decide(locked, release) == .leave(locked, reason: "its app's Info.plist can't be read"),
                "an orphaned ffmpeg whose app can't be read is left running, with the reason")
        let several = OrphanedFFmpeg.decide([mine, beta, record(mine.executable, parent: 9)], scope: release) { identities[$0] ?? .other }
        require(several == [.end(mine, bundle: own), .end(beta, bundle: "/Applications/SkyCut Beta.app")],
                "unrelated processes give no decision at all")
    }

    private static func recheck(require: (Bool, String) -> Void) {
        let chosen = record(own + "/Contents/Helpers/ffmpeg")
        require(OrphanedFFmpeg.isSame(chosen, as: chosen), "the chosen process read again is the same one")
        let others: [(ProcessRecord?, String)] = [
            (nil, "gone"),
            (record(chosen.executable, started: 1_001), "the pid given to a new process (another start time)"),
            (record("/Applications/Other.app/Contents/Helpers/ffmpeg"), "another executable"),
            (record(chosen.executable, parent: 400), "a parent again (reused by a child of a running app)"),
            (record(chosen.executable, user: user + 1), "another user"),
        ]
        for (now, what) in others {
            require(!OrphanedFFmpeg.isSame(now, as: chosen), "no signal once it is \(what)")
        }
        require(!OrphanedFFmpeg.isSame(record(nil), as: record(nil)), "a process without a readable executable is never signalled")
    }

    private static func places(fixtures: URL, require: (Bool, String) -> Void) {
        let home = "/Users/someone"
        for path in ["/Applications/SkyCut.app", "/Applications/Utilities/SkyCut.app", home + "/Applications/SkyCut.app",
                     "/private/var/folders/ab/cd/T/run/SkyCut.app", "/private/tmp/run/SkyCut.app"] {
            require(OrphanedFFmpeg.readsWithoutAsking(path, home: home), "an Info.plist is read in \(path)")
        }
        for path in [home + "/Downloads/SkyCut.app", home + "/Desktop/SkyCut.app", home + "/Documents/SkyCut.app",
                     home + "/.Trash/SkyCut.app 07-50-07-442.app", "/Volumes/SkyCut/SkyCut.app", "/tmp/run/SkyCut.app",
                     "/Applications/../Users/someone/Downloads/SkyCut.app", home + "/Library/Mobile Documents/SkyCut.app"] {
            require(!OrphanedFFmpeg.readsWithoutAsking(path, home: home), "nothing is read in \(path) (macOS may ask)")
            guard case .unreadable = OrphanedFFmpeg.identity(ofBundle: path, home: home) else {
                return require(false, "a bundle in \(path) is unsure, not read")
            }
        }
        for (id, skyCut) in [("com.srtflow.SrtFlow", true), ("com.srtflow.SrtFlow.beta", true), ("com.srtflow.SrtFlowDev", true),
                             ("com.srtflow.e2e42.skystudiosmoke", true), ("com.srtflow.srtflow", true),
                             ("com.example.ffmpegapp", false), ("com.srtflowx.app", false), ("org.ffmpeg", false)] {
            require(OrphanedFFmpeg.isSkyCutIdentifier(id) == skyCut, "\(id) is\(skyCut ? "" : " not") a SkyCut identity")
        }
        let real = MCPBridge.realHomeDirectory()
        let folder = resolved(fixtures)
        require(OrphanedFFmpeg.identity(ofBundle: folder + "/Peer.app", home: real) == .skyCut, "a SkyCut test bundle reads as SkyCut")
        require(OrphanedFFmpeg.identity(ofBundle: folder + "/Other.app", home: real) == .other, "another app's bundle reads as other")
        guard case .unreadable = OrphanedFFmpeg.identity(ofBundle: folder + "/Empty.app", home: real) else {
            return require(false, "a bundle without an Info.plist is unsure")
        }
    }

    private static func scopes(fixtures: URL, require: (Bool, String) -> Void) {
        let peer = fixtures.appendingPathComponent("Peer.app")
        for (identifier, every) in [("com.srtflow.SrtFlow", true), ("com.srtflow.SrtFlow.beta", true),
                                    ("com.srtflow.SrtFlow.orphanpeercheck", false), ("com.srtflow.SrtFlowDev", false),
                                    ("com.srtflow.e2e42.skystudiosmoke", false), ("COM.SRTFLOW.SRTFLOW", false)] {
            guard let scope = OrphanedFFmpeg.Scope.of(bundle: peer.path, identifier: identifier) else {
                return require(false, "an app bundle named \(identifier) has a scope")
            }
            require(scope.everySkyCut == every && scope.ownBundle == resolved(peer) && scope.user == getuid() && scope.ownPID == getpid(),
                    "\(identifier) sweeps \(every ? "every SkyCut bundle" : "only its own bundle"), its bundle named as the kernel resolves it")
        }
        let check = OrphanedFFmpeg.Scope.current()
        require(check?.everySkyCut == false && check?.ownBundle == resolved(Bundle.main.bundleURL),
                "this check app (a test identity) sweeps only its own bundle")
        require(OrphanedFFmpeg.Scope.of(bundle: fixtures.appendingPathComponent("bin").path, identifier: "com.srtflow.SrtFlow") == nil,
                "a process that is not an app bundle sweeps nothing")
    }

    static func resolved(_ url: URL) -> String {
        guard let real = realpath(url.path, nil) else { return url.path }
        defer { free(real) }
        return String(cString: real)
    }
}
