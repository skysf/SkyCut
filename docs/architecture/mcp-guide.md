# MCP 说明书：skycut_guide

> 已生效的长期约束（2026-11-10 起）。为什么这样设计、每条拍板和迁移的七个 PR 见
> [MCP 按需说明方案](../plans/2026-11-09-mcp-guide.md)（第八节 8 条用户已定，推翻哪一条之前先读它）。
> AI 接口总的规矩见 [AI 接口（MCP）](ai-control-mcp.md)，这里只写说明书自己的合同。

## 一、是什么、为什么

`skycut_guide` 是一个只读、免费、马上回、不碰工程的工具：不带 `topic` 回一份目录，`topic=<工具名>` 回那个工具的说明书，
长的主题分节取。它是「名片常驻、说明书按需读」里按需读的那一半：

- **Claude Code**（默认开工具搜索）每轮常驻的只有总说明和工具名，某个工具的完整定义用到才加载；
  2.1.296 起总说明和预先加载的工具说明截在 4,096 字、按需加载的截在 16,384 字（[官方文档](https://code.claude.com/docs/en/mcp)
  「Tool search for MCP server authors」，2,048 是更早的版本）。
- **Codex**（0.147 起、GPT-5.6 以后的模型走代码模式）里 SkyCut 的工具不在初始提示里，模型在 `exec` 里筛 `ALL_TOOLS`、把条目打印出来才看得到；
  **每个条目都背一份整份总说明**，参数定义超过 5,000 字节时参数说明被全部删掉、也不显示 minimum / maximum（方案 1.3、1.4）。
- 所以长的「怎么用好」放进说明书：用到才读、一次读一节；会调错、花错钱、删错东西的规矩仍写在名片和结果里、由服务器挡（方案第三节）。

## 二、做到哪

迁移分七个 PR（方案 7.1）。每个 PR 合了没有、实测的数字、过程中的偏差和本机跑检查时遇到的事，记在
[MCP 按需说明的实施报告](../reports/2026-11-10-mcp-guide-progress.md)；这里只写已经生效的合同。

## 三、合同（只能这样做）

1. **App 来答**（`Sources/SrtFlow/AIGuideTools.swift`），照 `recipes` 的路子：路由的 Policy 和 `recipes` 同一行 —— 不排队、不摆窗口、
   不算这一轮。说明永远和正在跑的 App 一致。内容和挑法在库里（`SrtFlowMCPKit`），App 只转一手。
2. **Answers on every plan without waiting for the licence** (方案第八节第 5 条, 2026-11-09; since 2026-12-11 every tool runs on
   every plan, [AI interface](ai-control-mcp.md) section 4, item 53): anyone can read what SkyCut does, so the guide holds
   **no credentials, account information or private recipes** (同 `MCPProductionSchema` 注释的约定；守卫查 `sk-` 的 Key、邮箱、http(s) 链接、
   Bearer). It reads no licence and never waits for the keychain or `/me` (`AIGuideTools` is outside the class that settles the
   licence, `checks/sky-studio-wiring/ai-for-everyone.sh`); `get_status` does wait, its `skycut_plan` is the settled licence
   （[案例](../bugfixes/2026-11-10-guide-waits-for-license.md)）。
3. **在清单里**：排**第一个**（按清单顺序展示的客户端最先看到；顺序稳定，有利于提示缓存）；只读、不删、不联网；**不收 `project`**；
   条目带 `_meta: {"anthropic/alwaysLoad": true}` —— Claude Code 把它预先加载、省掉一次工具搜索（官方：这个标记适合「每轮都要的少数工具」，
   **只有它带**，守卫钉着；预先加载的工具说明截在 4,096，名片远在其内）。Codex 不认这个键，不碍事。名片 ≤ 450（UTF-16）。
4. **内容放哪**：`SrtFlowMCPKit` 里的 Swift 常量（`MCPGuideTopics`；以后手写的节按工具组分文件、每个 ≤ 400 行）。不用 `Bundle.module`
   （打好的 App 里没有那个 bundle，第四节第 32 条）。**只写英文、不另留中文稿**（方案第八节第 7 条）：中文的规矩以 `docs/architecture/` 为准，
   每节在代码注释里写出处。
5. **主题**：每个工具一个同名主题，第一节叫 `overview`。没迁移的工具，概要从工具定义**现取**（不另抄一份：抄的会漂；迁移过的见第 14 条），`fields` 一节从参数定义
   **现算**（`MCPGuideFields`）—— Codex 删掉的参数说明和不显示的范围在这里读得到。**参数定义里有的事实一样都不许漏**（名片承诺了）：名字、
   类型（含 `["string","null"]` 这种并集、`anyOf` / `oneOf` 的每一种写法和它自己的可选值）、必填、可选的值（任何类型：数字的也写）、范围写成数字、
   条数和长度的上下限、能不能带别的字段、说明，里层（对象、数组里的对象、`anyOf` 里的对象）往里缩进（[案例](../bugfixes/2026-11-10-guide-fields-drop-schema-facts.md)）。
   以后的 PR 改短名片之前，**先把说明原样搬进主题**（一个字不丢），再写名片；手写的节里提到的工具名、参数名、选项值必须真的存在。
6. **一次回多少**（量整份结果的 JSON 文字，UTF-16 —— App 原样写成一段文字交给客户端，模型读的就是它）：目录 ≤ 5,000；
   一个主题第一次回的、每一节 ≤ 6,000（方案定的硬限 8,000；守卫按 6,000 查，写超了就拆节）。放得下整份回（第一节不加标题，其余加
   「## 名字」）；放不下先回 `overview` + 有哪些节 + **每一节讲什么**（`contents`，「名字: 一行说明」）+ `next_step`，再按 `section` 取。
   `next_step` 叫 AI **只读要用的那几节**，主题有「常见的活只读哪一节」就接在后面（`readingTip`：generate_media「报价再问只读 spending」、
   edit_clip「改画幅取景只读 framing」）。2026-11-10 定：试点实测里只列节名、`next_step` 说「再按 section 取其中一节」时，模型把 generate_media 的
   六节全读了，输入 +41%（[试点实测](../reports/2026-11-10-mcp-guide-pilot.md)）；总说明叫它照 `next_step` 做，这句话怎么写就决定它读多少。
7. **写错了**：`topic` 写错回目录 + `unknown_topic` + `did_you_mean`（包含关系优先、再按编辑距离 ≤ 2，最多 3 个），不报错；`section` 写错回第一次的样子
   + `unknown_section`；只给 `section` 不给 `topic` 回目录 + `section_without_topic` + `next_step`（说清楚要一起给，不悄悄回目录）。
   名字不计较大小写、连字符、空格（`Edit-Clip` = `edit_clip`）。
8. **回的样子**：主题 `{topic, sections, contents, section, text, examples, related, next_step}`，空的不写（`contents` 只在分节回的第一次回答里）；目录 `{text}`（写错时加 `unknown_topic` / `did_you_mean`，
   只给 section 时加 `section_without_topic` / `next_step`）。
9. **例子和相关主题**：例子只许挂在工具主题上、必须过那个工具的参数定义（参数名过 `MCPArgumentCheck`、值过类型 / 可选值 / 范围 / 条数）；
   `related` 里的名字必须是真主题。
10. **地图**（不带 topic 回的那一页，`MCPGuideMap`，2026-11-10 起）：手写、按任务分组、带用户会说的词（9:16、配乐、口头禅、马赛克……）；第一行列出五个通用主题；
    **清单里每个工具都要作为一项列在地图上**（`组名: 工具 (说明), 工具 (说明)`，括号里顺带提到的不算）；≤ 5,000。新加工具时在合适的那一行加上它。
    工具目录 2026-11-09 用户定从总说明搬到这里（方案第八节第 1 条）：Codex 每打印一个工具条目就带一份整份总说明。
11. **五个通用主题**（`MCPGuideSharedTopics`）：rules（每个工具共守的规矩和要 AI 自己守的）、conventions（时间、轨道、id、位置大小、文件、范围、联动和磁吸）、
    paid（Sky Studio 积分：哪些工具、报价、什么时候要点头、每日硬上限、任务）、workflows（常见的活从头到尾）、errors（报错是什么意思、下一步）。
    手写、只用英文，每一段的出处写在代码注释里；名字不和工具撞；提到的名字必须真的存在（工具名、参数名、清单里的选项值、几个结果字段）。
12. **总说明**（`MCPInstructions`）≤ 1,200：入口 + 主动规矩 + 什么时候先读说明书，前 512 字点到 `skycut_guide`（[AI 接口](ai-control-mcp.md)第一节第 6 条）。
13. **报错指路**（方案 3.3）：参数名写错的那句末尾 `Fields: skycut_guide topic=<工具名>.`（`MCPArgumentCheck`）；别的工具报错只在路由 catch `AIToolError`
    那一处统一加 `Guide: skycut_guide topic=<工具名>.`（结构化的报错多一个 `guide` 字段），抛出的地方一个都不改、别处也不许自己再加一份；
    (Until 2026-12-11 the licence gate's refusal ended by saying the guide still answers; there is no such refusal any more.)
14. **迁移过的工具**（`MCPGuideWrittenTopics.migrated`；2026-11-10 试点 5 个：`edit_clip`、`generate_media`、`set_text`、`add_clips`、`look`，
    同一天 `add_voiceover` 随声音 PR 3 加进来（`MCPGuideVoiceTopics`）、新工具 `list_voices` / `manage_voices` 随声音 PR 6 从第一天起就这么写
    （`MCPGuideVoiceLibraryTopics`），方案 PR 4 的第一批 25 个（时间线、字幕、声音、录屏、导出等：`MCPGuideSubtitleTopics` / `SpeechTopics` /
    `OutputTopics` / `VisualTopics` / `WorkspaceTopics` / `PaidTopics`）也加进同一张表；第二批照样，方案 5.3）：
    - **名片 ≤ 450**（目标 350）：第一句说做什么、别的活指到哪个工具；按工具性质写**固定说法**（方案 2.2 第 4、5 条）：只读的 `Read-only`、
      改工程的 `One undo step`、回任务号的 `wait with get_job`、花积分的 `Paid (Sky Studio credits)` + `quote_only`（收它的工具才写：`add_voiceover`
      不收，整段报价在回任务号之前自动做）+ `daily credit limit`、收 `confirm_token` 的 `needs_confirmation`、要先读说明书的最后一句
      `skycut_guide topic=<工具名>`（试点里是 edit_clip、generate_media、look，加上 add_voiceover；第一批里是花积分的 upscale_clip、
      manage_characters 和流程长的 record_screen、sync_voiceover、cut_speech，同方案 2.2 第 5 条；2026-11-16 起还有 set_transition：加了 sound，那几节在说明书里，[声音怎么过一刀](cut-sound.md)）。第一批还按性质加了出片的 `never overwrites` /
      `Never replaces a file`、删文件的 `Trash`、等用户的 `waiting_for_user`。改到联动的三张名片（`freeze_frame`、`cut_speech`、`delete_items`）
      照旧写「Linkage on:」（`checks/timeline-drag-wiring/linkage.sh` 按这个记号认）。一行例子（`Example: {…}` 单独一行，`UsageExampleChecks`
      按真实参数定义核对）留在 `sync_voiceover`、`export_video`、`inspect_video` 三张名片上：选工具那一刻就用得上。
      会调错、花错钱的话留在名片（方案 5.2 的「名片必含」，各检查照旧查说明）；怎么用好的进说明书（「说明书必含」，检查改查那个主题）。
    - **参数说明 ≤ 120**（目标 80）；带 `minimum` / `maximum` 的说明里写数字（Codex 不显示范围）。删掉的长话必须写进手写的那几节，
      每个迁移 PR 的说明里有「删了哪些句子、去了哪」的表。
    - **单个工具的参数定义 ≤ 4,500 UTF-8 字节**（Codex 超过 5,000 就删光参数说明），例外只有 `edit_clip`、`generate_media`（名单写死、不许变长；
      这两个的参数说明到 PR 7 才保得住，在那之前靠说明书的 `fields`）。
    - **每一节讲什么**：手写的每一节都带一行 `about`（≤ 120，只提真有的名字），`fields` 几节的那一行自动生成（拆开的写从哪个参数到哪个参数）；
      主题长到要分节回时，第一次回答按它列出 `contents`（第 6 条）。常见的活只要读一节的，写在主题的 `readingTip` 里。
    - **主题**：`overview` = **迁移前的说明原文**（一个字不丢；守卫钉着它的长度，PR 里另有逐字比对的记录；第一批 25 个的原文在
      `MCPGuidePreviousCards`，是从迁移前的清单用脚本照抄出来的，不是手打的）+ 一段新话；后面至少两节手写的
      （用法、限制、结果、坑，出处写在代码注释里：`ai-control-mcp.md` 第几条、哪个案例）、例子（过参数定义）、`related`；`fields` 几节自动接在最后。
      写了 `readingTip` 的，提示里点到的节必须真的有（守卫查每一个）。
    - **唯一的例外：没有可搬的原文**（`previousCard` 为 nil）。工具的行为和迁移在同一个 PR 里改了，旧说明照抄进概要等于叫 AI 用已经没有的东西：
      `add_voiceover`（声音方案 4.10 说旧说明过时；4.2–4.4、第十二节：默认 gemini:Charon、去掉 `clone_from`、不再收不带前缀的 Rachel）；
      还有从第一天起就按名片 + 说明书写的新工具（声音 PR 6 的 `list_voices`、`manage_voices`，声音 PR 9 的 `change_voice`，本来就没有旧说明）。
      它的概要按新行为写，旧说明每一句去了哪写在那个 PR（#355）的说明里；名单写死在 `GuidePilotChecks`（`pilotToolsWithoutPreviousCard`），加一个要改那里。
      分节照声音方案 4.10：voices / models_languages / paid_confirmation / subtitles / batches_recovery / local_voices / pitfalls（合起来超过 6,000，
      第一次只回概要 + 有哪些节）。
    - **第二批**（方案 PR 5，2026-11-10）：其余 27 个工具（工程、撤销 / 播放头 / 取消 / 读设置、读时间线和整轨 / 整段的改动、三个批量工具、曲库 /
      文稿 / 字幕文件 / 剪辑风格 / 角色）。主题在 `MCPGuideProjectTopics` / `ControlTopics` / `TimelineEditTopics` / `BatchTopics` / `LibraryTopics`，
      迁移前的原文在 `MCPGuidePreviousCardsBatch2`（脚本照抄，同第一批）。三个批量工具不再共用一个说明模板，每个有自己的名片（`MCPBatchTools.Source`
      的 lead / tail），一行例子照旧单独一行。概要之外至少两节手写的（小工具两节就写全了）。这一批之后只有 `skycut_guide` 自己不迁移，
      「没有例子的主题不写 examples」这条检查改拿它测。还要守的说法：`get_status` 的 screen recording 和
      「and cloud_tasks grouped by project:」（`checks/cloud-task-projects.sh` 在源文件里找这一串，折行时别把它拆开）、`get_timeline` 的 edit_limits、
      `list_characters` 的 compact summaries 和 1 KiB、`recipes` 的 which one you follow、`delete_items` 的「Linkage on:」、`convert_subtitles` 的 or in folder。
15. **`fields` 自动切节**（2026-11-10 定，审查 review-344 第 5 条）：`MCPGuideFields.sections(for:)` 放得下就一节 `fields`；超过 4,500 字
    （留出 6,000 里 JSON 外壳和标题的余量）按**整个第一层参数**切成 `fields`、`fields_2`、`fields_3`……；一个参数连同它的里层不拆开，
    它自己就超过的单独成一节；切完一行不丢、顺序不变。不手工拆：这几节是从参数定义现算的，哪个参数定义一变长，手工拆好的一节就会超。
    现在只有 `generate_media` 切成两节（整份 4,771 字）。

16. **Web motion** (2026-11-17): `set_motion` has its own short card and written topic from its first version
    (`MCPMotionTool`, `MCPGuideMotionTopic`; no pre-migration card). Since 2026-12-05 (user) the card, the guide, the map and
    `set_text`'s `motion_presets` section choose the tool by the words' job instead of "native first, a page as the fallback":
    signature moments get the AI's own page first, ordinary text `set_text` with its own animation, presets and templates are
    the fallback, and every page declares its words as `fields` and is looked at at its `look_times` (`GuidePilotChecks` pins
    the rule and refuses the old wording). The guide explains the isolated page contract, that pages never ask, parameter-only
    rendering of the same clip, jobs, the six page checks and their verbatim errors, suggested look times, project-owned pages
    and portable caches. The card retains `One undo step`, `Never asks`, `wait with get_job` and the guide pointer
    (`needs_confirmation` and `confirm_token` left it on 2026-12-05). Its schema is within 4,500 bytes and the catalog remains
    within 100,000; full wording removed from utility cards is preserved verbatim in their existing written-topic overviews.
    The `official_templates` section describes the three bundled designs without expanding the tool card or schema; discovery
    remains in the single timeline motion library, after native presets and before project-owned pages.
17. **Catalog diet** (2026-11-19): at 99,912 / 100,000 no lane could add a parameter. The cards and parameter descriptions of
    tools no other lane was editing (generate_media, upscale_clip, list_voices, manage_voices, the three encode tools, the
    project tools, the three character tools, record_screen) were shortened, and so was the shared `project` parameter
    (`MCPProjectTools.projectParameter`: "Default: last opened."; the conventions topic explains project ids). Every fact taken
    out is in the tool's written topic; manage_characters gained `per_action` (which action takes which field, from
    `SkyStudioCharacterPlan.action`). No parameter, choice, range or required list changed and no limit was raised: 95,703 /
    100,000 afterwards. The PR description has the table of removed wording and where it went (item 14). A topic that grows
    past 6,000 is answered in parts by itself; manage_characters' whole answer is 5,829.
18. **Music length and video sound** (2026-11-19, MCP-18 / MCP-42): generate_media gained two parameters with one-line notes,
    `exact_length` and `audio_mode` (its three modes are `MCPVocabulary.videoAudioModes`), and two written sections,
    `music_length` and `video_sound`, which the reading tip names after `spending`; `jobs_results` names `duration_source`.
    No limit was raised: the catalog is 95,996 / 100,000 afterwards.
19. **craft_cards** (2026-11-20, SS5 plan 5.6): a new read-only tool, written card + guide from its first version
    (`MCPCraftCardsTool`, `MCPGuideCraftCardsTopic`; no pre-migration card, listed in `pilotToolsWithoutPreviousCard`). The card
    keeps only the three pages, the licence and "the user's words and the editing style win" (two optional parameters, `id` and
    `group`); the topic has `using` (when to read cards, how many, what comes first, never save them) and `availability` (SkyCut Pro since
    2026-12-11, no trial; this Mac's copy, nothing published yet, refusals); the map lists it on the "Whole video" line beside recipes. Card text
    itself is never in the guide (item 2: the guide answers without a licence). No limit was raised.
20. **The paid steps the editing rules point at** (2026-12-02, MCP-41): shared rules 11 and 13 keep only the editing
    judgment and send the AI to `topic=paid` before the first paid call and to add_voiceover's `paid_confirmation` before the
    first cloud voiceover, so the steps they spelled out moved into the guide. `paid` → Prices says how each tool gives its
    price, following the schemas: generate_media and manage_characters (create, headshot) take `quote_only`, so the quote is
    reported before submitting and, only when the user asked for the thing to be made, full access goes on after reporting it
    (a price-only question stops after the price; both quote results' `next_step` say the same); upscale_clip, change_voice, add_voiceover and
    manage_voices (design) price when called, so the returned credits (or the price in `needs_confirmation`) are relayed at
    once, and a question about what one costs is answered without calling it. Only `needs_confirmation` waits for the user;
    `daily_budget_exceeded` stops, no token gets past it and nothing is charged over it. When the user names a setting the
    others stay at the draft; video is drafted (resolution left out) and only the kept shots are remade. A wish that names no
    setting ("best quality", in `paid` and generate_media's `spending`) and voice design (`design`) wait for a yes only where
    SkyCut returns `needs_confirmation` (`SkyStudioJobGate.decide` asks about the draft only in ask_for_approval mode;
    `voiceOneTime` skips it in full access with the standing voice consent). add_voiceover's first answer sends the AI to
    `section=paid_confirmation` (overview and reading tip) and names the voice-building step; `voices` lists the fallback's
    causes (no key, no connection, a server error, a key it does not accept) and that a refused request keeps the voice;
    `paid_confirmation` says the credits in the result are what is reserved now and `get_job` `credits_charged` the final charge
    (a failed speech-model install re-quotes the script, so the batches and charge can change; `resume` with `generate_missing`
    is priced only after its job_id), and the cloud voiceover's start result says so in its `next_step` (pinned in
    `checks/VoiceRecovery/StartChecks.swift` and `TimingChecks.swift`). The 5th identical design asks even with the standing
    consent (`design`). The budget scans tie a token only to set_settings in its own clause after the user's yes, and need a
    negation to govern the split / shrink verb itself (fix round 2). `paid` sends the AI to `get_status models=true
    model=<id>` for the one model it is about to use: the real-client smoke SMK580 saw the whole catalogue at about 50 KB,
    of which Claude Code showed a 2 KB preview. Fix round 3 closed the class: the official film quote result, its
    submit-without-token error and film_contract's submit step carry the same price-only stop, and so does every paid tool's
    money section (generate_media `spending` and `official_film`, manage_characters `spending` and card, upscale_clip
    `spending`, change_voice `cost_and_limits`, manage_voices `design`, add_voiceover `paid_confirmation`); the check covers
    every paid tool and every App source with a `quoted` result. `RecipePaidGuideChecks` pins each
    of these where it lives, and RecipeContractChecks runs the budget scans on these texts too ([AI interface](ai-control-mcp.md)
    section 4, item 32). The check vocabulary now counts the guide's own topic and section names as real names
    (`catalogKnownNames`), since `section=paid_confirmation` is a value the AI passes. No limit was raised: paid's whole answer
    is about 4,000 of 6,000, add_voiceover's first answer and sections stay well under 6,000, and the guide's largest first
    answer is still manage_characters (5,829; 5,948 after fix round 3). Fix round 4 (2026-12-03, Codex CXE4) swept the class the
    reviews kept finding one branch further, texts an AI reads on its own and follows into a paid call nobody asked for or into a
    call SkyCut refuses: the official quote result and the submit-without-token error name every key a film submission needs
    (`quote_only=false`, `quote_token`, `seam_review`, a stable `idempotency_key`; without one it is refused before anything
    else), and every way on after a film job did not go through asks for a new quote, seam review and key, never a call without
    a key (`SkyStudioGenerationRun.newRequest(film:)`); `quote_token` is only for a shot the user asked to be made; `resolution`
    and `quality` say only ask_for_approval mode asks first, and so do the generate_media and upscale_clip cards for
    `needs_confirmation` (full access took "Upgrades need approval" as a safety net and would have started the job); a voice
    design or MiniMax version that did not happen answers a price-only question from `credits_now` / `one_time`, calls again
    only on the user's go-ahead and says that full access with the standing voice consent starts at once
    (`SkyStudioVoiceRetryWords`, [voice library](voice-library.md) section 10, item 5); add_voiceover's `batches_recovery` says
    the one thing a plain resume can pay for, list_voices and the mixed-models note no longer promise a quote before a narration,
    and manage_characters' overview points at `section=spending`. `RecipePaidRetryChecks` checks these as classes over the tool
    list, the guide, film_contract and the App's sources read without comments (`SwiftSourceText`; the quote-result count
    too), and the voice recovery suite runs each voice case and an official film stopped before sending. No limit was raised:
    manage_characters' first answer is 5,987 of 6,000 (the next addition there answers it in parts), the catalog 97,747 of
    100,000, the generate_media card 449 of 450 ([case](../bugfixes/2026-12-03-paid-texts-lead-ai-into-unasked-or-refused-calls.md)).
    Fix round 5 (Codex CXE5) went the other way where it could, deleting what round 4 had added: an official film's refused
    character, price change or not_found keeps main's step (the order may be charged), and its retries no longer claim that
    preparing again needs no saved plan; the too-large-together retry saves the new prepared_render in `save_project production`
    first; upscale_clip's card says it cannot be priced without starting it; add_voiceover's card scopes `resume=recovery_file` to a
    failed narration (a first voice build has no recovery file) and says `topic=add_voiceover first`; list_voices' and
    manage_voices' pitfalls no longer send the AI to narrate with a preset. Both cards stay within 450 (434, 441).
21. **set_view `focus`** (2026-12-11, [open projects](open-projects.md) "Focus"): one boolean parameter (71 characters of
    description) instead of a new tool. The card adds when to use it (only when the user asks to switch to or see a
    project, never to check the AI's own work: pinned in `GuidePilotChecks`) and the guide pointer (328 of 450). The
    set_view topic gains a `focus` section (the answer's fields and every reason) and an example; get_status's topic a
    `front` section (`editing_target`, `frontmost`); the map's Projects line names it. The new result names and reason codes
    are in `CatalogNames.swift`. No limit was raised: the catalog went from 98,081 to 98,420 of 100,000, the instructions
    stay at 1,115 of 1,200.
22. **Code shots** (2026-12-19, [code shots](code-shots.md)): three parameters with one-line descriptions, set_motion's `range`
    ("[from, to]: with clip_id, redraw only these frames") and `ties` ("Alone, with clip_id: tie items to its moments"), both
    ending in their guide section, and add_clips' `follow` ("shot_id.moment: land its hit (else start) on a code shot's
    moment, tied").
    set_motion's topic gained four sections, `moments`, `ties`, `part_render` and `methods`, which its reading tip names ("moments,
    ties, part_render and methods when you use them"): what a page may declare and what the answer and get_timeline say; what
    can be tied, follow's refusals, what doesn't follow and why; a range's reason codes, what its answer's `range` says, the one
    render a movie from before code shots needs first, and when a part render pays; how a GPU page names its methods, the OffscreenCanvas pattern, what a step-down says, and never naming graphics methods in words the
    user sees. add_clips' overview names `follow`, get_timeline's the `moments` and `follows` in its result and its changes section what
    the receipt's `moments` lists (`ties` among them), get_status's `motion_rendering`; the new result names and reason codes are in `CatalogNames.swift`. Room came from set_motion's own
    descriptions: `page`, `fields`, `fonts`, `format` and `restore` were shortened, and three of them now point at the guide
    sections that explain them (`page_contract`, `format`, `results`). No limit was raised: the catalog went from 99,672 to
    99,908 of 100,000 (measured with the commit and again by Codex's review), set_motion's parameters take 2,348 bytes and
    add_clips' 2,538, of 4,500.
23. **The Neural Engine's status and the restart request** (2026-12-19, [the Neural Engine](neural-engine.md),
    [AI interface](ai-control-mcp.md) section 4, item 73): get_status's topic gains a `neural_engine` section (the states,
    `skycut` and `service` apart, the restart, the hint; calls never hang and say "not checked"; when stuck, tell the user
    once and offer the request, never suggest Terminal commands), and set_settings' topic a `neural_engine` section for
    `restart_neural_engine=true` (alone, only while slow, stuck or unknown, answers `waiting_for_user`, never called again;
    only the user's click does anything, and no text promises a restart). Room for the field came from the set_settings card, whose daily-limit clause moved into
    the topic's approval section (`needs_confirmation` and `confirm_token` stay, pinned by `GuidePilotChecks`). No limit was
    raised: the catalog 99,908 → 99,964 of 100,000, the card 253 of 450, set_settings' parameters 1,109 of 4,500 bytes.

## 四、守卫

- `checks/MCP/GuideChecks.swift`（跟着 `scripts/check-mcp.sh` 跑）：清单里第一个、只读不删不联网、不收 `project`、只有它带 `alwaysLoad`、名片 ≤ 450；
  每个工具一个同名主题、目录里每个工具有**自己那一行**（行首「- 名字:」，别处顺带提到不算）、目录 ≤ 5,000、每个主题第一次回的和每一节 ≤ 6,000；
  没迁移的工具的概要就是现在的说明原文、第一层的每个参数有**自己那一行**（按路径认，里层同名的不算）；手造的长主题先回概要 + 有哪些节、按 section 取、
  写错的 section 回第一次的样子；名字的写法不计较、写错的 topic 回目录 + 猜的、只给 section 说清楚；手写的文字只提真有的名字（和剪辑风格卡共用
  `checks/MCP/CatalogNames.swift`，拿写错名字的样本证明它真会红）；回的每一样都只用英文；App 那一头（`AIGuideTools`）照答、参数名核对收
  `topic` / `section`、挡别的名字。末尾打印目录和最大的一次回答各多少字。
- 地图（`GuideChecks`）：每个工具作为一项列在地图上（去掉括号里的说明、按逗号 / 分号 / 斜杠切开认）、第一行列出五个通用主题、≤ 5,000；
  五个通用主题都在、不空、≤ 6,000、名字不和工具撞、按名字找得到、写错了猜得到（`rule` → `rules`）；地图和通用主题里提到的名字都真的存在。
- `checks/MCP/CatalogTextChecks.swift`：总说明 ≤ 1,200、前 512 字点到 open_folder / get_timeline / look / export_video / skycut_guide；
  **全部工具**（方案 PR 6 起）的名片 ≤ 450、每条参数说明 ≤ 120 且带范围的写数字、参数定义 ≤ 4,500 字节、例外名单正好是 edit_clip 和 generate_media；
  全清单 ≤ 100,000（上限和量法只在 `checks/MCP/CatalogBudget.swift`，ProtocolChecks / UsageExampleChecks / ProductionSchemaChecks 都调它）；
  `ProtocolChecks` / `ProviderChecks` / `SoundEffectChecks` / `UpscaleToolChecks`：原来要求写在总说明目录里的（不用工程的文件工具、智能剪、`save_recipe`、
  `add_voiceover`、花积分的那一行、`add_clips sound_effect`）改查地图，要 AI 主动做的（只用 SkyCut、`find_audio`、剪整片先挑剪辑风格）还查总说明。
- 报错指路：`ArgumentCheckChecks`（参数名写错的那句指到 `skycut_guide topic=<工具名>`）、`checks/MCP/router-wiring.sh`（路由 catch 那一处用
  `error.result(guide: call.tool)`，别处不许自己调 `result(guide:)`）。
- `checks/MCP/GuideContentChecks.swift`：自己走一遍真实清单，每个参数的每一样事实（可选的值、范围、条数、长度、类型并集、`anyOf` 的写法、能不能带别的字段）
  都在它自己那一行，走空了算红；例子过参数定义、只挂在工具主题上，`related` 是真主题，不含 Key / 邮箱 / 链接 / Bearer —— 每条都拿手造的坏样本证明真会红。
- `checks/MCP/GuidePilotChecks.swift`（迁移过的工具，第 14、15 条）：按性质该写的固定说法（只读的、收 `confirm_token` 的从参数定义认，
  别的写在检查里；名片、参数说明、参数定义的上限 PR 6 起搬到 CatalogTextChecks、对全部工具）；概要以迁移前的原文开头、
  原文的长度对得上、名片真的改写过；手写的几节不空、只提真有的名字（结果字段名记在 `CatalogNames.swift`）、有例子和相关主题；
  `fields` 几节：真实清单里每个工具切完一行不丢、顺序不变、名字依次、超上限的只许是单独一个参数，再拿手造的大参数定义证明真会切。末尾打印每张迁移过的名片各多少字、哪些工具切了几节。
  没有可搬的原文的名单正好是 add_voiceover、list_voices、manage_voices、change_voice（拿概要真没以原文开头的工具反过来对一遍）。迁移过的工具的名片也和地图、通用主题一起查名字（`GuideChecks` 的 `runGuideWordingChecks`）。
- `ProviderChecks`（generate_media）：名片必含 Sky Studio / credits / get_job / needs_confirmation / confirm_token / daily credit limit / add_clips / upscale_clip，
  前 512 字点到 upscale / upscale_clip / get_job / add_clips；说明书必含 camera_angle / MiniMax H3 / image_to_video / library / generate_subtitles / add_voiceover。
- `checks/MCP/router-wiring.sh`（扫描）：`skycut_guide` 交给 `AIGuideTools`，和 `recipes` 同一行 Policy、三个都是 false。
- Every plan (2026-12-11): `checks/ExportProfile/PlanChecks.swift` sends every tool, skycut_guide included, through the real router
  under every licence, and answers skycut_guide at once while the account is being checked; `checks/sky-studio-wiring/ai-for-everyone.sh`
  pins that skycut_guide takes no account check and `AIGuideTools` never reads the account (`AIAccountStep`, PR #603 review).
  (Until then `GateChecks` pinned `alwaysAnswered` = get_status + skycut_guide and `answeredBeforeLicenseCheck` = skycut_guide, and
  section 5 of `checks/sky-studio-wiring.sh` the early return before `settledLicense`; the rows about them in the tables below are history.)
- `SkyStudioVoiceChecks`（add_voiceover，和 `ProviderChecks` 同一个做法）：名片必含 recordings: add_clips / default gemini:Charon / Returns job_id; wait with get_job /
  relay voice.note / The daily credit limit always applies / resume=recovery_file, never resend lines / 先读说明书那一句，不再有 Rachel、`clone_from`；`speed` 的说明写着
  「0.5 to 2」；地图「Paid」那一行带着它；主题正好是声音方案 4.10 的那几节、`fields` 在最后，说明书必含 gemini:Charon / eleven:Name / en_male_british / voice_plan /
  cross_language / daily_budget_exceeded / recharge_url / confirm_token / recovery_file / generate_missing / eleven-v4 / download_voices=true / sync_voiceover，
  以及（2026-11-13，审查 D6R-01）建声音那一步的 credits「not the narration's price」、同一个版本在建时回的 `already_building`；
  subtitles 一节必含四种 subtitle_timing（provider / aligned / estimated / mixed）、半秒左右要转告、local_step 和「before anything is paid」、eleven-v4、
  estimated_line_indices、字幕是稿子的字（声音 PR 5），batches_recovery 一节说批只在两句之间分、长句先在句末分，`subtitles` 参数指到 subtitle_timing。
- `SkyStudioVoiceChecks`（声音库，声音 PR 6）：`list_voices` / `manage_voices` 的参数名、动作词表就是 App 分派的五样；名片必含（只读免费 / 不改时间线没有撤销 /
  design 花积分回任务号 / 先问 / 删除按模式 / 先读说明书）、说明书必含（分节照声音方案 4.10、设计一节不写价）、地图的 Voices 一行和 Paid 一行。
  2026-11-11 起：`manage_voices` 只有 `action` 必给，`language` 的参数说明写着可选和不给会怎样，`create` 一节写「可选、给了照给的、不给就本机识别、
  `language_detected` / `language_undetected`、带上 language 再调」，有一个例子不带 `language`；同一节问不问按权限模式写（请求批准模式每段录音都先问、
  读别处的文件先问；全部权限有长期授权就不问、没有的第一次问一次），不许再写成「每段录音都先问」。
- `ArgumentCheckChecks`：名片写着 `needs_confirmation` 的工具，带着 `confirm_token` 再调都过参数核对（[案例](../bugfixes/2026-11-10-voiceover-confirm-token-refused.md)）。
- `checks/MCP/CatalogTextChecks.swift`：总说明点到 `skycut_guide`（「目录里有清单的每个工具名」，PR 2 起改查说明书的地图）。

**反向验证（2026-11-10，PR 1）**：每条单独临时弄坏、跑真的守卫、确认变红、再恢复（恢复后工作区和提交逐字节一致）。

| 临时弄坏 | 红了 |
| --- | --- |
| 目录生成时漏掉 `seek` | GuideChecks 2 条：目录里没有 seek；写错 topic 时回的目录里也没有 |
| `topic(named:)` 认不出 `look` | GuideChecks 2 条：look 没有主题；App 那一头答不出 look |
| 关掉分节（太长也整份回） | GuideChecks 5 条：手造的长主题第一次回的不是概要、带了整份、没有 next_step、写错的 section 没退回概要；next_step 的文字也没了 |
| 名片加长到 467 字 | GuideChecks 1 条：名片超过 450 |
| 去掉 `_meta` | GuideChecks 2 条：没有 alwaysLoad；「只有它预先加载」变成一个都没有 |
| 目录开头写进汉字 | GuideChecks 1 条：只用英文 |
| 概要改掉一个词（`get_timeline` → `the timeline`） | GuideChecks 6 条：说明里有 get_timeline 的六个工具，概要不再是原文 |
| 猜名字的函数什么都不回 | GuideChecks 2 条：写错的 topic 没有 did_you_mean；「clip」猜不出带 clip 的 |
| 总说明里去掉 `skycut_guide` | CatalogTextChecks 2 条：没配 / 配了提供方两种样子的目录都缺 skycut_guide |
| Policy 把 `.skycutGuide` 挪到排队的那一行 | router-wiring：`check-mcp.sh --scans-only` 退出非 0，报「must share recipes' Policy row」 |
| `alwaysAnswered` 去掉 `skycut_guide` | 19 条：GateChecks 3 条（集合不对、没 Key、免费版）+ ProNoticeChecks 16 条（续约提醒的各种组合） |

**反向验证（2026-11-10，审查 review-344 之后的修正）**：同样每条单独弄坏、跑真的守卫、恢复后工作区和提交一致。

| 临时弄坏 | 红了 |
| --- | --- |
| fields 只写字符串的可选值（修复前那样） | 6 条：`camera_angle` 的三个档位、`optimized_media_cache_gb`，外加点名的两处 |
| fields 不认类型并集和 anyOf（修复前那样，写成 any） | 8 条：`production`、`seam_review.previous` / `next`、`duration` 的三种写法，外加点名的两处 |
| fields 不写条数的上下限（修复前那样） | 12 条：三个批量工具的 1 到 100 项、`clips` / `ids` / `lines` / `paragraphs` 至少 1 项…… |
| 目录漏掉 `edit_clip` 那一行（批量工具的标题里还提到它） | 1 条：目录里没有 edit_clip 自己那一行（以前按整词找会照样过） |
| fields 漏掉第一层的 `x`（里层还有同名的） | 6 条：edit_clip / set_text / set_shape 各两条（第一层那一行、按路径找那一行） |
| 长主题的 next_step 里写一个不存在的参数名 | 1 条：措辞检查挑出 `clip_end_ms` |
| `answerLimit` 降到 4,900 | 2 条：generate_media、edit_clip 的 fields 一节超长（真实主题的大小检查管用） |
| 跳过例子的核对 | 3 条：坏样本（不存在的参数、选项外的值、挂在非工具主题上）没被挑出来 |
| 跳过 related 的核对 | 1 条：坏样本里的 no_such_topic 没被挑出来 |
| 去掉凭据的匹配 | 4 条：`sk-` Key、邮箱、链接、Bearer 的坏样本都没被挑出来 |
| 只给 section 时悄悄回目录（修复前那样） | 3 条：没有 section_without_topic、没有 next_step |
| 放行说明书挪到等授权之后（修复前那样） | `checks/sky-studio-wiring.sh` 红（放行在第 5 行、等待在第 4 行） |
| `answeredBeforeLicenseCheck` 改成空 | GateChecks 1 条 |

**反向验证（2026-11-10，地图、通用主题、总说明、报错指路）**：

| 临时弄坏 | 红了 |
| --- | --- |
| 总说明换回 `7a9d8c9` 那一版（2,012 字、没有 skycut_guide） | CatalogTextChecks 4 条：两种样子都超过 1,200、前 512 字没点到 skycut_guide |
| 地图里删掉 `seek` | GuideChecks 1 条：地图没把 seek 列成一项 |
| 把 `seek` 挪进 set_view 的括号里（整词还在地图上） | GuideChecks 1 条：括号里顺带提到的不算一项（按整词找会照样过） |
| 通用主题少了 `errors` | GuideChecks 2 条：主题表不对、errors 主题不在 |
| rules 主题里写一个不存在的参数名 | GuideChecks 1 条：措辞检查挑出 `clip_end_ms` |
| 参数名写错的那句去掉说明书指路 | ArgumentCheckChecks 1 条 |
| 路由 catch 换回不带指路的 `error.result` | `checks/MCP/router-wiring.sh` 红（`check-mcp.sh --scans-only` 退出非 0） |
| 被挡住的那句去掉「skycut_guide 照常能用」 | GateChecks 7 条（七种被挡的原因） |
| 地图的 Paid 那一行去掉 `upscale_clip` | GuideChecks 1 条：地图没把 upscale_clip 列成一项 |

**反向验证（2026-11-10，试点 5 个工具）**：

| 临时弄坏 | 红了 |
| --- | --- |
| `edit_clip` 的名片换回迁移前的 737 字 | GuidePilotChecks 4 条：超过 450、没写 One undo step、没写 skycut_guide topic=edit_clip、名片没改写过 |
| generate_media 的名片去掉「The daily credit limit always applies.」 | 2 条：GuidePilotChecks（固定说法）、ProviderChecks（名片必含） |
| generate_media 的主题里去掉 MiniMax H3（概要里的原文同长改成 H9） | ProviderChecks 1 条：说明书必含 |
| `sound_effect.preset` 的说明换回 258 字的老说明 | GuidePilotChecks 1 条：超过 120 |
| set_text 的 `rotation` 去掉「-360 to 360」 | GuidePilotChecks 1 条：带范围的没写数字 |
| set_text 的 `position` 多 60 个选项（参数定义 4,960 字节） | GuidePilotChecks 1 条：超过 4,500 |
| set_text 的迁移前原文删掉最后一句 | GuidePilotChecks 1 条：原文长度 194，应为 249 |
| edit_clip 的 pitfalls 写一个不存在的参数名 | GuidePilotChecks 1 条：措辞检查挑出 `clip_end_ms` |
| edit_clip 的例子写 `end` | GuideContentChecks 1 条：例子用了没有的参数 |
| `fields` 不切节（上限放大 100 倍） | GuidePilotChecks 4 条：generate_media 一节 4,771 字 53 个参数、手造的没切、超上限、大参数没单独成节 |
| `fields` 切节时丢掉后几节的第一行 | GuidePilotChecks 3 条：generate_media 少行、手造的少行且有一节从里层开始、大参数那一节不对 |
| 三个工具文件整份换回迁移前（说明书的文件和检查不动） | GuidePilotChecks 52 条：四张名片超长、五张都没改写、固定说法、超过 120 的、没写范围数字的 |

**反向验证（2026-11-10，分节回答列出每一节讲什么）**：

| 临时弄坏 | 红了 |
| --- | --- |
| 第一次回答不写 `contents` | 4 条：GuideChecks 手造的两个长主题、GuidePilotChecks 的 generate_media 和 edit_clip |
| `next_step` 换回「再按 section 取其中一节：节名、节名……」 | 6 条：手造的两条（只读要用的、提示接在后面）、两个真主题各两条（只读要用的、常见的活只读哪一节） |
| generate_media 去掉「报价再问只读 spending」 | GuidePilotChecks 1 条 |
| spending 一节的 `about` 写成空的 | GuidePilotChecks 3 条：分节回的每一节要有说明、contents 对不上、手写的节要有说明 |
| `fields` 几节不写 `about` | GuidePilotChecks 64 条：59 个工具的 fields 都没说明，外加两个分节回的主题、拆开的那一节没写参数范围 |

## 五、人工回归（发版前在真机上走一遍）

- [ ] Claude Code（2.1.296 以后）连测试版、新会话：不经工具搜索就能调 `skycut_guide`（问它 skycut_guide 说明的第一句；或看 `/mcp` 里 skycut 的工具）。
- [ ] Codex：`ALL_TOOLS` 里找得到 `skycut_guide`；调 `topic=edit_clip` 看得到 `fields`（它自己的 `edit_clip` 条目里参数说明被删光）。
- [ ] Codex：打印 `edit_clip` / `generate_media` 的条目（参数定义超过 5,000 字节，参数说明被删光）之后，调 `skycut_guide topic=edit_clip section=fields`
      读得到每个参数的说明和范围；`section=fields_2` 读得到 generate_media 的后半。
- [ ] 没 Key / 免费版：`skycut_guide` 照答，别的工具（`get_status` 除外）回「Not done」。
