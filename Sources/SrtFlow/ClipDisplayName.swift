import SwiftUI

// One display name for the block, its tooltip, the inspector and transition seams.
// Reading the locale keeps official motion defaults in sync across language switches.
// Authored names, file references and project records stay untouched.
struct ClipDisplayName: DynamicProperty {
    @Environment(\.locale) private var locale

    @MainActor func callAsFunction(_ clip: EditClip) -> String {
        let _ = locale.identifier
        return LibraryClipTitles.name(file: clip.name, webMotion: clip.webMotion.map { OfficialWebMotionLabels.title($0) },
                                      libraryID: clip.remoteKey, titles: LibraryClipTitles.shared.byID)
    }
}
