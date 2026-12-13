import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// Clean Up and the films around it (docs/architecture/web-motion-renderer.md, section 17; Codex's review of 2026-12-13): a film that wasn't ticked is
// left alone altogether, a film that was saved elsewhere while the question was on the screen isn't cleaned in the new place, and a clean-up right
// after a Save As isn't undone by the next save.
@MainActor func runMotionNeighbourChecks(_ films: CleanupFilms) async throws {
    try await untickedFilm(films)
    try await untickedFilmKeepsRendering(films)
    try await savedElsewhereMeanwhile(films)
    try await rightAfterSaveAs(films)
    try await onlyWhatWasListed(films)
    try await sharedAfterAnUpdate(films)
}

@MainActor private func untickedFilm(_ films: CleanupFilms) async throws {
    let home = films.folder("unticked"), folder = CleanupFilms.motionFolder(home)
    let one = try films.film("A", in: "unticked", motions: [0, 1]), two = try films.film("B", in: "unticked", motions: [1])
    try films.carry(2, to: home)
    // The shared movie is lost (nobody cleaned it up); nothing B uses is in the folder now.
    WebMotionRecovery.existsForChecks = { _ in true }   // nobody restores it before the question
    for suffix in ["mov", "render.json"] { try FileManager.default.removeItem(at: folder.appendingPathComponent(films.motions[1].movie.deletingPathExtension().lastPathComponent + ".\(suffix)")) }
    let survey = try await WebMotionCleanup.survey(one)
    motionRequire(survey.sharing.isEmpty && survey.others.count == 1 && survey.others[0].isOpen, "a film without a movie in the folder isn't in the dialog, but known")
    motionRequire(survey.goes(includingOthers: false) == [films.motions[0].fingerprint], "its open undo history still keeps the render nobody uses")
    WebMotionRecovery.existsForChecks = nil
    let outcome = try await WebMotionCleanup.clean(one, survey, includingOthers: false)
    for film in [one, two] { try await films.settle(film) }
    motionRequire(outcome.movies == 1 && films.marks(home) == [0] && films.movies(home) == [1, 2],
                  "a lost movie the other film needs too gets no mark and comes back by itself (marks \(films.marks(home)), movies \(films.movies(home)))")
    motionRequire(!WebMotionFilesStatus.of(two).isShown, "the other film waits for nothing")
    for film in [one, two] { motionRequire(OpenProjects.shared.close(film), "the films close") }
}

@MainActor private func untickedFilmKeepsRendering(_ films: CleanupFilms) async throws {
    let home = films.folder("busy neighbour"), two = try films.film("B", in: "busy neighbour", motions: [1, 2, 3])
    _ = try await WebMotionCleanup.clean(two, try await WebMotionCleanup.survey(two), includingOthers: false)
    let one = try films.film("A", in: "busy neighbour", motions: [0])
    try await films.settle(two)
    let status = WebMotionFilesStatus.of(two), run = Task { await WebMotionRecovery.renderAgain(two) }, deadline = Date().addingTimeInterval(40)
    while Date() < deadline, (status.run?.done ?? 0) < 1 { try await Task.sleep(for: .milliseconds(10)) }
    // A film of another folder with the same motion has a movie of its own: it keeps nothing here.
    let far = try films.film("C", in: "far neighbour", motions: [0])
    let outcome = try await WebMotionCleanup.clean(one, try await WebMotionCleanup.survey(one), includingOthers: false)
    motionRequire(films.movies(films.folder("far neighbour")) == [0] && OpenProjects.shared.close(far), "…and loses nothing")
    _ = await run.value
    for film in [one, two] { try await films.settle(film) }
    motionRequire(outcome.movies == 1 && films.movies(home) == [1, 2, 3] && films.marks(home) == [0] && !status.isShown,
                  "cleaning one film doesn't stop the other's Render Again (movies \(films.movies(home)), marks \(films.marks(home)))")
    for film in [one, two] { motionRequire(OpenProjects.shared.close(film), "the films close") }
}

@MainActor private func savedElsewhereMeanwhile(_ films: CleanupFilms) async throws {
    let old = films.folder("before saving"), new = films.folder("after saving"), project = try films.film("S", in: "before saving", motions: [0, 1])
    let survey = try await WebMotionCleanup.survey(project)
    try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
    motionRequire(project.saveDocument(as: new.appendingPathComponent("S.skycut")), "the film is saved elsewhere while the question is on the screen")
    do {
        _ = try await WebMotionCleanup.clean(project, survey, includingOthers: false)
        motionRequire(false, "the yes was for the old place")
    } catch { motionRequire(films.movies(old) == [0, 1] && films.movies(new) == [0, 1] && films.marks(new).isEmpty, "the yes was for the old place: nothing goes in either (\(error.localizedDescription))") }
    motionRequire(OpenProjects.shared.close(project), "the moved film closes")
}

@MainActor private func rightAfterSaveAs(_ films: CleanupFilms) async throws {
    let new = films.folder("copy to clean"), project = try films.film("T", in: "original", motions: [0, 1])
    AIUndoGrouping.step(project.effectiveUndoManager) { _ = project.perform { $0.masterVolume = 0.5 } }
    motionRequire(project.saveNow() && project.ownUndoManager.canUndo, "the original has an undo step")
    try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
    motionRequire(project.saveDocument(as: new.appendingPathComponent("T.skycut")), "Save As")
    let outcome = try await WebMotionCleanup.clean(project, try await WebMotionCleanup.survey(project), includingOthers: false)
    try await films.settle(project)
    motionRequire(outcome.movies == 2 && films.movies(new).isEmpty && films.marks(new) == [0, 1] && WebMotionFilesStatus.of(project).cleaned?.movies == 2,
                  "a copy cleaned right after Save As is clean, although the original's movies are still there")
    motionRequire(project.saveNow() && films.movies(new).isEmpty, "…and the next save doesn't carry them in again (\(films.movies(new)))")
    // An undo of an edit from before the Save As brings back clips that point at the original's folder.
    project.ownUndoManager.undo()
    try await films.settle(project)
    motionRequire(project.saveNow() && films.movies(new).isEmpty && WebMotionFilesStatus.of(project).cleaned?.movies == 2, "…nor does one after an undo: the copy stays clean (\(films.movies(new)))")
    motionRequire(films.movies(films.folder("original")) == [0, 1], "the original keeps its movies")
    motionRequire(OpenProjects.shared.close(project), "the copy closes")
}

/// A yes is for the films the dialog named and the files it counted. A film that wasn't named (its only motion is lost, or it appeared while the
/// question was on the screen) keeps what it uses, unmarked; a file that took a movie's name since stays.
@MainActor private func onlyWhatWasListed(_ films: CleanupFilms) async throws {
    let home = films.folder("listed"), folder = CleanupFilms.motionFolder(home)
    func file(_ index: Int) -> URL { folder.appendingPathComponent(films.motions[index].movie.lastPathComponent) }
    let one = try films.film("A", in: "listed", motions: [0, 1]), two = try films.film("B", in: "listed", motions: [2])
    let third = try films.film("C", in: "listed", motions: [3])
    WebMotionRecovery.existsForChecks = { _ in true }   // nobody restores the lost one before the question
    for suffix in ["mov", "render.json"] { try FileManager.default.removeItem(at: file(3).deletingPathExtension().appendingPathExtension(suffix)) }
    let survey = try await WebMotionCleanup.survey(one)
    motionRequire(survey.sharing.map(\.name) == ["B"], "the dialog names the film with movies, not the one whose only motion is lost")
    // While the question is on the screen: a fourth film that uses motion 0 appears, and another file takes motion 1's name.
    let late = try films.film("D", in: "listed", motions: [0])
    motionRequire(OpenProjects.shared.close(late), "the fourth film closes")
    let other = try Data(contentsOf: films.motions[2].movie)
    try FileManager.default.removeItem(at: file(1))
    try other.write(to: file(1))
    WebMotionRecovery.existsForChecks = nil
    let outcome = try await WebMotionCleanup.clean(one, survey, includingOthers: true)
    for film in [one, two, third] { try await films.revalidate(film) }
    motionRequire(outcome.movies == 1 && films.movies(home) == [0, 1, 3] && films.marks(home) == [2],
                  "only B's movie goes: the late film's, the replaced file and the unnamed film's lost one don't (\(outcome), movies \(films.movies(home)), marks \(films.marks(home)))")
    motionRequire(!WebMotionFilesStatus.of(third).isShown, "the unnamed film got its lost motion back by itself")
    for film in [one, two, third] { motionRequire(OpenProjects.shared.close(film), "the listed films close") }

    // The last movie disappears after the question: the other film's lost motion isn't marked either (that film is closed, only its file says so).
    let lone = films.folder("last one"), x = try films.film("A", in: "last one", motions: [0, 1]), y = try films.film("B", in: "last one", motions: [1])
    WebMotionRecovery.existsForChecks = { _ in true }
    let there = CleanupFilms.motionFolder(lone)
    for suffix in ["mov", "render.json"] { try FileManager.default.removeItem(at: there.appendingPathComponent(films.motions[1].movie.deletingPathExtension().lastPathComponent + ".\(suffix)")) }
    motionRequire(OpenProjects.shared.close(y), "the other film closes")
    let second = try await WebMotionCleanup.survey(x)
    try FileManager.default.removeItem(at: there.appendingPathComponent(films.motions[0].movie.lastPathComponent))
    WebMotionRecovery.existsForChecks = nil
    _ = try await WebMotionCleanup.clean(x, second, includingOthers: false)
    try await films.settle(x)
    motionRequire(films.marks(lone) == [0] && films.movies(lone) == [1], "with the folder empty by then the other film's motion still isn't marked (marks \(films.marks(lone)), movies \(films.movies(lone)))")
    motionRequire(OpenProjects.shared.close(x), "the last film closes")
}

/// Two open films show the same cleaned motion under its old name (SkyCut was updated since): the one that renders it tells the other.
@MainActor private func sharedAfterAnUpdate(_ films: CleanupFilms) async throws {
    let home = films.folder("updated"), folder = CleanupFilms.motionFolder(home), old = String(repeating: "0123456789abcdef", count: 4)
    var both: [VideoEditProject] = []
    for name in ["A", "B"] { both.append(try films.film(name, in: "updated", motions: [0])) }
    for suffix in ["mov", "render.json"] {
        try FileManager.default.removeItem(at: folder.appendingPathComponent(films.motions[0].movie.deletingPathExtension().lastPathComponent + ".\(suffix)"))
    }
    let movie = folder.appendingPathComponent("motion-\(old).mov")
    try WebMotionProjectFiles.CleanMark(cleanedAt: Date(), bytes: 1_000_000, seconds: 1).write(beside: movie)
    for film in both { film.applyDocumentRepair { state in
        state.update(state.allClips[0].id) { clip in
            clip.sourceURL = movie
            clip.webMotion?.provenance?.fingerprint = old
        }
    } }
    for film in both {
        // Each has an undo step from before the new movie: it names the old one.
        let id = film.state.allClips[0].id
        AIUndoGrouping.step(film.effectiveUndoManager) { _ = film.perform { $0.update(id) { $0.timelineStart = 3 } } }
        try await films.settle(film)
        motionRequire(WebMotionFilesStatus.of(film).cleaned?.movies == 1, "both films wait for the old movie")
    }
    let renders = RenderCount()
    renders.start()
    defer { renders.stop() }
    _ = await WebMotionRecovery.renderAgain(both[0])
    for film in both { try await films.settle(film) }
    motionRequire(both.allSatisfy { !WebMotionFilesStatus.of($0).isShown && $0.state.allClips[0].sourceURL.lastPathComponent == films.motions[0].movie.lastPathComponent },
                  "the film that didn't ask has the new movie as well, without a click")
    for film in both {
        film.ownUndoManager.undo()
        try await films.settle(film)
        let ready = await WebMotionReadiness.of(film.state, projectURL: film.documentURL)
        motionRequire(film.state.allClips[0].timelineStart == 0 && ready == .ready && !WebMotionFilesStatus.of(film).isShown && renders.value == 1,
                      "an undo in \(film.projectName) keeps the picture, without rendering again (\(ready), \(renders.value) renders)")
    }
    for film in both { motionRequire(OpenProjects.shared.close(film), "the updated films close") }
}
