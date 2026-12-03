import Foundation
import SrtFlowCore

// Where each app keeps SkyCut's data (AppDataFolder; docs/bugfixes/2026-12-03-test-apps-used-the-users-data.md). Pure: paths
// are worked out against a made-up home and nothing on disk is touched.
// - The release and the beta: every store exactly where the release always kept it (the paths are written out here, and
//   compared with how each store built its folder before AppDataFolder too), and their own folder.
// - Every other identity (smoke, measurement, E2E, check, render, dev and probe apps, the release's or the beta's id in other
//   letter case, odd and missing ids): no store and no own folder in or above the user's shared folders, or in the release's
//   or the beta's own folder; a usable bundle id under Application Support/<id>/ and Caches/<id>/, the rest in the scratch
//   folder. This process (no bundle id) resolves into its temporary directory.

private let support = URL(fileURLWithPath: "/Users/someone/Library/Application Support", isDirectory: true)
private let caches = URL(fileURLWithPath: "/Users/someone/Library/Caches", isDirectory: true)
private let scratch = URL(fileURLWithPath: "/private/var/folders/xy/abc/T/SkyCut unbundled 4242", isDirectory: true)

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
    .previewBases: "/Users/someone/Library/Caches/SrtFlowPreview",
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
    checkEqual(AppDataFolder.releaseIdentities, ["com.srtflow.SrtFlow", "com.srtflow.SrtFlow.beta"],
               "AppDataFolder: only the release and the beta use the user's folders")
    for identifier in AppDataFolder.releaseIdentities.sorted() {
        checkRelease(identifier)
    }
    for identifier in ownFolderIdentities {
        let place = AppDataFolder.place(bundleIdentifier: identifier, applicationSupport: support, caches: caches, scratch: scratch)
        checkKeepsOut(place, identifier)
        for store in AppDataFolder.Store.allCases {
            let base = store.domain == .applicationSupport ? support : caches
            checkEqual(place.url(store).path, base.path + "/" + identifier + "/" + store.rawValue,
                       "AppDataFolder: \(identifier) keeps \(store) in its own folder")
        }
        checkEqual(place.own.path, support.path + "/" + identifier, "AppDataFolder: \(identifier)'s own folder")
    }
    for identifier in scratchIdentities {
        let place = AppDataFolder.place(bundleIdentifier: identifier, applicationSupport: support, caches: caches, scratch: scratch)
        let label = identifier.map { "\"\($0)\"" } ?? "no bundle id"
        checkKeepsOut(place, label)
        for url in AppDataFolder.Store.allCases.map(place.url) + [place.own] {
            check(isInside(url, scratch), "AppDataFolder: \(label) keeps \(url.path) in the scratch folder")
        }
    }
    // This process has no bundle id: its folders are in its temporary directory, never the user's Library.
    let temporary = FileManager.default.temporaryDirectory
    for url in AppDataFolder.Store.allCases.map(AppDataFolder.url) + [AppDataFolder.current.own] {
        check(isInside(url, temporary), "AppDataFolder: this check (no bundle id) keeps \(url.path) in its temporary directory")
    }
}

private func checkRelease(_ identifier: String) {
    let place = AppDataFolder.place(bundleIdentifier: identifier, applicationSupport: support, caches: caches, scratch: scratch)
    for store in AppDataFolder.Store.allCases {
        let url = place.url(store)
        checkEqual(url.path, releasePaths[store] ?? "?", "AppDataFolder: \(identifier) keeps \(store) where the release always did")
        // How each store built it before AppDataFolder, trailing slash and all.
        let before = (store.domain == .applicationSupport ? support : caches).appendingPathComponent(store.rawValue, isDirectory: true)
        checkEqual(url, before, "AppDataFolder: \(identifier)'s \(store) URL is the one the store built before")
    }
    checkEqual(place.own, support.appendingPathComponent(identifier, isDirectory: true), "AppDataFolder: \(identifier)'s own folder")
}

/// Nothing of this place is the user's shared folders, inside them or above them, nor the release's or the beta's own folder
/// (compared without letter case: Mac drives ignore it).
private func checkKeepsOut(_ place: AppDataFolder.Place, _ label: String) {
    let shared = Set(AppDataFolder.Store.allCases.map { store in
        let base = store.domain == .applicationSupport ? support : caches
        return base.appendingPathComponent(String(store.rawValue.split(separator: "/")[0]), isDirectory: true)
    })
    let releaseOwn = AppDataFolder.releaseIdentities.map { support.appendingPathComponent($0, isDirectory: true) }
    for url in AppDataFolder.Store.allCases.map(place.url) + [place.own] {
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
