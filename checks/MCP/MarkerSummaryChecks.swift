import CoreGraphics
import Foundation
import SrtFlowMCPKit

// get_timeline's markers (AIMarkerSummary, 2026-12-09): every marker the user can see, on the ruler and on every kind of
// item, in one list in time order, with its timeline second, note, colour, what it sits on and whether it is the selected
// one. Markers trimmed out of their item's window are left out, clip entries carry no markers of their own, and edit_clip's
// reply still shows the clip's. Rules: docs/architecture/clip-markers.md section 13. Build: scripts/check-mcp.sh.

func runMarkerSummaryChecks() {
    checkEveryKindOfHostIsListed()
    checkMarkerFields()
    checkHiddenAndOutOfRange()
    checkEditClipReply()
}

/// The kinds of things a marker can sit on. `kind(of:)` and `owner(_:in:)` switch with no default, so a new `MarkerOwner`
/// case does not compile here until it has a kind, an item in `everyKind()` and a place in get_timeline's list.
private enum HostKind: CaseIterable {
    case ruler, clip, text, shape, filter
}

private func kind(of owner: MarkerOwner) -> HostKind {
    switch owner {
    case .ruler: return .ruler
    case .clip: return .clip
    case .text: return .text
    case .shape: return .shape
    case .filter: return .filter
    }
}

/// What get_timeline writes in `on` for this owner.
private func onName(_ owner: MarkerOwner, _ ids: AIShortIDs) -> String {
    switch owner {
    case .ruler: return "ruler"
    case .clip(let id), .text(let id), .shape(let id), .filter(let id): return ids.short(id)
    }
}

/// One item of each kind with one marker on it. Timeline seconds: ruler 1, text 3.5, shape 7, clip 12, filter 22.
private func everyKind() -> (state: TimelineState, refs: [HostKind: MarkerRef]) {
    var state = TimelineState()
    var refs: [HostKind: MarkerRef] = [:]
    for kind in HostKind.allCases {
        switch kind {
        case .ruler:
            let marker = ClipMarker(sourceTime: 1)
            state.rulerMarkers = [marker]
            refs[kind] = MarkerRef(owner: .ruler, markerID: marker.id)
        case .clip:
            var clip = videoClip(10, 5, sourceStart: 2)  // timeline 10–15 shows source 2–7
            let marker = ClipMarker(sourceTime: 4, color: .green, text: "beautiful shot")
            clip.markers = [marker]
            state.mainClips = [clip]
            refs[kind] = MarkerRef(owner: .clip(clip.id), markerID: marker.id)
        case .text:
            var text = TextOverlay(text: "Title", timelineStart: 3, duration: 3)
            let marker = ClipMarker(sourceTime: 0.5, text: "make it bigger")
            text.markers = [marker]
            state.textOverlays = [text]
            refs[kind] = MarkerRef(owner: .text(text.id), markerID: marker.id)
        case .shape:
            var shape = ShapeAnnotation(kind: .rectangle, timelineStart: 6, duration: 3)
            let marker = ClipMarker(sourceTime: 1, color: .blue)
            shape.markers = [marker]
            state.shapes = [shape]
            refs[kind] = MarkerRef(owner: .shape(shape.id), markerID: marker.id)
        case .filter:
            var filter = FilterClip(preset: .warmSun, timelineStart: 20, duration: 4, layer: 0)
            let marker = ClipMarker(sourceTime: 2, color: .purple, text: "too warm")
            filter.markers = [marker]
            state.filters = [filter]
            refs[kind] = MarkerRef(owner: .filter(filter.id), markerID: marker.id)
        }
    }
    return (state, refs)
}

private func summary(_ state: TimelineState, selected: MarkerRef? = nil) -> JSONValue {
    let context = AITimelineSummary.Context(
        ids: AIShortIDs(state: state), workspace: URL(fileURLWithPath: "/tmp/srtflow-mcp-check"), playhead: 0,
        selection: [], renderSize: CGSize(width: 1920, height: 1080), selectedMarker: selected
    )
    return AITimelineSummary.make(state, context)
}

private func checkEveryKindOfHostIsListed() {
    let (state, refs) = everyKind()
    checkEqual(Set(state.markerOwners.map(kind(of:))), Set(HostKind.allCases), "markerOwners walks every kind of marker host")
    let ids = AIShortIDs(state: state)
    let listed = summary(state)["markers"]?.arrayValue ?? []
    checkEqual(listed.count, HostKind.allCases.count, "get_timeline lists one marker per kind of host")
    for kind in HostKind.allCases {
        guard let ref = refs[kind] else {
            check(false, "everyKind() puts a marker on a \(kind)")
            continue
        }
        check(listed.contains { $0["on"]?.stringValue == onName(ref.owner, ids) },
              "get_timeline lists the marker on the \(kind) (on = \(onName(ref.owner, ids)))")
    }
}

private func checkMarkerFields() {
    let (state, refs) = everyKind()
    let ids = AIShortIDs(state: state)
    let result = summary(state, selected: refs[.text])
    let listed = result["markers"]?.arrayValue ?? []
    checkEqual(listed.compactMap { $0["time"]?.doubleValue }, [1, 3.5, 7, 12, 22], "markers come earliest first, in timeline seconds")
    let onClip = listed.first { $0["on"]?.stringValue == refs[.clip].map { onName($0.owner, ids) } }
    checkEqual(onClip?["time"]?.doubleValue, 12, "a clip marker on source 4 s of a clip that shows source 2 s at 10 s is at 12 s")
    checkEqual(onClip?["note"]?.stringValue, "beautiful shot", "the note")
    checkEqual(onClip?["color"]?.stringValue, "green", "the colour")
    let onRuler = listed.first { $0["on"]?.stringValue == "ruler" }
    check(onRuler?["note"] == nil && onRuler?["color"] == nil, "an empty note and red, the default, are left out")
    checkEqual(listed.filter { $0["selected"] == true }.compactMap { $0["on"]?.stringValue },
               [refs[.text].map { onName($0.owner, ids) } ?? "?"], "only the marker the user selected says selected")
    let firstClip = result["tracks"]?.arrayValue?.first?["clips"]?.arrayValue?.first
    check(firstClip != nil && firstClip?["markers"] == nil, "a clip's entry carries no markers of its own (one list, no duplicates)")
    check(summary(TimelineState())["markers"] == nil, "no markers, no markers key")

    var fast = videoClip(30, 10)
    fast.speed = 2  // source 4 s plays at 30 + 4 / 2
    fast.markers = [ClipMarker(sourceTime: 4, text: "   ")]
    var sped = TimelineState()
    sped.mainClips = [fast]
    let spedMarker = summary(sped)["markers"]?.arrayValue?.first
    checkEqual(spedMarker?["time"]?.doubleValue, 32, "a clip marker follows the clip's speed")
    check(spedMarker != nil && spedMarker?["note"] == nil, "a note of only spaces is left out, as the timeline shows no bubble")
}

private func checkHiddenAndOutOfRange() {
    var (state, _) = everyKind()
    state.mainClips[0].markers.append(ClipMarker(sourceTime: 9, text: "trimmed away"))  // the clip shows source 2–7
    state.textOverlays[0].markers.append(ClipMarker(sourceTime: 5, text: "past the text's end"))  // the text lasts 3 s
    state.rulerMarkers.append(ClipMarker(sourceTime: 100, text: "after the end"))
    let listed = summary(state)["markers"]?.arrayValue ?? []
    let notes = listed.compactMap { $0["note"]?.stringValue }
    check(!notes.contains("trimmed away") && !notes.contains("past the text's end"),
          "markers trimmed out of their item's window are hidden in the timeline, and left out")
    check(notes.contains("after the end"), "a ruler marker after the end of the timeline is listed (the ruler shows it)")
    checkEqual(listed.last?["time"]?.doubleValue, 100, "and it comes last")
}

private func checkEditClipReply() {
    let (state, refs) = everyKind()
    guard case .clip(let id)? = refs[.clip]?.owner else {
        check(false, "everyKind() has a clip")
        return
    }
    let context = AITimelineSummary.Context(
        ids: AIShortIDs(state: state), workspace: nil, playhead: 0, selection: [], renderSize: CGSize(width: 1920, height: 1080)
    )
    let plan = AIClipEditPlan(id: id, change: AIClipChange(), canvas: CGSize(width: 1920, height: 1080))
    let reply = plan.summary(old: nil, in: state, context: context)
    checkEqual(reply["markers"], [["time": 12, "note": "beautiful shot", "color": "green"]],
               "edit_clip's reply shows the clip's markers as its markers parameter takes them")
    var bare = state
    bare.mainClips[0].markers = []
    check(plan.summary(old: nil, in: bare, context: context)["markers"] == nil, "a clip without markers has none in the reply")
}
