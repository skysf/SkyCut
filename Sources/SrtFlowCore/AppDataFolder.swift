import Foundation

// MARK: - Where SkyCut keeps its data on this Mac, for whichever app runs SkyCut's code
//
// What it does: the one rule for every folder SkyCut keeps under ~/Library/Application Support and ~/Library/Caches
// (docs/architecture/product-name.md §3; case docs/bugfixes/2026-12-03-test-apps-used-the-users-data.md). Only the release
// (`com.srtflow.SrtFlow`) and the beta (`com.srtflow.SrtFlow.beta`) use the user's folders, under the names the release
// always used (`SrtFlow/Recipes`, `SrtFlow/StillClips`…; the two share them on purpose, MCP plan item 41). Every other app
// that runs SkyCut's code (check, render, smoke and measurement apps, SrtFlowDev, the E2E apps) keeps the same names under
// `Application Support/<its bundle id>/` and `Caches/<its bundle id>/`, which its launcher deletes when it ends
// (`remove_test_app`); a process without a usable bundle id (`swift run`, check binaries, the benches) keeps them in a
// scratch folder of its own in its temporary directory. An allowlist of two, not a list of test identities: a harness that
// forgets an environment variable still never reaches the user's data.
// Also each app's own folder (`own`, `Application Support/<bundle id>`: the screen-recording journal, the paid receipts),
// which a process without a bundle id no longer borrows from the release.
// When macOS gives no Application Support or Caches folder, the release and the beta do exactly what each store did before
// AppDataFolder (`Store.withoutSystemFolder`); any other app falls back to its scratch folder.
// What it doesn't: the overrides a store keeps for checks (SRTFLOW_VERSIONS_ROOT, SRTFLOW_VOICES_DIR,
// OptimizedMediaStore.rootOverride); making or emptying folders (each store); the AI channel's socket (MCPBridge).

public enum AppDataFolder {
    /// The release and the beta: the only apps whose stores are the user's.
    public static let releaseIdentities: Set<String> = ["com.srtflow.SrtFlow", "com.srtflow.SrtFlow.beta"]

    public enum Domain: Sendable {
        case applicationSupport, caches
    }

    /// Every store SkyCut keeps under Application Support or Caches, by the path the release has always used there
    /// (identity-class names that never change: docs/architecture/product-name.md). A new store gets a case here.
    public enum Store: String, CaseIterable, Sendable {
        /// The user's own editing styles.
        case recipes = "SrtFlow/Recipes"
        /// This Mac's copies of Sky Studio's styles and craft cards.
        case skyStudioContent = "SrtFlow/SkyStudioContent"
        /// Saved project versions around AI rounds.
        case versions = "SrtFlow/Versions"
        /// The updater's downloads and staged copy.
        case updates = "SrtFlow/Updates"
        /// Downloaded music and sound effects (projects use these files).
        case audioLibrary = "SrtFlow/AudioLibrary"
        /// The local voice model (about 333 MB).
        case kokoroVoices = "SrtFlow/Voices/Kokoro-82M-CoreML"
        case stillClips = "SrtFlow/StillClips"
        case alphaSources = "SrtFlow/AlphaSources"
        case optimizedMedia = "SrtFlow/OptimizedMedia"
        case transcripts = "SrtFlow/Transcripts"
        /// Each media file's content hash, remembered by its path and file identity (the edit receipt's word index keys).
        case contentHashes = "SrtFlow/ContentHashes"
        /// The preview's plain black and white base movies.
        case previewBases = "SrtFlowPreview"

        public var domain: Domain {
            switch self {
            case .recipes, .skyStudioContent, .versions, .updates, .audioLibrary, .kokoroVoices: return .applicationSupport
            case .stillClips, .alphaSources, .optimizedMedia, .transcripts, .contentHashes, .previewBases: return .caches
            }
        }

        /// What the store did before AppDataFolder (99fd007e) when macOS gave no folder for its domain: the release and the
        /// beta still do exactly that.
        public var withoutSystemFolder: WithoutSystemFolder {
            switch self {
            case .stillClips, .optimizedMedia: return .temporaryDirectory
            case .alphaSources: return .noFolder
            case .updates: return .homeLibrary
            case .recipes, .skyStudioContent, .versions, .audioLibrary, .kokoroVoices, .transcripts, .contentHashes, .previewBases: return .stops
            }
        }
    }

    /// See `Store.withoutSystemFolder`. The journal and both receipt stores stopped too.
    public enum WithoutSystemFolder: Sendable {
        /// Indexed macOS's empty answer (`urls(for:in:)[0]`) and stopped.
        case stops
        /// Used the temporary directory instead.
        case temporaryDirectory
        /// Had no folder: the store went without (AlphaSources made no copy).
        case noFolder
        /// Used `Library/Application Support` in the home folder.
        case homeLibrary
    }

    /// What a place is worked out from.
    public struct Bases: Equatable, Sendable {
        /// macOS's Application Support and Caches folders; nil when it gives none.
        public var applicationSupport: URL?
        public var caches: URL?
        /// The home folder and the temporary directory, where some of the release's stores went without a system folder.
        public var home: URL
        public var temporary: URL
        /// This process's own folder in the temporary directory: everything of a process without a usable bundle id, and a
        /// test app's stores when macOS gives no folder (never a folder the release uses).
        public var scratch: URL

        public init(applicationSupport: URL?, caches: URL?, home: URL, temporary: URL, scratch: URL) {
            (self.applicationSupport, self.caches, self.home, self.temporary, self.scratch) =
                (applicationSupport, caches, home, temporary, scratch)
        }

        /// This process's.
        public static var thisProcess: Bases {
            let manager = FileManager.default
            return Bases(applicationSupport: manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
                         caches: manager.urls(for: .cachesDirectory, in: .userDomainMask).first,
                         home: manager.homeDirectoryForCurrentUser, temporary: manager.temporaryDirectory,
                         scratch: manager.temporaryDirectory.appendingPathComponent("SkyCut unbundled \(getpid())", isDirectory: true))
        }
    }

    /// Where one app's folders are.
    public struct Place: Equatable, Sendable {
        public let bases: Bases
        /// Its own folder's name under Application Support: its bundle id ("unbundled" for a process without a usable one).
        public let name: String
        /// The release or the beta: its stores are the user's, straight under Application Support and Caches.
        public let isRelease: Bool

        /// The folder for `store`. nil only for the release or the beta when macOS gives no folder and the store had none
        /// then either (`withoutSystemFolder` `.stops` or `.noFolder`).
        public func url(_ store: Store) -> URL? {
            let system = store.domain == .applicationSupport ? bases.applicationSupport : bases.caches
            guard isRelease else {
                return (system ?? scratch(store.domain)).appendingPathComponent(name, isDirectory: true)
                    .appendingPathComponent(store.rawValue, isDirectory: true)
            }
            if let system { return system.appendingPathComponent(store.rawValue, isDirectory: true) }
            switch store.withoutSystemFolder {
            case .temporaryDirectory: return bases.temporary.appendingPathComponent(store.rawValue, isDirectory: true)
            case .homeLibrary:
                return bases.home.appendingPathComponent("Library/Application Support", isDirectory: true)
                    .appendingPathComponent(store.rawValue, isDirectory: true)
            case .stops, .noFolder: return nil
            }
        }

        /// The Application Support folder its own folder is in; nil only for the release or the beta without one from macOS.
        public var ownParent: URL? {
            isRelease ? bases.applicationSupport : bases.applicationSupport ?? scratch(.applicationSupport)
        }

        /// Its own folder, never shared, the release's included: `Application Support/<bundle id>`.
        public var own: URL? { ownParent?.appendingPathComponent(name, isDirectory: true) }

        private func scratch(_ domain: Domain) -> URL {
            bases.scratch.appendingPathComponent(domain == .applicationSupport ? "Application Support" : "Caches", isDirectory: true)
        }
    }

    /// The rule.
    public static func place(bundleIdentifier: String?, bases: Bases) -> Place {
        if let identifier = bundleIdentifier, releaseIdentities.contains(identifier) {
            return Place(bases: bases, name: identifier, isRelease: true)
        }
        if let identifier = bundleIdentifier, isOwnFolderName(identifier) {
            return Place(bases: bases, name: identifier, isRelease: false)
        }
        var unbundled = bases
        unbundled.applicationSupport = bases.scratch.appendingPathComponent("Application Support", isDirectory: true)
        unbundled.caches = bases.scratch.appendingPathComponent("Caches", isDirectory: true)
        return Place(bases: unbundled, name: "unbundled", isRelease: false)
    }

    /// A bundle id that can name a folder of its own: reverse-DNS letters, digits and hyphens in two parts or more (so never
    /// a shared folder's name such as `SrtFlow`, never `.` or `..`), and not the release's or the beta's id in any letter
    /// case (Mac drives ignore case: that would be the release's own folder).
    public static func isOwnFolderName(_ identifier: String) -> Bool {
        let parts = identifier.split(separator: ".", omittingEmptySubsequences: false)
        let plain = parts.count >= 2 && parts.allSatisfy { part in
            !part.isEmpty && part.unicodeScalars.allSatisfy { scalar in
                ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar) || scalar == "-"
            }
        }
        return plain && !releaseIdentities.contains { $0.caseInsensitiveCompare(identifier) == .orderedSame }
    }

    /// This process's.
    public static let current = place(bundleIdentifier: Bundle.main.bundleIdentifier, bases: .thisProcess)

    /// This process's folder for `store`. Stops where the store stopped before when macOS gives the release no folder
    /// (`Store.withoutSystemFolder`); AlphaSources, which went without, asks `current.url(_:)`.
    public static func url(_ store: Store) -> URL {
        guard let url = current.url(store) else { preconditionFailure("macOS gave no folder for \(store.rawValue)") }
        return url
    }

    /// This process's own folder and the Application Support folder it is in. They stop like the journal and the receipts
    /// did when macOS gives the release no Application Support folder.
    public static var own: URL {
        guard let own = current.own else { preconditionFailure("macOS gave no Application Support folder") }
        return own
    }

    public static var ownParent: URL {
        guard let parent = current.ownParent else { preconditionFailure("macOS gave no Application Support folder") }
        return parent
    }
}
