import Foundation

// One pending note per project. The field mirrors each keystroke here so saving
// can settle it synchronously, even when AppKit has kept the popover content alive.
// The draft is transient. Only setMarkerText writes the timeline and registers undo.
struct MarkerNoteDraft {
    let ref: MarkerRef
    let baseline: String
    var text: String
}

extension VideoEditProject {
    func beginMarkerDraft(_ ref: MarkerRef) {
        guard markerDraft?.ref != ref else { return }
        commitMarkerDraft()
        guard let marker = state.marker(ref) else { return }
        markerDraft = MarkerNoteDraft(ref: ref, baseline: marker.text, text: marker.text)
    }

    func updateMarkerDraft(_ ref: MarkerRef, text: String) {
        // Return or an explicit save can settle a note while the field stays open.
        if markerDraft == nil { beginMarkerDraft(ref) }
        guard markerDraft?.ref == ref else { return }
        markerDraft?.text = text
    }

    /// A late dismissal for one marker must leave the next editor's draft alone.
    @discardableResult
    func commitMarkerDraft(for ref: MarkerRef? = nil) -> Bool {
        guard let draft = markerDraft, ref == nil || ref == draft.ref else { return false }
        markerDraft = nil
        guard draft.text != draft.baseline, state.marker(draft.ref)?.text == draft.baseline else { return false }
        setMarkerText(draft.ref, draft.text)
        return true
    }

    /// The person changed the note while its text changed in the project: committing it now drops the typing.
    var markerDraftOverAChange: Bool {
        guard let draft = markerDraft else { return false }
        return draft.text != draft.baseline && state.marker(draft.ref)?.text != draft.baseline
    }

    /// The note's draft would commit now: changed, and the note still what it began on.
    var markerDraftCommits: Bool {
        guard let draft = markerDraft else { return false }
        return draft.text != draft.baseline && state.marker(draft.ref)?.text == draft.baseline
    }
}
