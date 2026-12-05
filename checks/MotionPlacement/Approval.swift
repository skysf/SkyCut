import Foundation
import SrtFlowMCPKit
@testable import SrtFlow

// AI-written pages never ask, in either permission mode (user, 2026-12-05; web-motion-renderer.md section 15): a new page
// renders and lands as one undo step in request-approval mode and in full access, and an older client's confirm_token is
// ignored. Invalid requests are still refused before any job or render.
@MainActor func runMotionApprovalChecks(_ fixture: MotionFixture) async throws {
    let project = fixture.project
    AIMotionTool.answerWithin = 0
    defer { AIMotionTool.answerWithin = 25; AIAccessStore.shared.setMode(.ask) }
    for (mode, label) in [(AIAccessMode.ask, "request approval"), (.full, "full access")] {
        AIAccessStore.shared.setMode(mode)
        let page = MotionFixture.page + "\n<!-- newly written page, \(label) -->"
        let before = project.state
        fixture.resetUndo()
        let first = try await fixture.call(["page": .string(page), "name": .string("New page (\(label))"),
                                            "parameters": ["text": "NO QUESTION", "color": "#44bb99"],
                                            "duration": 0.5, "hit": 0.25, "at": .number(mode == .ask ? 5 : 6)])
        motionRequire(first.payload["status"] != "needs_confirmation" && first.payload["confirm_token"] == nil && !first.isError,
                      "\(label): a new AI-written page starts rendering without asking")
        let answer = try await fixture.completed(first)
        motionRequire(!answer.failed && answer.payload["clip_id"] != nil && project.state.allClips.count == before.allClips.count + 1,
                      "\(label): the new page renders and adds one clip")
        let placed = project.state.allClips.first { $0.webMotion?.page == page }
        motionRequire(placed?.webMotion?.width == 320 && placed?.webMotion?.height == 180,
                      "\(label): an AI page uses the actual project's 320 by 180 canvas")
        motionRequire(project.ownUndoManager.canUndo, "\(label): the new page is an undo step")
        if project.ownUndoManager.canUndo {
            project.ownUndoManager.undo()
            motionRequire(project.state == before && !project.ownUndoManager.canUndo, "\(label): one undo removes the new page")
            project.ownUndoManager.redo()
        }
    }

    AIAccessStore.shared.setMode(.ask)
    let older = MotionFixture.page + "\n<!-- an older client's call -->"
    let token = try await fixture.completed(fixture.call(["page": .string(older), "parameters": ["text": "OLD CLIENT", "color": "#bb7799"],
                                                          "duration": 0.5, "at": 7, "confirm_token": "from-an-older-client"]))
    motionRequire(!token.failed && token.payload["clip_id"] != nil && token.payload["status"] != "needs_confirmation",
                  "an older client's confirm_token is ignored and the page renders")
    guard let stored = project.state.allClips.first(where: { $0.webMotion?.page == older }) else {
        throw AIToolError("The older client's page was not placed")
    }
    let parameterChange = try await fixture.completed(fixture.call(["clip_id": .string(stored.id.uuidString), "parameters": ["text": "REVISED"]]))
    motionRequire(!parameterChange.failed && parameterChange.payload["status"] != "needs_confirmation",
                  "parameters of a stored page re-render without a question")
    try await rejectedBeforeRender(fixture)
}

@MainActor private func rejectedBeforeRender(_ fixture: MotionFixture) async throws {
    let project = fixture.project
    let id = project.state.allClips.first!.id.uuidString
    let before = project.state
    let invalid: [[String: JSONValue]] = [
        ["clip_id": .string(id), "track": "V1"],
        ["clip_id": .string(id), "at": 1, "hit_at": 2],
        ["clip_id": .string(id), "hit": 0.4, "hit_at": 0.1],
        ["clip_id": .string(id), "duration": 0],
        ["clip_id": .string(id), "parameters": "bad object"]
    ]
    for (index, values) in invalid.enumerated() {
        do {
            _ = try await fixture.call(values)
            motionRequire(false, "invalid request \(index + 1) must be refused before rendering")
        } catch {
            motionRequire(project.state == before, "invalid request \(index + 1) changes no timeline state")
        }
    }
    motionRequire(AIJobs.shared.running.filter { $0.kind == .motion }.isEmpty, "invalid requests leave no render job running")
}
