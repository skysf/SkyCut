import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// Clean Up Motion Files… (docs/architecture/web-motion-renderer.md, section 17): what goes and what stays, the mark that keeps a cleaned project from
// rendering by itself, and when nothing may be deleted. The other files of this group: who uses a folder's movies and the silent clean-up at close,
// the AI's side. Rendering again is a group of its own (`again`): on CI it takes longer than all the rest.
@MainActor func runMotionCleanupChecks(_ root: URL, renderingAgain: Bool) async throws {
    let spotlight = ProjectFileFinder.spotlightForChecks
    ProjectFileFinder.spotlightForChecks = { [] }
    // No silent clean-up at close until its own cases, the same on a Mac where a SkyCut runs and on one where none does.
    WebMotionUnusedRenders.anotherRunsForChecks = true
    defer { (ProjectFileFinder.spotlightForChecks, WebMotionUnusedRenders.anotherRunsForChecks) = (spotlight, nil) }
    print("motion cleanup: rendering the stock")
    let films = try await CleanupFilms(root, motions: 4)
    if renderingAgain {
        print("motion cleanup: rendering again")
        try await runMotionRenderAgainChecks(films)
    } else {
        print("motion cleanup: one film")
        try await cleansOneFilm(films)
        print("motion cleanup: two films in one folder")
        try await sharedFolder(films)
        print("motion cleanup: when it may not")
        try await refusals(films)
        print("motion cleanup: the film somebody didn't tick, a film that moves")
        try await runMotionNeighbourChecks(films)
        print("motion cleanup: who uses a folder, unused renders at close")
        try await runMotionFolderChecks(films)
        print("motion cleanup: the AI's side")
        try await runMotionCleanupAIChecks(films)
    }
    motionRequire(OpenProjects.shared.others.isEmpty, "every film of the clean-up checks was closed")
}

@MainActor private func cleansOneFilm(_ films: CleanupFilms) async throws {
    let home = films.folder("one"), renders = RenderCount()
    // Motion 0 twice, motion 2 hidden; motion 3 lies there unused.
    let project = try films.film("One", in: "one", motions: [0, 0, 1, 2])
    project.applyDocumentRepair { $0.overlayTracks[0].clips[3].isHidden = true }
    motionRequire(project.saveNow(), "the film saves")
    try films.carry(3, to: home)
    let folder = CleanupFilms.motionFolder(home), manager = FileManager.default
    // None of these is a movie SkyCut may delete: no receipt and nobody's, a link, a second name of a file elsewhere, another name.
    let nobody = folder.appendingPathComponent("motion-\(String(repeating: "a", count: 64)).mov")
    try Data("no receipt".utf8).write(to: nobody)
    let outside = films.root.appendingPathComponent("outside.mov")
    try Data("somebody's movie".utf8).write(to: outside)
    let link = folder.appendingPathComponent("motion-\(String(repeating: "b", count: 64)).mov")
    try manager.createSymbolicLink(at: link, withDestinationURL: outside)
    let twin = folder.appendingPathComponent("motion-\(String(repeating: "c", count: 64)).mov")
    try manager.linkItem(at: outside, to: twin)
    for url in [link, twin] { try Data(contentsOf: films.motions[0].movie.deletingPathExtension().appendingPathExtension("render.json"))
        .write(to: url.deletingPathExtension().appendingPathExtension("render.json")) }
    let other = folder.appendingPathComponent("notes.mov")
    try Data("mine".utf8).write(to: other)
    let strangers = [nobody, link, twin, other, outside]

    let survey = try await WebMotionCleanup.survey(project)
    motionRequire(survey.goes(includingOthers: false) == Set(films.motions.map(\.fingerprint)) && survey.others.isEmpty,
                  "a film alone in its folder: its movies, the hidden clip's and the unused one go, nothing that isn't SkyCut's (\(survey.movies.count) movies)")
    motionRequire(survey.freed(includingOthers: false) == films.bytes(0, 1, 2, 3), "what it frees is the files' size")
    let seconds = films.motions.prefix(3).reduce(0) { $0 + $1.seconds }
    motionRequire(abs(survey.secondsToRender(includingOthers: false) - seconds) < 0.01, "…and rendering again counts the film's own motions, each once")

    let file = try Data(contentsOf: project.documentURL!), before = project.state
    renders.start()
    defer { renders.stop() }
    let outcome = try await WebMotionCleanup.clean(project, survey, includingOthers: false)
    try await films.settle(project)
    motionRequire(outcome == .init(movies: 4, bytes: films.bytes(0, 1, 2, 3), failed: 0) && films.movies(home).isEmpty,
                  "cleaning deletes exactly those (\(outcome))")
    motionRequire(films.marks(home) == [0, 1, 2], "every motion of the film leaves a mark, the unused render doesn't (\(films.marks(home)))")
    motionRequire(strangers.allSatisfy { manager.fileExists(atPath: $0.path) }, "files that aren't SkyCut's own movies are untouched")
    motionRequire(manager.fileExists(atPath: folder.appendingPathComponent(films.motions[0].movie.deletingPathExtension().lastPathComponent + ".html").path),
                  "pages, parameters and receipts stay")
    let after = try Data(contentsOf: project.documentURL!)
    motionRequire(project.state == before && after == file && !project.ownUndoManager.canUndo, "the project, its file and its undo history don't change")
    let status = WebMotionFilesStatus.of(project)
    motionRequire(status.cleaned?.movies == 3 && status.cleaned?.isEveryMotion == true && status.isShown,
                  "the bar knows three movies, shared clips counted once (\(String(describing: status.cleaned)))")

    try await films.revalidate(project)
    motionRequire(renders.value == 0 && films.movies(home).isEmpty, "a preview rebuild or coming back to SkyCut renders nothing of a cleaned film")
    motionRequire(OpenProjects.shared.close(project), "the cleaned film closes")
    guard let again = await OpenProjects.shared.open(home.appendingPathComponent("One.skycut"), placement: .background) else { throw AIToolError("One did not open again") }
    try await films.settle(again)
    motionRequire(renders.value == 0 && WebMotionFilesStatus.of(again).cleaned?.movies == 3, "opened again, also after a restart, it still waits for somebody to ask")

    // A missing movie without a mark is restored at once, as before; the cleaned ones beside it stay away.
    let one = folder.appendingPathComponent(films.motions[1].movie.lastPathComponent)
    try manager.removeItem(at: WebMotionClipRecord.cleanMark(beside: one))
    try manager.removeItem(at: one.deletingPathExtension().appendingPathExtension("render.json"))
    try await films.revalidate(again)
    motionRequire(renders.value == 1 && films.movies(home) == [1], "a movie missing without a mark comes back at once, and only that (\(renders.value) renders)")
    let left = WebMotionFilesStatus.of(again).cleaned
    motionRequire(left?.movies == 2 && left?.isEveryMotion == false, "…and the bar counts what is left")

    // Save As: the copy knows what was cleaned up and renders nothing; the movie that is there goes with it.
    let copyHome = films.folder("one copy")
    try manager.createDirectory(at: copyHome, withIntermediateDirectories: true)
    motionRequire(again.saveDocument(as: copyHome.appendingPathComponent("Copy.skycut")), "Save As works on a cleaned film")
    try await films.revalidate(again)
    motionRequire(films.marks(copyHome) == [0, 2] && films.movies(copyHome) == [1] && renders.value == 1,
                  "Save As carries the marks and the movies there are (marks \(films.marks(copyHome)), movies \(films.movies(copyHome)))")
    motionRequire(again.state.allClips.allSatisfy { $0.sourceURL.path.hasPrefix(copyHome.path) }, "…and the copy looks beside itself")
    motionRequire(OpenProjects.shared.close(again), "the copy closes")
}

@MainActor private func sharedFolder(_ films: CleanupFilms) async throws {
    let home = films.folder("shared")
    let one = try films.film("A", in: "shared", motions: [0, 1]), two = try films.film("B", in: "shared", motions: [1, 2])
    try films.carry(3, to: home)
    // Another film in another folder shows motion 0 as a plain file, without its page.
    let third = try films.film("C", in: "elsewhere", motions: [], plain: [CleanupFilms.motionFolder(home).appendingPathComponent(films.motions[0].movie.lastPathComponent)])
    motionRequire(OpenProjects.shared.close(third), "the film elsewhere closes")
    let third0 = films.folder("elsewhere").appendingPathComponent("C.skycut")
    ProjectFileFinder.spotlightForChecks = { [third0] }
    defer { ProjectFileFinder.spotlightForChecks = { [] } }
    let prints = films.motions.map(\.fingerprint)

    var survey = try await WebMotionCleanup.survey(one)
    motionRequire(survey.sharing.map(\.name) == ["B"] && survey.others.first?.movies == [prints[1], prints[2]] && survey.others.first?.isOpen == true,
                  "the dialog names the film beside it and what it uses")
    motionRequire(survey.ordinary == [prints[0]], "a movie another film uses as a plain file is known (\(survey.ordinary.count))")
    motionRequire(survey.goes(includingOthers: false).isEmpty, "box off: shared movies stay, the plain file stays, the unused one while the other film is open")
    motionRequire(survey.goes(includingOthers: true) == [prints[1], prints[2], prints[3]], "box on: everything but the plain file")
    motionRequire(OpenProjects.shared.close(two), "the other film closes")
    await WebMotionUnusedRenders.lastRun?.value
    survey = try await WebMotionCleanup.survey(one)
    motionRequire(survey.goes(includingOthers: false) == [prints[3]], "box off with the other film closed: the unused one goes")

    // While the question was on the screen the other film started to use that movie.
    let other = home.appendingPathComponent("B.skycut"), was = try Data(contentsOf: other)
    let text = String(decoding: was, as: UTF8.self).replacingOccurrences(of: prints[2], with: prints[3])
    try Data(text.utf8).write(to: other)
    var outcome = try await WebMotionCleanup.clean(one, survey, includingOthers: false)
    motionRequire(outcome.movies == 0 && films.movies(home) == [0, 1, 2, 3], "what came into use while the dialog was open is kept (\(outcome))")
    // …and what the dialog didn't list isn't deleted either (motion 2, unused now).
    motionRequire(films.marks(home).isEmpty, "nothing is marked when nothing goes… (\(films.marks(home)))")
    try was.write(to: other)

    // A project file of a newer SkyCut counts by what it mentions.
    let newer = String(decoding: was, as: UTF8.self).replacingOccurrences(of: "\"formatVersion\" : \(VideoEditProjectFile.latestFormatVersion)", with: "\"formatVersion\" : 999")
    motionRequire(newer != String(decoding: was, as: UTF8.self), "the fixture found the format version to raise")
    try Data(newer.utf8).write(to: other)
    survey = try await WebMotionCleanup.survey(one)
    motionRequire(survey.sharing.first?.movies == [prints[1], prints[2]], "a film of a newer SkyCut keeps its movies too")
    try was.write(to: other)

    survey = try await WebMotionCleanup.survey(one)
    outcome = try await WebMotionCleanup.clean(one, survey, includingOthers: true)
    try await films.settle(one)
    motionRequire(outcome.movies == 3 && films.movies(home) == [0] && films.marks(home) == [1, 2],
                  "box on cleans both films; the movie in use elsewhere as a plain file stays (movies \(films.movies(home)), marks \(films.marks(home)))")
    motionRequire(WebMotionFilesStatus.of(one).cleaned?.movies == 1, "this film's bar counts its own")
    guard let two = await OpenProjects.shared.open(other, placement: .background) else { throw AIToolError("B did not open") }
    try await films.settle(two)
    motionRequire(WebMotionFilesStatus.of(two).cleaned?.movies == 2 && films.movies(home) == [0], "…and the other film, opened later, waits as well")
    for project in [one, two] { motionRequire(OpenProjects.shared.close(project), "the shared films close") }
    // Its plain use counts by the movie's name, in every folder the next cases make.
    try FileManager.default.removeItem(at: third0)
}

@MainActor private func refusals(_ films: CleanupFilms) async throws {
    let home = films.folder("refused"), project = try films.film("R", in: "refused", motions: [0, 1])
    let survey = try await WebMotionCleanup.survey(project)
    func refused(_ what: String, _ body: () async throws -> Void) async {
        do {
            try await body()
            motionRequire(false, "\(what): nothing may be deleted")
        } catch {
            motionRequire(films.movies(home) == [0, 1] && films.marks(home).isEmpty, "\(what): refused, nothing deleted (\(error.localizedDescription))")
        }
    }
    let context = AICallContext(session: "cleanup", client: "Check", project: project.shortID, stopsWith: project.shortID)
    for (kind, label) in [(AIJobs.Kind.export, "an export waits or runs"), (.generate, "an AI works on the film")] {
        let job = AICallContext.$current.withValue(kind == .export ? nil : context) { AIJobs.shared.start(kind, progress: { nil }, cancel: {}) }
        await refused(label) { _ = try await WebMotionCleanup.clean(project, survey, includingOthers: false) }
        await refused("\(label), before anybody is asked") { _ = try await WebMotionCleanup.survey(project) }
        AIJobs.shared.finish(job, .done)
    }
    let broken = home.appendingPathComponent("Broken.skycut")
    try Data("half a file".utf8).write(to: broken)
    await refused("a project file beside it that isn't one") { _ = try await WebMotionCleanup.survey(project) }
    try FileManager.default.removeItem(at: broken)
    try FileManager.default.copyItem(at: project.documentURL!, to: broken)
    chmod(broken.path, 0)
    await refused("a project file beside it that can't be opened") { _ = try await WebMotionCleanup.survey(project) }
    await refused("…also when it appeared after the question") { _ = try await WebMotionCleanup.clean(project, survey, includingOthers: false) }
    chmod(broken.path, 0o644)
    try FileManager.default.removeItem(at: broken)

    // A movie that can't be deleted (a locked or unplugged drive) keeps its film's picture: no mark.
    let stuck = films.motions[1].movie.lastPathComponent
    WebMotionCleanup.beforeDeleteForChecks = { url in if url.lastPathComponent == stuck { throw CocoaError(.fileWriteNoPermission) } }
    defer { WebMotionCleanup.beforeDeleteForChecks = nil }
    let outcome = try await WebMotionCleanup.clean(project, survey, includingOthers: false)
    try await films.settle(project)
    motionRequire(outcome.movies == 1 && outcome.failed == 1 && films.movies(home) == [1] && films.marks(home) == [0],
                  "a movie that can't be deleted stays without a mark, and is counted (\(outcome), marks \(films.marks(home)))")
    motionRequire(WebMotionFilesStatus.of(project).cleaned?.movies == 1, "the bar counts only what is gone")
    // Another file took the movie's name after it was looked at: not what anybody said yes to.
    let left = CleanupFilms.motionFolder(home).appendingPathComponent(stuck)
    WebMotionCleanup.beforeDeleteForChecks = { url in
        try FileManager.default.removeItem(at: url)
        try Data("somebody else's".utf8).write(to: url)
    }
    let replaced = try await WebMotionCleanup.clean(project, try await WebMotionCleanup.survey(project), includingOthers: false)
    motionRequire(replaced.failed == 1 && replaced.movies == 0 && (try? Data(contentsOf: left)) == Data("somebody else's".utf8) && films.marks(home) == [0],
                  "a file that took a movie's name meanwhile is not deleted (\(replaced))")
    WebMotionCleanup.beforeDeleteForChecks = nil
    try FileManager.default.removeItem(at: left)
    try films.carry(1, to: home)
    // Two clean-ups at once (the dialog and an AI): the one that comes second finds the movie gone, which is what its mark says.
    WebMotionCleanup.beforeDeleteForChecks = { try FileManager.default.removeItem(at: $0) }
    let again = try await WebMotionCleanup.survey(project), second = try await WebMotionCleanup.clean(project, again, includingOthers: false)
    try await films.settle(project)
    motionRequire(second.failed == 0 && films.movies(home).isEmpty && films.marks(home) == [0, 1], "a movie another clean-up took first keeps its mark (\(second), marks \(films.marks(home)))")
    motionRequire(OpenProjects.shared.close(project), "the refused film closes")
}
