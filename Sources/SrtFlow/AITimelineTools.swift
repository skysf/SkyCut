import Foundation
import SrtFlowCore
import SrtFlowMCPKit

// MARK: - 工具：读时间线、放素材、切、删、转场
//
// 管什么：参数读成类型 → 在副本上用纯值规则算好（AITimelineEdits）→ 一次
// `perform` 提交（一个工具 = 一步撤销）→ 选中改到的、播放头跳过去 → 结果。
// 不管什么：规则本身（那个纯值文件）、改一段（AIClipTools）、说明文字（SrtFlowMCPKit/MCPTimelineTools.swift）。

@MainActor
enum AITimelineTools {
    static func timeline(_ project: VideoEditProject) -> AIToolResult {
        let state = project.state
        let selection = Array(project.selectedClipIDs) + Array(project.selectedTextIDs) + Array(project.selectedFilterIDs)
        let audio = AIAudioLibraryTools.projectAudio(state)
        let context = AITimelineSummary.Context(
            ids: AIShortIDs(state: state),
            workspace: AIWorkspace.shared.current,
            playhead: project.clock.time,
            selection: selection,
            renderSize: VideoEditCompositionBuilder.renderSize(for: state),
            project: project.documentURL?.lastPathComponent,
            selectedMarker: project.selectedMarkerRef,
            libraryTitles: audio.titles
        )
        var summary = AITimelineSummary.make(state, context)
        if case .object(var object) = summary {
            object["edit_limits"] = AIEditLimits.json
            // 联动开关（docs/architecture/timeline-linkage.md）：开着时删 / 挪 V1 片段，压在上面的东西跟着；AI 要知道它在不在。
            object["linkage"] = .bool(project.linkageEnabled)
            // 这个工程的磁吸（跟着工程走）：开着时 V1 一改就合拢空隙，AI 放到 V1 的起点会被排紧。
            object["magnet"] = .bool(project.magnetEnabled)
            if !audio.credits.isEmpty { object["music_credits"] = .array(audio.credits.map { .string($0) }) }
            object["editing_style"] = AIEditingStyleStamp.report(state)  // the style this film was cut with (SS5 plan 5.5)
            summary = .object(object)
        }
        return .ok(summary)
    }

    // MARK: add_clips

    private struct ClipRequest {
        /// 文件路径、音乐库里一首的 id（`library_id`，AIAudioLibraryTools）、或者要合成的音效（`sound_effect`）。三个只给一个。
        var url: URL?
        var libraryID: String?
        var soundEffect: AISoundEffectRequest?
        /// The timeline second the hit lands on, and the source second that is the hit (nil: the sound effect's own hit, or the
        /// strongest accent of a file or library music; AIClipHit, MCP-43). Not for images.
        var hitAt: Double?
        var hit: Double?
        var sourceIn: Double?
        var sourceOut: Double?
        var track: String?
        var start: Double?
        /// 视频文件的声音怎么放（J/L cut）：nil = 跟着画面走。
        var sound: ClipSoundMode?
        /// Lands on a code shot's moment and is tied to it (AIClipFollow).
        var follow: AIClipFollow.Target?

        var isSubtitle: Bool { url.map(MediaFileTypes.isSubtitle) ?? false }
    }

    static func addClips(_ args: AIToolArguments, _ project: VideoEditProject) async throws -> AIToolResult {
        guard let items = try args.array("clips"), !items.isEmpty else { throw AIToolError("clips is required.") }
        guard items.count <= 200 else { throw AIToolError("Add at most 200 clips per call.") }
        let requests = try items.enumerated().map { index, item -> ClipRequest in
            let entry = AIToolArguments(item)
            var request = ClipRequest(
                hitAt: try entry.double("hit_at"), hit: try entry.double("hit"),
                sourceIn: try entry.double("source_in"), sourceOut: try entry.double("source_out"),
                track: try entry.string("track"), start: try entry.double("start"),
                sound: try entry.choice("sound", from: MCPVocabulary.clipSounds).flatMap(ClipSoundMode.init(rawValue:))
            )
            if let target = try AIClipFollow.target(entry, index: index, insert: try args.bool("insert") == true, in: project.state) {
                (request.hitAt, request.follow) = (target.at, target)
            }
            try AIEditLimits.nonnegative("clips[\(index)].start", request.start)
            try AIEditLimits.nonnegative("clips[\(index)].hit_at", request.hitAt)
            try AIEditLimits.nonnegative("clips[\(index)].hit", request.hit)
            if request.hit != nil, request.hitAt == nil { throw AIToolError("clips[\(index)]: hit goes with hit_at, the timeline second it lands on.") }
            switch (try entry.string("file"), try entry.string("library_id"), try AISoundEffectRequest.parse(entry, index: index)) {
            case (let path?, nil, nil):
                let url = AIWorkspace.shared.resolve(path)
                guard FileManager.default.fileExists(atPath: url.path) else {
                    throw AIToolError("clips[\(index)]: \(path) does not exist.")
                }
                request.url = url
            case (nil, let id?, nil):
                request.libraryID = id
            case (nil, nil, let effect?):
                request.soundEffect = effect
            default:
                throw AIToolError("clips[\(index)]: give one of file, library_id or sound_effect.")
            }
            return request
        }
        if let ask = try AIWorkspace.shared.confirmReading(requests.compactMap(\.url), verb: "read", args: args, project: project) {
            return ask
        }
        // 字幕文件不占轨：挂成字幕轨（和把 .srt 拖进来同一条路，换掉原来的字幕），挂在下面放素材的那一步里。
        let subtitles = requests.compactMap { $0.isSubtitle ? $0.url : nil }
        guard subtitles.count <= 1 else { throw AIToolError("A project has one subtitle track; add one subtitle file at a time.") }
        let generation = project.documentGeneration
        var plans: [AITimelineEdits.PlannedClip] = []
        var images: [(id: UUID, url: URL)] = []
        var library: [UUID: AudioLibraryItem] = [:]
        var effects: [UUID: AISoundEffectTool.Made] = [:]
        var landings: [UUID: AIClipHit.Landing] = [:]
        var requestedByID: [UUID: JSONValue] = [:]
        var tracks: [UUID: AITrackLanding.Request] = [:]
        var follows: [UUID: AIClipFollow.Target] = [:], followed: [Int: AIClipFollow.Target] = [:], itemOf: [UUID: Int] = [:]
        // A call that fails after making sound effects removes the files it made (a failed call changes nothing).
        let soundFiles = AISoundEffectFiles()
        var committed = false
        defer { soundFiles.finish(failed: !committed) }
        for (index, original) in requests.enumerated() where !original.isSubtitle {
            var request = original
            var clip: EditClip
            var isAudio = true
            var name: String
            if let id = request.libraryID {
                let found = try await AIAudioLibraryTools.libraryClip(id: id)
                (clip, name) = (found.clip, found.item.title)
                library[clip.id] = found.item
                // 音效库的素材入库时量了落点：和合成音效一样按它反算开头；music has none, its strongest accent is the hit.
                landings[clip.id] = try await land(&request, known: found.item.hit, url: found.clip.sourceURL, name: name,
                                                   duration: found.item.duration, index: index)
                try trim(&clip, duration: found.item.duration, name: name, request: request, index: index)
            } else if let effect = request.soundEffect {
                // 合成的音效：落点压在 hit_at 上（开头 = hit_at − 声音里的落点）；没给 hit_at 也没给 start 就放在播放头。
                let made = try await AISoundEffectTool.make(effect.parameters, volumeDB: effect.volumeDB, project: project, files: soundFiles)
                guard let media = await project.probeImports([made.url]).first else {
                    throw AIToolError("clips[\(index)]: SkyCut could not read back the sound effect file \(made.url.lastPathComponent).")
                }
                (clip, name) = (project.clip(for: media), made.url.lastPathComponent)
                clip.volume = AudioGain.linear(fromDecibels: AudioGain.clampedDecibels(effect.volumeDB))
                if request.hitAt != nil {
                    landings[clip.id] = try await land(&request, known: made.hitAt, url: made.url, name: name, duration: media.duration, index: index)
                } else if request.start == nil {
                    request.start = project.clock.time
                }
                try trim(&clip, duration: media.duration, name: name, request: request, index: index)
                effects[clip.id] = made
            } else {
                guard let url = request.url, let media = await project.probeImports([url]).first else {
                    throw AIToolError("clips[\(index)]: SkyCut cannot use \(request.url?.lastPathComponent ?? "it") as a clip.")
                }
                if media.kind == .image, !project.canConvertStills {
                    throw AIToolError("The video engine is starting; retry adding the image shortly.", details: ["status": "media_loading", "retryable": true, "retry_after_ms": 500, "reason": "video_engine_starting", "index": .number(Double(index))])
                }
                (clip, isAudio, name) = (project.clip(for: media), media.kind == .audio, media.url.lastPathComponent)
                if let sound = request.sound {
                    try soundOfVideo(&clip, &isAudio, mode: sound, kind: media.kind, name: name, index: index)
                }
                if request.hitAt != nil, media.kind == .image, request.follow == nil || request.hit != nil {
                    let message = "clips[\(index)]: \(name) is an image; place it with start."
                    if request.follow != nil {
                        throw AIToolError.refusal(message + " An image has no hit: follow it without hit.", reason: "follow_with_other",
                                                  next: "Leave out hit on an image that follows a moment.")
                    }
                    throw AIToolError(message)
                }
                landings[clip.id] = try await land(&request, known: nil, url: media.url, name: name, duration: media.duration, index: index)
                if media.kind == .image {
                    let window = try AIBatchItems.entry("clips", index) { try AIClipSourceWindow.resolve(
                        sourceIn: request.sourceIn, sourceOut: request.sourceOut, oldIn: 0,
                        oldOut: VideoEditProject.importedImageDuration, assetDuration: StillImageClipFactory.stillDuration,
                        isImage: true, stillDuration: StillImageClipFactory.stillDuration
                    ) }
                    clip.sourceDuration = window.duration
                    images.append((clip.id, media.url))
                } else {
                    try trim(&clip, duration: media.duration, name: name, request: request, index: index)
                }
            }
            guard project.isCurrentGeneration(generation) else {
                throw AIToolError("The project changed while the files were being read. Try again.")
            }
            let track = try request.track.map { try AITrackLanding.request($0, in: project.state) }
            try check(track?.target, isAudio: isAudio, name: name, index: index)
            try AIClipFollow.check(request.follow, isAudio: isAudio, target: track?.target, index: index)
            requestedByID[clip.id] = items[index]
            if let follow = request.follow { (follows[clip.id], followed[index], itemOf[clip.id]) = (follow, follow, index) }
            tracks[clip.id] = track
            plans.append(.init(
                clip: clip, isAudio: isAudio, target: track?.target, start: request.start, separateSound: request.sound == .separate,
                audioNumber: track?.audioNumber
            ))
        }
        let insert = try args.bool("insert") ?? false
        let linkage = project.linkageEnabled
        // 挂字幕和放素材是同一步（一次调用 = 一步撤销）。挂字幕要是落在这一步外面，App 在后台收不到事件，它按事件
        // 自动开的那一组一直关不上，之后 AI 的每一步都嵌进去，撤一步全空
        // （docs/bugfixes/2026-09-27-ai-undo-swallowed-by-subtitle-attach.md）。
        var notes: [UUID: AITrackLanding.Note] = [:]
        // After the last await: the moments followed are still there and shown, each item lands on its moment as it is now, and keeps its tie
        // once the call has settled (tried on a copy), or nothing is added (AIClipFollow).
        try AIClipFollow.revalidate(followed, in: project)
        let anchors = try AIClipFollow.land(&plans, &landings, follows, items: itemOf, in: project.state)
        let raised = AIClipFollow.raise(&plans, follows, in: project.state)
        func place(in state: inout TimelineState) {
            notes = AITimelineEdits.place(plans, insert: insert, linkage: linkage, in: &state).merging(raised) { mine, _ in mine }
            AIClipFollow.tie(follows, anchors: anchors, in: &state)
        }
        if !follows.isEmpty {
            var trial = project.state
            place(in: &trial)
            TimelineSettlement.settle(&trial, after: project.state, linkage: linkage, deletesContent: false)
            try AIClipFollow.requireTies(follows, items: itemOf, in: trial)
        }
        let report = try AIUndoGrouping.step(project.effectiveUndoManager) {
            if let subtitle = subtitles.first {
                project.attachSubtitle(subtitle)
                guard project.state.subtitleURL == subtitle else {
                    throw AIToolError(project.notice ?? "SkyCut could not read \(subtitle.lastPathComponent).")
                }
            }
            return project.perform { place(in: &$0) }
        }
        committed = true
        // 图片和拖进来一样：先上轨，静帧视频在后台转，转完无感替换。
        for image in images {
            project.trackImportTask(Task { await project.convertStillClip(image.id, from: image.url, generation: generation) })
        }
        let state = project.state
        let ids = AIShortIDs(state: state)
        let added: [JSONValue] = plans.compactMap { plan in
            guard let clip = state.clip(with: plan.clip.id), let location = state.location(of: clip.id) else { return nil }
            var entry: [String: JSONValue] = [
                "id": .string(ids.short(clip.id)),
                "track": .string(AITrackName.name(of: location.track)),
                "start": AIFormat.seconds(clip.timelineStart),
                "end": AIFormat.seconds(clip.timelineEnd)
            ]
            for (key, value) in AIParameterReport.clip(requested: requestedByID[clip.id] ?? [:], old: nil, clip: clip,
                                                       state: state, canvas: VideoEditCompositionBuilder.renderSize(for: state)) {
                entry[key] = value
            }
            if let track = tracks[clip.id], let moved = AITrackLanding.adjustment(
                requested: track, note: notes[clip.id], slot: location.track, in: state, ids: ids
            ) { entry["adjustments"] = .array((entry["adjustments"]?.arrayValue ?? []) + [moved]) }
            if let item = library[clip.id] {
                entry["library_id"] = .string(item.id)
                entry["title"] = .string(item.title)
                if let hit = item.hit { entry["hit_at"] = AIFormat.seconds(clip.timelineStart + hit - clip.sourceStart) }
            } else {
                entry["file"] = .string(AIWorkspace.shared.display(clip.stillImageURL ?? clip.sourceURL))
            }
            if plan.separateSound, let sound = ClipSoundSeparation.sound(of: clip.id, in: state),
               let soundTrack = state.location(of: sound.id)?.track {
                entry["sound_id"] = .string(ids.short(sound.id))
                entry["sound_track"] = .string(AITrackName.name(of: soundTrack))
            }
            if let made = effects[clip.id] {
                entry["sound_effect"] = .string(made.parameters.preset.rawValue)
                entry["hit_at"] = AIFormat.seconds(clip.timelineStart + made.hitAt - clip.sourceStart)
                entry["audible_duration"] = AIFormat.seconds(made.audibleDuration(of: clip))
            }
            if let landing = landings[clip.id] { AIClipHit.report(&entry, landing: landing, clip: clip) }
            return .object(entry)
        }
        let firstStart = plans.compactMap { state.clip(with: $0.clip.id)?.timelineStart }.min()
        AIEditorPresenter.reveal(.init(clips: Set(plans.map(\.clip.id)), time: firstStart), project: project)
        var result: [String: JSONValue] = ["added": .array(added), "timeline_duration": AIFormat.seconds(state.duration)]
        if let packed = AILinkageReport.magnet(report) { result["magnet"] = packed }
        if let subtitle = subtitles.first {
            result["subtitles"] = .string("\(subtitle.lastPathComponent) is now the subtitle track (\(state.subtitleCues(of: .original).count) lines).")
        }
        let credits = AIMusicCredits.lines(Array(library.values))
        if !credits.isEmpty { result["credits"] = .array(credits.map { .string($0) }) }
        // 声音比画面长（音乐库的一首不按工程裁短，方案第 23 条）：片长跟着拖长、后面是黑的，说一声（2026-09-29 验收：放上一首
        // 130 秒的曲子，片长变成 130 秒，AI 过了几步才发现）。
        let pictureEnd = state.allClips.filter { !$0.isAudioOnly }.map(\.timelineEnd).max() ?? 0
        let soundEnd = plans.filter(\.isAudio).compactMap { state.clip(with: $0.clip.id)?.timelineEnd }.max() ?? 0
        if pictureEnd > 0, soundEnd > pictureEnd + 0.5 {
            result["note"] = .string(String(
                format: "The sound runs to %.1f s, past the end of the picture at %.1f s, so the video goes on over a black screen: "
                    + "for narration replacement use sync_voiceover; otherwise trim via edit_clip source_out (source seconds) and fade_out, or add more picture.",
                soundEnd, pictureEnd
            ))
        }
        // 用到的源范围跨过素材自己的刀（夹帧）：只提醒、不改（AISourceCutCheck，MCP-36）。
        await AISourceCutCheck.note(&result, clips: plans.map(\.clip.id), in: project)
        return .ok(.object(result), changed: true)
    }

    /// hit_at: the start and source_in that land the hit there (AIClipHit); nil without hit_at.
    private static func land(
        _ request: inout ClipRequest, known: Double?, url: URL?, name: String, duration: Double, index: Int
    ) async throws -> AIClipHit.Landing? {
        // follow, and nothing known or asked to hit: the item's start lands on the moment (AIClipFollow).
        if request.follow != nil, known == nil, request.hit == nil { (request.start, request.hitAt) = (request.hitAt, nil); return nil }
        guard let hitAt = request.hitAt else { return nil }
        let landing = try await AIClipHit.land(hitAt: hitAt, hit: request.hit, known: known, url: url, name: name, sourceIn: request.sourceIn,
                                               sourceOut: request.sourceOut, duration: duration, index: index)
        (request.start, request.sourceIn) = (landing.start, landing.sourceIn)
        return landing
    }

    /// 用素材的哪一段（图片只有「放多久」，在上面单独算）。音乐库的一首按清单上的时长。
    private static func trim(_ clip: inout EditClip, duration: Double, name: String, request: ClipRequest, index: Int) throws {
        let start = request.sourceIn ?? 0
        let window = try AIBatchItems.entry("clips", index) { try AIClipSourceWindow.resolve(
            sourceIn: request.sourceIn, sourceOut: request.sourceOut, oldIn: start, oldOut: duration,
            assetDuration: duration, isImage: false, stillDuration: StillImageClipFactory.stillDuration
        ) }
        clip.sourceStart = window.start
        clip.sourceDuration = window.duration
    }

    /// add_clips 的 sound：只对有声音的视频文件。only 把这段换成只取声音的一段（放音频轨），separate 在落地之后分离
    /// （`AITimelineEdits.place` → `ClipSoundSeparation.separate`，和界面上的分离音频同一份规则）。
    private static func soundOfVideo(
        _ clip: inout EditClip, _ isAudio: inout Bool, mode: ClipSoundMode, kind: MediaFileImport.Kind, name: String, index: Int
    ) throws {
        guard kind == .video else { throw AIToolError("clips[\(index)]: sound is for video files; \(name) is not one.") }
        guard clip.hasAudio else { throw AIToolError("clips[\(index)]: \(name) has no sound.") }
        if mode == .only {
            clip = clip.detachedAudio(linkGroup: nil)
            isAudio = true
        }
    }

    private static func check(_ target: TrackDropTarget?, isAudio: Bool, name: String, index: Int) throws {
        guard let target else { return }
        switch (target, isAudio) {
        case (.audio, false), (.newAudioBottom, false):
            throw AIToolError("clips[\(index)]: \(name) has a picture, so it goes on a video track (V1, V2…); sound=only puts just its sound here.")
        case (.main, true), (.overlay, true), (.newOverlayTop, true):
            throw AIToolError("clips[\(index)]: \(name) is audio, so it goes on an audio track (A1, A2…).")
        default:
            return
        }
    }

    // MARK: set_track

    static func setTrack(_ args: AIToolArguments, _ project: VideoEditProject) throws -> AIToolResult {
        let name = try args.requiredString("track")
        let target = try AITrackSettings.target(name, in: project.state)
        let volumeDB = try args.double("volume_db")
        let hidden = try args.bool("hidden")
        guard volumeDB != nil || hidden != nil else { throw AIToolError("Pass volume_db, hidden or duck_others_db.") }
        var next = project.state
        try AITrackSettings.apply(target, volumeDB: volumeDB, hidden: hidden, in: &next)
        // 只动推子是纯声音的改动，perform 自己会走只换混音的快路径（不重建画面）。
        var edit = AIBatchEdit(project.state)
        edit.next = next
        _ = try AIBatchEditTools.commit(edit, project, rebuildsPreview: true)
        var result: [String: JSONValue] = [:]
        switch target {
        case .master:
            result["track"] = "master"
            result["volume_db"] = AITrackSettings.decibels(project.state.masterVolume)
        case .track(let slot):
            result["track"] = .string(AITrackName.name(of: slot))
            result["volume_db"] = AITrackSettings.decibels(project.state.trackVolume(for: slot))
            result["hidden"] = .bool(project.state.isLaneHidden(slot))
        }
        if let volumeDB {
            let linear: Double
            switch target {
            case .master: linear = project.state.masterVolume
            case .track(let slot): linear = project.state.trackVolume(for: slot)
            }
            let actual = AIParameterReport.decibels(AudioGain.decibels(fromLinear: linear))
            result["volume_db"] = actual
            for (key, value) in AIParameterReport.make(requested: ["volume_db": .number(volumeDB)], values: ["volume_db": actual], reasons: ["volume_db": "gain_limits"]) {
                result[key] = value
            }
        }
        return .ok(.object(result), changed: true)
    }

    // MARK: set_keyframes

    static func setKeyframes(_ args: AIToolArguments, _ project: VideoEditProject) throws -> AIToolResult {
        let state = project.state
        let ids = AIShortIDs(state: state)
        let id = try ids.resolve(try args.requiredString("clip_id"))
        guard var clip = state.clip(with: id) else { throw AIToolError("\(ids.short(id)) is not a clip.") }
        let request = try AIKeyframes.parse(args)
        if let info = try AIClipReadiness.knownPicture(clip, project: project) { clip.info = info }
        let canvas = VideoEditCompositionBuilder.renderSize(for: state)
        try AIKeyframes.apply(request, to: &clip, canvas: canvas, frameRate: state.frameRate)
        var next = state
        next.update(id) { $0 = clip }
        var edit = AIBatchEdit(project.state)
        edit.next = next
        _ = try AIBatchEditTools.commit(edit, project, rebuildsPreview: true)
        AIEditorPresenter.reveal(.init(clips: [id], time: clip.timelineStart), project: project)
        var result: [String: JSONValue] = ["id": .string(ids.short(id))]
        result["keyframes"] = AIKeyframes.summary(clip, canvas: canvas, frameRate: project.state.frameRate) ?? "none"
        // Motion that leaves the canvas bare shows up here (fills_frame, fills_except, fill_scale), not only in a later look.
        if let picture = AITimelineSummary.picture(clip, canvas: canvas, always: false) { result["picture"] = picture }
        for (key, value) in AIParameterReport.keyframes(args.raw, clip: clip, request: request, canvas: canvas, frameRate: state.frameRate) { result[key] = value }
        return .ok(.object(result), changed: true)
    }

    // MARK: duplicate_items

    static func duplicate(_ args: AIToolArguments, _ project: VideoEditProject) throws -> AIToolResult {
        let state = project.state
        let ids = AIShortIDs(state: state)
        guard let raw = try args.stringArray("ids"), !raw.isEmpty else { throw AIToolError("ids is required.") }
        let selection = try AIDuplicate.selection(try raw.map { try ids.resolve($0) }, in: state, linkage: project.linkageEnabled)
        var next = state
        let result = try AIDuplicate.apply(selection, to: &next, at: try args.double("start"), track: try args.string("track"))
        // 和 ⌘V 同一条路：一步撤销、粘完选中粘出来的、静帧没转完的照原图再转一次。
        project.perform(rebuildsPreview: !result.clips.isEmpty) { $0 = next }
        project.convertPastedStills(result.stillConversions)
        let fresh = AIShortIDs(state: project.state)
        let created = result.clips.union(result.shapes).union(result.texts).union(result.cues).union(result.filters)
        let starts = project.state.allClips.filter { result.clips.contains($0.id) }.map(\.timelineStart)
            + project.state.textOverlays.filter { result.texts.contains($0.id) }.map(\.timelineStart)
        AIEditorPresenter.reveal(.init(
            clips: result.clips, shapes: result.shapes, texts: result.texts, filters: result.filters, cues: result.cues,
            time: starts.min()
        ), project: project)
        var payload: [String: JSONValue] = [
            "new_ids": .array(created.map { .string(fresh.short($0)) }.sorted { ($0.stringValue ?? "") < ($1.stringValue ?? "") }),
            "timeline_duration": AIFormat.seconds(project.state.duration)
        ]
        // 剪辑落在哪几条轨上（撞上了会往上抬、track 只管一组剪辑）：AI 不用再 get_timeline 去找。
        let tracks = Set(result.clips.compactMap { project.state.location(of: $0)?.track }.map(AITrackName.name(of:)))
        if !tracks.isEmpty { payload["tracks"] = .array(tracks.sorted().map { .string($0) }) }
        return .ok(.object(payload), changed: true)
    }

    // MARK: split / delete / transition

    static func split(_ args: AIToolArguments, _ project: VideoEditProject) throws -> AIToolResult {
        let time = try args.requiredDouble("time")
        let ids = AIShortIDs(state: project.state)
        let targets = try (args.stringArray("clip_ids") ?? []).map { try ids.resolve($0) }
        var next = project.state
        let created = try AITimelineEdits.split(at: time, ids: targets, linkage: project.linkageEnabled, in: &next)
        guard !created.isEmpty else { throw AIToolError("Nothing was cut at \(time) s.") }
        project.perform { $0 = next }
        let fresh = AIShortIDs(state: project.state)
        AIEditorPresenter.reveal(.init(clips: Set(created), time: time), project: project)
        var result: [String: JSONValue] = ["new_clips": .array(created.map { .string(fresh.short($0)) }), "time": AIFormat.seconds(time)]
        // 切开的两半各自的关键帧（时间线秒），AI 不用再 get_timeline 去猜。
        let canvas = VideoEditCompositionBuilder.renderSize(for: project.state)
        var keyframes: [String: JSONValue] = [:]
        for id in Set(targets + created) {
            if let clip = project.state.clip(with: id), let summary = AIKeyframes.summary(clip, canvas: canvas, frameRate: project.state.frameRate) {
                keyframes[fresh.short(id)] = summary
            }
        }
        if !keyframes.isEmpty { result["keyframes"] = .object(keyframes) }
        return .ok(.object(result), changed: true)
    }

    static func delete(_ args: AIToolArguments, _ project: VideoEditProject) throws -> AIToolResult {
        let state = project.state
        guard let raw = try args.stringArray("ids"), !raw.isEmpty else { throw AIToolError("ids is required.") }
        let deletion = try AITimelineEdits.deletion(of: raw, in: state)
        var next = state
        AITimelineEdits.delete(deletion, ripple: try args.bool("ripple") ?? false, linkage: project.linkageEnabled, in: &next)
        // 真删：联动开着时压在被删画面上的东西一起删、后面的跟着合拢（结果里带一笔，AI 不用再对一遍）。
        let linkage = project.perform(rebuildsPreview: !deletion.clips.isEmpty, deletesContent: true) { $0 = next }
        project.clearSelection()
        var result: [String: JSONValue] = ["deleted": .number(Double(raw.count)), "timeline_duration": AIFormat.seconds(project.state.duration)]
        if let followed = AILinkageReport.json(linkage, ids: AIShortIDs(state: project.state)) { result["linkage"] = followed }
        if let packed = AILinkageReport.magnet(linkage) { result["magnet"] = packed }
        return .ok(.object(result), changed: true)
    }

    static func transition(_ args: AIToolArguments, _ project: VideoEditProject) throws -> AIToolResult {
        guard let raw = try args.choice("type", from: MCPVocabulary.transitions), let kind = ClipTransition(rawValue: raw) else {
            throw AIToolError("type is required.")
        }
        let all = try args.bool("all") ?? false
        let ids = AIShortIDs(state: project.state)
        let after = try args.string("after_clip_id").map { try ids.resolve($0) }
        guard all || after != nil else { throw AIToolError("Pass after_clip_id, or all=true.") }
        var next = project.state
        let asked = try args.double("duration")
        let changed = try AITimelineEdits.setTransition(kind, duration: asked, after: after, all: all, in: &next)
        project.perform { $0 = next }
        let seam = changed.first.flatMap { project.state.clip(with: $0)?.timelineEnd }
        AIEditorPresenter.reveal(.init(clips: Set(changed), time: seam.map { max(0, $0 - 1) }), project: project)
        // 磁吸开着时 perform 收尾会重排 V1：每条缝放在哪、多长、定格了多少，按收尾之后的状态报。
        let seams = changed.compactMap { id in project.state.mainClips.firstIndex { $0.id == id } }.sorted()
        return .ok(AITransitionReport.json(
            kind: kind, seams: seams, in: project.state, asked: asked, ids: AIShortIDs(state: project.state)
        ), changed: true)
    }
}
