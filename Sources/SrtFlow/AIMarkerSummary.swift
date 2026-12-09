import Foundation
import SrtFlowMCPKit

// MARK: - The user's markers as the AI reads them
//
// What it does: every marker the user can see, on the ruler and on each clip, text, shape and filter, as one list in time
// order for get_timeline: the timeline second it sits on, its note, its colour (red, the default, left out), what it sits
// on (the ruler, or the item's short id) and whether it is the one the user selected. Also one clip's markers in the shape
// edit_clip's markers parameter takes, for edit_clip's reply. Pure values, reached by scripts/check-mcp.sh.
// What it doesn't do: write markers (edit_clip's markers parameter is AIClipDetails), decide which markers are in a host's
// window (MarkerHost.visibleMarkers), list the hosts (TimelineState.markerHosts), shorten ids (AIShortIDs).
// Rules: docs/architecture/clip-markers.md section 13; the user's decisions: docs/plans/2026-12-09-markers-for-ai.md.

enum AIMarkerSummary {
    /// get_timeline's markers: every visible marker, earliest first; markers at the same moment keep the owners' order
    /// (ruler, clips, texts, shapes, filters). Empty when the timeline has none.
    static func list(_ state: TimelineState, ids: AIShortIDs, selected: MarkerRef?) -> [JSONValue] {
        var found: [(time: Double, entry: [String: JSONValue])] = []
        for (owner, host) in state.markerHosts {
            for marker in host.visibleMarkers {
                let time = second(of: marker, on: host)
                var entry = fields(marker, at: time)
                entry["on"] = .string(name(of: owner, ids: ids))
                if selected == MarkerRef(owner: owner, markerID: marker.id) { entry["selected"] = true }
                found.append((time, entry))
            }
        }
        return found.enumerated()
            .sorted { $0.element.time != $1.element.time ? $0.element.time < $1.element.time : $0.offset < $1.offset }
            .map { .object($0.element.entry) }
    }

    /// One clip's visible markers as edit_clip's markers parameter takes them (time, note, color), for edit_clip's reply.
    /// nil when it has none.
    static func clip(_ clip: EditClip) -> JSONValue? {
        let markers = clip.visibleMarkers
        guard !markers.isEmpty else { return nil }
        return .array(markers.map { .object(fields($0, at: second(of: $0, on: clip))) })
    }

    /// Where the marker is drawn, in timeline seconds. One kept inside the half-millisecond edge tolerance before 0 is
    /// reported at 0, since every tool refuses a negative time.
    private static func second(of marker: ClipMarker, on host: some MarkerHost) -> Double {
        max(0, host.timelineTime(of: marker))
    }

    /// `ruler`, or the short id of the item the marker sits on (the id every other tool takes).
    private static func name(of owner: MarkerOwner, ids: AIShortIDs) -> String {
        switch owner {
        case .ruler: return "ruler"
        case .clip(let id), .text(let id), .shape(let id), .filter(let id): return ids.short(id)
        }
    }

    /// What the user sees on a marker: where it is, the note when it has words, the colour when it is not red.
    private static func fields(_ marker: ClipMarker, at time: Double) -> [String: JSONValue] {
        var entry: [String: JSONValue] = ["time": AIFormat.seconds(time)]
        if marker.hasText { entry["note"] = .string(marker.text) }
        if marker.color != .red { entry["color"] = .string(marker.color.rawValue) }
        return entry
    }
}
