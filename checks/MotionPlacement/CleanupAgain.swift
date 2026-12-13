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
    try await stopMeansStop(films)
    try await undoMeanwhile(films)
    try await waitingForItsTurn()
    try await editMeanwhile(films)
    try await clickDuringCleanUp(films)
    try await requestGoesFirst(films)
    try await stoppedRightAfterInstalling(films)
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
    motionRequire(!project.hasUnsavedChanges, "…nor for the file: no save that takes the keyboard from somebody typing")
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
    let soon = Date().addingTimeInterval(40)
    while Date() < soon, status.run == nil { try await Task.sleep(for: .milliseconds(5)) }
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
    // Nobody looks at a background film again by hand: the undo itself does.
    try await films.settle(project)
    motionRequire(renders.value == 1 && project.state.allClips[0].sourceURL.lastPathComponent == films.motions[0].movie.lastPathComponent
                  && !WebMotionFilesStatus.of(project).isShown, "…and the clip takes the movie that is there, without rendering or asking")
    motionRequire(OpenProjects.shared.close(project), "the renamed film closes")
}

@MainActor private func stopMeansStop(_ films: CleanupFilms) async throws {
    let project = try await cleaned(films, "two clicks", [0, 1]), home = films.folder("two clicks"), status = WebMotionFilesStatus.of(project)
    // Two clicks, then Stop: the second click joined the first.
    let first = Task { await WebMotionRecovery.renderAgain(project) }, second = Task { await WebMotionRecovery.renderAgain(project) }
    let deadline = Date().addingTimeInterval(40)
    while Date() < deadline, status.run == nil { try await Task.sleep(for: .milliseconds(5)) }
    await WebMotionRecovery.stop(project)
    (_, _) = (await first.value, await second.value)
    try await films.settle(project)
    try await Task.sleep(for: .milliseconds(400))
    motionRequire(films.movies(home).isEmpty && status.run == nil && status.cleaned?.movies == 2, "Stop after two clicks stops for good (\(films.movies(home)))")

    // Asked for while recovery restores a lost movie: the bar answers at once, Stop withdraws it, and the lost one still comes back.
    let folder = CleanupFilms.motionFolder(home), lost = folder.appendingPathComponent(films.motions[0].movie.lastPathComponent)
    for file in [WebMotionClipRecord.cleanMark(beside: lost), lost.deletingPathExtension().appendingPathExtension("render.json")] { try FileManager.default.removeItem(at: file) }
    project.revalidateMediaLocations()
    let asked = Task { await WebMotionRecovery.renderAgain(project) }
    while Date() < deadline, status.run == nil { try await Task.sleep(for: .milliseconds(2)) }
    motionRequire(status.run != nil, "the bar shows the request at once, also while it waits")
    await WebMotionRecovery.stop(project)
    _ = await asked.value
    try await films.settle(project)
    motionRequire(films.movies(home) == [0] && films.marks(home) == [1] && status.cleaned?.movies == 1, "Stop withdraws the request and leaves what recovery restores by itself (movies \(films.movies(home)), marks \(films.marks(home)))")
    motionRequire(OpenProjects.shared.close(project), "the film of two clicks closes")
}

/// What changed while the drive answered decides what the bar says, and one movie under two names is rendered once and keeps both.
@MainActor private func undoMeanwhile(_ films: CleanupFilms) async throws {
    let project = try films.film("undo", in: "undo meanwhile", motions: []), home = films.folder("undo meanwhile")
    let movie = try films.carry(0, to: home)
    AIUndoGrouping.step(project.effectiveUndoManager) { _ = project.perform { state in
        var other = films.clip(0, movie: movie, at: 2)
        other.webMotion?.name = "Its own name"
        state.overlayTracks = [EditLane(clips: [films.clip(0, movie: movie, at: 0), other])]
    } }
    motionRequire(project.saveNow(), "the film with one movie under two names saves")
    _ = try await WebMotionCleanup.clean(project, try await WebMotionCleanup.survey(project), includingOthers: false)
    try await films.settle(project)
    let status = WebMotionFilesStatus.of(project), renders = RenderCount()
    motionRequire(status.cleaned?.movies == 1, "one movie under two names counts once (\(String(describing: status.cleaned)))")
    renders.start()
    _ = await WebMotionRecovery.renderAgain(project)
    renders.stop()
    try await films.settle(project)
    motionRequire(renders.value == 1 && project.state.allClips.map(\.name) == ["Motion 0", "Its own name"], "…is rendered once, and each clip keeps its name (\(project.state.allClips.map(\.name)))")
    _ = try await WebMotionCleanup.clean(project, try await WebMotionCleanup.survey(project), includingOthers: false)
    try await films.settle(project)

    // The undo takes the clips away after recovery found them cleaned up, while it still looks whether their page has a movie under today's name.
    let slow = OnceOnly()
    WebMotionRecovery.existsForChecks = { url in
        if slow.first() { WebMotionCacheFiles.queue.addOperation { Thread.sleep(forTimeInterval: 1) } }
        return FileManager.default.fileExists(atPath: url.path)
    }
    defer { WebMotionRecovery.existsForChecks = nil }
    try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: CleanupFilms.motionFolder(home).path)   // something changed there: look again
    project.revalidateMediaLocations()
    try await Task.sleep(for: .milliseconds(400))
    project.ownUndoManager.undo()
    motionRequire(project.state.allClips.isEmpty, "the undo takes the motions away")
    try await films.settle(project)
    motionRequire(!status.isShown && !status.hasMotions, "no bar for clips that are gone (\(String(describing: status.cleaned)))")
    motionRequire(OpenProjects.shared.close(project), "the undone film closes")
}

/// One render at a time: one that is stopped while another film's is at work doesn't wait for it.
@MainActor private func waitingForItsTurn() async throws {
    let gate = WebMotionRenderGate()
    let got = await gate.enter()
    let stopped = Task { await gate.enter() }, next = Task { await gate.enter() }
    try await Task.sleep(for: .milliseconds(50))
    stopped.cancel()
    var answer: Bool?
    Task { @MainActor in answer = await stopped.value }
    for _ in 0..<60 where answer == nil { try await Task.sleep(for: .milliseconds(50)) }
    motionRequire(got && answer == false, "a render stopped while it waits gives up its place at once (\(String(describing: answer)))")
    guard answer != nil else { return }
    await gate.leave()
    let turn = await next.value
    motionRequire(turn, "…and the one behind it gets its turn")
    await gate.leave()
    motionRequire(await gate.enter(), "…after which the renderer is free again")
}

private final class OnceOnly: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func first() -> Bool { lock.withLock { defer { done = true }; return !done } }
}

/// Somebody changes a motion's words while its old movie is being drawn again (under a new name, after an update): the edit lands.
@MainActor private func editMeanwhile(_ films: CleanupFilms) async throws {
    let project = try films.film("edited", in: "edited meanwhile", motions: [0]), id = project.state.allClips[0].id
    var record = project.state.allClips[0].webMotion!
    record.parametersJSON = ##"{"text":"NEW WORDS"}"##
    let edit = Task { try await WebMotionActions.place(record: record, replacing: id, project: project) }
    try await Task.sleep(for: .milliseconds(30))
    project.applyDocumentRepair { $0.update(id) { clip in   // what recovery does when a movie comes back
        clip.webMotion?.provenance?.renderedAt = Date()
        clip.sourceURL = films.motions[0].movie
        clip.info?.fileBytes += 1
    } }
    do {
        _ = try await edit.value
        motionRequire(project.state.clip(with: id)?.webMotion?.parametersJSON.contains("NEW WORDS") == true, "an edit lands although the clip's old movie came back meanwhile")
    } catch { motionRequire(false, "an edit lands although the clip's old movie came back meanwhile (\(error))") }
    motionRequire(OpenProjects.shared.close(project), "the edited film closes")
}

/// Render Again clicked while a clean-up waits for recovery to stop: neither waits for the other for ever, and the click counts afterwards.
@MainActor private func clickDuringCleanUp(_ films: CleanupFilms) async throws {
    let project = try films.film("clicked", in: "clicked meanwhile", motions: [0, 1]), home = films.folder("clicked meanwhile")
    let survey = try await WebMotionCleanup.survey(project)
    // Recovery is at work (a lost movie, a slow drive) when the clean-up starts.
    try FileManager.default.removeItem(at: CleanupFilms.motionFolder(home).appendingPathComponent(films.motions[1].movie.lastPathComponent))
    WebMotionRecovery.existsForChecks = { Thread.sleep(forTimeInterval: 0.15); return FileManager.default.fileExists(atPath: $0.path) }
    project.revalidateMediaLocations()
    let cleaning = Task { try await WebMotionCleanup.clean(project, survey, includingOthers: false) }
    try await Task.sleep(for: .milliseconds(60))
    let click = Task { await WebMotionRecovery.renderAgain(project) }
    WebMotionRecovery.existsForChecks = nil
    var ended = false
    Task { @MainActor in _ = try? await cleaning.value; ended = true }
    for _ in 0..<200 where !ended { try await Task.sleep(for: .milliseconds(50)) }
    motionRequire(ended, "the clean-up ends although somebody clicked Render Again meanwhile")
    if !ended { await WebMotionRecovery.stop(project) }
    _ = await click.value
    try await films.settle(project)
    motionRequire(films.movies(home) == [0, 1] && !WebMotionFilesStatus.of(project).isShown, "…and the click counts: both movies are rendered again (\(films.movies(home)))")
    motionRequire(OpenProjects.shared.close(project), "the clicked film closes")
}

/// A lost movie whose page always fails keeps recovery busy, and every preview rebuild asks for one more look: a waiting Render Again goes first. And
/// once the film is closed nothing of that goes on.
@MainActor private func requestGoesFirst(_ films: CleanupFilms) async throws {
    let project = try await cleaned(films, "waiting", [0, 1]), home = films.folder("waiting"), folder = CleanupFilms.motionFolder(home)
    let lost = folder.appendingPathComponent(films.motions[1].movie.lastPathComponent), second = project.state.allClips[1].id
    try FileManager.default.removeItem(at: WebMotionClipRecord.cleanMark(beside: lost))
    project.applyDocumentRepair { $0.update(second) { $0.webMotion?.page = "<script>window.motion={frame(t){throw new Error('never')}}</script>" } }
    let looks = LookCount(lost)
    WebMotionRecovery.existsForChecks = { looks.exists($0) }
    defer { WebMotionRecovery.existsForChecks = nil }
    try await films.settle(project)
    looks.reset()
    project.revalidateMediaLocations()                                  // the look at work
    let request = Task { await WebMotionRecovery.renderAgain(project) }
    try await Task.sleep(for: .milliseconds(100))
    project.revalidateMediaLocations()                                  // a rebuild asks for one more
    let deadline = Date().addingTimeInterval(40)
    while Date() < deadline, films.movies(home) != [0] { try await Task.sleep(for: .milliseconds(5)) }
    motionRequire(films.movies(home) == [0] && looks.value == 2, "the waiting request runs right after the look at work, not after another one (\(looks.value) looks)")
    _ = await request.value
    try await films.settle(project)
    looks.reset()
    project.revalidateMediaLocations()
    let soon = Date().addingTimeInterval(20)
    while Date() < soon, looks.value == 0 { try await Task.sleep(for: .milliseconds(2)) }
    project.revalidateMediaLocations()                                  // asked once more while the page that always fails is drawn
    motionRequire(OpenProjects.shared.close(project), "the waiting film closes while recovery is at work")
    try await Task.sleep(for: .seconds(2))
    motionRequire(looks.value == 1, "once it is closed nobody looks for its movies any more (\(looks.value) looks)")
}

/// Stopped in the moment between a movie's install and its probe: it is there, so both open films that show it have it.
@MainActor private func stoppedRightAfterInstalling(_ films: CleanupFilms) async throws {
    let one = try await cleaned(films, "installed", [0, 1]), two = try films.film("second", in: "installed", motions: [])
    let home = films.folder("installed"), movie = CleanupFilms.motionFolder(home).appendingPathComponent(films.motions[0].movie.lastPathComponent)
    two.applyDocumentRepair { $0.overlayTracks = [EditLane(clips: [films.clip(0, movie: movie, at: 0)])] }
    try await films.settle(two)
    motionRequire(WebMotionFilesStatus.of(two).cleaned?.movies == 1, "the second film waits as well")
    WebMotionCacheFiles.beforeInstallForChecks = { _ in DispatchQueue.main.async { Task { @MainActor in await WebMotionRecovery.stop(one) } } }
    defer { WebMotionCacheFiles.beforeInstallForChecks = nil }
    _ = await WebMotionRecovery.renderAgain(one)
    for film in [one, two] { try await films.settle(film) }
    motionRequire(films.movies(home) == [0] && films.marks(home) == [1], "Stop comes right after the first movie (movies \(films.movies(home)), marks \(films.marks(home)))")
    motionRequire(WebMotionFilesStatus.of(one).cleaned?.movies == 1 && !WebMotionFilesStatus.of(two).isShown, "the first film waits for the rest, the second has all it needs, without a click")
    for film in [one, two] { motionRequire(OpenProjects.shared.close(film), "the installed films close") }
}

/// How often recovery looked: each look asks for this movie first.
private final class LookCount: @unchecked Sendable {
    private let lock = NSLock(), name: String
    private var count = 0
    init(_ movie: URL) { name = movie.lastPathComponent }
    var value: Int { lock.withLock { count } }
    func reset() { lock.withLock { count = 0 } }
    func exists(_ url: URL) -> Bool {
        if url.lastPathComponent == name { lock.withLock { count += 1 } }
        return FileManager.default.fileExists(atPath: url.path)
    }
}
