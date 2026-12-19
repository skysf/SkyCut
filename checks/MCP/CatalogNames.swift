import Foundation
import SrtFlowMCPKit

// 写给 AI 的长文字（剪辑风格卡、说明书 skycut_guide 手写的部分）里提到的名字必须真的存在：工具改了名、参数换了，
// 文字没跟着改，AI 照着调就会报错。RecipeChecks 和 GuideChecks 共用这两个小件（2026-11-10 从 RecipeChecks 拆出来：同一个做法的第二个用处）。

/// 工具名、所有参数名（整份工具清单里的 properties）、选项词表里的值，外加 AI 能在结果里读到的几个字段名。
func catalogKnownNames() -> Set<String> {
    var names = Set(MCPToolName.allCases.map(\.rawValue))
    func walk(_ value: JSONValue) {
        switch value {
        case .object(let object):
            if case .object(let properties)? = object["properties"] { names.formUnion(properties.keys) }
            // 清单里的选项值（export_video 的 quick_review、ai_access_mode 的 full_access……）也是真名字。
            if case .array(let choices)? = object["enum"] { names.formUnion(choices.compactMap(\.stringValue)) }
            object.values.forEach(walk)
        case .array(let items):
            items.forEach(walk)
        default:
            break
        }
    }
    walk(MCPToolName.listJSON)
    names.formUnion(MCPVocabulary.transitions + MCPVocabulary.filterPresetIDs + MCPVocabulary.textAnimations
        + MCPVocabulary.clipAnimations + MCPVocabulary.soundScenes + MCPVocabulary.textEmphasis
        + MCPVocabulary.numberStyles + MCPVocabulary.voiceRoles + MCPVocabulary.textPositions + MCPVocabulary.subtitlePositions
        + MCPVocabulary.keyframeEasings + MCPVocabulary.shapeAnimations)
    names.insert("music_credits")  // get_timeline 的结果里的字段
    names.insert("lines_with_word_times")  // get_subtitles 的结果里的字段
    names.formUnion(["new_video", "new_audio"])  // track 参数开新轨的两个值（只写在说明里，不是参数名）
    // generate_media（2026-10-30 起清单始终列出它，Key 在调用时才核对）的种类和结果字段：卡里提到它们时要对得上。
    // （分辨率、画幅照 /models 的目录、不在词表里；480p、16:9 这样的值本来也不是 catalogIdentifiers 认的词。）
    names.formUnion(MCPVocabulary.generationKinds)
    names.formUnion(["credits", "credits_charged", "waiting_for_user", "job_id", "needs_confirmation"])
    // 说明书的通用主题提到的结果字段和报错代码（2026-11-10）：get_timeline 的 edit_limits、get_status 的 skycut_plan、
    // 没存过的工程存下来时的 project_saved_to、每日硬上限的 daily_budget_exceeded、几乎每个结果都有的 next_step、MCP 结果的 isError。
    names.formUnion(["edit_limits", "skycut_plan", "project_saved_to", "daily_budget_exceeded", "next_step", "isError"])
    // Saved versions (2026-11-17, the undo topic's versions section): the round's first change returns before_round_version,
    // undo version= returns saved_before_going_back (AIRoundVersions).
    names.formUnion(["before_round_version", "saved_before_going_back"])
    // Code shots (2026-12-19, set_motion's moments / ties / part_render / methods sections; AIMotionReport, AILinkageReport, get_timeline).
    names.formUnion(["moments", "moment_warnings", "followed", "not_followed", "follows", "motion_rendering", "seams_differ", "timing_differs",
                     "method_differs", "receipt_unbound", "movie_missing", "movie_cleaned", "key_changed", "method_unavailable", "clean_up_running", "range_outside",
                     "range_empty", "range_whole", "past_caps", "see_through", "format_differs", "base_changed", "moment_twice",
                     "webgpu", "webgl2", "skycut", "methods", "web_motion", "drawImage", "getContext", "transferToImageBitmap"])
    // The Neural Engine (2026-12-19, NeuralEngineStatusJSON, AIVisionCoverage, AIListenSourceReport): get_status's and
    // set_settings' neural_engine sections name these.
    names.formUnion(["neural_engine", "longest_wait_seconds", "busy_minutes", "read_seconds_ago", "vision_coverage", "coverage",
                     "not_read", "clips_without_picture", "cannot_tell", "in_progress", "retryable", "unavailable", "unproven", "service", "restart", "hint"])
    // The edit receipt (get_timeline changes=true, 2026-12-17; EditReceipt's JSON): the guide's changes section names these.
    names.formUnion(["could_not_check", "more_spots", "replaced_sound", "in_pause", "quiet_spot", "moves", "gaps", "unlinked"])
    // Its code shots' section (2026-12-19, EditReceiptMoments' JSON).
    names.formUnion(["not_shown", "drawn_again", "stepped_down", "part_renders", "off_moment", "off_by", "near_moment", "before_start",
                     "voice_over_voice", "other_system", "linkage_off"])
    // The receipt's fixes (edit_clips apply_fixes, 2026-12-18; EditFixApply): the result's version and the stale-read status.
    names.formUnion(["before_fixes_version", "stale_revision"])
    // Time per round (2026-12-18, AIRoundTime): get_status's round, named in its guide topic.
    names.formUnion(["skycut_seconds", "queued_seconds"])
    // set_transition explains shortened picture transitions with the native ceiling (MCP-6).
    names.formUnion(["max_duration", "shortened_from", "shortened_reason"])
    // Saved project ending and timed generation feedback (MCP-17 / MCP-9).
    names.formUnion(["minimum_duration", "requested_duration", "duration_warning", "duration_note"])
    // Sky Studio's delivered-length source and a generated video's audio block (2026-11-19, MCP-9 / MCP-42; SkyStudioVideoSound).
    names.formUnion(["duration_source", "has_track", "can_turn_off", "may_carry_bed"])
    // The reference limits generate_media's guide points at (get_status models=true; 2026-11-23, reference-image-fitting.md).
    names.formUnion(["fit_images", "max_total_image_bytes"])
    // 试点迁移的工具主题提到的结果字段（2026-11-10）：edit_limits 里的 image_source_duration（AIEditLimits）、look shots / transcribe
    // 读不完时的 next_from（AILookShots、AITranscriptFormat）、look text_scan 带 clip_id 时的 subtitle_overlaps（AISubtitleOverlaps）。
    names.formUnion(["image_source_duration", "next_from", "subtitle_overlaps"])
    // add_voiceover 的说明书（MCPGuideVoiceTopics，2026-11-10 声音 PR 3）提到的结果字段（SkyStudioVoiceoverRun、SkyStudioVoiceCheckpoint.detail、
    // SkyStudioJobGate.budgetBlocked 里真有的键）和角色的本机音色名（af_heart 这种）。
    names.formUnion(["recovery_file", "voice_plan", "fallback_used", "cross_language", "completed_line_indices", "not_generated_line_indices",
                     "unknown_batch_indices", "unknown_line_indices", "recharge_url"])
    // 字幕时间（声音 PR 5）：AIVoiceoverTool 结果里的 subtitle_timing、subtitles.estimated_line_indices，任务里装转写模型时 get_job 的 local_step。
    names.formUnion(["subtitle_timing", "estimated_line_indices", "local_step"])
    // 声音 PR 4（几批同时交、中途换备用）：get_job 的 batches_done / batches_running / batches_waiting（SkyStudioVoiceBatchBoard.json）、
    // 各句是哪个模型读的 line_models（SkyStudioVoiceCheckpoint.detail）、任务结束码 fallback_needs_one_time（SkyStudioVoiceCodes）。
    names.formUnion(["batches_done", "batches_running", "batches_waiting", "line_models", "fallback_needs_one_time"])
    // 句界是按字数估的那几句 estimated_split_line_indices（SkyStudioVoiceCheckpoint.detail，2026-11-10：没有词可对、这台 Mac 又转写不了）。
    names.insert("estimated_split_line_indices")
    // Lines read in one request that run into each other with no pause (SkyStudioVoiceCheckpoint.detail, 2026-12-10).
    names.insert("unclear_seam_line_indices")
    names.formUnion(AIVoiceRole.all.map(\.kokoroVoice))
    // 全部权限下的长期授权（声音 PR 7）：旁白中途那一笔直接建时 get_job 的 enroll_job_id（SkyStudioVoiceFallbackFee）、
    // set_settings 结果里的 voice_standing_consent（AISettingsTools）。
    names.formUnion(["enroll_job_id", "voice_standing_consent"])
    // 第一批迁移的工具主题提到的结果字段（2026-11-10）：edit_subtitles 的 own_style；listen 的 level_db / peak_db / loudest_at / tempo_bpm /
    // suggested_source_in / suggested_source_out；get_job 的 queue_position / export_settings / billing_note / remote_result；
    // upscale_clip 的 replaced_ids / source_size / transfer_percent / phase_seconds / typical_seconds；freeze_frame 的 tail_id / source_frame /
    // upright_source；record_screen 的 stopped_by / stop_method；set_keyframes 的 keyframe_scale（edit_limits 里的）。
    names.formUnion(["own_style", "level_db", "peak_db", "loudest_at", "tempo_bpm", "suggested_source_in", "suggested_source_out",
                     "queue_position", "export_settings", "billing_note", "remote_result", "replaced_ids", "source_size",
                     "transfer_percent", "phase_seconds", "typical_seconds", "tail_id", "source_frame", "upright_source",
                     "stopped_by", "stop_method", "keyframe_scale"])
    // 第二批迁移的工具主题提到的结果字段和报错代码（2026-11-10）：get_status 的 mcp_catalog / cloud_tasks；list_characters 的
    // next_cursor / available_roles；get_character 的 not_found；read_document 的 next_from_char；cancel_job 说到的 billing_note；
    // get_timeline 说到的 edit_limits 里的 keyframe_scale。
    names.formUnion(["mcp_catalog", "cloud_tasks", "next_cursor", "available_roles", "not_found", "next_from_char", "billing_note",
                     "keyframe_scale"])
    // 声音库（声音 PR 6，MCPGuideVoiceLibraryTopics 和 add_voiceover 的主题）提到的结果字段、任务种类、错误码：报价的 one_time、
    // 两种收费任务 voice_design / voice_enroll（AIJobs.Kind）、设计的 sample_url（SkyStudioVoiceLibraryJob）、服务器的
    // voice_library_unavailable / voice_limit / reference_exists / too_little_speech（SkyStudioVoiceCodes）。
    names.formUnion(["one_time", "voice_design", "voice_enroll", "sample_url", "voice_library_unavailable", "voice_limit",
                     "reference_exists", "too_little_speech"])
    // 同一个版本已经在建时 add_voiceover 回那一单带的 already_building（SkyStudioVoiceOneTimeStep.following；2026-11-13 写进说明书和共用规矩第 13 条）。
    names.insert("already_building")
    // 变声（声音 PR 9，MCPGuideVoiceChangeTopic）提到的结果字段和种类：做完时两段新音频的 voice_clip_id / background_clip_id、两个文件
    // voice_file / background_file（VoiceChangeJob.land），Sky Studio 的活的种类 voice_convert（get_status models=true 里列着它的上限）。
    names.formUnion(["voice_clip_id", "background_clip_id", "voice_file", "background_file", "voice_convert"])
    // The direct change (2026-11-21, the topic's direct_change section): a default change's job end code (SkyStudioVoiceCodes).
    names.insert("separation_failed")
    // manage_voices 没给 language 时（2026-11-11，SkyStudioVoiceRecordingLanguage）：结果里的 language_detected、识别不出来的 reason。
    names.formUnion(["language_detected", "language_undetected"])
    // user_requested_overrides 没免掉确认时，确认结果里说为什么（SkyStudioJobGate，2026-11-10）。
    names.insert("overrides_not_applied")
    // listen mix=true 的结果字段（AIListenMixReport，2026-11-16）：整体响度、最响的 400 ms / 3 s、最响的采样、过线压了多久多深、
    // 每层的四个频段。
    names.formUnion(["loudness_lufs", "max_momentary", "max_short_term", "peak_at", "limited_seconds", "max_reduction_db",
                     "bands_db", "low_mid", "high_mid"])
    // listen describe=true (AIListenSourceReport / SourceSoundTrait, 2026-11-17): SkyCut's trait words.
    names.formUnion(["low_drone", "broadband_noise", "speech_like"])
    // set_transition 的 sound（声音怎么过一刀，2026-11-16，CutSoundReport / AICutSoundTool）结果里的字段。
    names.formUnion(["offset_frames", "fade_frames", "separated_from", "requested_gain_db", "room_frames", "moved_frames",
                     "extended_frames", "levels_db", "skipped_no_sound", "equal_power", "raised_db"])
    // inspect_video 只拿人声判切在说话上（2026-11-16，MCP-14，AIInspectionSpeech）：疑点种类 audio_cutoff、没有人声证据的 speech_unchecked。
    names.formUnion(["audio_cutoff", "speech_unchecked"])
    // 夹帧和成片逐帧扫（2026-11-16，MCP-36 / 64，AISourceCuts、AIFrameScan）：add_clips / edit_clip 结果里的 source_cuts，
    // inspect_video 的 frame_scan 和疑点种类 stray_frames / frozen_picture / black_frame / source_cut。
    names.formUnion(["source_cuts", "frame_scan", "stray_frames", "frozen_picture", "black_frame", "source_cut"])
    // set_canvas's reply (2026-11-17, AICanvasReframe): clips that covered the old frame but not the new one; texts and shapes that
    // now stick out of it.
    names.formUnion(["no_longer_fill", "off_frame"])
    // A look not done within about 25 s answers as a job (AILookCall, 2026-11-17): while queued, get_job's waiting_for names the call ahead.
    names.insert("waiting_for")
    // get_job after an export (ExportAudioReport, 2026-11-17): the delivered true peak and the limiter's work, named in export_video's topic.
    names.formUnion(["audio_loudness_lufs", "audio_peak_dbtp", "audio_peak_before_limiter_dbtp", "audio_limited_seconds",
                     "audio_max_reduction_db"])
    // Web-motion library entries and accepted-render reports (AIMotionTool).
    names.formUnion(["motion_library", "render_seconds", "movie_mb", "format_note", "motions_without_picture", "cleaned_up", "look_times", "frame_entry", "same_twice", "no_blank_frames",
                     "no_page_errors", "no_timeout"])
    // listen voice=… (AIListenVoiceReport / VoiceClarity, 2026-11-17): a masker's kind, the low band and the verdicts.
    names.formUnion(["clip_sound", "low_150_db", "voice_db", "probably_unintelligible", "may_be_hard", "two_voices", "too_short", "may_be_loud"])
    // Delivery report kinds and measured layer context (AIDeliveryChecks / AIDeliveryMix).
    names.formUnion(["source_cut_crossing", "audio_hole", "audio_limiter", "audio_overload", "audio_thin", "audio_true_peak", "loudest_layers", "sentence_cut"])
    // Does the picture cover the frame (2026-11-17, AIPictureCoverage): picture's fills_frame / fill_scale / fills_except, look's uncovered.
    names.formUnion(["fills_frame", "fill_scale", "fills_except", "top_right"])
    // add_clips' reply for a made sound effect (2026-11-17, MCP-8): how long it is heard at its volume (AISoundEffectRequest.audibleEnd).
    names.insert("audible_duration")
    // inspect_video's second tier (2026-11-18, AIDeliveryCutJumps / AIDeliveryLinger / AIDeliveryVoice): kinds and the roles field.
    names.formUnion(["sound_roles", "audio_cut_jump", "audio_linger", "audio_voice_masked", "audio_two_voices", "audio_music_swell",
                     "audio_voice_loud"])
    // listen beats=true and a generated music job's music (2026-11-18, MCP-43, AIMusicShapeReport): the strongest accents, the weaker
    // ones past the cap, where the piece's own sound ends.
    names.formUnion(["strongest_accents", "more_accents", "ends_at"])
    // MCP-40's remaining rows and MCP-14 (2026-11-19, AIDeliveryMusic / AIDeliveryMusicEdges / AIDeliveryAbrupt, AICutCheck.speechJudged):
    // the kinds, a music edge's nearest event, and listen cuts=true's statuses.
    names.formUnion(["audio_music_drops", "audio_music_late", "audio_no_score", "audio_no_music", "audio_music_edge", "audio_abrupt",
                     "event_at", "frames_from_event", "on_speech", "on_sound", "file_edge"])
    // Result fields craft cards use (2026-11-19, exported to Sky Studio's content gate, MCP-62): get_timeline's volume_db_at for
    // a clip with a volume curve (AITimelineSummary), listen's silent_seconds and more_silences (AIAudioLevels).
    names.formUnion(["volume_db_at", "silent_seconds", "more_silences"])
    // Sky Studio's editing styles in recipes (2026-11-19, SS5 plan 5.1, AIRecipeTools): the source value and the listing line
    // sky_studio, and fetched_at on a style read from this Mac's copy.
    names.formUnion(["sky_studio", "fetched_at"])
    // The film's editing style (2026-11-19, SS5 plan 5.5): get_timeline's editing_style, recipes' newer_version.
    names.formUnion(["editing_style", "newer_version"])
    // No music where the film's editing style expects it (2026-11-20, AIDeliveryStyleMusic): inspect_video's suspect kind.
    names.insert("audio_music_missing")
    // get_status's app_update (2026-11-27, MCP-85, AppUpdateStatusReport): the field and the states its updates section names.
    names.formUnion(["app_update", "up_to_date", "just_updated", "check_failed", "not_checked"])
    // set_view focus=true's answer and reasons, get_status's editing_target / frontmost (2026-12-11, AIProjectFocusReport;
    // ProjectFocusChecks pins every ProjectFocusReason here: scripts/export-tool-vocabulary.sh compiles this file without it).
    names.formUnion(["frontmost_project_id", "window_title", "frontmost_app", "editing_target", "skycut_active", "skycut_hidden",
                     "screen_recording", "no_window", "still_hidden", "another_app_in_front", "still_minimized",
                     "other_window_has_keyboard", "other_space"])
    // The guide's own topic and section names (2026-12-02, MCP-41 fix round 1): shared rule 13 and add_voiceover's overview send the
    // AI to skycut_guide topic=add_voiceover section=paid_confirmation, a real value it passes to skycut_guide.
    names.formUnion(MCPGuideTopics.all.flatMap { topic in [topic.name] + topic.sections.map(\.name) })
    return names
}

/// 看起来像工具名 / 参数名（snake_case）或者选项值（camelCase，如 pushLeft、coldWhite）的词。
/// camelCase 两头都要至少两个小写字母：「15 dB」的 dB 不算。
func catalogIdentifiers(in text: String) -> Set<String> {
    let pattern = #"\b(?:[a-z][a-z0-9]*(?:_[a-z0-9]+)+|[a-z]{2,}[A-Z][a-z]+[A-Za-z]*)\b"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    let range = NSRange(text.startIndex..., in: text)
    return Set(regex.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } })
}
