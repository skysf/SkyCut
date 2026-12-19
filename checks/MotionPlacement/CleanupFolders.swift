import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// Renders nobody uses go silently when their film closes (docs/architecture/web-motion-renderer.md, section 17): when they do and when they must
// not, what is remembered at a quit, and that looking for other films never makes macOS ask for something.
@MainActor func runMotionFolderChecks(_ films: CleanupFilms) async throws {
    WebMotionUnusedRenders.anotherRunsForChecks = false
    defer { WebMotionUnusedRenders.anotherRunsForChecks = true }
    try await closing(films)
    try await atQuit(films)
    try await plainUseElsewhere(films)
    try await plainUseLeavesItsMark(films)
    try await markedAtTheLastMoment(films)
    try await olderVersionComesBack(films)
    try await handEditsUseNoMovie(films)
    for page in [true, false] { try await withoutReceiptStays(films, page: page) }
}

/// A movie without its receipt (a Save As by 0.18.85 and before carried none) that a whole render had to leave: its clip shows the next
/// name and no project names the old one any more. Nothing proves it is SkyCut's, its page beside it or not, so no clean-up lists or deletes
/// it (Codex CXSHOTS7 B2, B3): other bytes under the name, or what another project's undo still needs.
@MainActor private func withoutReceiptStays(_ films: CleanupFilms, page: Bool) async throws {
    let name = "no receipt, \(page ? "its page there" : "no page")", home = films.folder(name)
    let project = try films.film("R", in: name, motions: [0, 1]), clip = project.state.overlayTracks[0].clips[0], old = clip.sourceURL
    for file in ["render.json"] + (page ? [] : ["html", "parameters.json"]) {
        try FileManager.default.removeItem(at: old.deletingPathExtension().appendingPathExtension(file))
    }
    let bytes = try Data(contentsOf: old), file = home.appendingPathComponent("R.skycut")
    let drawn = try await WebMotionActions.place(record: films.motions[0].record, replacing: clip.id, whole: true, project: project).clip
    motionRequire(drawn.sourceURL != old && project.saveNow(), "a whole render leaves the movie without its receipt and takes the next name")
    try await closed(project)
    motionRequire(films.movies(home) == [0, 1] && FileManager.default.fileExists(atPath: drawn.sourceURL.path),
                  "a movie without its receipt (\(page ? "its page beside it" : "no page either")) isn't the silent clean-up's: \(films.movies(home))")
    guard let again = await OpenProjects.shared.open(file, placement: .background) else { throw AIToolError("R did not open again") }
    let survey = try await WebMotionCleanup.survey(again), key = films.motions[0].fingerprint
    let outcome = try await WebMotionCleanup.clean(again, survey, includingOthers: true)
    motionRequire(survey.movies[key] == nil && !survey.goes(includingOthers: true).contains(key) && outcome.movies == 2 && outcome.failed == 0
                    && (try? Data(contentsOf: old)) == bytes,
                  "…and Clean Up neither lists nor deletes it, only the film's own two (\(outcome), listed \(survey.movies.count))")
    try await closed(again)
    motionRequire(films.movies(home) == [0], "…nor the silent clean-up after that: \(films.movies(home))")
}

@MainActor private func closed(_ project: VideoEditProject) async throws {
    motionRequire(OpenProjects.shared.close(project), "\(project.projectName) closes")
    await WebMotionUnusedRenders.lastRun?.value
}

@MainActor private func closing(_ films: CleanupFilms) async throws {
    let home = films.folder("close")
    let one = try films.film("A", in: "close", motions: [0]), two = try films.film("B", in: "close", motions: [1])
    for unused in [2, 3] { try films.carry(unused, to: home) }
    try await closed(one)
    motionRequire(films.movies(home) == [0, 1, 2, 3], "nothing goes while another film of the folder is open (its undo history may name a render)")
    let job = AIJobs.shared.start(.look, progress: { nil }, cancel: {})
    try await closed(two)
    motionRequire(films.movies(home) == [0, 1, 2, 3], "…nor while an AI job runs, which may hold an older state of the film")
    AIJobs.shared.finish(job, .done)
    let file = home.appendingPathComponent("B.skycut")
    guard let beta = await OpenProjects.shared.open(file, placement: .background) else { throw AIToolError("B did not open") }
    WebMotionUnusedRenders.anotherRunsForChecks = true
    try await closed(beta)
    WebMotionUnusedRenders.anotherRunsForChecks = false
    motionRequire(films.movies(home) == [0, 1, 2, 3], "…nor while another SkyCut runs, which may have the film open")
    motionRequire(UserDefaults.standard.stringArray(forKey: "webMotionFoldersToTidy")?.contains(CleanupFilms.motionFolder(home).path) == true, "what was put off is remembered for after the next launch")
    guard let again = await OpenProjects.shared.open(file, placement: .background) else { throw AIToolError("B did not open") }
    try await closed(again)
    motionRequire(films.movies(home) == [0, 1] && films.marks(home).isEmpty, "closing the last film takes the renders no film of the folder uses, without a mark (\(films.movies(home)))")

    // The main window: opening another film or a new one closes this one.
    try films.carry(2, to: home)
    let main = OpenProjects.shared.primary
    await main.openProject(at: home.appendingPathComponent("A.skycut"))
    motionRequire(main.documentURL?.lastPathComponent == "A.skycut", "the main window opens the film")
    await main.openProject(at: home.appendingPathComponent("B.skycut"))
    await WebMotionUnusedRenders.lastRun?.value
    motionRequire(main.documentURL?.lastPathComponent == "B.skycut" && films.movies(home) == [0, 1, 2], "switching to a film of the same folder keeps everything")
    await main.startNewProject()
    await WebMotionUnusedRenders.lastRun?.value
    motionRequire(main.documentURL == nil && films.movies(home) == [0, 1], "New in the main window closes the film and tidies up")
    let unreadable = home.appendingPathComponent("Broken.skycut")
    try films.carry(3, to: home)
    try Data("{".utf8).write(to: unreadable)
    await main.openProject(at: home.appendingPathComponent("A.skycut"))
    await main.startNewProject()
    await WebMotionUnusedRenders.lastRun?.value
    motionRequire(films.movies(home) == [0, 1, 3], "a project file beside it that can't be read keeps everything")
    try FileManager.default.removeItem(at: unreadable)
    guard let blocked = await OpenProjects.shared.open(home.appendingPathComponent("A.skycut"), placement: .background) else { throw AIToolError("A did not open") }
    chmod(home.path, 0o311)   // may be entered, not listed
    do {
        _ = try await WebMotionCleanup.survey(blocked)
        motionRequire(false, "a folder that can't be listed: nobody knows who uses its movies")
    } catch { motionRequire("\(error.localizedDescription)".contains("close"), "a folder that can't be listed is refused by name (\(error.localizedDescription))") }
    try await closed(blocked)
    chmod(home.path, 0o755)
    motionRequire(films.movies(home) == [0, 1, 3], "…and nothing goes silently either")

    let moved = films.folder("moved"), film = try films.film("M", in: "moved", motions: [0])
    try FileManager.default.moveItem(at: film.documentURL!, to: films.root.appendingPathComponent("M moved.txt"))
    try await closed(film)
    motionRequire(films.movies(moved) == [0] || FileManager.default.fileExists(atPath: film.documentURL?.path ?? "/"), "a folder without a project file beside it is left alone (\(films.movies(moved)))")
}

@MainActor private func atQuit(_ films: CleanupFilms) async throws {
    let home = films.folder("quit"), project = try films.film("Q", in: "quit", motions: [0])
    try films.carry(1, to: home)
    let scratch = ScratchDefaults("motion-cleanup-quit"), defaults = scratch.defaults
    defer { scratch.remove() }
    WebMotionUnusedRenders.rememberAtQuit(defaults)
    motionRequire(films.movies(home) == [0, 1], "quitting deletes nothing")
    // The next launch, with the film open again: it waits for its close.
    WebMotionUnusedRenders.startAfterLaunch(defaults, delay: 0)
    await WebMotionUnusedRenders.lastRun?.value
    motionRequire(films.movies(home) == [0, 1], "after the launch a film that is open again is left alone")
    WebMotionUnusedRenders.rememberAtQuit(defaults)
    let job = AIJobs.shared.start(.look, progress: { nil }, cancel: {})
    try await closed(project)
    AIJobs.shared.finish(job, .done)
    motionRequire(films.movies(home) == [0, 1], "(its close was skipped)")
    WebMotionUnusedRenders.startAfterLaunch(defaults, delay: 0)
    await WebMotionUnusedRenders.lastRun?.value
    motionRequire(films.movies(home) == [0], "the folders open at the last quit are tidied after the launch")
    WebMotionUnusedRenders.startAfterLaunch(defaults, delay: 0)
    await WebMotionUnusedRenders.lastRun?.value
    motionRequire((defaults.stringArray(forKey: "webMotionFoldersToTidy") ?? []).isEmpty, "…once")
}

@MainActor private func plainUseElsewhere(_ films: CleanupFilms) async throws {
    let home = films.folder("plain"), project = try films.film("P", in: "plain", motions: [0])
    let used = try films.carry(1, to: home)
    try films.carry(2, to: home)
    let other = try films.film("Other", in: "plain elsewhere", motions: [], plain: [used])
    let file = other.documentURL!
    ProjectFileFinder.spotlightForChecks = { [file] }
    defer { ProjectFileFinder.spotlightForChecks = { [] } }
    try await closed(project)
    motionRequire(films.movies(home) == [0, 1], "an unused render another film shows as a plain file stays, the other one goes (\(films.movies(home)))")
    try await closed(other)

    // Where macOS would ask before SkyCut may read a file, or on another drive, the silent clean-up touches nothing, and knows that it doesn't know.
    let folder = CleanupFilms.motionFolder(home)
    func report(_ mightAsk: Bool, quietly: Bool) -> WebMotionFolderUse.Report {
        WebMotionFolderUse.report(folder: folder, elsewhere: [.init(url: file, mightAsk: mightAsk)], quietly: quietly)
    }
    try FileManager.default.removeItem(at: WebMotionProjectFiles.plainMark(beside: used))   // as if that film had not been opened since the mark exists
    let print = films.motions[1].fingerprint
    motionRequire(report(true, quietly: true).unasked == 1 && report(true, quietly: true).ordinary.isEmpty, "quietly it is left alone and counted")
    motionRequire(report(true, quietly: false).ordinary == [print] && report(false, quietly: true).ordinary == [print], "somebody who asked gets it read, and so is one in an ordinary place")
    func asks(_ file: String, recent: [String] = [], film: String) -> Bool? {
        ProjectFileFinder.spotlightForChecks = { [URL(fileURLWithPath: file)] }
        return ProjectFileFinder.everywhere(recent: recent.map { URL(fileURLWithPath: $0) }, around: URL(fileURLWithPath: film, isDirectory: true)).first { $0.url.path == file }?.mightAsk
    }
    let me = NSHomeDirectory(), hers = me + "/Documents/Other/F.skycut"
    motionRequire(asks(hers, film: me + "/Films/One") == true && asks(hers, film: me + "/Documents/One") == false && asks(me + "/Films/Two/F.skycut", film: me + "/Films/One") == false,
                  "the finder says which files those are: another protected place than the film's own")
    motionRequire(asks(hers, recent: [me + "/Documents/Mine/G.skycut"], film: me + "/Films/One") == false, "…not where a recent project is: macOS has asked there")
    motionRequire(asks("/Volumes/Disk/F.skycut", recent: ["/Volumes/Disk/G.skycut"], film: me + "/Films/One") == true && asks("/Volumes/Disk/F.skycut", film: "/Volumes/Disk/One") == false
                  && asks("/Volumes/Other/F.skycut", film: "/Volumes/Disk/One") == true, "another drive is always left alone")
    try FileManager.default.removeItem(at: file)
}

/// The keep mark can appear at the last moment (another film is saved while this one's clean-up is under way): the deletion itself looks for it.
@MainActor private func markedAtTheLastMoment(_ films: CleanupFilms) async throws {
    let home = films.folder("last moment"), project = try films.film("L", in: "last moment", motions: [0, 1])
    let kept = films.motions[1].movie.lastPathComponent
    WebMotionCleanup.beforeDeleteForChecks = { url in if url.lastPathComponent == kept { WebMotionProjectFiles.markPlainUses(of: [url]) } }
    defer { WebMotionCleanup.beforeDeleteForChecks = nil }
    let outcome = try await WebMotionCleanup.clean(project, try await WebMotionCleanup.survey(project), includingOthers: false)
    try await films.settle(project)
    motionRequire(outcome.movies == 1 && films.movies(home) == [1] && films.marks(home) == [0], "a movie marked right before its deletion stays, and isn't marked as cleaned (\(outcome))")
    motionRequire(OpenProjects.shared.close(project), "the film of the last moment closes")
}

/// A project that shows a movie as an ordinary file leaves word beside it, so it is safe also when nobody can find or read that project; and an open
/// one that was never saved counts as well.
@MainActor private func plainUseLeavesItsMark(_ films: CleanupFilms) async throws {
    let home = films.folder("marked"), project = try films.film("K", in: "marked", motions: [0])
    let used = try films.carry(1, to: home), open = try films.carry(2, to: home), gone = try films.carry(3, to: home)
    let far = try films.film("Far", in: "a/b/c/d/e/far away", motions: [], plain: [used])
    motionRequire(FileManager.default.fileExists(atPath: WebMotionProjectFiles.plainMark(beside: used).path) && !FileManager.default.fileExists(atPath: WebMotionProjectFiles.plainMark(beside: open).path),
                  "saving a project that shows a movie as a plain file leaves a mark beside that movie")
    try await closed(far)
    // Nobody can find it any more (the recent projects still could): the mark alone has to do.
    try FileManager.default.moveItem(at: films.folder("a/b/c/d/e/far away/Far.skycut"), to: films.folder("a/b/c/d/e/far away/Far on a shelf"))
    // Never saved, so no mark: what is open counts from memory.
    let main = OpenProjects.shared.primary
    motionRequire(main.isUntitled, "the main window holds an untitled project")
    main.applyDocumentRepair { $0.mainClips = [EditClip(sourceURL: open, sourceDuration: 0.5)] }
    try await closed(project)
    motionRequire(films.movies(home) == [0, 1, 2] && !FileManager.default.fileExists(atPath: gone.path),
                  "a film too far away to be found keeps its movie by the mark, an unsaved one while it is open; the third goes (\(films.movies(home)))")
    main.applyDocumentRepair { $0.mainClips = [] }
    guard let again = await OpenProjects.shared.open(home.appendingPathComponent("K.skycut"), placement: .background) else { throw AIToolError("K did not open") }
    let survey = try await WebMotionCleanup.survey(again)
    motionRequire(survey.ordinary == [films.motions[1].fingerprint] && survey.goes(includingOthers: true).contains(films.motions[1].fingerprint) == false, "Clean Up keeps it as well")
    try await closed(again)
    motionRequire(films.movies(home) == [0, 1], "once the unsaved project is gone its movie goes too")
    // Its use counts by the movie's name, in every folder the next cases make (the recent projects name it).
    try FileManager.default.removeItem(at: films.folder("a"))
}

/// Going back to a saved version whose render was unused and is gone renders it again at once: it wasn't cleaned up on purpose.
@MainActor private func olderVersionComesBack(_ films: CleanupFilms) async throws {
    let home = films.folder("version"), project = try films.film("V", in: "version", motions: [1])
    let store = ProjectVersionStore.for(project), folder = store.folder
    defer { if let folder { try? FileManager.default.removeItem(at: folder) } }
    guard let first = store.save(project.state, kind: .afterRound).version else { throw AIToolError("The version was not saved") }
    let id = project.state.allClips[0].id, movie = try films.carry(2, to: home)
    project.applyDocumentRepair { $0.update(id) { clip in (clip.webMotion, clip.sourceURL) = (films.motions[2].record, movie) } }
    motionRequire(project.saveNow(), "the changed film saves")
    try await closed(project)
    motionRequire(films.movies(home) == [2], "the render only an older version names goes at close")
    guard let again = await OpenProjects.shared.open(home.appendingPathComponent("V.skycut"), placement: .background) else { throw AIToolError("V did not open") }
    _ = try await ProjectVersionStore.for(again).goBack(to: first.id)
    try await films.settle(again)
    motionRequire(films.movies(home) == [1, 2] && !WebMotionFilesStatus.of(again).isShown, "going back to that version renders it again without asking (\(films.movies(home)))")
    motionRequire(OpenProjects.shared.close(again), "the film with versions closes")
    await WebMotionUnusedRenders.lastRun?.value
}

/// The person retypes a motion's words (a new render; the old one is unused) and moves it: the file's hands-off ranges name both renders, and
/// use neither (docs/bugfixes/2026-12-18-hands-off-ranges-kept-motion-movies.md).
@MainActor private func handEditsUseNoMovie(_ films: CleanupFilms) async throws {
    let home = films.folder("by hand"), project = try films.film("H", in: "by hand", motions: [0])
    let id = project.state.allClips[0].id, retyped = try films.carry(1, to: home), prints = films.motions.map(\.fingerprint)
    // No AI call is current: both edits are the person's.
    AIUndoGrouping.step(project.effectiveUndoManager) { _ = project.perform { $0.update(id) { clip in
        (clip.webMotion, clip.info, clip.sourceURL) = (films.motions[1].record, films.motions[1].info, retyped)
    } } }
    AIUndoGrouping.step(project.effectiveUndoManager) { _ = project.perform { $0.update(id) { $0.timelineStart = 1 } } }
    await HandsOffRecorder.of(project).settle(project)
    motionRequire(project.saveNow(), "the film edited by hand saves")
    let data = try Data(contentsOf: project.documentURL!), names = [0, 1].map { films.motions[$0].movie.lastPathComponent }
    let ranges = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?[ProjectHandsOff.fileKey].map { "\($0)" } ?? ""
    motionRequire(names.allSatisfy { ranges.contains($0) }, "its hands-off ranges name the old render and the one the clip shows")
    let use = ProjectMotionUse(data)
    motionRequire(use?.ordinary.isEmpty == true && use?.mentioned.contains(prints[0]) == false && use?.mentioned.contains(prints[1]) == true
                  && ProjectMotionUse.ordinary(of: prints, in: data).isEmpty, "…which show no movie as a plain file and keep no render the film doesn't show")
    let survey = try await WebMotionCleanup.survey(project)
    motionRequire(survey.ordinary.isDisjoint(with: prints.prefix(2)) && survey.goes(includingOthers: false) == [prints[0], prints[1]],
                  "Clean Up lists the old render and the one the clip shows (\(survey.goes(includingOthers: false).count) of 2)")
    try await closed(project)
    motionRequire(films.movies(home) == [1], "closing the film takes the old render, the clip's stays (\(films.movies(home)))")
}
