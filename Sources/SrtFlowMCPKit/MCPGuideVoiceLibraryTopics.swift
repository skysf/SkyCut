import Foundation

// MARK: - 说明书：list_voices、manage_voices 的主题（手写）
//
// 管什么：声音库两个工具名片之外的话：列出来的是什么、怎么用录音建声音和加一种语言、授权怎么问、设计花多少、改名和删除、两种权限模式、坑。
// 登记在 MCPGuideWrittenTopics（和别的迁移过的工具同一张表、同一套守卫 GuidePilotChecks）；两个都是新工具，没有迁移前的说明原文
// （previousCard 为 nil，名单写死在 GuidePilotChecks）。fields 几节由 MCPGuideTopics 从参数定义现算、接在最后。分节照声音方案 4.10。
// 写的是**真有的**：全部权限下的长期授权（有就不再问）是声音 PR 7 补上的；change_voice 是声音 PR 9，到时候再补进来。只写英文。
// 出处：docs/plans/2026-11-09-voice-features.md 4.5、4.6、4.7；docs/architecture/voice-library.md；Sky Studio 仓库 docs/agents/skycut-api.md
// 「Voice library」「Uploads and the SkyCut alignment」。
// 不管什么：名片（MCPVoiceLibraryTools）、配旁白（MCPGuideVoiceTopics）、怎么答（MCPGuide）。

enum MCPGuideVoiceLibraryTopics {
    // MARK: list_voices

    static let listVoices = MCPGuideWrittenTopics.Written(
        previousCard: nil,
        sections: [
            MCPGuideSection(name: MCPGuideSection.overview, text: """
            list_voices shows which voices add_voiceover can use: mine (the user's own Sky Studio voices) and the Sky Studio \
            presets for a language. It is free and changes nothing. Call it before naming a voice the user described ("my \
            voice", "a calm female narrator"), and pass the script's language: a preset's gender and description belong to one \
            language, and the same preset can sound like another person in another language. Local voices (SkyCut's own and this \
            Mac's) are not listed here; roles (en_male, zh_female_warm…) are in the add_voiceover topic. include picks mine, \
            presets or all (the default).
            """),
            MCPGuideSection(name: "mine", about: "the user's voices: voice_… ids, names, languages and their MiniMax versions", text: """
            mine lists the user's voice library, at most 50 voices: id (voice_ followed by 32 hex digits; pass it as \
            add_voiceover voice), name, source (recording or design), and languages: each language the voice has a reference \
            for, the kind of reference and whether its MiniMax version exists (minimax). A voice reads every language, but it \
            sounds most like itself in a language it has a reference for; another language reads cross-language and \
            add_voiceover says so in voice.note.
            """),
            MCPGuideSection(name: "presets", about: "Sky Studio presets per language, the default, and languages without their own list", text: """
            presets lists the Sky Studio voices for one language, best rated first: id (gemini:Name), gender, description and \
            default (gemini:Charon is the default narrator). A language without its own list returns the English one. Without \
            language, both the Chinese and the English lists come back. Pick by the description in the script's language; any \
            preset can still read any language, with a warning in voice.note when it is not listed for it.
            """),
            // MCP-41 fix round 4 (Codex CXE4): no hint of a free quote before a narration; the price is in add_voiceover's fee section.
            // Fix round 5 (CXE5): no "narrate with a preset" here or in manage_voices' pitfalls, so a question about voices or prices
            // never starts a paid narration.
            MCPGuideSection(name: "pitfalls", about: "invented ids, an unavailable voice library, prices", text: """
            Pitfalls. Never invent a voice_… id: use one from mine. When Sky Studio's voice library is unavailable, mine says so \
            (voice_library_unavailable) and presets still come back; try the library later. The list \
            has no prices, and add_voiceover has no quote_only: it prices a narration as it starts (its paid_confirmation section).
            """)
        ],
        examples: [
            ["language": "en"],
            ["include": "mine"]
        ],
        related: ["add_voiceover", "manage_voices"]
    )

    // MARK: manage_voices

    static let manageVoices = MCPGuideWrittenTopics.Written(
        previousCard: nil,
        sections: [
            MCPGuideSection(name: MCPGuideSection.overview, text: """
            manage_voices changes the user's Sky Studio voice library: create a voice from a recording (cloning the user's own \
            voice), add_reference for another language, design a voice from a description, rename and delete. It never touches \
            the timeline and has no undo: deleting a voice cannot be reversed. Use the new voice_… id with add_voiceover voice.
            """),
            MCPGuideSection(name: "create", about: "create and add_reference: the recording, its language (given or detected), consent", text: """
            create needs file (an audio or video file with one person speaking, no music) and name. language (the ISO 639-1 \
            code of what is said) is optional: pass it when you know it, and it is used as given. Without it SkyCut detects \
            the language from the sample on this Mac (macOS 26 or later, only among the speech languages installed here); the \
            result has language and language_detected, and the consent question names what it found so the user can correct \
            it. When it cannot tell, the call stops with reason language_undetected before anything is asked or sent: call \
            again with language, and ask the user if you are not sure. \
            add_reference adds a recording in another language to voice: one reference per language; a \
            language that has one is reference_exists (delete and create again to replace it). SkyCut uses at most 3 minutes: \
            start and end pick the part, and a longer file is trimmed to the 3 minutes with the most speech; the result says \
            which part. It needs at least 10 seconds of clear speech (too_little_speech otherwise). Free. In ask mode every \
            recording first returns needs_confirmation with Sky Studio's consent statement: the user must confirm it is their \
            own voice or that the speaker agreed; translate the statement for the user, then repeat the same call with \
            confirm_token; a file outside the opened folder also asks before it is read. In full access mode nothing asks once \
            the user's standing voice consent is on record; without it the first recording asks once. 50 voices per account \
            (voice_limit).
            """),
            // Who waits for a yes follows SkyStudioJobGate.voiceOneTime (2026-12-02, MCP-41 fix round 1): ask mode, or full access
            // without the standing consent, returns needs_confirmation; full access with it starts and says so in full_access. The 5th
            // identical design in a row asks even then (repeatAsks in voiceOneTime; fix round 2).
            MCPGuideSection(name: "design", about: "design from a description: the one-time fee, the job and its sample_url", text: """
            design creates a new voice from description (how it sounds; a Chinese description designs on MiniMax, any other \
            language on Qwen3), name and optional sample_text (the sentence its sample reads). It is a one-time fee in Sky Studio \
            credits, and the MiniMax design costs far more than Qwen3 (get_status models=true lists typical prices); Qwen3 \
            counts the characters of description plus sample_text, each 1,000 started costing again. A price-only question is \
            not a call: it cannot be priced without starting it. The exact price is quoted first. In ask mode, and in full access without the standing voice consent, it comes back with needs_confirmation: \
            only after the user agrees, repeat with confirm_token. In full access with that consent the design starts at once and \
            full_access in the result says what it costs: tell the user. The 5th identical design in a row asks once even with \
            that consent. The call that starts it returns job_id (kind voice_design); wait with get_job, which reports the new \
            voice and a sample_url to listen to (valid one hour). The daily credit limit always applies; a design that fails is \
            refunded.
            """),
            MCPGuideSection(name: "rename_delete", about: "rename, and delete for good (sent again after a storage failure)", text: """
            rename gives voice a new name (1 to 80 characters), free and immediate. delete removes voice and all of its \
            recordings at once and for good; tell the user it cannot be restored. A narration already running with it may \
            finish. If Sky Studio's storage is briefly unavailable, SkyCut sends the deletion again; if that fails too, the voice \
            is already hidden and calling delete again finishes it.
            """),
            MCPGuideSection(name: "permission_modes", about: "what ask mode and full access mode ask, and what a token is bound to", text: """
            In ask mode: create and add_reference ask for consent for every recording, design asks before its one-time fee, and \
            delete asks once. In full access mode, with the user's standing voice consent on record (recorded when they turned \
            Full access on), nothing asks: create and add_reference use it, design starts, delete happens directly, and the \
            result has full_access saying what was done; tell the user, with what it cost. Without a standing consent on \
            record (another Sky Studio account, revoked on another Mac, or a new statement), the first recording, design or \
            MiniMax version asks once like ask mode, with the Full access explanation; agreeing records it. The daily credit \
            limit applies in both modes. A token is bound to the exact request: another file, part, language, name, \
            description or price gets a new question. Tokens last 30 minutes and work once.
            """),
            MCPGuideSection(name: "pitfalls", about: "consent from the speaker, one voice per person, an unavailable voice library", text: """
            Pitfalls. Never call create on a recording of someone who did not agree. Do not pass the same recording again to \
            make a second voice; use add_reference for a new language instead. voice_library_unavailable means Sky Studio's \
            voice library is not available right now: nothing was charged; try later.
            """)
        ],
        examples: [
            ["action": "create", "file": "my-voice.m4a", "name": "Sky", "language": "zh"],
            ["action": "add_reference", "voice": "voice_9b1deb4d3b7d4bad9bdd2b0d7b3dcb6d", "file": "my-voice-english.m4a"],
            ["action": "design", "description": "A calm, warm male narrator in his forties", "name": "Calm narrator"],
            ["action": "delete", "voice": "voice_9b1deb4d3b7d4bad9bdd2b0d7b3dcb6d"]
        ],
        related: ["list_voices", "add_voiceover", "paid", "get_job"]
    )
}
