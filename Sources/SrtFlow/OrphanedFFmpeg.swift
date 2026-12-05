import Darwin
import Foundation
import SrtFlowCore

// MARK: - Which processes the launch sweep ends: ffmpeg that a SkyCut which is gone left running (pure)
//
// What it does: given processes (ProcessTable, or the checks' own list), picks the ones to end: an ffmpeg whose executable is
// the bundled `Contents/Helpers/ffmpeg` of a SkyCut app bundle and whose parent is launchd (pid 1: the SkyCut that started it
// is gone), run by this user. Which bundles count depends on who sweeps (`Scope`):
// - the release and the beta (AppDataFolder.releaseIdentities): any SkyCut bundle, i.e. one whose Info.plist names a
//   com.srtflow.… identity (release, beta or a test identity; docs/architecture/product-name.md);
// - any other identity (check, render, smoke, E2E apps; SrtFlowDev): only its own bundle. Test apps launch on this Mac and on
//   CI and run the real sweep against the real process table, so a test app never ends an ffmpeg some other app started (an
//   orphan of the user's SkyCut, another run's); only a leftover of an earlier launch of its very own bundle, which is the
//   test run's own (as scripts/test-app-cleanup.sh's stop_test_app stops the processes of its bundle's path).
// Never: an ffmpeg whose parent is alive (a running SkyCut, Beta or test app), an ffmpeg outside an app bundle's Helpers
// (Homebrew's, the repository's vendor/ffmpeg the checks use), any other program, another user's process, this process.
// Unsure (left running and logged, never guessed): an orphaned ffmpeg whose executable can't be read (its app deleted or
// replaced by an update), a bundle whose Info.plist can't be read, or a bundle in a folder macOS may ask permission for
// (Desktop, Documents, Downloads, the Trash, other volumes…): the sweep reads Info.plists only in the Applications folders and
// the temporary folders, so the launch never asks the person anything.
// What it doesn't: read the process table (ProcessTable), signal (OrphanedFFmpegSweep), stop SkyCut's own ffmpeg at Quit
// (FFmpegQuitStop).
// Rules: docs/architecture/blocking-media-reads.md "ffmpeg never outlives SkyCut".

enum OrphanedFFmpeg {
    /// Where a SkyCut app bundle keeps its ffmpeg (scripts/build-app.sh).
    static let helperPath = "/Contents/Helpers/ffmpeg"

    /// Who sweeps.
    struct Scope: Equatable, Sendable {
        /// The running app's bundle, as the kernel resolves it (realpath: `/private/tmp/…`).
        let ownBundle: String
        /// The release and the beta end orphans of every SkyCut bundle; any other identity only those of its own bundle.
        let everySkyCut: Bool
        let user: uid_t
        let ownPID: pid_t

        /// This app's scope; nil when it is not an app bundle (`swift run`, check binaries): those sweep nothing.
        static func current() -> Scope? {
            of(bundle: Bundle.main.bundlePath, identifier: Bundle.main.bundleIdentifier)
        }

        /// The scope of the app at `bundle` named `identifier` (the checks try the release's and the beta's identifiers).
        static func of(bundle: String, identifier: String?) -> Scope? {
            guard URL(fileURLWithPath: bundle).pathExtension == "app", let resolved = realpath(bundle, nil) else { return nil }
            defer { free(resolved) }
            return Scope(ownBundle: String(cString: resolved),
                         everySkyCut: AppDataFolder.releaseIdentities.contains(identifier ?? ""),
                         user: getuid(), ownPID: getpid())
        }
    }

    /// What a bundle is, from its Info.plist.
    enum Identity: Equatable, Sendable {
        case skyCut
        case other
        case unreadable(String)
    }

    enum Decision: Equatable, Sendable {
        /// End it: an orphaned ffmpeg of this SkyCut bundle.
        case end(ProcessRecord, bundle: String)
        /// Leave it running, and say why: an orphaned ffmpeg this sweep could not place safely.
        case leave(ProcessRecord, reason: String)
    }

    /// The processes to end and the unsure ones to log; anything unrelated gives no decision at all.
    static func decide(_ records: [ProcessRecord], scope: Scope, identity: (String) -> Identity) -> [Decision] {
        records.compactMap { decide($0, scope: scope, identity: identity) }
    }

    static func decide(_ record: ProcessRecord, scope: Scope, identity: (String) -> Identity) -> Decision? {
        guard record.pid > 1, record.pid != scope.ownPID, record.user == scope.user, record.parent == 1 else { return nil }
        guard let executable = record.executable else {
            return record.name == "ffmpeg"
                ? .leave(record, reason: "its executable can't be read (its app may have been deleted or replaced)") : nil
        }
        guard let bundle = bundle(ofHelper: executable) else { return nil }
        if bundle == scope.ownBundle { return .end(record, bundle: bundle) }
        guard scope.everySkyCut else { return nil }
        switch identity(bundle) {
        case .skyCut: return .end(record, bundle: bundle)
        case .other: return nil
        case .unreadable(let why): return .leave(record, reason: why)
        }
    }

    /// The app bundle whose Helpers ffmpeg `executable` is; nil for anything else.
    static func bundle(ofHelper executable: String) -> String? {
        guard executable.hasSuffix(helperPath) else { return nil }
        let bundle = String(executable.dropLast(helperPath.count))
        guard bundle.hasPrefix("/"), bundle.hasSuffix(".app"), !bundle.hasSuffix("/.app") else { return nil }
        return bundle
    }

    /// `now` (read right before a signal) is still the process that was chosen: same pid, start time, user and executable,
    /// and its parent is still launchd. Anything else (gone, or the pid given to another process) is left alone.
    static func isSame(_ now: ProcessRecord?, as chosen: ProcessRecord) -> Bool {
        guard let now, chosen.executable != nil else { return false }
        return now.pid == chosen.pid && now.started == chosen.started && now.user == chosen.user
            && now.executable == chosen.executable && now.parent == 1
    }

    /// SkyCut's identities: the release, the beta and every test identity are named com.srtflow.… (identity-class names never
    /// change: docs/architecture/product-name.md; test identities: scripts/test-app-cleanup.sh).
    static func isSkyCutIdentifier(_ identifier: String) -> Bool {
        identifier.lowercased().hasPrefix("com.srtflow.")
    }

    /// The bundle's identity from its Info.plist, read only where reading asks macOS for no permission.
    static func identity(ofBundle bundle: String, home: String) -> Identity {
        guard readsWithoutAsking(bundle, home: home) else {
            return .unreadable("its app is in a folder the launch does not read (macOS may ask for permission there)")
        }
        guard let data = FileManager.default.contents(atPath: bundle + "/Contents/Info.plist"),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let identifier = plist["CFBundleIdentifier"] as? String else {
            return .unreadable("its app's Info.plist can't be read")
        }
        return isSkyCutIdentifier(identifier) ? .skyCut : .other
    }

    /// The folders SkyCut copies run from (installed, translocated, staged by checks and smokes), where reading a file never
    /// makes macOS ask the person: the Applications folders and the temporary folders. Paths are as the kernel resolves them.
    static func readsWithoutAsking(_ path: String, home: String) -> Bool {
        let places = ["/Applications/", home + "/Applications/", "/private/var/folders/", "/private/tmp/"]
        return places.contains { path.hasPrefix($0) } && !path.split(separator: "/").contains("..")
    }
}
