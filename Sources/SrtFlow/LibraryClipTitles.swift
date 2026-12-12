import Combine
import Observation

// The two audio lists in the current UI language. This index observes their
// existing stores. It never fetches a list or changes a project's file names.
@MainActor
@Observable
final class LibraryClipTitles {
    static let shared = LibraryClipTitles(music: AudioLibraryStore.music.$state,
                                          effects: AudioLibraryStore.soundEffects.$state,
                                          language: AppLanguageStore.shared.$language)

    private(set) var byID: [String: String] = [:]
    @ObservationIgnored private var subscription: AnyCancellable?

    init(music: Published<AudioLibraryStore.State>.Publisher,
         effects: Published<AudioLibraryStore.State>.Publisher,
         language: Published<AppLanguage>.Publisher) {
        // Use the published values. A sink reading the stores here would still
        // see the old state during the change, including on a language switch.
        subscription = music.combineLatest(effects, language).sink { [weak self] music, effects, language in
            let chinese = language.resolvedCode.hasPrefix("zh")
            let pairs = (music.items + effects.items).map { ($0.id, $0.title(chinese: chinese)) }
            let next = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
            if self?.byID != next { self?.byID = next }
        }
    }

    // A file or a web motion must not subscribe to the library from a block's body.
    static func name(file: @autoclosure () -> String, webMotion: String?, libraryID: String?,
                     titles: @autoclosure () -> [String: String]) -> String {
        if let webMotion { return webMotion }
        if let libraryID, let title = titles()[libraryID] { return title }
        return file()
    }
}
