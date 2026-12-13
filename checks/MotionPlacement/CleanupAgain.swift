import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// Render Again (docs/architecture/web-motion-renderer.md, section 17): each movie once, in timeline order, progress, stop and go on, a page that
// fails beside pages that don't, no room on the drive, no undo step; and a cleaned motion whose page has a movie under today's name takes it
// without rendering.
@MainActor func runMotionRenderAgainChecks(_ films: CleanupFilms) async throws {
    try await rendersEachOnce(films)
    try await stopsAndGoesOn(films)
    try await failuresAndNoRoom(films)
    try await takesTodaysMovie(films)
}

/// A cleaned film: receipts gone too, so that every movie has to be rendered for real.
@MainActor private func cleaned(_ films: CleanupFilms, _ name: String, _ motions: [Int]) async throws -> VideoEditProject {
    let project = try films.film(name, in: name, motions: motions)
    let survey = try await WebMotionCleanup.survey(project)
    _ = try await WebMotionCleanup.clean(project, survey, includingOthers: false)
    try await films.settle(project)
    motionRequire(films.marks(films.folder(name)) == Array(Set(motions)).sorted(), "\(name): cleaned")
    return project
}

@MainActor private func rendersEachOnce(_ films: CleanupFilms) async throws {
    let project = try await cleaned(films, "again", [2, 0, 0, 1]), home = films.folder("again")
    let status = WebMotionFilesStatus.of(project), renders = RenderCount()
    renders.start()
    defer { renders.stop() }
    var seen: [WebMotionFilesStatus.Run] = []
    let watch = Task { @MainActor in
        while !Task.isCancelled {
            if let run = status.run, seen.last != run { seen.append(run) }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
    let before = project.state
    let finished = await WebMotionRecovery.renderAgain(project)
    watch.cancel()
    try await films.settle(project)
    motionRequire(finished && renders.value == 3 && films.movies(home) == [0, 1, 2] && films.marks(home).isEmpty,
                  "Render Again renders each movie once, also one that two clips show, and takes the marks away (\(renders.value) renders, marks \(films.marks(home)))")
    motionRequire(seen.map(\.done) == [0, 1, 2] && seen.allSatisfy { $0.total == 3 } && seen[0].secondsLeft > seen[2].secondsLeft,
                  "the bar counts along (\(seen.map { "\($0.done)/\($0.total)" }))")
    motionRequire(!status.isShown, "…and goes when every picture is back")
    motionRequire(project.state.allClips.map(\.webMotion) == before.allClips.map(\.webMotion) && !project.ownUndoManager.canUndo,
                  "the clips are what they were, without an undo step")
    motionRequire(ProjectVersionFiles.canonical(project.state) == ProjectVersionFiles.canonical(before), "for the saved versions nothing changed")
    motionRequire(OpenProjects.shared.close(project), "the film closes")
}

@MainActor private func stopsAndGoesOn(_ films: CleanupFilms) async throws {
    let project = try await cleaned(films, "stopped", [0, 1, 2]), home = films.folder("stopped"), status = WebMotionFilesStatus.of(project)
    let run = Task { await WebMotionRecovery.renderAgain(project) }
    let deadline = Date().addingTimeInterval(40)
    while Date() < deadline, status.run?.done != 1 { try await Task.sleep(for: .milliseconds(10)) }
    await WebMotionRecovery.stop(project)
    _ = await run.value
    try await films.settle(project)
    motionRequire(films.movies(home) == [0] && films.marks(home) == [1, 2] && status.run == nil && status.cleaned?.movies == 2 && status.cleaned?.isEveryMotion == false,
                  "Stop keeps what is done and leaves the rest cleaned (movies \(films.movies(home)), marks \(films.marks(home)))")
    motionRequire(try FileManager.default.contentsOfDirectory(atPath: CleanupFilms.motionFolder(home).path).allSatisfy { $0.hasPrefix("motion-") },
                  "…and nothing half-made lies around")
    // Closing the film while it renders stops it as well; the marks are still there.
    Task { await WebMotionRecovery.renderAgain(project) }
    while Date() < deadline, status.run == nil { try await Task.sleep(for: .milliseconds(5)) }
    motionRequire(OpenProjects.shared.close(project), "a film closes while it renders again")
    guard let again = await OpenProjects.shared.open(home.appendingPathComponent("stopped.skycut"), placement: .background) else { throw AIToolError("stopped did not open") }
    try await films.settle(again)
    motionRequire(films.movies(home).count < 3 && WebMotionFilesStatus.of(again).cleaned?.movies == 3 - films.movies(home).count, "opened again it waits with what is left")
    motionRequire(await WebMotionRecovery.renderAgain(again), "it goes on")
    try await films.settle(again)
    motionRequire(films.movies(home) == [0, 1, 2] && !WebMotionFilesStatus.of(again).isShown, "…to the end")
    motionRequire(OpenProjects.shared.close(again), "the stopped film closes")
}

@MainActor private func failuresAndNoRoom(_ films: CleanupFilms) async throws {
    let project = try await cleaned(films, "failing", [0, 1, 2]), home = films.folder("failing"), status = WebMotionFilesStatus.of(project)
    // The second page no longer draws (a font or an image it needs is gone): its mark stays, the others come back.
    let second = project.state.allClips[1].id
    project.applyDocumentRepair { $0.update(second) { clip in
        clip.webMotion?.page = "<script>window.motion={frame(t){throw new Error('no picture here')}}</script>"
        clip.webMotion?.name = "Broken page"
    } }
    _ = await WebMotionRecovery.renderAgain(project)
    try await films.settle(project)
    motionRequire(films.movies(home) == [0, 2] && status.failure?.movies == 1 && status.failure?.reason.contains("Broken page") == true
                  && status.cleaned?.movies == 1, "a page that fails is named and doesn't stop the others (\(String(describing: status.failure)))")
    motionRequire(status.isShown && status.run == nil, "…and the bar offers to try again")
    motionRequire(OpenProjects.shared.close(project), "the failing film closes")

    let full = try await cleaned(films, "full drive", [0, 1]), renders = RenderCount()
    WebMotionCacheFiles.freeBytesForChecks = 900_000_000
    renders.start()
    defer { WebMotionCacheFiles.freeBytesForChecks = nil; renders.stop() }
    _ = await WebMotionRecovery.renderAgain(full)
    try await films.settle(full)
    let failure = WebMotionFilesStatus.of(full).failure
    motionRequire(renders.value == 0 && failure == .init(movies: 2, reason: L10n("There isn’t enough disk space.")),
                  "with less than 1 GB to spare nothing is rendered and the bar says why (\(String(describing: failure)))")
    motionRequire(OpenProjects.shared.close(full), "the film on the full drive closes")
}

/// SkyCut or macOS was updated between the clean-up and the render: the movie comes back under another name, and an undo brings the old name back.
@MainActor private func takesTodaysMovie(_ films: CleanupFilms) async throws {
    let project = try films.film("renamed", in: "renamed", motions: [0]), home = films.folder("renamed")
    let folder = CleanupFilms.motionFolder(home), old = String(repeating: "0123456789abcdef", count: 4), id = project.state.allClips[0].id
    for file in ["mov", "render.json", "html", "parameters.json"] {
        try FileManager.default.moveItem(at: folder.appendingPathComponent(films.motions[0].movie.deletingPathExtension().lastPathComponent + ".\(file)"),
                                         to: folder.appendingPathComponent("motion-\(old).\(file)"))
    }
    project.applyDocumentRepair { $0.update(id) { clip in
        clip.sourceURL = folder.appendingPathComponent("motion-\(old).mov")
        clip.webMotion?.provenance?.fingerprint = old
    } }
    AIUndoGrouping.step(project.effectiveUndoManager) { _ = project.perform { $0.update(id) { $0.timelineStart = 2 } } }
    motionRequire(project.saveNow() && project.ownUndoManager.canUndo, "the film has an undo step from before the clean-up")
    let survey = try await WebMotionCleanup.survey(project)
    _ = try await WebMotionCleanup.clean(project, survey, includingOthers: false)
    try await films.settle(project)
    motionRequire(WebMotionFilesStatus.of(project).cleaned?.movies == 1, "the old movie is cleaned up")
    let renders = RenderCount()
    renders.start()
    defer { renders.stop() }
    _ = await WebMotionRecovery.renderAgain(project)
    try await films.settle(project)
    let fingerprint = project.state.allClips[0].webMotion?.provenance?.fingerprint
    motionRequire(renders.value == 1 && fingerprint == films.motions[0].fingerprint && !WebMotionFilesStatus.of(project).isShown, "it comes back under today's name")
    project.ownUndoManager.undo()
    motionRequire(project.state.allClips[0].webMotion?.provenance?.fingerprint == old, "undoing the older edit brings the old name back")
    try await films.revalidate(project)
    motionRequire(renders.value == 1 && project.state.allClips[0].sourceURL.lastPathComponent == films.motions[0].movie.lastPathComponent
                  && !WebMotionFilesStatus.of(project).isShown, "…and the clip takes the movie that is there, without rendering or asking")
    motionRequire(OpenProjects.shared.close(project), "the renamed film closes")
}
