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
        /// The preview's plain black and white base movies.
        case previewBases = "SrtFlowPreview"

        public var domain: Domain {
            switch self {
            case .recipes, .skyStudioContent, .versions, .updates, .audioLibrary, .kokoroVoices: return .applicationSupport
            case .stillClips, .alphaSources, .optimizedMedia, .transcripts, .previewBases: return .caches
            }
        }
    }

    /// Where one app's folders are.
    public struct Place: Equatable, Sendable {
        /// The Application Support and Caches folders its stores go under: the user's, or the scratch folder's.
        public let applicationSupport: URL
        public let caches: URL
        /// Its own folder's name under Application Support: its bundle id ("unbundled" in a scratch folder).
        public let name: String
        /// The release or the beta: its stores are the user's, straight under Application Support and Caches.
        public let isRelease: Bool

        public func url(_ store: Store) -> URL {
            let base = store.domain == .applicationSupport ? applicationSupport : caches
            let root = isRelease ? base : base.appendingPathComponent(name, isDirectory: true)
            return root.appendingPathComponent(store.rawValue, isDirectory: true)
        }

        /// Its own folder, never shared, the release's included: `Application Support/<bundle id>`.
        public var own: URL { applicationSupport.appendingPathComponent(name, isDirectory: true) }
    }

    /// The rule. `scratch` is the folder a process without a usable bundle id keeps everything in.
    public static func place(bundleIdentifier: String?, applicationSupport: URL, caches: URL, scratch: URL) -> Place {
        if let identifier = bundleIdentifier, releaseIdentities.contains(identifier) {
            return Place(applicationSupport: applicationSupport, caches: caches, name: identifier, isRelease: true)
        }
        if let identifier = bundleIdentifier, isOwnFolderName(identifier) {
            return Place(applicationSupport: applicationSupport, caches: caches, name: identifier, isRelease: false)
        }
        return Place(applicationSupport: scratch.appendingPathComponent("Application Support", isDirectory: true),
                     caches: scratch.appendingPathComponent("Caches", isDirectory: true), name: "unbundled", isRelease: false)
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
    public static let current: Place = {
        let manager = FileManager.default
        let library = manager.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
        return place(bundleIdentifier: Bundle.main.bundleIdentifier,
                     applicationSupport: manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                         ?? library.appendingPathComponent("Application Support", isDirectory: true),
                     caches: manager.urls(for: .cachesDirectory, in: .userDomainMask).first
                         ?? library.appendingPathComponent("Caches", isDirectory: true),
                     scratch: manager.temporaryDirectory.appendingPathComponent("SkyCut unbundled \(getpid())", isDirectory: true))
    }()

    /// This process's folder for `store`.
    public static func url(_ store: Store) -> URL { current.url(store) }
}
