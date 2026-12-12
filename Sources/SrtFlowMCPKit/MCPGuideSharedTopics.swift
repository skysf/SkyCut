import Foundation

// MARK: - 说明书的五个通用主题：rules、conventions、paid、workflows、errors
//
// 管什么：跨工具的规矩、约定、花钱的流程、常见做法、报错怎么读 —— 放一处，不在每个工具里抄（方案 2.3）。只写英文（方案第八节第 7 条）；
// 中文的规矩以 docs/architecture/ 为准，每一段的出处写在它上面的注释里。
// 不管什么：某一个工具怎么用（那个工具的主题）；剪辑风格（recipes）；正片合同（get_status film_contract=true）。
// 守卫：checks/MCP/GuideChecks.swift（每个主题 ≤ 6,000、提到的名字都存在、只用英文）。

enum MCPGuideSharedTopics {
    static let all: [MCPGuideTopic] = [rules, conventions, paid, workflows, errors]

    // 出处：ai-control-mcp.md 第一节第 3 条（只用 SkyCut 的工具）、第四节第 1、4、5、6、10、46、53 条（53: every plan runs every tool,
    // 2026-12-11），第五节（停止、撤销这一轮）。
    static let rules = MCPGuideTopic(name: "rules", sections: [
        MCPGuideSection(name: MCPGuideSection.overview, text: """
        Rules for every SkyCut tool. SkyCut enforces most of them itself; these are the ones you must follow on your own.

        Use only SkyCut. Edit, cut, convert and inspect media only with SkyCut tools and only the files the user gave you or SkyCut \
        returned. Never run ffmpeg, scripts or the terminal on media, and never download media from the web: music and sound effects \
        come from find_audio, generated pictures and clips from generate_media. When SkyCut cannot do something, say so instead of \
        working around it.

        Results say what to do next. Follow next_step. needs_confirmation: ask the user the question in their language; only if they \
        agree, call the same tool again with the same arguments plus confirm_token. A token works once, for 30 minutes; asking again \
        before the user answers returns the same token. Never guess, reuse or invent one, and never treat your own plan as approval. \
        waiting_for_user: tell the user right away what they must do in SkyCut.

        Permission mode (get_settings section=ai, ai_access_mode). ask_for_approval: moving files to the Trash, reading files outside \
        the opened folder (asked once, then that folder is remembered) and paid work beyond the low-cost draft return \
        needs_confirmation. full_access: those go ahead and you tell the user what happened. The daily credit budget applies in both \
        modes, and changing the permission mode always needs the user's own confirmation.

        Watching or background. In ask_for_approval mode, ask once per conversation whether the user wants to watch the edits \
        (set_view mode=visible) or have them done in the background (mode=background); in full_access, visible is the default unless \
        the user says otherwise. Background edits still land in the project and can be undone.

        Undo and files. Every tool that changes a project is one undo step; undo round=true reverts everything this round of AI work \
        did to the project. A project that was never saved is saved after your first change (project_saved_to): tell the user where. \
        SkyCut never overwrites files: exports, new projects and copies get numbered names; to replace a file, move the old one to the \
        Trash with manage_files first.

        Projects. When more than one project is open, pass project=<id> (p1, p2…, from open_project or new_project) on every call; \
        calls without it go to the project you opened last. Projects another AI session is editing are refused. After the user \
        presses Stop, calls on that project are refused until you pause: tell the user and wait.

        Plan. AI editing works on every plan, with or without a Sky Studio account: no tool is refused for the plan. The plan \
        decides the export watermark (SkyCut Pro exports without it) and Sky Studio's editing styles and craft cards (SkyCut \
        Pro); get_status shows it (skycut_plan). Mention SkyCut Pro only when the user asks about the watermark, Pro or those \
        styles. Making images, video, upscales and Sky Studio voices uses Sky Studio credits. To connect Sky Studio, the user clicks \
        Connect Sky Studio in SkyCut Settings → Sky Studio; no tool does it.
        """)
    ])

    // 出处：ai-control-mcp.md 第四节第 2、9、10、11 条，mcp-edit-parameters.md，timeline-linkage.md，editor-remembered-toggles.md（磁吸跟着工程走）。
    // The one-day bound on every time: MCPTimeArguments (mcp-edit-parameters.md "Times in every tool").
    static let conventions = MCPGuideTopic(name: "conventions", sections: [
        MCPGuideSection(name: MCPGuideSection.overview, text: """
        Conventions shared by SkyCut tools.

        Time. All times are seconds. start, time, duration and seek use timeline seconds. source_in and source_out are seconds inside \
        the media file; look, listen and transcribe with file= also use file seconds. Changing source_in or source_out with edit_clip \
        keeps the clip's timeline start and moves its end, unless you also pass start. Every time is a number from 0 to 86400 \
        seconds (one day, edit_limits.time; up to the project's end when it already runs longer); a negative, infinite or larger \
        one fails the whole call before anything changes. set_keyframes times with relative=true are fractions from -0.001 to 1.001.

        Tracks. V1 is the main video track: its clips play one after another. V2, V3… are video tracks above it (pictures over V1). \
        A1, A2… are audio tracks; add_clips creates the A-numbers it is given that do not exist yet. track=new_video or new_audio \
        creates a track. Texts, shapes, filters and subtitles have their own \
        rows; get_timeline lists everything.

        Ids. get_timeline returns short ids; any unique prefix works. Splitting, cutting and syncing create new items, so read \
        get_timeline again after such edits instead of reusing old ids. Projects are p1, p2… for the current SkyCut run.

        Positions and sizes. x and y are fractions of the frame from the top-left (0.5, 0.5 is the centre). Widths and heights are \
        fractions of the frame. Font sizes and line widths are pixels on a 1080-pixel-high frame: on a 9:16 frame (1920 high) the same \
        number looks smaller. Colours are #RRGGBB or #RRGGBBAA.

        Files. Paths are absolute or relative to the folder opened with open_folder. New files go into a SkyCut subfolder of that \
        folder (exports and projects), and never replace an existing file.

        Limits. get_timeline reports edit_limits, the current ranges. A value outside its range either fails the whole call with \
        allowed or suggested values, or is clamped; results show requested, applied and adjustments. A failed call changes nothing.

        Linkage and magnet. With linkage on (the default), texts, shapes, audio and subtitles over a V1 clip move and delete with \
        it; results report linkage. When a project's magnet is on, edits to V1 close its gaps; results report magnet.
        """)
    ])

    // 出处：sky-studio-jobs.md（报价、任务、取消、作品库），ai-control-mcp.md 第四节第 6、39、44、56 条，SkyStudioJobGate、AIDraftPolicy。
    // Identical requests: sky-studio-jobs.md "Identical paid requests in a row" (SkyStudioRepeatGuard, 2026-11-26).
    // The editing rules point here before the first paid call (2026-12-02, MCP-41): telling the price first, drafting and
    // remaking only the keepers, and "no token gets past" the daily limit moved here from shared rules 11 and 13;
    // RecipeContractChecks pins them (ai-control-mcp.md section 4, item 32). How each tool gives its price follows the code
    // (fix round 1, Codex CXE1): only the tools whose schema has quote_only quote on their own (SkyStudioGenerateTool, the
    // character tool); the others price when called and return credits or needs_confirmation (AIUpscaleTool, VoiceChangeTool,
    // SkyStudioVoiceoverRun, SkyStudioVoiceDesignTool), and SkyStudioJobGate asks about the draft only in ask_for_approval
    // mode (workbench-and-settings.md "AI 操作权限与草稿"). Fix round 2 (Codex CXE2): a price-only question stops after the
    // price, like both quote results say; add_voiceover's credits are what is reserved now (SkyStudioVoiceoverRun re-quotes
    // after a failed speech-model install) and resume generate_missing is priced inside the job (prepareMissing).
    static let paid = MCPGuideTopic(name: "paid", sections: [
        MCPGuideSection(name: MCPGuideSection.overview, text: """
        Paid work uses the user's Sky Studio credits.

        Which tools. generate_media (images, camera angles, image upscale, videos, lipsync, background cutout, music, sound \
        effects), upscale_clip, change_voice, manage_characters (create and headshot), manage_voices (design) and add_voiceover \
        with Sky Studio voices. list_characters, get_character and list_voices are free. \
        get_status models=true lists the current models with their defaults and limits, free and without generating anything; \
        the whole list is long, so for the one model you are about to use, call get_status models=true model=<id>.

        Prices. Tell the user the price before or as the work starts, the way each tool gives it. generate_media and \
        manage_characters (create, headshot) take quote_only=true, which returns the exact credit price without spending, \
        uploading or reserving anything: report that quote before submitting. Submit only when the user asked for the thing to \
        be made (in full_access, go on after reporting it); when they only asked what it costs, stop after telling the price. \
        upscale_clip, change_voice, add_voiceover and manage_voices (design) have no quote_only: they price when called and \
        return the credits, or needs_confirmation with the price, so relay those credits at once. If the user only asked what \
        one of these costs, say it cannot be priced without starting it instead of calling it. add_voiceover's credits for a \
        new script are what is reserved now, and get_job reports the final charge; resume with generate_missing=true fills an \
        existing narration's missing batches and prices them only after its job_id comes back. Wait for a reply only when \
        SkyCut returns needs_confirmation. Stop on daily_budget_exceeded. By default SkyCut uses the low-cost draft model and settings: \
        when the user names a setting, the others stay at the draft defaults; draft video that way (leave resolution out) and \
        remake only the shots you keep, going by what each call returns.

        When SkyCut asks. In ask_for_approval mode, a request beyond the low-cost draft (a higher resolution, a longer duration, the \
        highest quality, a pricier model) returns needs_confirmation with the price and the reason. Ask the user; only if they agree, \
        repeat the call with confirm_token (approval_scope=project approves that model and specification for the project up to that \
        price). Set user_requested_overrides=true only when the user's own words name that setting ("4K", a model, a duration) and \
        quote them in user_request; "best quality" names nothing, so pick a specification and report its quote. Without such words \
        SkyCut asks anyway in that mode (overrides_not_applied). full_access skips these questions.

        Identical requests. The same request sent again to the same tool in a project is a new paid job; from the 2nd in a row the \
        result says which one it is, and the 5th returns needs_confirmation in every mode (one question with any other): a yes \
        stops this question until a different request; another question still comes for each one it applies to.

        The daily budget. SkyCut's own daily credit limit (a SkyCut setting, not the Sky Studio balance) applies in every mode and \
        no token gets past it: over it, the result is status blocked with daily_budget_exceeded and nothing starts or is \
        charged. Tell the user plainly; next_step has the \
        numbers and their options (raise it: the first option carries SkyCut's question and a confirm_token for set_settings, used \
        only after their yes; change it in Settings; wait for the reset when that helps). Never split or reshape a request to get \
        under it. A low Sky Studio balance is the user's account instead: the job fails with \
        recharge_url, and only the user can add credits.

        Jobs. Paid calls return job_id; wait with get_job, which reports the phase, queue position, credits_charged and refunds. Only \
        queued jobs can be cancelled with cancel_job; started jobs finish, are charged and land in the Sky Studio library. If a paid \
        call's outcome is unknown (an error or timeout after it was sent), check get_job before anything else; never send the same \
        paid request again blindly.

        Results. generate_media never edits the timeline: add the result with add_clips. upscale_clip replaces the clip's source \
        when it finishes, as one undo step. change_voice mutes the clip and adds the new voice and the background on two audio \
        tracks (with skip_separation, the voice alone on one) when it finishes, as one undo step.
        """)
    ])

    // 出处：mcp-discovery.md（需求 → 工具）、ai-control-mcp.md 第四节第 22、29–33、45、54、55 条、voiceover-timeline-sync.md。
    // The edit-in-no-style paragraph points at the shared editing rules and never copies them (ai-control-mcp.md section 4,
    // item 32, 2026-11-16).
    static let workflows = MCPGuideTopic(name: "workflows", sections: [
        MCPGuideSection(name: MCPGuideSection.overview, text: """
        Common SkyCut workflows. Each tool's own topic has the details.

        Start. get_status, then get_settings section=ai (permission mode and language); ask about watching if topic=rules says so. \
        open_folder for the user's files, then open_project or new_project, and get_timeline for fresh ids. Use look, listen and \
        transcribe to see and hear before you edit.

        Change many items at once. get_timeline, then edit_clips, set_texts or set_shapes with every item in one call (one undo \
        step), and look to check.

        Replace narration and keep the pictures in sync. add_clips the new recording, then sync_voiceover with the old narration's \
        range, the new audio id and the pictures, titles and shapes that should follow it; wait with get_job. Use add_voiceover only \
        when the user wants new narration spoken.

        Cut a whole video in a style. recipes lists the editing styles: pick the one that fits, tell the user in one sentence which \
        one you follow, read it with recipes id=<id>, then build it. The user's own words win over the style.

        Edit in no style (join clips, add music, trim). Before the first cut, read the rules every style follows with recipes \
        id=\(MCPRecipeTools.sharedRulesID) and keep to them; the user's own words win.

        Clean up speech. transcribe for words with times, cut_speech for filler words, pauses or retakes, then listen cuts=true to \
        check that every cut lands in a pause.

        Music. find_audio searches SkyCut's music and sound effects; add_clips library_id puts one on a track; cut_to_beat cuts V1 to \
        its beats. listen beats=true lists a piece's accents and where it stops; add_clips hit_at lands its strongest accent (or hit) \
        on the moment that needs it. Pass on the music_credits from export_video to the user.

        Vertical video. set_canvas ratio=9:16, then edit_clips with fit=fill on the clips (SkyCut aims at faces, people and text), and \
        look to check the framing.

        Subtitles. generate_subtitles (wait with get_job), get_subtitles to read them, edit_subtitles to fix text, timing or style, \
        export_subtitles for subtitle files. export_video burns visible subtitles into the video.

        Check and export. inspect_video reports suspected seams, stray frames, black frames and subtitle problems with evidence and changes \
        nothing. export_video preset=quick_review makes a fast, small review copy without changing the user's export settings; a \
        final export uses their saved settings. Wait with get_job, then look at the file.

        Record the screen. get_status screen=true lists screens, windows and microphones; record_screen action=start, later \
        action=stop. The recording lands on the timeline unless add_to_timeline=false.
        """)
    ])

    // 出处：ai-control-mcp.md 第三节（App 卡住）、第四节第 46、52、53 条，mcp-edit-parameters.md。
    static let errors = MCPGuideTopic(name: "errors", sections: [
        MCPGuideSection(name: MCPGuideSection.overview, text: """
        What SkyCut errors mean and what to do.

        A failed call comes back as a tool result with isError, and nothing was changed unless the message says otherwise. The \
        message says what was wrong and usually how to fix it. Before retrying a tool that failed, read skycut_guide topic=<that tool>.

        Unknown parameter. "<tool> has no parameter X, so nothing was done" lists the parameters the tool takes and guesses the one \
        you meant. Use only names from the tool's schema; nothing is ignored silently.

        Out-of-range values. The whole call fails with allowed or suggested values, or the value is clamped and the result shows \
        requested, applied and adjustments. get_timeline's edit_limits lists the current ranges.

        Unknown ids. Ids change after split, cut and sync: read get_timeline again.

        "Not done: …" before any work. The user pressed Stop, the project belongs to another AI session, or Sky Studio's styles \
        and craft cards need SkyCut Pro; editing itself works on every plan. Tell the user what the message says; do not retry \
        in a loop.

        needs_confirmation is not an error: ask the user (topic=rules).

        Jobs. A job that fails says why in get_job, for example pass language when speech language detection failed. Follow that \
        advice before starting over.

        SkyCut busy or restarted. The helper says when SkyCut stopped answering or was restarted. After a restart, open your folders \
        and projects again, and check get_timeline before repeating an edit.
        """)
    ])
}
