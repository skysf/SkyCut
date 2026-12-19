import Foundation

// MARK: - 说明书：读时间线和整轨 / 整段的改动（第二批，2026-11-10）
//
// 管什么：get_timeline、set_track、split_clip、delete_items、duplicate_items、set_transition、set_canvas 名片写短之后的长话。
// 出处：迁移前的说明原文和参数说明（MCPGuidePreviousCardsBatch2）、docs/architecture/mcp-edit-parameters.md（edit_limits、拒绝还是夹住）、
// timeline-linkage.md（联动的规矩、字幕剩不到一半就删）、timeline-clipboard.md（复制像粘贴一样落、撞上往上抬、分割后一对还是一对）、
// transition-handles.md（借余料、不够用首尾帧定格、被夹短）、docs/bugfixes/2026-10-14-ai-tool-small-issues-from-blind-test.md（set_transition 报
// 每条缝）、2026-10-03-set-canvas-fps-ignored-while-recording.md（录屏中挡改帧率）。只写英文。
// 不管什么：参数一行一行的类型和范围（fields 自动生成）。

enum MCPGuideTimelineEditTopics {
    static let getTimeline = MCPGuideWrittenTopics.Written(
        previousCard: MCPGuidePreviousCardsBatch2.getTimeline,
        sections: [
            MCPGuideWrittenTopics.overview(MCPGuidePreviousCardsBatch2.getTimeline, """
            get_timeline reads the whole timeline; it never changes anything. A code shot's web_motion lists its moments, and a \
            clip tied to one says follows (skycut_guide topic=set_motion section=ties).
            """),
            // Inspector names and ids: docs/architecture/ai-control-mcp.md section 4, item 23.
            MCPGuideSection(name: "contents", about: "tracks, items, ids and settings in the result", text: """
            Contents. Every track (V1 main, V2 and up, A1 and up) with its clips, plus texts, shapes, filters and subtitles, \
            each with its id, timing and settings; the canvas, the frame rate, and the linkage and magnet switches. Ids can \
            change after edits that recreate items (split_clip, cut_speech, freeze_frame), so read it again before editing. \
            A picture that does not cover the whole canvas at every frame carries picture with fills_frame false, fill_scale and \
            fills_except (edit_clip section=placement). editing_style is the editing style the film was cut with (recipes; a Sky \
            Studio style keeps its version, newer_version when Sky Studio has a newer one).

            A library clip's title is the name shown in the interface once its list loads. Match a name pasted from the \
            inspector to title or name, a library number to library_id, and an eight-character clip number to the start \
            of id (ask if more than one matches).
            """),
            // The user's decisions of 2026-12-09 (docs/plans/2026-12-09-markers-for-ai.md section 2; clip-markers.md section 13).
            MCPGuideSection(name: "markers", about: "the user's markers: where they are, their notes, when to act on them", text: """
            Markers. markers lists every marker the user can see, on the ruler and on clips, texts, shapes and filters, \
            earliest first: time (seconds on the timeline), note, color (left out when red), on (ruler, or the id of the item \
            it sits on) and selected on the one the user selected. A marker on an item moves with it (on a clip it stays on \
            its frame) and a ruler marker stays at its second, so read the times again after edits. Markers are the user's own \
            notes: read them as context, and edit from them only when the user asks you to work from the markers or points at \
            one. Then do what each note asks at its time, and name any note you skipped because it is not an edit (a reminder, \
            a question). You cannot add, change or remove a marker by itself, except a clip's with edit_clip markers, and you \
            leave the user's markers in place unless asked, so tell the user which markers you handled.
            """),
            MCPGuideSection(name: "limits", about: "edit_limits: native ranges and whether values fail or clamp", text: """
            Limits. edit_limits gives the native ranges SkyCut enforces and whether an out-of-range value is rejected or \
            clamped (for example crop, speed, scale, volume_db, image_source_duration and keyframe_scale). Use them instead of \
            guessing.
            """),
            MCPGuideSection(name: "credits", about: "music_credits for library music", text: """
            Music credits. music_credits lists the library music on the timeline with its credit line; pass the CC-BY credits \
            on to the user when you deliver.
            """),
            // The edit receipt: docs/architecture/edit-receipt.md (what it may claim, tolerances).
            MCPGuideSection(name: "changes", about: "changes=true: what a round changed, cut by cut and word by word", text: """
            Changes. After a round of edits, call get_timeline changes=true: instead of the timeline it answers what changed \
            since the last changes read of this project (since=<id> compares with a saved version, such as the round's \
            before_round_version). It changes nothing. Past about 25 s it answers with a job: wait with get_job. The last read \
            belongs to the project, not to you: any read moves it, yours, another session's or after the project changed \
            hands; the user's edits count as changes. After SkyCut restarted, after another session read it, or to compare \
            with your own round's start, pass since=<before_round_version>.

            It holds: output (canvas, frame rate, length, faders, layer order, the subtitles' look); words lost, added, \
            clipped or maybe clipped, and unknown (heard but without word data: transcribe those files); every new cut with \
            a verdict on each side (in_pause, quiet_spot, on_speech, on_sound, file_edge, unverified); on_speech gives \
            suggested_source_in on a clip's head or suggested_source_out on its tail: pass it to edit_clip. Click hints at \
            hard cuts; sync (drift: a picture and its own sound out of step; unlinked: no longer linked; unverified); \
            replaced_sound (a voice change: check the lips); subtitles that no longer match the words heard; added clips at \
            another frame rate; changes (each run removed, added, changed, reordered, with times); moves (runs that moved \
            against what is around them, with the edges that moved); gaps (silence or black that opened or closed); \
            unchanged; spots to watch (at most 12, more_spots counts the rest) and could_not_check. Only in_pause is \
            clean; file_edge and anything not measured are not.

            With code shots, moments says what the round did to them: moments moved, new, gone or not_shown (trimmed out); \
            drawn_again (the same page under another movie: another method or rendering environment) and stepped_down (drawn \
            with a simpler method: look at it); part_renders (only the redrawn seconds changed, the kept ones are the very \
            frames they were); ties (made, removed or changed: what follows which moment now); followed (tied items that moved \
            with their moment; with: the tied item a subtitle line went along with); off_moment (tied items off_by seconds off \
            their moment, with why: before_start, voice_over_voice, other_system or linkage_off: move them back or tie them \
            again with set_motion ties); near_moment (items and V1 cuts that sat on a moment and no longer do; gone: a tied \
            item merged into another or deleted).

            fixes lists the fixes that keep every heard word: a cut on speech moved into the pause next to it, a short fade \
            at a loud hard cut, a picture's sound slid back in step as before the round. ready ones go in one call, \
            edit_clips apply_fixes=<fixes.revision> (skycut_guide topic=edit_clips section=fixes); held ones say why (what \
            the user changed by hand is never touched). Only the latest read's fixes can be applied.

            Then apply the ready fixes, fix what is listed, read the changes again, and tell the user the spots to watch.
            """)
        ],
        examples: [["project": "p2"], ["changes": true], ["changes": true, "since": "v3"]],
        related: ["edit_clip", "look", "conventions"]
    )

    static let setTrack = MCPGuideWrittenTopics.Written(
        previousCard: MCPGuidePreviousCardsBatch2.setTrack,
        sections: [
            MCPGuideWrittenTopics.overview(MCPGuidePreviousCardsBatch2.setTrack, """
            set_track changes a whole track; each call is one undo step.

            Change a whole track: its fader (volume_db, on top of each clip's own volume) or hidden (left out of the preview and \
            the export). track master is the fader after all tracks. Use it to duck music under a voice-over or mute a track. One \
            undo step; clamped values return requested/applied/adjustments. duck_others_db on the track that speaks dips every \
            other track under each of its lines in one call (section ducking).
            """),
            MCPGuideSection(name: "fader", about: "track and master faders in dB", text: """
            Fader. volume_db is the track's fader in dB, on top of each clip's own volume and curve, clamped to \
            edit_limits.volume_db (the result returns requested, applied and adjustments). track master is the fader after all \
            tracks. To duck music only while someone speaks, use duck_others_db on the voice's track (section ducking); for any \
            other level that changes over time use edit_clip volume_curve.
            """),
            // Source: docs/architecture/audio-volume-curve.md section 5 (MCP-29), the shared rule Voice and music 1.
            MCPGuideSection(name: "ducking", about: "duck_others_db: dip the other tracks under this track's lines", text: """
            Ducking. Call set_track on the track that speaks (narration on A1, a talking head on V1) with duck_others_db, \
            usually -10 (the shared rule: about 10 dB under the voice only while words are spoken). Every other track's clips dip \
            under each line in one call and one undo step: the dip starts 0.4 s before a line, is full when the line starts and \
            back 0.5 s after it ends; lines closer than about 1.9 s share one dip, so nothing comes up between words or short \
            pauses. duck_tracks names the only tracks to dip (A2+V1): leave a shot's own sound out when its low hits must keep \
            their weight, and lower only its voice band instead (edit_clip voice_band_db). Lines come from a cached transcript \
            (transcribe first; a camera's sound needs one) or, for a narration \
            file, from its pauses. The dips are drawn into the clips' volume curves: under a line a clip sits that many dB under \
            its own level next to the line. Calling again replaces only the dip already there instead of stacking it; 0 takes \
            it out. Other shapes, such as a crossfade's equal-power bump or a bed swell from set_transition sound, stay and go \
            down with the rest. A sound lying wholly inside a line (an effect on a word) is not ducked; the result lists it, so move or \
            lower it. Dips stay where they were drawn: after moving speech call again, and remove dips left under no line with \
            edit_clip volume_curve. Check with listen.
            """),
            MCPGuideSection(name: "hiding", about: "hiding a whole track from the preview and the export", text: """
            Hiding. hidden=true leaves the whole track out of the preview and the export without deleting it (not for master). \
            Track names are V1, V2… and A1, A2…, as in get_timeline.
            """)
        ],
        examples: [
            ["track": "A1", "volume_db": -12],
            ["track": "A1", "duck_others_db": -10],
            ["track": "V1", "duck_others_db": -10, "duck_tracks": "A2"],
            ["track": "V2", "hidden": true]
        ],
        related: ["edit_clip", "get_timeline", "listen"]
    )

    static let splitClip = MCPGuideWrittenTopics.Written(
        previousCard: MCPGuidePreviousCardsBatch2.splitClip,
        sections: [
            MCPGuideWrittenTopics.overview(MCPGuidePreviousCardsBatch2.splitClip, """
            split_clip cuts clips in two; each call is one undo step.
            """),
            MCPGuideSection(name: "where", about: "which clips are cut, and at what time", text: """
            Where. time is timeline seconds. Without clip_ids it cuts the V1 clip under that time; clip_ids cuts exactly those \
            clips at that time. A clip and its linked sound split into two linked pairs.
            """),
            MCPGuideSection(name: "results", about: "the new ids and removing a part", text: """
            Results. It returns the ids of the new right-hand pieces. To remove a part, split it out and delete it with \
            delete_items (ripple=true closes the gap on V1).
            """)
        ],
        examples: [
            ["time": 12.5],
            ["time": 30, "clip_ids": ["c1", "a1"]]
        ],
        related: ["delete_items", "edit_clip", "freeze_frame"]
    )

    static let deleteItems = MCPGuideWrittenTopics.Written(
        previousCard: MCPGuidePreviousCardsBatch2.deleteItems,
        sections: [
            MCPGuideWrittenTopics.overview(MCPGuidePreviousCardsBatch2.deleteItems, """
            delete_items removes items from the timeline; each call is one undo step.
            """),
            MCPGuideSection(name: "what", about: "which ids can be deleted together", text: """
            What. ids can mix clips, texts, shapes, filters and subtitle lines (ids from get_timeline and get_subtitles). Media \
            files are never deleted; files are manage_files' job.
            """),
            MCPGuideSection(name: "ripple", about: "closing the gaps on V1", text: """
            Ripple. ripple=true closes the gaps this leaves on V1 by moving the later V1 clips left; without it the gaps stay.
            """),
            MCPGuideSection(name: "linkage", about: "what follows when Linkage is on", text: """
            Linkage. With Linkage on, what sits on deleted or moved V1 clips follows them: it is deleted with a deleted clip, \
            and a subtitle shrinks to the speech left under it and goes when less than half is left; music across clips stays. \
            With Linkage off, other tracks stay where they are.
            """)
        ],
        examples: [
            ["ids": ["c3", "t2"]],
            ["ids": ["c3"], "ripple": true]
        ],
        related: ["split_clip", "undo", "get_timeline"]
    )

    static let duplicateItems = MCPGuideWrittenTopics.Written(
        previousCard: MCPGuidePreviousCardsBatch2.duplicateItems,
        sections: [
            MCPGuideWrittenTopics.overview(MCPGuidePreviousCardsBatch2.duplicateItems, """
            duplicate_items copies items; each call is one undo step.

            Copy clips, texts, shapes, filters or subtitle lines (ids can be mixed) with the same spacing, the earliest at start \
            (default: right after the last one ends). A copy that would overlap moves up a track, like paste; linked audio comes \
            along. Returns the new ids. One undo step.
            """),
            MCPGuideSection(name: "placement", about: "where the copies land", text: """
            Placement. The copies keep their spacing; the earliest lands at start (default: right after the last of them ends). \
            Landing works like paste: a clip that would overlap moves up to the next free video track (or another audio track), \
            groups keep their order, and linked audio comes along. track picks where a single group of clips goes (V1, V2… or \
            A1, A2…; the next number opens a new track).
            """),
            MCPGuideSection(name: "results", about: "the new ids", text: """
            Results. It returns the new ids; every copy is a new item, so edit the copies by those ids.
            """)
        ],
        examples: [
            ["ids": ["c2"]],
            ["ids": ["t1", "t2"], "start": 20]
        ],
        related: ["get_timeline", "add_clips"]
    )

    static let setTransition = MCPGuideWrittenTopics.Written(
        previousCard: MCPGuidePreviousCardsBatch2.setTransition,
        sections: [
            MCPGuideWrittenTopics.overview(MCPGuidePreviousCardsBatch2.setTransition, """
            set_transition sets picture transitions between V1 clips, or with sound how the sound crosses a cut on any video \
            track (the three sound sections); each call is one undo step.
            """),
            MCPGuideSection(name: "types", about: "the transition types and their length", text: """
            Types. type is crossFade, blackFade, whiteFade, pushLeft, pushRight, pushUp, pushDown, wipeLeft, wipeRight, wipeUp \
            or wipeDown; none removes it. duration is 0.1–3 seconds (default 0.5).
            """),
            MCPGuideSection(name: "where", about: "one cut or every cut, touching clips, handles", text: """
            Where. after_clip_id is the V1 clip before the cut; the two clips must touch. all=true applies it to every \
            touching pair on V1. A transition uses handles (media beyond the clips' ends); when there is not enough, it holds \
            the first or last frame, and a duration that does not fit is shortened. With unused footage on both sides, a \
            longer centred window can be used; each half covers at most 45% of its adjacent clip. A touching cut otherwise \
            allows 40% of the shorter clip, an already overlapping pair 45%, and every transition at most 2 seconds.
            """),
            MCPGuideSection(name: "results", about: "what the result reports for each cut", text: """
            Results. For each cut it reports where the transition went, its real length and whether it was shortened or held \
            a frame. A shortened result includes shortened_from, max_duration and shortened_reason; tell the user why and \
            how much was possible. The reported duration is what the preview and export render, never just the request.
            """)
        ] + MCPGuideCutSound.sections,
        examples: [
            ["type": "crossFade", "after_clip_id": "c1"],
            ["type": "blackFade", "all": true, "duration": 0.8]
        ] + MCPGuideCutSound.examples,
        related: ["get_timeline", "edit_clip", "listen"],
        readingTip: MCPGuideCutSound.readingTip
    )

    static let setCanvas = MCPGuideWrittenTopics.Written(
        previousCard: MCPGuidePreviousCardsBatch2.setCanvas,
        sections: [
            MCPGuideWrittenTopics.overview(MCPGuidePreviousCardsBatch2.setCanvas, """
            set_canvas changes the output frame or retains an explicit ending; each call is one undo step.
            """),
            MCPGuideSection(name: "shape", about: "ratios and what happens to clips, texts and shapes", text: """
            Shape. ratio is auto (follows the first V1 clip), 16:9, 9:16, 4:3, 3:4 or 1:1. 9:16 is for TikTok, Reels and \
            Shorts, 16:9 for YouTube. Clips keep their shape: x, y and scale stay as get_timeline reports them, nothing is \
            stretched or cropped differently, so a clip that filled the old frame may not fill the new one. The reply lists \
            reframed (framed clips whose stored numbers were redone for the new frame) and no_longer_fill (clips that covered \
            the old frame but not this one). To fill the new shape, reframe those with edit_clips fit=fill (edit_clip's \
            framing section explains how). Texts and shapes keep their size on the frame (against its short side, so the \
            preset ratios keep their pixels): their font_size, width, height and line_width are redone and listed in reframed; \
            x and y stay. Preset text wraps still hug their words; other box_width values stay. off_frame lists texts and \
            shapes that now stick out of the frame: move or \
            resize them with set_texts or set_shapes.
            """),
            MCPGuideSection(name: "frame_rate", about: "fps, and screen recordings", text: """
            Frame rate. fps is 24, 30 or 60. Screen recordings use the canvas fps, so it cannot change while one is recording.
            """),
            MCPGuideSection(name: "ending", about: "duration retains a black ending without placeholders", text: """
            Ending. duration is a minimum total timeline length in seconds: duration=141 retains an ending at timeline \
            141 even when the last item ends at 139.08. That tail is black and silent in preview and export; no placeholder is added. \
            It is saved with the project and restored by one undo. Zero clears the explicit ending and follows the content \
            again; omitting it keeps the current ending. A positive value must cover all current content and at least one \
            project frame; shorter requests reject the whole call, so trim content first. Later content can extend beyond \
            this minimum. The reply and get_timeline expose duration and minimum_duration. Selected-only exports follow the \
            selected items' own lengths, without this project-wide ending.
            """)
        ],
        examples: [
            ["ratio": "9:16"],
            ["fps": 30],
            ["duration": 141]
        ],
        related: ["edit_clips", "edit_clip", "record_screen"]
    )
}
