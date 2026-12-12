import Combine
import Observation

// Feed the production index in memory. No network request, preference change or file download.
private final class Lists {
    @Published var music = AudioLibraryStore.State.idle
    @Published var effects = AudioLibraryStore.State.idle
    @Published var language = AppLanguage.english
}

@MainActor
func checkClipTitles() {
    let lists = Lists()
    let titles = LibraryClipTitles(music: lists.$music, effects: lists.$effects, language: lists.$language)
    let key = "sfx_0047"
    func name(_ id: String?, motion: String? = nil) -> String {
        LibraryClipTitles.name(file: "Cache", webMotion: motion, libraryID: id, titles: titles.byID)
    }
    var effect = item(id: key, title: "Blizzard", artist: "", tags: [])
    effect.kind = .sfx
    effect.titleZh = "暴风雪"
    let music = item(id: "mus_1", title: "Morning", artist: "Amy", tags: [])
    checkEqual(name(key), "Cache", "Unloaded list falls back to the file")
    withObservationTracking {
        checkEqual(name(nil), "Cache", "Ordinary file keeps its name")
        checkEqual(name(key, motion: "My Expedition"), "My Expedition", "Web motion wins over a library key")
    } onChange: {
        check(false, "Ordinary files and web motion must not observe the title index")
    }
    lists.effects = .loaded([effect])
    checkEqual(name(key), "Blizzard", "English title as soon as the effects list arrives")
    lists.language = .simplifiedChinese
    checkEqual(name(key), "暴风雪", "Chinese title after switching the interface")
    lists.music = .loaded([music])
    checkEqual(name(music.id), "Morning", "No Chinese title keeps the original")
    checkEqual(name(key), "暴风雪", "The second list does not replace the first")
    checkEqual(name("unknown"), "Cache", "Unknown key falls back to the file")
    lists.language = .spanish
    checkEqual(name(key), "Blizzard", "Spanish interface uses the original title")
    do {
        let unchanged = LibraryClipTitles(music: lists.$music, effects: lists.$effects, language: lists.$language)
        withObservationTracking {
            checkEqual(unchanged.byID[key], "Blizzard", "Already loaded at first read")
        } onChange: {
            check(false, "Changing languages without a title change must not wake blocks")
        }
        lists.language = .english
        withExtendedLifetime(unchanged) {}
    }
    lists.effects = .failed("offline")
    checkEqual(name(key), "Cache", "Unavailable title falls back to the file")
    checkEqual(name(music.id), "Morning", "One failed list does not hide the other")
}
