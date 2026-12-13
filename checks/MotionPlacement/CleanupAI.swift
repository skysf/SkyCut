import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// The AI's side of Clean Up Motion Files… (docs/architecture/web-motion-renderer.md, section 17; ai-control-mcp.md, item 64): manage_files clean_motion asks
// in ask mode with the dialog's facts and holds to exactly that yes, reports in full access, and keeps away from another session's film;
// get_timeline, look, inspect_video and export_video say what is missing and what helps; set_motion restore=true renders again as a job.
@MainActor func runMotionCleanupAIChecks(_ films: CleanupFilms) async throws {
    defer { AIAccessStore.shared.setMode(.ask); AIMotionTool.answerWithin = 25 }
    AIMotionTool.answerWithin = 0
    let home = films.folder("ai"), project = try films.film("One film", in: "ai", motions: [0, 1]), sibling = try films.film("Sibling", in: "ai", motions: [1, 2])
    try await asksAndHolds(films, project, home)
    try await restores(films, project, home)
    try await otherSession(films, project, sibling, home)
    for film in [project, sibling] { motionRequire(OpenProjects.shared.close(film), "the AI's films close") }
    await WebMotionUnusedRenders.lastRun?.value
}

@MainActor private func call<Answer>(_ project: VideoEditProject, session: String = "cleanup-ai", _ body: () async throws -> Answer) async rethrows -> Answer {
    try await AICallContext.$current.withValue(AICallContext(session: session, client: "Check", project: project.shortID, stopsWith: project.shortID)) { try await body() }
}

@MainActor private func clean(_ project: VideoEditProject, _ values: [String: JSONValue] = [:]) async throws -> JSONValue {
    let args = AIToolArguments(.object(values.merging(["action": "clean_motion"]) { $1 }))
    return try await call(project) { try await AIFileTools.manageFiles(args, project) }.payload
}

@MainActor private func timeline(_ project: VideoEditProject) async throws -> JSONValue? {
    try await call(project) { try await AIFilmProductionTool.timeline(project) }.payload["motions_without_picture"]
}

@MainActor private func asksAndHolds(_ films: CleanupFilms, _ project: VideoEditProject, _ home: URL) async throws {
    AIAccessStore.shared.setMode(.ask)
    motionRequire(try await timeline(project) == nil, "get_timeline says nothing while every picture is there")
    let first = try await clean(project)
    let question = first["question"]?.stringValue ?? ""
    motionRequire(first["status"] == "needs_confirmation" && films.movies(home) == [0, 1, 2], "ask mode asks first and deletes nothing")
    motionRequire(question.contains("1 rendered motion movie") && question.contains("“One film”") && question.contains("for good") && question.contains("“Sibling”")
                  && question.contains("That frees 1 MB") && question.contains("(less than a minute in all)"), "the question has the dialog's facts (\(question))")
    // The yes was for these movies: another one appeared meanwhile.
    try films.carry(3, to: home)
    project.applyDocumentRepair { state in state.overlayTracks[0].clips.append(films.clip(3, movie: CleanupFilms.motionFolder(home).appendingPathComponent(films.motions[3].movie.lastPathComponent), at: 5)) }
    motionRequire(project.saveNow(), "the film got another motion")
    let token = first["confirm_token"] ?? .null
    let second = try await clean(project, ["confirm_token": token])
    motionRequire(second["status"] == "needs_confirmation" && second["confirm_token_refused"] != nil && films.movies(home) == [0, 1, 2, 3],
                  "a yes for other movies doesn't count: it asks again and says why")
    let wider = try await clean(project, ["confirm_token": second["confirm_token"] ?? .null, "include_other_projects": true])
    motionRequire(wider["status"] == "needs_confirmation" && wider["question"]?.stringValue?.contains("and of “Sibling”") == true, "…nor does it cover the other film as well")
    let done = try await clean(project, ["confirm_token": second["confirm_token"] ?? .null])
    try await films.settle(project)
    motionRequire(done["deleted_movies"] == 2 && films.movies(home) == [1, 2] && films.marks(home) == [0, 3] && done["kept_for"] == ["Sibling"],
                  "after the yes it deletes what it asked about and says for whom the rest was kept (\(done.encodedString()))")
    motionRequire(done["note"]?.stringValue?.contains("restore=true") == true && !project.ownUndoManager.canUndo, "…and what brings the pictures back; no undo step")
    for wrong in [["action": "clean_motion", "files": ["x"]], ["action": "clean_motion", "to": "Trash"]] as [[String: JSONValue]] {
        do {
            _ = try await clean(project, wrong)
            motionRequire(false, "clean_motion takes no files")
        } catch { motionRequire("\(error)".contains("include_other_projects"), "clean_motion takes no files (\(error))") }
    }
    do {
        _ = try await AIFileTools.manageFiles(AIToolArguments(["action": "make_folder", "path": "x", "project": "p1"]), project)
        motionRequire(false, "project means nothing to the other actions")
    } catch { motionRequire("\(error)".contains("clean_motion only"), "project means nothing to the other actions, and it says so (\(error))") }
}

@MainActor private func restores(_ films: CleanupFilms, _ project: VideoEditProject, _ home: URL) async throws {
    let missing = try await timeline(project)
    motionRequire(missing?["why"] == "cleaned_up" && missing?["clips"]?.arrayValue?.count == 2 && missing?["note"]?.stringValue?.contains("set_motion restore=true") == true,
                  "get_timeline names the clips without a picture and what helps (\(missing?.encodedString() ?? "nothing"))")
    let look = try await call(project) { try await AILookTool.look(AIToolArguments(["times": [0.2], "image": false]), project) }.payload
    motionRequire(look["motions_without_picture"]?["clips"]?.arrayValue?.count == 1, "look names the one on screen (\(look["motions_without_picture"]?.encodedString() ?? "nothing"))")
    let fine = try await call(project) { try await AILookTool.look(AIToolArguments(["times": [1.2], "image": false]), project) }.payload
    motionRequire(fine["motions_without_picture"] == nil, "…and nothing where the picture is there")
    let jobs = AIJobs.shared.running.count
    for (what, body) in [("inspect_video", { _ = try await AIInspectionTool.start(AIToolArguments([:]), project) }),
                         ("export_video", { try await AIMotionFiles.requirePictures(project.state, projectURL: project.documentURL, for: "Nothing was exported") })] as [(String, () async throws -> Void)] {
        do {
            try await call(project) { try await body() }
            motionRequire(false, "\(what) is refused while motions have no picture")
        } catch { motionRequire("\(error)".contains("restore=true") && AIJobs.shared.running.count == jobs, "\(what) is refused and says what helps (\(error))") }
    }
    do {
        try VideoEditExportGraph.requireMotionCaches(project.state)
        motionRequire(false, "the export's last look refuses too")
    } catch { motionRequire("\(error)".contains(L10n("The motion files were cleaned up, so there is no picture yet. Click Render Again above the preview first, then export.")), "the export's last look refuses too (\(error))") }
    let panel = await WebMotionReadiness.of(project.state, projectURL: project.documentURL).message
    motionRequire(panel?.contains(L10n("less than a minute")) == true, "the export panel says what to click and how long it takes (\(panel ?? "nothing"))")

    do {
        _ = try await call(project) { try await AIMotionTool.set(AIToolArguments(["restore": true, "clip_id": "c1"]), project) }
        motionRequire(false, "restore goes alone")
    } catch { motionRequire("\(error)".contains("clip_id"), "restore goes alone (\(error))") }
    project.ownUndoManager.removeAllActions()
    let started = try await call(project) { try await AIMotionTool.set(AIToolArguments(["restore": true]), project) }.payload
    guard let id = started["job_id"]?.stringValue, let job = AIJobs.shared.job(id) else { throw AIToolError("restore=true returned no job: \(started.encodedString())") }
    motionRequire(job.kind == .motion && job.project == project.shortID && started["next_step"]?.stringValue?.contains("2 movies") == true, "restore=true starts one job of this project (\(started.encodedString()))")
    let deadline = Date().addingTimeInterval(60)
    while Date() < deadline, job.status == .running { await AIJobs.shared.wait(for: job, seconds: 5) }
    try await films.settle(project)
    motionRequire(job.status == .done && AIJobs.shared.json(job)["restored"] == 2 && films.movies(home) == [0, 1, 2, 3] && films.marks(home).isEmpty,
                  "…which renders them all (\(AIJobs.shared.json(job).encodedString()))")
    motionRequire(!project.ownUndoManager.canUndo, "…without an undo step")
    motionRequire(try await timeline(project) == nil, "get_timeline is quiet again")
    let nothing = try await call(project) { try await AIMotionTool.set(AIToolArguments(["restore": true]), project) }.payload
    motionRequire(nothing["restored"] == 0 && nothing["job_id"] == nil, "with nothing cleaned up restore=true starts nothing")
}

@MainActor private func otherSession(_ films: CleanupFilms, _ project: VideoEditProject, _ sibling: VideoEditProject, _ home: URL) async throws {
    AIAccessStore.shared.setMode(.full)
    let sessions = AIProjectSessions.shared
    sessions.noteCall(session: "somebody else")
    sessions.own(sibling, session: "somebody else", client: "Another AI")
    do {
        _ = try await clean(project, ["include_other_projects": true])
        motionRequire(false, "another session's film beside it is not cleaned up")
    } catch { motionRequire("\(error)".contains("Another AI") && films.movies(home).count == 4, "another session's film beside it is not cleaned up (\(error))") }
    sessions.release(sibling)
    let done = try await clean(project, ["include_other_projects": true])
    for film in [project, sibling] { try await films.settle(film) }
    motionRequire(done["status"] == nil && done["deleted_movies"] == 4 && films.movies(home).isEmpty && films.marks(home) == [0, 1, 2, 3],
                  "full access cleans both films at once and reports (\(done.encodedString()))")
    let again = try await clean(project)
    motionRequire(again["deleted_movies"] == 0 && again["note"]?.stringValue?.contains("no rendered motion movie") == true, "a second time there is nothing to delete, and it says so")
}
