import Foundation
import SrtFlowMCPKit

// Compact discovery and editable values in get_timeline, without repeating stored HTML in every timeline response.
enum AIMotionSummary {
    static func library(_ state: TimelineState) -> JSONValue {
        .array(MotionPresetLibrary.entries(in: state).map { entry in
            switch entry {
            case .native(let kind):
                return ["id": .string(entry.id), "kind": "native", "name": .string(kind.title), "tool": "set_text"]
            case .official(let template):
                return ["id": .string(entry.id), "kind": "web", "origin": "official", "name": .string(template.titleKey),
                        "tool": "set_motion", "duration": .number(template.duration), "hit": .number(template.hit),
                        "parameters": .object(template.parameters)]
            case .web(_, let record, _):
                var value: [String: JSONValue] = [
                    "id": .string(entry.id), "kind": "web", "name": .string(record.name), "tool": "set_motion",
                    "duration": .number(record.duration), "hit": .number(record.hitTime),
                    "parameters": .object(WebMotionParameters.object(record.parametersJSON))]
                if let format = record.forcedFormat { value["format"] = .string(format.rawValue) }
                return .object(value)
            }
        })
    }

    /// A clip's web motion; `clip` gives its moments their timeline times (`at` while this piece shows them; `local`: page seconds).
    static func clip(_ record: WebMotionClipRecord, in clip: EditClip) -> JSONValue {
        guard case .object(var values) = Self.clip(record) else { return Self.clip(record) }
        // Only a page that names moments says so: one without (or a movie from before moments) reads as before.
        if let moments = record.provenance?.moments, !moments.isEmpty {
            let piece = TimelineLinkage.Piece(clip)
            values["moments"] = .array(moments.map { moment in
                let at = piece.time(atSource: moment.time)
                var entry: [String: JSONValue] = ["name": .string(moment.name), "local": AIFormat.seconds(moment.time)]
                if at >= clip.timelineStart - TimelineLinkage.epsilon, at < clip.timelineEnd - TimelineLinkage.epsilon { entry["at"] = AIFormat.seconds(at) }
                return .object(entry)
            })
        }
        return .object(values)
    }

    static func clip(_ record: WebMotionClipRecord) -> JSONValue {
        var values: [String: JSONValue] = [
            "parameters": .object(WebMotionParameters.object(record.parametersJSON)),
            "duration": .number(record.duration), "hit": .number(record.hitTime),
            "fields": .array(record.parameterFields.map { field in
                var value: [String: JSONValue] = ["key": .string(field.key), "label": .string(field.label), "type": .string(field.kind.rawValue)]
                if let low = field.minimum { value["minimum"] = .number(low) }
                if let high = field.maximum { value["maximum"] = .number(high) }
                return .object(value)
            })
        ]
        if let template = record.templateID { values["template"] = .string(template) }
        if let format = record.forcedFormat { values["format"] = .string(format.rawValue) }
        if let previous = record.provenance {
            values["renderer"] = .number(Double(previous.renderer))
            values["macOS"] = .string(previous.macOS)
            values["fonts"] = .array(previous.fonts.map(JSONValue.string))
        }
        let warnings = WebMotionEnvironment.warnings(for: record)
        if !warnings.isEmpty { values["warnings"] = .array(warnings.map(JSONValue.string)) }
        return .object(values)
    }
}
