import Foundation

// MARK: - 说明书：add_voiceover 的主题（手写）
//
// 管什么：add_voiceover 名片写短之后的长话：声音从哪来、怎么认、模型和 voice_plan、花积分和确认、字幕的时间、失败了怎么恢复、
// 本机的声音、坑，外加几个最小的例子。登记在 MCPGuideWrittenTopics（和试点的五个同一张表、同一套守卫 GuidePilotChecks）；
// fields 几节不在这里写：MCPGuideTopics 从参数定义现算、接在最后。分节照声音方案 4.10。
// **概要不以迁移前的原文开头**（试点的规矩里唯一的例外，docs/architecture/mcp-guide.md 第 14 条）：这个工具的行为和迁移同一个 PR 改了
// （声音方案 4.2–4.4、第十二节：默认 gemini:Charon、去掉 clone_from、不再收不带前缀的 Rachel），旧说明照抄进来等于叫 AI 用已经没有的东西；
// 旧说明每一句去了哪写在那个 PR（#355）的说明里。
// 写的是**真有的**：声音库的声音（voice_…）和建 MiniMax 版的一次性费用是声音 PR 6 加的；全部权限下有长期授权就不再问是声音 PR 7 补上的；
// change_voice 是声音 PR 9，到时候再补进来（提到不存在的工具名、参数名守卫会红：GuidePilotChecks）。只写英文（MCP 按需说明方案第八节第 7 条）。
// 不管什么：名片（MCPMediaTools）、怎么答（MCPGuide）、挑哪个主题（MCPGuideTopics）。
// 方案：docs/plans/2026-11-09-voice-features.md 4.2–4.4、4.10、第七节、8.4；docs/plans/2026-11-09-mcp-guide.md 2.3、5.1。

enum MCPGuideVoiceTopics {
    static let addVoiceover = MCPGuideWrittenTopics.Written(
        previousCard: nil,
        sections: [overview, voices, modelsLanguages, paidConfirmation, subtitles, batchesRecovery, localVoices, pitfalls],
        examples: [
            ["lines": [["text": "Welcome to the course."], ["text": "First, open the project.", "start": 4]], "subtitles": true],
            ["lines": [["text": "This is the quiet part of the story."]], "voice": "en_female_warm", "model": "auto"],
            ["resume": "/path/to/Voiceover-1.recovery/voiceover-recovery.json", "generate_missing": true],
            ["lines": [["text": "This is my own voice."]], "voice": "voice_9b1deb4d3b7d4bad9bdd2b0d7b3dcb6d", "skip_one_time": true]
        ],
        related: ["paid", "list_voices", "manage_voices", "sync_voiceover", "generate_subtitles", "get_job", "add_clips"],
        readingTip: "Before the first Sky Studio voiceover, read only section=paid_confirmation."
    )

    // 出处：ai-control-mcp.md 第四节第 34、40 条；sky-studio-jobs.md 第五节；声音方案 4.2。
    // The first answer sends the AI to paid_confirmation before its first cloud voiceover, which old shared rule 13 explained up
    // front (2026-12-02, MCP-41 fix round 1): a voice_… voice may first return the voice-building step, not the narration.
    static let overview = MCPGuideSection(name: MCPGuideSection.overview, text: """
    Narrate lines with a voice, put them on one audio track and optionally add subtitles timed to the voice. The whole \
    call is one undo step. Each line becomes one audio file in a SkyCut voiceover folder; the lines go on one track \
    (track, or a new audio track), each at its start or right after the previous line, the first at the playhead. Sky \
    Studio's audio holds the pauses between lines; local voices leave 0.3 s between them.

    Two kinds of voices:
    - Sky Studio voices (cloud; the user's Sky Studio key): presets such as gemini:Charon, the default, and the user's own \
    voices (voice_…, list_voices). Paid in credits: before the first one, read section=paid_confirmation. The call quotes \
    the whole script, then returns job_id with the credits it reserves (tell the user); wait with get_job. A voice_… voice may first \
    return a one-time step instead (needs_confirmation, or a voice_enroll job whose credits build the voice, not the \
    narration).
    - Local voices: SkyCut's own voices (after download_voices=true) and the voices installed on this Mac. Free; they \
    finish in the same call and return the result directly.
    """)

    // 出处：声音方案 4.3（认声音的顺序、本机退档）、第十二节（不再收不带前缀的 Eleven 旧名）；ai-control-mcp.md 第四节第 34、35 条。
    // The fallback's causes and the refusal that keeps the voice came from shared rule 13 (2026-12-02, MCP-41;
    // SkyStudioVoiceoverStart: fall back only before paying, a 4xx refusal is an error); RecipeContractChecks pins them here.
    static let voices = MCPGuideSection(name: "voices", about: "who speaks: the default, roles, presets, Eleven voices, the user's voice_… voices, local voices, fallbacks", text: """
    voice says who speaks (case does not matter):
    - Not given: Sky Studio's default preset, gemini:Charon, a male narrator. Without Sky Studio the local voice of \
    zh_male or en_male reads Chinese or English text.
    - A role: zh_female_lively, zh_female_warm, zh_male, en_female_lively, en_female_warm, en_male, en_female_british or \
    en_male_british. Sky Studio maps each role to one of its presets; the result's voice.name says which. \
    en_male_british only reads English: for other text SkyCut uses that language's male role and says so in voice.note.
    - gemini:Name, or just the preset's name (Charon): a Sky Studio preset. A preset can sound different in another \
    language, and one that is not listed for the script's language still reads it, with a warning in voice.note.
    - eleven:Name: an Eleven v4 voice on Sky Studio.
    - voice_…: a voice from the user's own library (list_voices; create one with manage_voices). Sky Studio reads it from \
    the reference in the script's language, or from another language with a note in voice.note. It never falls back to \
    a local voice: if Sky Studio cannot read it, the call says why and nothing is charged.
    - A SkyCut voice name such as af_heart (after download_voices=true) or a voice installed on this Mac: used as named, \
    never Sky Studio.

    When Sky Studio cannot be used this time (no key, no connection, a server error, a key it does not accept), a preset or \
    role falls back to a local voice at once, before anything is paid: a role keeps its own local voice, a preset uses the \
    local role of the same gender, and voice.note says why: go by it. When Sky Studio refuses the request itself (such as a \
    named model that does not fit the voice or the language), the call returns that error: nothing is charged and the voice \
    does not change. Once a paid batch is sent there is no fallback.
    """)

    // 出处：声音方案 4.2（model）、4.4（选模型、跨语言提示）、8.4（整段一个模型、每批带回 selection；中途换备用、line_models，声音 PR 4）、
    // 4.5（备用要先花一次性费用：现在付不了，照原来的模型重试）。
    static let modelsLanguages = MCPGuideSection(name: "models_languages",
        about: "model=auto and voice_plan, named models, one selection for the whole script, a fallback part-way", text: """
    model only matters for Sky Studio voices. auto (the default) lets Sky Studio choose: SkyCut sends the whole script \
    and the voice, and the quote answers with voice_plan: selection (the model and voice that read every batch), rule, \
    reason (one English sentence), languages (each language's share of the reading time), cross_language, warnings and \
    fallback. job_id comes back with voice_plan; tell the user what is in voice.note before they listen.

    A named model (a voice model from get_status models=true) reads every batch. Presets take gemini-3.8-flash-tts or \
    eleven-v4; voice_… voices take index-tts-2, minimax-speech-2.8-hd or heygen-voice-turbo. A model that does not fit the \
    voice or the script's language is refused while quoting, with Sky Studio's own words, and nothing is paid.

    The whole script reads with one selection: every batch is sent with the same voice_plan selection. If one batch's \
    model fails, Sky Studio may finish that batch with its fallback; batches sent after that use the fallback too \
    (finished ones are not read again). get_job reports each batch's model and fallback_used, line_models says which \
    model read each line, and voice.note says they may sound different: tell the user. Making them match means a new paid \
    narration of the whole script, priced as it starts: only if the user asks. A batch whose fallback first needs a one-time fee stops with \
    fallback_needs_one_time (nothing is charged for it); get_job then asks whether to pay it, with the price and a \
    confirm_token (how to answer is under recovery below). In full access with the standing voice consent on record, \
    SkyCut builds it right away instead (get_job has enroll_job_id and full_access).
    """)

    // 出处：sky-studio-jobs.md 第一节、第五节、第十一节（每日硬预算）；ai-control-mcp.md 第四节第 6、39、40 条；声音方案 4.2 第 2–5 步。
    // Relaying the quoted credits came from shared rule 13 (2026-12-02, MCP-41); RecipePaidGuideChecks pins this section. Fix round
    // 2: the credits are what is reserved now, since a failed speech-model install re-quotes the script (SkyStudioVoiceoverRun
    // .withoutTranscription) and generate_missing is priced inside the job (SkyStudioVoiceCloudBatches.prepareMissing).
    static let paidConfirmation = MCPGuideSection(name: "paid_confirmation", about: "quotes, the daily credit limit, the one-time fee for a voice_… voice, skip_one_time and confirm_token", text: """
    Sky Studio narration costs credits. Before a narration's job_id comes back, SkyCut quotes the whole script once \
    (each batch's price is the most it can cost) and reserves that much against the daily credit limit; each batch is \
    settled at what Sky Studio actually charged and the rest is returned. Tell the user the credits in the result as what \
    is reserved now, and the final charge from get_job (credits_charged): if SkyCut must first install this Mac's speech \
    model and that fails, it quotes the script again without it, so the batches and the charge can change. resume with \
    generate_missing=true prices the missing batches only after its job_id comes back. There is no quote_only, so a \
    price-only question is not a call: it cannot be priced without starting it.
    - Over the daily credit limit: nothing starts and the result says daily_budget_exceeded. Tell the user; switch to a \
    local voice only if they ask.
    - Not enough Sky Studio credits: the job fails with recharge_url; tell the user.
    - One-time fee (voice_… only): the voice's best model for a language may first need its MiniMax version, built once \
    per language. The call then stops before narrating and returns that step instead, usually needs_confirmation with \
    one_time (the price) and voice_plan (the no-fee option it would read with). If the user agrees, repeat the same call with confirm_token: \
    SkyCut builds the version and returns job_id (kind voice_enroll; its credits are the fee, not the narration's \
    price); wait with get_job, then call add_voiceover again with the same lines (nothing was narrated or reserved for \
    them yet). If not, and next_step offers it, repeat the call with skip_one_time=true: it reads now with the no-fee \
    model (a named model that needs the MiniMax version has none: use model=auto or another model). If that version is \
    already being built, the call returns that job with already_building: nothing new is charged or asked. In full \
    access with the standing voice consent on record, SkyCut builds it without asking (job_id, kind voice_enroll, \
    full_access says so; tell the user what it cost); without one, it asks once and agreeing records the consent.
    - needs_confirmation can also ask to read a recovery file outside the opened folder (ask mode only): ask the user, \
    then repeat the same call with confirm_token.
    """)

    // 出处：ai-control-mcp.md 第四节第 34 条（字幕）、第 36 条（几行）；sky-studio-jobs.md 第五节（本机切句、字幕时间）；声音方案第七节。
    static let subtitles = MCPGuideSection(name: "subtitles",
                                           about: "subtitles=true, max_lines, subtitle_timing: where the word times come from", text: """
    subtitles=true adds the script's own words to the original subtitle track, timed to the voice. Lines that would \
    overlap existing subtitles are skipped (the result says how many), and nothing is added when that track is in another \
    language. max_lines is 1 (default) or 2 lines per subtitle and stays with the project.

    subtitle_timing (in the result and get_job) says where the timing came from:
    - provider: the voice reports when each word is spoken (local voices, eleven-v4).
    - aligned: this Mac transcribes the finished audio and matches it to the script (Gemini presets; needs macOS 26 and \
    the script's language). If that language's speech model is not installed, the job installs it first, before \
    anything is paid (get_job local_step).
    - estimated: spread over the speech by character count; it may be off by about half a second, so tell the user.
    - mixed: lines differ; subtitles.estimated_line_indices lists the estimated ones.
    When this Mac cannot transcribe the script's language, a preset reads the whole script with eleven-v4 and that \
    preset's Eleven voice (it sounds different; voice.note says so), so the timing still comes from the voice. With a \
    named model, or a language eleven-v4 does not read, the timing is estimated. A line whose transcription does not \
    match the script is estimated too; its audio is kept and nothing is paid again. On such a Mac, if the word times of \
    a batch of several lines cannot be used, SkyCut cuts between those lines at the pauses nearest to where the \
    character counts put them: estimated_split_line_indices lists them, so tell the user to listen to where they start and end.
    """)

    // 出处：sky-studio-jobs.md 第五节「2026-11-01：后续本地失败不否定已成功的生成」；声音方案 8.1（合批）、8.2（几批同时交，声音 PR 4）、
    // 8.4（恢复只 GET 原单、补的批照原来的 selection）。MCP-41 fix round 4 (Codex CXE4): a plain resume pays for a fallback fee still
    // open in full access with the standing voice consent (SkyStudioVoiceoverRun.process → SkyStudioVoiceFallbackFee.waiting), so it
    // no longer says "It never pays"; a price-only question about that fee is answered from one_time.
    static let batchesRecovery = MCPGuideSection(name: "batches_recovery",
                                                 about: "batches of whole lines read several at once, recovery_file, resume and generate_missing after a failure",
                                                 text: """
    Sky Studio reads the script in batches of about a minute: whole lines go together and a batch only breaks between \
    lines (a line longer than a batch breaks at sentence ends first). SkyCut splits a batch back into lines by \
    transcribing it or by the model's word timing; when this Mac cannot transcribe the language and the model reports \
    no word timing, every line is its own batch. batches in the result says how many. It cuts in the pause between two \
    lines, found in the audio; where two lines run into each other with no pause, it cuts at the quietest spot and lists \
    them in unclear_seam_line_indices: tell the user to listen where they meet. Batches are read several at once \
    (as many as the account's voice job slots; the rest wait for a free one); while it runs, get_job reports \
    batches_done, batches_running and batches_waiting. If one batch fails, batches not yet sent are not sent, and those \
    already sent are kept. A cloud job keeps what it paid for in recovery_file: every batch's audio, which line is in \
    which batch, and Sky Studio's job ids. When get_job reports failed or cancelled:
    - Never call add_voiceover with the original lines again: that pays twice.
    - add_voiceover resume=<recovery_file> finishes from what exists: it fetches finished batches, splits and aligns them \
    on this Mac and inserts once. It sends no new batch; the one thing it can pay for is a fallback fee still open \
    (below), in full access with the standing voice consent on record.
    - Add generate_missing=true to also pay for batches that were never generated. They are quoted again with the saved \
    voice_plan selection, so the voice and model stay the same.
    - A batch whose outcome is unknown is only looked up on Sky Studio, never sent again.
    - fallback_needs_one_time: get_job carries the question, one_time (the price) and a confirm_token. If the user only \
    asks what it costs, tell them one_time's credits and call nothing. Ask the user: \
    resume=<recovery_file> with that confirm_token builds the voice's MiniMax version (a voice_enroll job; then call \
    resume=<recovery_file> generate_missing=true for the missing parts), and resume=<recovery_file> skip_one_time=true \
    retries them with the same model instead. A plain resume recovers what exists and asks again (same confirm_token). \
    In full access with the standing voice consent on record nothing asks: SkyCut builds it (enroll_job_id); wait for \
    that job, then call resume=<recovery_file> generate_missing=true.
    - Reopen the original project first; resume refuses another project. It never inserts twice, not even after the \
    user undid the insertion.
    get_job lists completed_line_indices, not_generated_line_indices, unknown_batch_indices, unknown_line_indices (sent, \
    outcome not known yet) and the recovery arguments. After a stop, message says where each batch stopped.
    """)

    // 出处：ai-control-mcp.md 第四节第 34、35 条（本机的声音、下载、语速）。
    static let localVoices = MCPGuideSection(name: "local_voices", about: "download_voices, languages and speed for local voices", text: """
    download_voices=true only downloads SkyCut's own voices (about 333 MB) and returns job_id; tell the user it is \
    downloading. They read Chinese, English, Japanese, Spanish, French, Italian, Portuguese and Hindi; other languages \
    use this Mac's voices. speed (0.5 to 2) works for local voices only. A Mac voice of basic quality comes with \
    voice.note on where to download a better one.
    """)

    // 出处：ai-control-mcp.md 第四节第 34 条（录好的声音走 add_clips、换了旁白之后 sync_voiceover）；声音方案第十二节（Rachel）、4.2（speed）；
    // sky-studio-jobs.md 第五节（失败后别重发原稿）。
    static let pitfalls = MCPGuideSection(name: "pitfalls", about: "recordings, sync_voiceover, Eleven names, speed, never paying twice, an unavailable voice library", text: """
    Pitfalls. This tool speaks text: recordings and existing narration files go on the timeline with add_clips. To move \
    pictures to new narration, let this job finish, then use sync_voiceover. Bare old Eleven names such as Rachel are not \
    voices; write eleven:Name. speed only changes local voices; Sky Studio voices ignore it (voice.note says so). After a \
    failed or cancelled job never send the same lines again: that pays twice; use resume. Over the daily credit limit, \
    do not switch to a local voice unless the user asks. voice_library_unavailable means Sky Studio's voice library is \
    not available right now: voice_… voices cannot read until it is back (nothing was charged); presets still work.
    """)
}
