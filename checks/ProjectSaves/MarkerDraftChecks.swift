import Foundation
@testable import SrtFlow

// Exercise the real project, writer and undo manager without opening an editor.
// The presentation binding and the field's connection are checked in project-file-wiring.sh.
@MainActor enum MarkerDraftChecks {
    static func run(_ checks: Checks, root: URL) async {
        await saveAndClose(checks, root: root)
        let project = makeProject("Marker edits", in: root)
        defer { _ = OpenProjects.shared.close(project) }
        let first = addMarker(project, at: 1)
        let second = addMarker(project, at: 2)
        let undo = project.ownUndoManager
        undo.removeAllActions()

        project.beginMarkerDraft(first)
        project.updateMarkerDraft(first, text: "changed back")
        project.updateMarkerDraft(first, text: "")
        checks.require(!project.commitMarkerDraft(for: first) && !undo.canUndo,
                       "unchanged text leaves no undo step")

        project.beginMarkerDraft(first)
        project.updateMarkerDraft(first, text: "Cut")
        project.updateMarkerDraft(first, text: "Cut here")
        checks.require(!undo.canUndo && project.state.marker(first)?.text == "", "typing leaves the timeline alone")
        project.beginMarkerDraft(second)
        checks.require(project.state.marker(first)?.text == "Cut here" && undo.canUndo,
                       "the next editor synchronously settles the first")
        project.updateMarkerDraft(second, text: "Start music")
        checks.require(!project.commitMarkerDraft(for: first) && project.state.marker(second)?.text == "",
                       "a late dismissal cannot commit the next note")
        checks.require(project.commitMarkerDraft(for: second) && project.state.marker(second)?.text == "Start music",
                       "dismissing the second editor commits its own text immediately")

        undo.removeAllActions()
        project.beginMarkerDraft(first)
        project.updateMarkerDraft(first, text: "old draft")
        project.setMarkerText(first, "newer edit")
        project.beginMarkerDraft(first) // a refresh of the same editor must never move its baseline
        project.updateMarkerDraft(first, text: "still the old draft")
        undo.removeAllActions()
        checks.require(!project.commitMarkerDraft(for: first) && project.state.marker(first)?.text == "newer edit"
                       && !undo.canUndo, "another edit wins over a pending note without an extra undo step")

        project.beginMarkerDraft(first)
        project.updateMarkerDraft(first, text: "discard on delete")
        project.deleteMarker(first)
        checks.require(project.markerDraft == nil && project.state.marker(first) == nil, "deleting discards its draft")
        undo.undo()
        project.endPendingTextEditing()
        checks.require(project.state.marker(first)?.text == "newer edit", "undoing deletion restores the saved note only")

        project.beginMarkerDraft(second)
        project.updateMarkerDraft(second, text: "removed elsewhere")
        project.perform(rebuildsPreview: false) { $0.removeMarker(second) }
        undo.removeAllActions()
        checks.require(!project.commitMarkerDraft(for: second) && project.markerDraft == nil && !undo.canUndo,
                       "a missing marker consumes the draft without an edit")
    }

    private static func saveAndClose(_ checks: Checks, root: URL) async {
        let project = makeProject("Pending note", in: root)
        let ref = addMarker(project, at: 3)
        guard let url = project.documentURL, await project.flushToFile(deadline: 5) == .saved else {
            _ = OpenProjects.shared.close(project)
            return checks.require(false, "save the marker fixture")
        }
        let undo = project.ownUndoManager
        undo.removeAllActions()
        project.beginMarkerDraft(ref)
        project.updateMarkerDraft(ref, text: "First")
        let note = "  First line\nSecond line\n"
        project.updateMarkerDraft(ref, text: note)
        checks.require(!project.hasUnsavedChanges && !undo.canUndo, "a clean file can still have a pending note")
        let saved = await project.flushToFile(deadline: 5)
        let disk = try? VideoEditProjectIO.load(from: url).timeline
        checks.require(saved == .saved && disk?.marker(ref)?.text == note && project.markerDraft == nil,
                       "Save includes the exact note, including outer whitespace, before the editor disappears")
        checks.require(undo.canUndo, "saving pending typing registers undo")
        if undo.canUndo {
            undo.undo()
            checks.require(!undo.canUndo && project.state.marker(ref)?.text == "", "one undo removes all the typing")
            undo.redo()
        }

        project.updateMarkerDraft(ref, text: "Typed after Save")
        let closed = await OpenProjects.shared.closeProject(project)
        let afterClose = try? VideoEditProjectIO.load(from: url).timeline
        checks.require(closed && afterClose?.marker(ref)?.text == "Typed after Save",
                       "closing saves continued typing without waiting for Return or disappearance")
        if !closed { _ = OpenProjects.shared.close(project) }
    }

    private static func addMarker(_ project: VideoEditProject, at time: Double) -> MarkerRef {
        project.addMarker(to: .ruler, atTimeline: time)
        guard let ref = project.selectedMarkerRef else { fatalError("missing ruler marker fixture") }
        return ref
    }
}
