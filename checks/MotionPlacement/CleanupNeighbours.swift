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
    try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
    motionRequire(project.saveDocument(as: new.appendingPathComponent("T.skycut")), "Save As")
    let outcome = try await WebMotionCleanup.clean(project, try await WebMotionCleanup.survey(project), includingOthers: false)
    try await films.settle(project)
    motionRequire(outcome.movies == 2 && films.movies(new).isEmpty && films.marks(new) == [0, 1] && WebMotionFilesStatus.of(project).cleaned?.movies == 2,
                  "a copy cleaned right after Save As is clean, although the original's movies are still there")
    motionRequire(project.saveNow() && films.movies(new).isEmpty, "…and the next save doesn't carry them in again (\(films.movies(new)))")
    motionRequire(films.movies(films.folder("original")) == [0, 1], "the original keeps its movies")
    motionRequire(OpenProjects.shared.close(project), "the copy closes")
}
