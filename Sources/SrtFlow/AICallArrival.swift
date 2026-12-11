import Foundation
import SrtFlowMCPKit

// MARK: - What an AI call addressed when it arrived, checked again after every wait before it acts (PR #603 review round 2)
//
// What this owns: one call's arrival snapshot and the one check made after each wait between its arrival and its tool. The waits
// (AIToolRouter): the session's earlier opens / closes (queueKeys), the account step (AIAccountStep), its line (AICallLines, a
// look's included), the editor (AIEditorPresenter.prepareEditor). At arrival: AISession's Stop count; once the session's earlier
// switches are done, the project the call addresses (its explicit `project`, else the session's current one, else the main
// window's) by short id, document generation and window. After each wait, before it claims a project, starts a round, brings a
// window forward, quotes, reserves, starts a job or lands:
// - another project in its place (the main window's replaced, the session's closed and another picked) refuses it;
// - a Stop on its project since it arrived refuses it, however long it waited; AIRound's 10 s rule stays for calls that arrive
//   after a Stop. A paid call that addresses no project (generate_media, manage_voices, manage_characters) is refused by a Stop
//   since its arrival on the project it would stop with, where a Stop cancels its job once started (AIJobs).
// Not this file: the waits themselves, the 10 s rule (AIRound), choosing and claiming the project (AIProjectSessions).

@MainActor
final class AICallArrival {
    /// A project as a call addresses it: `generation` and `window` nil when no project with this short id is open.
    struct Target: Equatable {
        let id: String
        let generation: Int?
        let window: ObjectIdentifier?
    }

    /// The paid calls that address no project: a Stop on the project they would stop with refuses them too.
    static let paidWithoutProject: Set<MCPToolName> = [.generateMedia, .manageVoices, .manageCharacters]

    /// AISession's Stop count when the call arrived.
    let stopSequence: Int
    private(set) var target: Target?

    init(stopSequence: Int) {
        self.stopSequence = stopSequence
    }

    /// Notes what the call addresses: after the session's earlier switches (queueKeys waited for them), before any later wait.
    func capture(_ tool: MCPToolName, _ args: AIToolArguments, session: String) {
        target = AIProjectBinding.usesProject(tool, args) ? Self.addressed(args, session: session) : nil
    }

    /// The project the call addresses, while it is still the one it arrived for.
    var project: VideoEditProject? {
        guard let target, let generation = target.generation, let project = OpenProjects.shared.project(shortID: target.id),
              project.documentGeneration == generation else { return nil }
        return project
    }

    /// After a wait: why the call must not go on (shown to the AI as is), or nil.
    func refusal(_ tool: MCPToolName, _ args: AIToolArguments, session: String) -> String? {
        if let target {
            let now = Self.addressed(args, session: session)
            guard now == target else { return Self.changed(target, now: now) }
            guard let project = OpenProjects.shared.project(shortID: target.id) else { return nil }
            return AISession.shared.round(for: project).refusal(sinceArrival: stopSequence)
        }
        guard Self.paidWithoutProject.contains(tool) else { return nil }
        let project = AIProjectSessions.shared.projects(of: session).last ?? OpenProjects.shared.primary
        return AISession.shared.round(for: project).refusal(sinceArrival: stopSequence)
    }

    /// As AIToolRouter.queueKeys and AIProjectTargeting decide it: the explicit project, the session's current one, the main window's.
    private static func addressed(_ args: AIToolArguments, session: String) -> Target {
        let id = (try? args.string("project")) ?? AIProjectSessions.shared.ownership.current(of: session) ?? OpenProjects.shared.primary.shortID
        guard let project = OpenProjects.shared.project(shortID: id) else { return Target(id: id, generation: nil, window: nil) }
        return Target(id: id, generation: project.documentGeneration, window: ObjectIdentifier(project))
    }

    private static func changed(_ target: Target, now: Target) -> String {
        let what: String
        if target.generation == nil {
            what = "no project \(target.id) was open when this call arrived"
        } else if now.id != target.id || now.generation == nil {
            what = "project \(target.id), the one this call was for, was closed while it waited"
        } else {
            what = "another project was opened in \(target.id)'s place (the main window's) while this call waited"
        }
        return "Not done: \(what). Nothing was changed. Call get_status to see the open projects, then call again with the "
            + "project the user means."
    }
}
