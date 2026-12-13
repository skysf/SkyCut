import Foundation
import SrtFlowMCPKit
import SrtFlowWebMotionKit

// Reads one set_motion call into a validated source and placement. Rendering and timeline mutation happen later.
@MainActor
struct AIMotionRequest {
    var record: WebMotionClipRecord
    var replacing: UUID?
    var at: Double?
    var hitAt: Double?
    var target: TrackDropTarget?
    var expectedClip: EditClip?
    var expectedSourceLane: WebMotionSourceLane?
    var expectedTargetLaneID: UUID?
    /// The movie format this call named; the answer words what came out of it.
    var askedFormat: WebMotionFormatRequest?

    init(_ args: AIToolArguments, state: TimelineState, playhead: Double) throws {
        let replacing = try args.string("clip_id").map { try AIShortIDs(state: state).resolve($0) }
        let current = replacing.flatMap { state.clip(with: $0) }
        if replacing != nil, current?.webMotion == nil { throw AIToolError("clip_id must be a web-motion clip.") }
        let page = try args.string("page")
        let template = try args.string("template")
        guard page == nil || template == nil else { throw AIToolError("Pass template or page, not both.") }
        var source = try template.map { try MotionPresetLibrary.template($0, in: state) } ?? current?.webMotion
        if let page, var revised = current?.webMotion {
            // Revising a clip's own page changes only the page: its values, form, fonts, name, timing and geometry stay.
            revised.page = page
            revised.templateID = nil
            source = revised
        } else if let page {
            let canvas = TimelineRenderSize.size(for: state)
            source = WebMotionClipRecord(page: page, width: Int(canvas.width), height: Int(canvas.height), fps: state.frameRate.fps)
        } else if template != nil, let stored = current?.webMotion, var swapped = source {
            // A template on an existing clip brings its page, form and fonts; the clip's values (over the template's
            // defaults), name, timing and movie format stay.
            var values = try WebMotionParameters.readObject(swapped.parametersJSON)
            values.merge(try WebMotionParameters.readObject(stored.parametersJSON)) { _, kept in kept }
            swapped.parametersJSON = try WebMotionParameters.canonical(values)
            swapped.name = stored.name
            swapped.forcedFormat = stored.forcedFormat
            source = swapped
        }
        guard var record = source else { throw AIToolError("Pass template, page, or an existing web-motion clip_id.") }
        // A project lookup chooses a copy; it does not replace the stored source's origin.
        if let template, record.templateID == nil { record.templateID = template }
        if let name = try args.string("name") { record.name = name }
        guard !record.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIToolError("name must not be empty.") }
        var values = try WebMotionParameters.readObject(record.parametersJSON)
        if args.has("parameters") {
            guard let changes = args.raw["parameters"]?.objectValue else { throw AIToolError("parameters must be an object.") }
            values.merge(changes) { _, value in value }
        }
        record.parametersJSON = try WebMotionParameters.canonical(values)
        record.duration = try args.double("duration") ?? values["duration"]?.doubleValue ?? record.duration
        record.hitTime = try args.double("hit") ?? values["hit"]?.doubleValue ?? record.hitTime
        if let fields = try args.array("fields") { record.parameterFields = try fields.map(Self.field) }
        else if record.parameterFields.isEmpty { record.parameterFields = WebMotionParameters.inferredFields(values) }
        if let fonts = try args.stringArray("fonts") {
            record.fonts = fonts
        }
        let formats = WebMotionFormatRequest.allCases.map(\.rawValue)
        askedFormat = try args.choice("format", from: formats).flatMap(WebMotionFormatRequest.init(rawValue:))
        // hevc and auto write the same movie (a see-through page is ProRes 4444 either way), so only a forced one is kept.
        if let askedFormat { record.forcedFormat = askedFormat == .prores4444 ? .prores4444 : nil }
        record = try WebMotionParameters.normalized(record)
        try WebMotionValidation.validate(record)
        var at = try args.double("at")
        let hitAt = try args.double("hit_at")
        if at == nil, hitAt == nil, current == nil { at = max(0, playhead) }
        _ = try WebMotionActions.startTime(record, before: current, at: at, hitAt: hitAt)
        let target = try args.string("track").map { try AITrackName.target($0, in: state) }
        if let target { try WebMotionActions.requireUpperTrack(target) }
        let targetLaneID: UUID?
        if case .overlay(let index)? = target, state.overlayTracks.indices.contains(index) {
            targetLaneID = state.overlayTracks[index].id
        } else { targetLaneID = nil }
        self.record = record
        self.replacing = replacing
        self.expectedClip = current
        self.expectedSourceLane = WebMotionSourceLane.capture(replacing, in: state)
        self.at = at
        self.hitAt = hitAt
        self.target = target
        self.expectedTargetLaneID = targetLaneID
    }

    /// Existing destinations follow their identity across a queued job. A missing or hidden lane takes the existing upper
    /// fallback; an old index must never silently name a different lane. New/insert targets retain their own semantics.
    func resolvedTarget(in state: TimelineState) -> TrackDropTarget? {
        guard let target, case .overlay = target else { return target }
        return expectedTargetLaneID.flatMap { id in state.overlayTracks.firstIndex { $0.id == id && !$0.isHidden } }
            .map(TrackDropTarget.overlay) ?? .newOverlayTop
    }

    private static func field(_ value: JSONValue) throws -> WebMotionParameterField {
        let args = AIToolArguments(value)
        guard value.objectValue != nil,
              let kind = try args.choice("type", from: ["text", "font", "color", "number"]).flatMap(WebMotionParameterField.Kind.init(rawValue:)) else {
            throw AIToolError("Each field needs type: text, font, color, or number.")
        }
        return .init(key: try args.requiredString("key"), label: try args.requiredString("label"), kind: kind,
                     minimum: try args.double("minimum"), maximum: try args.double("maximum"))
    }
}
