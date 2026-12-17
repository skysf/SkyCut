import Foundation
import SrtFlowCore

// Where each app keeps SkyCut's data (AppDataFolder; docs/bugfixes/2026-12-03-test-apps-used-the-users-data.md). Pure: paths
// are worked out against a made-up home and nothing on disk is touched.
// - The release and the beta: every store exactly where the release always kept it (the paths are written out here, and
//   compared with how each store built its folder before AppDataFolder too), and their own folder. When macOS gives no
//   Caches or no Application Support folder, each store does what it did before: the temporary directory, the home's
//   Library, no folder, or stopping (`Store.withoutSystemFolder`, written out here).
// - Every other identity (smoke, measurement, E2E, check, render, dev and probe apps, the release's or the beta's id in other
//   letter case, odd and missing ids): no store and no own folder in or above the user's shared folders, the release's
//   fallbacks, or the release's or the beta's own folder; a usable bundle id under Application Support/<id>/ and Caches/<id>/
//   (its scratch folder when macOS gives none), the rest in the scratch folder. This process (no bundle id) resolves into its
//   temporary directory.

private let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
private let support = URL(fileURLWithPath: "/Users/someone/Library/Application Support", isDirectory: true)
private let caches = URL(fileURLWithPath: "/Users/someone/Library/Caches", isDirectory: true)
private let temporary = URL(fileURLWithPath: "/private/var/folders/xy/abc/T", isDirectory: true)
private let scratch = temporary.appendingPathComponent("SkyCut unbundled 4242", isDirectory: true)

private func bases(support: URL? = support, caches: URL? = caches) -> AppDataFolder.Bases {
    AppDataFolder.Bases(applicationSupport: support, caches: caches, home: home, temporary: temporary, scratch: scratch)
}

/// The release's paths, written out: a wrong one hides the user's styles and versions from their own app, or downloads the
/// voice model again.
private let releasePaths: [AppDataFolder.Store: String] = [
    .recipes: "/Users/someone/Library/Application Support/SrtFlow/Recipes",
    .skyStudioContent: "/Users/someone/Library/Application Support/SrtFlow/SkyStudioContent",
    .versions: "/Users/someone/Library/Application Support/SrtFlow/Versions",
    .updates: "/Users/someone/Library/Application Support/SrtFlow/Updates",
    .audioLibrary: "/Users/someone/Library/Application Support/SrtFlow/AudioLibrary",
    .kokoroVoices: "/Users/someone/Library/Application Support/SrtFlow/Voices/Kokoro-82M-CoreML",
    .stillClips: "/Users/someone/Library/Caches/SrtFlow/StillClips",
    .alphaSources: "/Users/someone/Library/Caches/SrtFlow/AlphaSources",
    .optimizedMedia: "/Users/someone/Library/Caches/SrtFlow/OptimizedMedia",
    .transcripts: "/Users/someone/Library/Caches/SrtFlow/Transcripts",
    .contentHashes: "/Users/someone/Library/Caches/SrtFlow/ContentHashes",
    .previewBases: "/Users/someone/Library/Caches/SrtFlowPreview",
]

/// The release's paths when macOS gives no folder for the store's domain, as at 99fd007e: nil where the store stopped
/// (`urls(for:in:)[0]`) or made no copy (AlphaSources).
private let releasePathsWithoutSystemFolder: [AppDataFolder.Store: String?] = [
    .recipes: nil, .skyStudioContent: nil, .versions: nil, .audioLibrary: nil, .kokoroVoices: nil,
    .updates: "/Users/someone/Library/Application Support/SrtFlow/Updates",
    .stillClips: "/private/var/folders/xy/abc/T/SrtFlow/StillClips",
    .optimizedMedia: "/private/var/folders/xy/abc/T/SrtFlow/OptimizedMedia",
    .alphaSources: nil, .transcripts: nil, .contentHashes: nil, .previewBases: nil,
]

/// Identities that get folders of their own under Application Support/<id>/ and Caches/<id>/.
private let ownFolderIdentities = [
    "com.srtflow.SrtFlow.skystudiosmoke", "com.srtflow.SrtFlow.measure.skystudiosmoke", "com.srtflow.e2e4242.skystudiosmoke",
    "com.srtflow.e2egui4242", "com.srtflow.SrtFlowDev", "com.srtflow.SrtFlow.parameterlimitscheck",
    "com.srtflow.SrtFlow.voicerecoverycheck.run4242", "com.srtflow.SrtFlow.voicelibraryrender", "com.srtflow.SrtFlow.movecheck",
    "com.srtflow.dropprobe", "com.srtflow.SrtFlow.betacheck", "com.srtflow.SrtFlow.beta.x", "com.example.other",
]

/// Identities that can't name a folder of their own (or would name the release's), and no identity at all: the scratch folder.
private let scratchIdentities: [String?] = [
    nil, "", "SrtFlow", "srtflow", "SrtFlowPreview", ".", "..", "../SrtFlow", "com.srtflow.SrtFlow/../SrtFlow",
    "com.srtflow.srtflow", "COM.SRTFLOW.SRTFLOW.BETA", "com.srtflow.SrtFlow.Beta", "com.srtflow.SrtFlow.beta ",
    " com.srtflow.SrtFlow", "com.srtflow.SrtFlow\n", "com..srtflow", ".com.srtflow", "com.srtflow.", "com.srtflow.Srt Flow",
    "com.srtflow.ŞrtFlow", "com.srtflow.SrtFlow_dev",
]

func runAppDataFolderChecks() {
    checkEqual(Set(releasePaths.keys), Set(AppDataFolder.Store.allCases), "AppDataFolder: every store's release path is written out here")
    checkEqual(Set(releasePathsWithoutSystemFolder.keys), Set(AppDataFolder.Store.allCases),
               "AppDataFolder: every store's path without a system folder is written out here")
    checkEqual(AppDataFolder.releaseIdentities, ["com.srtflow.SrtFlow", "com.srtflow.SrtFlow.beta"],
               "AppDataFolder: only the release and the beta use the user's folders")
    for identifier in AppDataFolder.releaseIdentities.sorted() {
        checkRelease(identifier)
        checkReleaseWithoutSystemFolders(identifier)
    }
    for identifier in ownFolderIdentities {
        let place = AppDataFolder.place(bundleIdentifier: identifier, bases: bases())
        checkKeepsOut(place, identifier)
        for store in AppDataFolder.Store.allCases {
            let base = store.domain == .applicationSupport ? support : caches
            checkEqual(place.url(store)?.path, base.path + "/" + identifier + "/" + store.rawValue,
                       "AppDataFolder: \(identifier) keeps \(store) in its own folder")
        }
        checkEqual(place.own?.path, support.path + "/" + identifier, "AppDataFolder: \(identifier)'s own folder")
    }
    checkTestAppWithoutSystemFolders("com.srtflow.SrtFlow.measure.skystudiosmoke")
    for identifier in scratchIdentities {
        let place = AppDataFolder.place(bundleIdentifier: identifier, bases: bases())
        let label = identifier.map { "\"\($0)\"" } ?? "no bundle id"
        checkKeepsOut(place, label)
        for url in AppDataFolder.Store.allCases.map(place.url) + [place.own] {
            check(url.map { isInside($0, scratch) } == true, "AppDataFolder: \(label) keeps \(url?.path ?? "nil") in the scratch folder")
        }
    }
    // This process has no bundle id: its folders are in its temporary directory, never the user's Library.
    let processTemporary = FileManager.default.temporaryDirectory
    for url in AppDataFolder.Store.allCases.map(AppDataFolder.url) + [AppDataFolder.own] {
        check(isInside(url, processTemporary), "AppDataFolder: this check (no bundle id) keeps \(url.path) in its temporary directory")
    }
}

private func checkRelease(_ identifier: String) {
    let place = AppDataFolder.place(bundleIdentifier: identifier, bases: bases())
    for store in AppDataFolder.Store.allCases {
        let url = place.url(store)
        checkEqual(url?.path, releasePaths[store], "AppDataFolder: \(identifier) keeps \(store) where the release always did")
        // How each store built it before AppDataFolder, trailing slash and all.
        let before = (store.domain == .applicationSupport ? support : caches).appendingPathComponent(store.rawValue, isDirectory: true)
        checkEqual(url, before, "AppDataFolder: \(identifier)'s \(store) URL is the one the store built before")
    }
    checkEqual(place.own, support.appendingPathComponent(identifier, isDirectory: true), "AppDataFolder: \(identifier)'s own folder")
    checkEqual(place.ownParent, support, "AppDataFolder: \(identifier)'s journal folder is Application Support")
}

/// macOS gives no Caches folder, then no Application Support folder: each store does what it did at 99fd007e.
private func checkReleaseWithoutSystemFolders(_ identifier: String) {
    for missing in [AppDataFolder.Domain.caches, .applicationSupport] {
        let place = AppDataFolder.place(bundleIdentifier: identifier,
                                        bases: missing == .caches ? bases(caches: nil) : bases(support: nil))
        for store in AppDataFolder.Store.allCases {
            let expected = store.domain == missing ? releasePathsWithoutSystemFolder[store] ?? nil : releasePaths[store]
            checkEqual(place.url(store)?.path, expected,
                       "AppDataFolder: \(identifier) without a \(missing) folder keeps \(store) where it did before")
            guard store.domain == missing, let url = place.url(store) else { continue }
            // The expression the store used before, `.first ?? fallback`, with macOS's answer empty.
            let before: URL = store == .updates
                ? home.appendingPathComponent("Library/Application Support", isDirectory: true)
                    .appendingPathComponent(store.rawValue, isDirectory: true)
                : temporary.appendingPathComponent(store.rawValue, isDirectory: true)
            checkEqual(url, before, "AppDataFolder: \(identifier)'s \(store) URL without a system folder is the one built before")
        }
        let own = missing == .applicationSupport ? nil : support.appendingPathComponent(identifier, isDirectory: true)
        checkEqual(place.own, own, "AppDataFolder: \(identifier)'s own folder without a \(missing) folder (it stopped before)")
    }
}

/// A test app whose macOS gives no Caches or no Application Support folder: its own folders in its scratch folder, never one
/// the release would use (the temporary directory's SrtFlow folders, the home's Library).
private func checkTestAppWithoutSystemFolders(_ identifier: String) {
    for missing in [AppDataFolder.Domain.caches, .applicationSupport] {
        let place = AppDataFolder.place(bundleIdentifier: identifier,
                                        bases: missing == .caches ? bases(caches: nil) : bases(support: nil))
        checkKeepsOut(place, "\(identifier) without a \(missing) folder")
        for store in AppDataFolder.Store.allCases where store.domain == missing {
            let folder = missing == .caches ? "Caches" : "Application Support"
            checkEqual(place.url(store)?.path, scratch.path + "/" + folder + "/" + identifier + "/" + store.rawValue,
                       "AppDataFolder: \(identifier) without a \(missing) folder keeps \(store) in its scratch folder")
        }
        let own = missing == .applicationSupport ? scratch.path + "/Application Support/" + identifier : support.path + "/" + identifier
        checkEqual(place.own?.path, own, "AppDataFolder: \(identifier)'s own folder without a \(missing) folder")
    }
}

/// Nothing of this place is the user's shared folders or the release's fallbacks for them, inside them or above them, nor the
/// release's or the beta's own folder (compared without letter case: Mac drives ignore it); a test app always has a folder.
private func checkKeepsOut(_ place: AppDataFolder.Place, _ label: String) {
    let tops = Set(AppDataFolder.Store.allCases.map { String($0.rawValue.split(separator: "/")[0]) })
    // The shared folders, and the temporary directory's (where the release's StillClips and OptimizedMedia go without Caches).
    let shared = [support, caches, temporary].flatMap { base in tops.map { base.appendingPathComponent($0, isDirectory: true) } }
    let releaseOwn = AppDataFolder.releaseIdentities.map { support.appendingPathComponent($0, isDirectory: true) }
    for url in AppDataFolder.Store.allCases.map(place.url) + [place.own] {
        guard let url else {
            check(false, "AppDataFolder: \(label) has a folder for every store")
            continue
        }
        for folder in shared {
            check(!isInside(url, folder) && !isInside(folder, url), "AppDataFolder: \(label) keeps \(url.path) out of \(folder.path)")
        }
        for folder in releaseOwn {
            check(!isInside(url, folder), "AppDataFolder: \(label) keeps \(url.path) out of the release's own \(folder.path)")
        }
    }
}

/// `url` is `folder` or inside it, by standardized path without letter case.
private func isInside(_ url: URL, _ folder: URL) -> Bool {
    let path = url.standardizedFileURL.path.lowercased()
    let root = folder.standardizedFileURL.path.lowercased()
    return path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
}
