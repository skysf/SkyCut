import Foundation
import SrtFlowMCPKit
import SrtFlowShared

// MARK: - Whether the AI asks before applying the receipt's fixes: by permission mode (the user, 2026-12-17)
//
// What it covers: the user's decision 「这里是全部权限就不问了，因为用户这么选择，就是相信我们，想省力」: in full access
// `edit_clips apply_fixes=<revision>` applies at once and says what it fixed; in request approval it answers needs_confirmation
// with the list and a confirm_token (AIConfirmations, the existing flow), and the AI applies only after the user agreed, with
// that token. The token is bound to this project, the revision and the ready fixes' ids: a yes for another list is not one for
// this. The banner's "Fix these" is the person's own click and never asks (EditFixApply.fromBanner).
// What it doesn't: the checks before the commit, the dry run and the commit (EditFixApply).

@MainActor
enum EditFixApproval {
    /// nil: go ahead. Otherwise the question (asked again when a token was not accepted), nothing applied.
    static func check(_ args: AIToolArguments, project: VideoEditProject, entry: EditFixLedger.Entry) throws -> AIToolResult? {
        if AIAccessStore.shared.mode == .full { return nil }
        let action = "fixes:\(project.shortID):\(entry.revision):" + entry.ready.map(\.fix.id).joined(separator: ",")
        let redemption = AIConfirmations.shared.redeem(try args.string("confirm_token"), for: action)
        if redemption == .accepted { return nil }
        let listed = entry.ready.prefix(8).map(describe).joined(separator: "; ")
        let more = entry.ready.count > 8 ? "; and \(entry.ready.count - 8) more" : ""
        let question = "SkyCut found \(entry.ready.count) fix(es) for project \(project.shortID) that keep every heard word: "
            + "\(listed)\(more). Nothing else on the timeline changes, the state before is saved as a version, and one undo step takes "
            + "them back. Ask the user whether to apply them; only after they agree, repeat this exact call with confirm_token."
        return AIConfirmations.shared.ask(question, action: action, refused: redemption.refusal)
    }

    /// One fix in a sentence: its id, where, what.
    static func describe(_ proposal: FixProposal) -> String {
        let fix = proposal.fix
        let at = String(format: "%.2f s", fix.at)
        switch fix.kind {
        case .cutIntoPause:
            return "\(fix.id) \(fix.track) \(at): the cut moved into the pause" + (fix.word.map { " (“\($0)”)" } ?? "")
        case .clickFade:
            return "\(fix.id) \(fix.track) \(at): a \(Int((fix.to * 1000).rounded())) ms fade at a hard cut (a click hint)"
        case .resync:
            return "\(fix.id) \(fix.track) \(at): the sound slid back in step with its picture (\(String(format: "%+.3f", fix.to - fix.from)) s)"
        }
    }
}
