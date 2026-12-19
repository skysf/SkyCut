import Foundation

// MARK: - 工具说明：时间线（读、放素材、改片段、切、删、转场、文字、滤镜、画面比例）
//
// 管什么：这几样工具给 AI 看的说明文字和参数表。清单的总入口在 MCPToolCatalog.swift。

public enum MCPTimelineTools {
    static func definition(for name: MCPToolName) -> MCPToolDefinition {
        switch name {
        case .getTimeline:
            return MCPToolDefinition(
                .getTimeline, title: "Read the timeline",
                description: """
                Read-only. Every track, clip, text, shape and subtitle with ids, timing and settings, plus the user's markers (their \
                notes: act on one only when the user asks), canvas, frame rate, linkage and magnet. edit_limits gives the native ranges and \
                whether out-of-range values fail or clamp. Read it before editing for fresh ids; music_credits lists library music to \
                credit. Before working from markers: skycut_guide topic=get_timeline.
                """,
                input: MCPSchema.object([
                    "changes": MCPSchema.boolean("Only what changed since your last changes read: skycut_guide topic=get_timeline section=changes."),
                    "since": MCPSchema.string("With changes: compare with this saved version (before_round_version) instead.")
                ]),
                readOnly: true
            )
        case .addClips:
            return addClips
        case .editClip:
            return editClip
        case .setKeyframes:
            return MCPToolDefinition(
                .setKeyframes, title: "Keyframes",
                description: """
                Animate clip position, scale, rotation and opacity. Each list replaces its keys; [] removes them. \
                Timeline seconds or relative 0–1. One undo step; clamping reports requested/applied/adjustments. \
                Placement limits: skycut_guide topic=set_keyframes.
                """,
                input: MCPSchema.object([
                    "clip_id": MCPSchema.string("Clip id from get_timeline."),
                    "relative": MCPSchema.boolean("Times are fractions 0–1 of the clip instead of seconds."),
                    "easing": MCPSchema.string("Curve: easeInOut (default), easeIn, easeOut, linear, snap, overshoot or spring.", oneOf: MCPVocabulary.keyframeEasings),
                    "position": MCPSchema.array(of: MCPSchema.object([
                        "time": MCPSchema.number("Timeline seconds (≥ 0), or 0–1 with relative=true.", minimum: 0),
                        "x": MCPSchema.number("Centre across, 0–1 on the frame (-2…3 for a picture bigger than the frame).", minimum: MCPFramingLimits.center.lowerBound, maximum: MCPFramingLimits.center.upperBound),
                        "y": MCPSchema.number("Centre down, -2 to 3 (0–1 on the frame).", minimum: MCPFramingLimits.center.lowerBound, maximum: MCPFramingLimits.center.upperBound)
                    ], required: ["time", "x", "y"]), "Position."),
                    "scale": MCPSchema.array(of: MCPSchema.object([
                    "time": MCPSchema.number("Timeline seconds (≥ 0), or 0–1 with relative=true.", minimum: 0),
                    "value": MCPSchema.number("Size, 0.02–8 (1 = fits); clamps to runtime keyframe_scale limits.", minimum: MCPFramingLimits.keyframeScale.lowerBound, maximum: MCPFramingLimits.keyframeScale.upperBound)
                ], required: ["time", "value"]), "Scale."),
                    "rotation": MCPSchema.array(of: MCPSchema.object([
                    "time": MCPSchema.number("Timeline seconds (≥ 0), or 0–1 with relative=true.", minimum: 0),
                    "degrees": MCPSchema.number("Clockwise degrees.")
                ], required: ["time", "degrees"]), "Rotation."),
                    "opacity": MCPSchema.array(of: MCPSchema.object([
                    "time": MCPSchema.number("Timeline seconds (≥ 0), or 0–1 with relative=true.", minimum: 0),
                    "value": MCPSchema.number("0 = invisible, 1 = solid.")
                ], required: ["time", "value"]), "Opacity.")
                ], required: ["clip_id"])
            )
        case .setTrack:
            // duck_others_db (ducking under speech, 2026-11-18 MCP-29) is a parameter here, not a new tool: the catalog had under
            // 1 KB left; the rules are in the guide's set_track topic (MCPGuideTimelineEditTopics).
            return MCPToolDefinition(
                .setTrack, title: "Track settings",
                description: """
                Set track volume_db or hidden (left out of preview and export); master is the final fader. duck_others_db dips \
                other tracks under this track's lines. One undo step; clamping reports requested/applied/adjustments. Ducking: \
                skycut_guide topic=set_track.
                """,
                input: MCPSchema.object([
                    "track": MCPSchema.string("V1, V2… / A1, A2…, or master."),
                    "volume_db": MCPSchema.number("Fader dB within edit_limits.volume_db; returns requested/applied/adjustments."),
                    "hidden": MCPSchema.boolean("Hide or show the whole track (not for master)."),
                    "duck_others_db": MCPSchema.number("Dip under this track's lines, -30 to 0 dB.", minimum: -30, maximum: 0),
                    "duck_tracks": MCPSchema.string("Only these tracks, e.g. A2+V1.")
                ], required: ["track"])
            )
        case .splitClip:
            return MCPToolDefinition(
                .splitClip, title: "Split clips",
                description: """
                Cut clips in two at a timeline time: without clip_ids, the V1 clip under that time. Returns the ids of the new \
                right-hand pieces. One undo step.
                """,
                input: MCPSchema.object([
                    "time": MCPSchema.number("Timeline time in seconds where to cut (≥ 0).", minimum: 0),
                    "clip_ids": MCPSchema.array(of: MCPSchema.string("Clip id."), "Only cut these clips.")
                ], required: ["time"])
            )
        case .freezeFrame:
            return MCPToolDefinition(
                .freezeFrame, title: "Freeze frame",
                description: """
                Hold one video frame for duration seconds (default 2), pushing later clips on its track. Linkage on: linked content \
                follows; off: other tracks stay. Default clip: the V1 clip at time. Not for audio, images, hidden clips or V1 \
                transitions. A tail shorter than one frame is dropped; a longer one resumes after the hold (tail_id). One undo step.
                """,
                input: MCPSchema.object([
                    "time": MCPSchema.number("Timeline time of the frame to hold, seconds (≥ 0).", minimum: 0),
                    "clip_id": MCPSchema.string("The clip to freeze (default: the V1 clip at that time)."),
                    "duration": MCPSchema.number("Seconds to hold (default 2).", minimum: 0.2, maximum: 60)
                ], required: ["time"])
            )
        case .deleteItems:
            return MCPToolDefinition(
                .deleteItems, title: "Delete",
                description: """
                Delete clips, texts, shapes, filters or subtitle lines by id (kinds can be mixed). ripple=true closes the gaps on V1 \
                by moving later V1 clips left. Linkage on: what sits on deleted or moved V1 clips follows (a subtitle shrinks to the \
                speech left and goes when less than half is left); off: other tracks stay. One undo step.
                """,
                input: MCPSchema.object([
                    "ids": MCPSchema.array(of: MCPSchema.string("Id from get_timeline or get_subtitles."), "What to delete.", minItems: 1),
                    "ripple": MCPSchema.boolean("Close the gaps left on V1.")
                ], required: ["ids"]),
                destructive: true
            )
        case .duplicateItems:
            return MCPToolDefinition(
                .duplicateItems, title: "Duplicate",
                description: """
                Copy mixed ids at start (default after the last ends), keeping spacing and linked audio. Overlaps lift a \
                track. Returns new ids. One undo step.
                """,
                input: MCPSchema.object([
                    "ids": MCPSchema.array(of: MCPSchema.string("Id from get_timeline or get_subtitles."), "What to copy.", minItems: 1),
                    "start": MCPSchema.number("Timeline time for the earliest copy, seconds (≥ 0).", minimum: 0),
                    "track": MCPSchema.string("Where copies go: V1, V2… or A1, A2… (the next number opens a new track).")
                ], required: ["ids"])
            )
        case .setTransition:
            // sound（声音怎么过一刀，2026-11-16 MCP-32）加在这里、不另开工具：清单只剩约 1.5k 字，说明在说明书 set_transition 主题里。
            return MCPToolDefinition(
                .setTransition, title: "Set a transition",
                description: """
                Set the picture transition between a V1 clip and the touching clip after it (after_clip_id), or every touching V1 pair \
                (all=true); type none removes it. sound instead sets how the sound crosses the cut (any video track; picture \
                untouched). Returns each cut's result. One undo step. Sound: skycut_guide topic=set_transition.
                """,
                input: MCPSchema.object([
                    "after_clip_id": MCPSchema.string("The clip before the cut (V1; any video track with sound)."),
                    "all": MCPSchema.boolean("Apply to every touching pair of V1 clips."),
                    "type": MCPSchema.string("Transition.", oneOf: MCPVocabulary.transitions),
                    "duration": MCPSchema.number("Seconds, 0.1–3 (default 0.5).", minimum: 0.1, maximum: 3),
                    "sound": MCPSchema.string("How the sound crosses the cut.", oneOf: MCPVocabulary.cutSounds),
                    "frames": MCPSchema.integer("sound: crossfade/lead/lag length, bed reach, on_beat search; 0–600.", minimum: 0, maximum: 600),
                    "gain_db": MCPSchema.number("sound: dB on the next clip's sound (lag: previous); gain without it levels them."),
                    "layer_id": MCPSchema.string("bed / on_beat: the sound under the cut (default: longest across it).")
                ])
            )
        case .setText:
            return setText
        case .setShape:
            return MCPToolDefinition(
                .setShape, title: "Shape",
                description: """
                Add a shape or change shape_id; omitted fields stay. blur/mosaic cover the picture. Shapes sit under texts. \
                One undo step; clamping reports requested/applied/adjustments. Details: skycut_guide topic=set_shape.
                """,
                input: MCPSchema.object([
                    "shape_id": MCPSchema.string("Change this shape instead of adding one."),
                    "kind": MCPSchema.string("Shape (required when adding).", oneOf: ["line", "rectangle", "square", "circle", "arc", "blur", "mosaic"]),
                    "start": MCPSchema.number("Timeline start, seconds (≥ 0; default: the playhead).", minimum: 0),
                    "duration": MCPSchema.number("Seconds on screen (default 3).", minimum: 0.2),
                    "x": MCPSchema.number("Horizontal centre, 0–1.", minimum: 0, maximum: 1),
                    "y": MCPSchema.number("Vertical centre, 0–1.", minimum: 0, maximum: 1),
                    "width": MCPSchema.number("Width (a line's length), frame fraction, 0.02–1.", minimum: 0.02, maximum: 1),
                    "height": MCPSchema.number("Rectangle height, frame fraction, 0.02–1.", minimum: 0.02, maximum: 1),
                    "rotation": MCPSchema.number("Clockwise degrees: line angle (±90) or arc start from 12 o'clock.", minimum: -360, maximum: 360),
                    "sweep": MCPSchema.number("Arcs only: degrees the arc covers, clockwise (default 270).", minimum: 1, maximum: 359),
                    "color": MCPSchema.string("#RRGGBB or #RRGGBBAA."),
                    "line_width": MCPSchema.number("Pixels on a 1080-high frame (default 6).", minimum: 1, maximum: 24),
                    "strength": MCPSchema.number("blur/mosaic only, pixels on a 1080-high frame (blur 28, mosaic 22).", minimum: 2, maximum: 80),
                    "filled": MCPSchema.boolean("Rectangles, squares and circles: solid instead of an outline."),
                    "animation_in": MCPSchema.string("Entrance animation.", oneOf: MCPVocabulary.shapeAnimations),
                    "animation_out": MCPSchema.string("Exit animation.", oneOf: MCPVocabulary.shapeAnimations),
                    "animation_in_duration": MCPSchema.number("Entrance seconds (default 0.6).", minimum: 0.1, maximum: 5),
                    "animation_out_duration": MCPSchema.number("Exit seconds (default 0.6).", minimum: 0.1, maximum: 5),
                    "hidden": MCPSchema.boolean("Hide it without deleting it.")
                ])
            )
        case .setFilter:
            return MCPToolDefinition(
                .setFilter, title: "Filter",
                description: """
                Add a grade over video tracks (texts and subtitles stay), or change filter_id; omitted fields stay. \
                One undo step. Choices are in preset.
                """,
                input: MCPSchema.object([
                    "filter_id": MCPSchema.string("Change this filter instead of adding one."),
                    "preset": MCPSchema.string("Look.", oneOf: MCPVocabulary.filterPresetIDs),
                    "start": MCPSchema.number("Timeline start, seconds (≥ 0; default: the playhead).", minimum: 0),
                    "duration": MCPSchema.number("Seconds (default 3).", minimum: 0.1),
                    "strength": MCPSchema.number("0 to 1 (default 1).", minimum: 0, maximum: 1),
                    "hidden": MCPSchema.boolean("Hide it without deleting it.")
                ])
            )
        case .setCanvas:
            return MCPToolDefinition(
                .setCanvas, title: "Canvas",
                description: """
                Set the output frame shape, frame rate or minimum duration: 9:16 for TikTok, Reels and Shorts, 16:9 for YouTube, auto follows the \
                first V1 clip. Clips keep their layout: to fill a new shape, use edit_clips fit=fill. fps cannot change while the \
                screen is recording. One undo step.
                """,
                input: MCPSchema.object([
                    "ratio": MCPSchema.string("Frame shape.", oneOf: MCPVocabulary.canvasRatios),
                    "fps": MCPSchema.integer("Frames per second: 24, 30 or 60.", minimum: 24, maximum: 60),
                    "duration": MCPSchema.number("Minimum timeline seconds; 0 clears. Retains a black ending without placeholders.", minimum: 0)
                ])
            )
        default:
            preconditionFailure("\(name.rawValue) is described in another group")
        }
    }

    // 2026-11-18: hit (MCP-43) arrived when the whole catalog had no room left after three other lanes; the notes below were
    // reworded shorter (same facts: peaks, preset durations, takes and the hit are in the skycut_guide add_clips topic).
    private static var addClips: MCPToolDefinition {
        let soundEffect = MCPSchema.object([
            "preset": MCPSchema.string(
                "The sound (each one's peak is in the guide).",
                oneOf: MCPVocabulary.soundEffectPresets
            ),
            "duration": MCPSchema.number("Seconds, 0.05-10 (default: the preset's own).", minimum: 0.05, maximum: 10),
            "pitch": MCPSchema.number("Pitch multiplier 0.25-4 (default 1).", minimum: 0.25, maximum: 4),
            "brightness": MCPSchema.number("0 dark to 1 bright (default 0.5).", minimum: 0, maximum: 1),
            "size": MCPSchema.number("Space: 0 dry to 1 hall (default: the preset's own).", minimum: 0, maximum: 1),
            "variation": MCPSchema.integer("0-999: another take.", minimum: 0, maximum: 999),
            "volume_db": MCPSchema.number("Clip dB (default -8), clamped to edit_limits.volume_db.")
        ], description: "Instead of file: a sound effect made on this Mac.")
        let item = MCPSchema.object([
            "file": MCPSchema.string("Video, image, audio or subtitle file (absolute, or in the opened folder)."),
            "library_id": MCPSchema.string("Instead of file: an id from find_audio."),
            "sound_effect": soundEffect,
            "hit_at": MCPSchema.number("Timeline second (≥ 0) for the hit; sets start.", minimum: 0),
            "hit": MCPSchema.number("Source second (≥ 0) of the hit (default: effect peak or strongest accent).", minimum: 0),
            "source_in": MCPSchema.number("File start, seconds (≥ 0, default 0).", minimum: 0),
            "source_out": MCPSchema.number("File end, seconds (default: its end); an image: display length."),
            "track": MCPSchema.string(MCPSchema.trackDescription),
            "start": MCPSchema.number("Timeline start, seconds (≥ 0).", minimum: 0),
            "follow": MCPSchema.string("shot_id.moment: land its hit (else start) on a code shot's moment, tied."),
            "sound": MCPSchema.string(
                "Video: separate = linked audio track (J/L cuts); only = just its sound.",
                oneOf: MCPVocabulary.clipSounds
            )
        ])
        return MCPToolDefinition(
            .addClips, title: "Add clips",
            description: """
            Put files, library music (find_audio) or local sound effects on the timeline, in order. Each item: one source (file, library_id \
            or sound_effect), source_in/source_out (file seconds), track, start; hit_at lands a hit. Video and images append \
            (default V1); overlaps lift a track; insert=true pushes later V1 clips. Outside files may return needs_confirmation. One undo \
            step.
            """,
            input: MCPSchema.object([
                "clips": MCPSchema.array(of: item, "Clips to add, in timeline order.", minItems: 1),
                "insert": MCPSchema.boolean("On V1 with a start: push later V1 clips right instead of lifting to a new track."),
                "confirm_token": MCPSchema.confirmToken
            ], required: ["clips"])
        )
    }

    private static var editClip: MCPToolDefinition {
        let crop = MCPSchema.object([
            "left": MCPSchema.number("Fraction cut from the left, up to edit_limits.crop (0.45); beyond, use region."),
            "right": MCPSchema.number("Fraction to cut from the right, 0–0.45.", minimum: 0, maximum: 0.45),
            "top": MCPSchema.number("Fraction to cut from the top, 0–0.45.", minimum: 0, maximum: 0.45),
            "bottom": MCPSchema.number("Fraction to cut from the bottom, 0–0.45.", minimum: 0, maximum: 0.45)
        ], description: "Remove source edges; all 0 resets.")
        return MCPToolDefinition(
            .editClip, title: "Change a clip",
            description: """
            Change one clip: trim (source_in/source_out, source seconds), speed, volume/fades, crop, reframe for 9:16 (fit=fill), \
            region={x,y,width,height}, position/scale, entrance/exit, file swap. Batch: edit_clips; new: add_clips; ids: get_timeline. Trim: \
            the timeline start stays, the end moves. One undo step; bad values change nothing and return allowed ones. Before framing, \
            region, sound or markers: skycut_guide topic=edit_clip.
            """,
            input: MCPSchema.object([
                "clip_id": MCPSchema.string("Clip id from get_timeline."),
                "file": MCPSchema.string(
                    "Swap the media; its place, length and settings stay."
                ),
                "start": MCPSchema.number("New timeline start, seconds (≥ 0).", minimum: 0),
                "track": MCPSchema.string(MCPSchema.trackDescription),
                "source_in": MCPSchema.number("New start in the file, seconds (≥ 0); the timeline start stays, the end moves.", minimum: 0),
                "source_out": MCPSchema.number("New end inside the file, seconds (≥ 0); the timeline end moves.", minimum: 0),
                "speed": MCPSchema.number("Playback speed (1 = normal); see edit_limits.speed. Outside range fails."),
                "volume_db": MCPSchema.number("Clip dB (0 = original), clamped to edit_limits.volume_db; shifts a volume_curve."),
                "muted": MCPSchema.boolean("Silence the clip."),
                "hidden": MCPSchema.boolean("Hide the clip from preview and export without deleting it."),
                "fade_in": MCPSchema.number("Audio fade-in, seconds (≥ 0).", minimum: 0),
                "fade_out": MCPSchema.number("Audio fade-out, seconds (≥ 0).", minimum: 0),
                "fit": MCPSchema.string("fill: cover the whole frame; fit: show the whole picture.", oneOf: ["fill", "fit"]),
                "focus": MCPSchema.string("With fit=fill: aim at the subject (default), at the text, or the centre.", oneOf: ["subject", "text", "center"]),
                "focus_x": MCPSchema.number("With fit=fill: source X to centre (0 left, 1 right).", minimum: 0, maximum: 1),
                "focus_y": MCPSchema.number("With fit=fill: source Y to centre (0 top, 1 bottom).", minimum: 0, maximum: 1),
                "follow": MCPSchema.boolean("With fit=fill: follow moving subjects (default true)."),
                "crop": crop,
                "region": MCPSchema.object([
                    "x": MCPSchema.number("Left edge, 0–1.", minimum: 0, maximum: 1),
                    "y": MCPSchema.number("Top edge, 0–1.", minimum: 0, maximum: 1),
                    "width": MCPSchema.number("Width (>0).", minimum: 0, maximum: 1),
                    "height": MCPSchema.number("Height (>0).", minimum: 0, maximum: 1)
                ], required: ["x", "y", "width", "height"], description: "Upright source rectangle, 0–1 from the top-left; replaces crop and placement."),
                "remove_black_bars": MCPSchema.boolean("Detect/crop black bars (instead of crop)."),
                "x": MCPSchema.number("Canvas centre X: 0 left, 1 right; -2–3 reaches zoomed edges.", minimum: MCPFramingLimits.center.lowerBound, maximum: MCPFramingLimits.center.upperBound),
                "y": MCPSchema.number("Canvas centre Y: 0 top, 1 bottom; -2–3.", minimum: MCPFramingLimits.center.lowerBound, maximum: MCPFramingLimits.center.upperBound),
                "scale": MCPSchema.number("Size relative to default fit (1); outside range fails.", minimum: MCPFramingLimits.scale.lowerBound, maximum: MCPFramingLimits.scale.upperBound),
                "rotation": MCPSchema.number("Clockwise degrees, -360 to 360.", minimum: -360, maximum: 360),
                "opacity": MCPSchema.number("0 = invisible, 1 = solid.", minimum: 0, maximum: 1),
                "flip_horizontal": MCPSchema.boolean("Mirror left-right."),
                "flip_vertical": MCPSchema.boolean("Mirror top-bottom."),
                "entrance": MCPSchema.string("How the picture comes in (a V1 transition replaces entrance / exit on its edge).", oneOf: MCPVocabulary.clipAnimations),
                "entrance_duration": MCPSchema.number("Seconds (default 0.6 when an entrance is chosen).", minimum: 0),
                "exit": MCPSchema.string("How the picture goes out.", oneOf: MCPVocabulary.clipAnimations),
                "exit_duration": MCPSchema.number("Seconds (default 0.6 when an exit is chosen).", minimum: 0),
                "animation_intensity": MCPSchema.number("Rise/pop/zoom distance, 0–1 (default 0.6).", minimum: 0, maximum: 1),
                "volume_curve": MCPSchema.array(of: MCPSchema.object([
                    "time": MCPSchema.number("Timeline seconds (≥ 0), inside the clip.", minimum: 0),
                    "db": MCPSchema.number("dB; clamps to edit_limits.volume_db and reports actual points.")
                ], required: ["time", "db"]), "Volume points (timeline seconds, dB) replacing the whole curve; [] removes it."),
                "sound_scene": MCPSchema.object([
                    "kind": MCPSchema.string("Scene.", oneOf: MCPVocabulary.soundScenes),
                    "intensity": MCPSchema.number("How much of the effect, 0–1.", minimum: 0, maximum: 1),
                    "distortion": MCPSchema.number("Speaker scenes, 0–1.", minimum: 0, maximum: 1),
                    "tone": MCPSchema.number("Speaker scenes, 0–1.", minimum: 0, maximum: 1),
                    "room_size": MCPSchema.number("Room and outdoor scenes, 0–1.", minimum: 0, maximum: 1),
                    "distance": MCPSchema.number("Room and outdoor scenes, 0–1.", minimum: 0, maximum: 1)
                ], description: "A speaker or place effect on the sound; kind none removes it."),
                "voice_band_db": MCPSchema.number("Lower only its 300-3000 Hz, -30 to 0 dB; 0 = off.", minimum: -30, maximum: 0),
                "sound_role": MCPSchema.string("What its sound is, saved for inspect_video; auto = inferred again.", oneOf: MCPVocabulary.soundRoles),
                "markers": MCPSchema.array(of: MCPSchema.object([
                    "time": MCPSchema.number("Timeline seconds (≥ 0), inside the clip.", minimum: 0),
                    "note": MCPSchema.string("Note shown on the marker."),
                    "color": MCPSchema.string("Colour.", oneOf: MCPVocabulary.markerColors)
                ], required: ["time"]),
                "Replaces all the clip's markers, trimmed-out ones too; [] removes all. Only if asked; resend the user's to keep them."),
                "ripple": MCPSchema.boolean("On V1: move the later V1 clips by the same amount the clip's end moves."),
                "alone": MCPSchema.boolean("Leave linked clips (the J/L cut sound or picture) unchanged."),
                "keyframes": MCPSchema.string("keep_frames (default), stretch to the new window, or clear.", oneOf: MCPVocabulary.keyframePolicies)
            ], required: ["clip_id"])
        )
    }

    private static var setText: MCPToolDefinition {
        MCPToolDefinition(
            .setText, title: "Text",
            description: """
            Add text or change text_id; omitted fields stay. Batch: set_texts. One undo step; clamping reports \
            requested/applied/adjustments. Layout, style, native motion_preset: skycut_guide topic=set_text.
            """,
            input: MCPSchema.object([
                "text_id": MCPSchema.string("Change this text instead of adding one."),
                "text": MCPSchema.string("The words (\\n starts a new line)."),
                "start": MCPSchema.number("Start, seconds (≥ 0; default: the playhead).", minimum: 0),
                "duration": MCPSchema.number("Seconds on screen (default 3).", minimum: 0.2),
                "position": MCPSchema.string("Named spot.", oneOf: MCPVocabulary.textPositions),
                "x": MCPSchema.number("Horizontal centre, 0–1.", minimum: 0, maximum: 1),
                "y": MCPSchema.number("Vertical centre, 0–1.", minimum: 0, maximum: 1),
                "box_width": MCPSchema.number("Wrap width, fraction of the frame (default 0.8).", minimum: 0.05, maximum: 1),
                "font": MCPSchema.string("Font family name (e.g. Avenir Next)."),
                "font_size": MCPSchema.number("Pixels on a 1080-high frame, 12–1000 (default 96).", minimum: 12, maximum: 1000),
                "bold": MCPSchema.boolean("Bold."),
                "italic": MCPSchema.boolean("Italic."),
                "color": MCPSchema.string("Text colour."),
                "alignment": MCPSchema.string("Alignment inside the block.", oneOf: MCPVocabulary.textAlignments),
                "stroke_color": MCPSchema.string("Outline colour; \"none\" removes it."),
                "stroke_width": MCPSchema.number("Outline width in pixels, 0.5–24.", minimum: 0.5, maximum: 24),
                "shadow": MCPSchema.boolean("Soft drop shadow."),
                "background_color": MCPSchema.string("Box behind the text; \"none\" removes it."),
                "letter_spacing": MCPSchema.number("Pixels between letters (0 = normal).", minimum: -20, maximum: 80),
                "rotation": MCPSchema.number("Clockwise degrees, -360 to 360.", minimum: -360, maximum: 360),
                "animation_in": MCPSchema.string("Entrance animation.", oneOf: MCPVocabulary.textAnimations),
                "animation_out": MCPSchema.string("Exit animation.", oneOf: MCPVocabulary.textAnimations),
                "animation_in_duration": MCPSchema.number("Entrance seconds (default 0.6).", minimum: 0),
                "animation_out_duration": MCPSchema.number("Exit seconds (default 0.6).", minimum: 0),
                "animation_intensity": MCPSchema.number("Movement, 0–1 (default 0.6).", minimum: 0, maximum: 1),
                "emphasis": MCPSchema.string("Loops while on screen.", oneOf: MCPVocabulary.textEmphasis),
                "number": MCPSchema.object([
                    "from": MCPSchema.number("Start value."),
                    "to": MCPSchema.number("End value."),
                    "decimals": MCPSchema.integer("Digits after the point (default 0).", minimum: 0, maximum: 4),
                    "thousands": MCPSchema.boolean("Group thousands with commas (default true)."),
                    "prefix": MCPSchema.string("Before the number."),
                    "suffix": MCPSchema.string("After the number."),
                    "style": MCPSchema.string("Roll style.", oneOf: MCPVocabulary.numberStyles),
                    "seconds": MCPSchema.number("How long it rolls (default 1.5).", minimum: 0.1, maximum: 20),
                    "delay": MCPSchema.number("Seconds to wait before rolling, 0–60.", minimum: 0, maximum: 60),
                    "remove": MCPSchema.boolean("true turns it back into plain text.")
                ], description: "A rolling number instead of text; only passed fields change."),
                "hidden": MCPSchema.boolean("Hide it without deleting it."),
                "motion_preset": MCPSchema.string("Ready-made animated title; see skycut_guide.", oneOf: MCPVocabulary.motionPresets),
                "hit_at": MCPSchema.number("Preset: second it lands on (≥ 0).", minimum: 0),
                "small_text": MCPSchema.string("Preset: small line above the title."),
                "small_text_below": MCPSchema.boolean("small_text goes under the title.")
            ])
        )
    }
}
