# Sky Studio 账号：Key、`/me`、此刻的授权、照授权拦

> 2026-10-27 引入（[收费方案](../plans/2026-10-27-paid-plans-and-sky-studio-key.md)第 5 刀）。改 `Sources/SrtFlow/SkyStudio/`、`KeychainSecret.swift`、
> 设置里的「Sky Studio」一节、AI 调用的门（`AIToolRouter`）、导出面板上「会带水印」那一行之前必读。接口合同在 **Sky Studio 仓库**（本机 `SkyStudio_APP_Master/cursor-skystudios-app-cinematic`）的
> `docs/agents/skycut-api.md`，以那份为准（2026-10-28 上线，合同从 Sky Studio main 的 5c8d6a0d 起冻结，那边要改先通知）。
> 自助购买的新增字段按该仓库 `plan/active/2026-11-05-skycut-pro-self-service.md` §1 的冻结 v1 及 `pro_source` 补充读取（2026-11-06）：
> 本轮客户端只用 `checks/SkyStudio/Fixtures/me-*-v1.json` 和回环假服务验证，不连接真实服务器，也不据此推断服务端已经上线。
> 第一步（5a，#261）只读授权；第二步（5b，#263）照授权拦：MCP 的门、导出水印、导出面板那一行、告诉 AI。**5b 合进去时先关着**：
> Sky Studio 的接口上线、用户在后台给自己开了正式版之前谁都问不到授权，一打开连用户自己的 AI 剪辑也挡住。**2026-10-28 打开**
> （`SkyCutGates.enforcedByDefault = true`）：接口上线、用户的账号开了正式版、测试版 0.18.49 对着真服务器把第六节走完之后。
> **2026-12-11: AI editing works on every plan** ([plan](../plans/2026-10-27-paid-plans-and-sky-studio-key.md) items 39–45): there is no
> AI gate any more. What the licence still decides is the export watermark and Sky Studio's editing styles and craft cards; the
> rows "AI editing on every plan" and "Settling the licence" below say how, and which AI calls wait for the licence.
> **2026-12-11: one-click Connect** (the section "One-click Connect" below): Settings → Sky Studio → Connect Sky Studio… gets the key
> through the browser; pasting a key stays behind "Paste a key instead".

## 一、规矩

| 决定 | 口径 |
| --- | --- |
| 怎么认人 | 用户在 Sky Studio 网站上建一把 `sk-` Key（右上角头像 → SkyCut；网页上没有叫「设置」的菜单），粘进 SkyCut 的设置。设置里「去 Sky Studio 建 Key」直接打开那个窗口 `https://skystudioai.com/app?skycut=1`（`SkyStudioLinks.keysPage`：没有 Key 的人问不到 `/me`，所以写在 App 里；2026-10-28 和 Sky Studio 定好不改，自检钉着）；**一把 Key 同时管授权和积分**（方案第 7 条）。App 里不做登录；浏览器里一键连接、网站上付款以后再做（2026-10-27 用户定：先做 B 端，后台手动开通）。*Since 2026-12-11 the key usually comes by one-click Connect (section "One-click Connect"); a paste still works* |
| Key 存哪 | 钥匙串一条通用密码：服务名 = bundle id + `.skystudio`（测试版另一条），账号 `api-key`（`SkyStudioKey`）。**身份类的名字，永远不改**（[产品名与代码名](product-name.md)；`checks/product-name.sh` 钉着） |
| 钥匙串怎么读 | `KeychainSecret` 两档：静默档关闭本进程交互，交互档仅供用户操作；存在 / 读 / 存 / 删都走唯一串行 `KeychainSecretExecutor`，不占主线程或 Swift 协作线程。后台和启动只用有 3 秒等待期限的 `keyWithoutPrompt()`，需要授权就提示，不弹系统框；详见下方新构建授权合同与[案例](../bugfixes/2026-11-07-keychain-prompt-blocks-ai-calls.md) |
| 粘进来的话 | 去掉 `Bearer `、引号、首尾空白；要 `sk-` 开头、只有 URL 安全的字符、至少 20 个字。**长度不写死成 46**（那边换了长度这里不该先拒） |
| 存的时候 | 存进钥匙串、马上问一次 `/me`：Sky Studio 回 `invalid_key` 就**不留着这把 Key**；没连上就先留着，之后再问。换一把 Key 时上一把问到的那份作废 |
| 机器号 | 每个请求带 `X-SkyCut-Machine` = SHA-256(硬件 UUID + 盐) 的 64 位小写十六进制（`SkyStudioMachine`）：原始的硬件 UUID 不出本机、不发电脑名（*one exception since 2026-12-11: connect/start, which only the user starts, sends the computer name so Sky Studio names the key after this Mac: section "One-click Connect"*）。Sky Studio 按它「每台 Mac 只给一次体验」。**盐和算法永远不改**（改了每台 Mac 都成了新机器，又能体验一次）；自检钉着一组算好的值 |
| 地址 | `https://skystudioai.com/api/skycut/v1`，**只有 `SkyStudioAPI` 碰它**。自检 / 冒烟用 `SRTFLOW_SKYSTUDIO_API_BASE` 指到本机的假服务器，**只认回环地址**（Key 不会因此发到别处） |
| 请求里的版本 | `X-SkyCut-Version` 只发数字三段 `major.minor.patch`：`SkyStudioAPI.request` 对完整匹配的版本去掉 `-local…` / 预发布 / `+build…` 后缀。**只改传输，不改 `CFBundleShortVersionString`、界面的完整版本或构建来源**；无法完整识别的字符串原样交服务器严格校验，不截取、不伪装成有效版本。缺失 Bundle 键时既有的 `0.0.0` 兜底不变。所有 API 共用这一处，不为 `/models` 特判；旧版本仍由服务器执行最低版本限制。见 [本地构建版本头案例](../bugfixes/2026-11-03-local-version-header.md) |
| 此刻的授权 | 纯函数 `SkyCutLicense.evaluate`：plan、`features`（`watermark` / `recipes`）、`valid_until` 全照服务器的，SkyCut 不写死天数。**没有 Key、没问到过、过了 `valid_until` 都按免费版** (exports carry the watermark, no Sky Studio styles; since 2026-12-11 the licence never decides AI editing and `features.mcp` is not read) ——这是「没有授权」本身的定义 |
| 断网 | 上一次的回答存在 UserDefaults（`SrtFlow.skystudio.me.v1`），照它用到 `valid_until`（服务器定：现在是 72 小时和体验 / 正式到期取早的）。服务器的钟换成本机的：`拿到回答时的本机时间 + (valid_until − server_time)`，本机的钟和服务器差多少都不影响；本机的钟比拿到回答时还早 5 分钟以上（往回拨了）就不作数。**换算只给要和本机的「现在」比的时间**（`valid_until`、体验的起止）：「拿到回答 − server_time」里还有请求在路上的几秒，只拿来显示的「正式版到哪天」照服务器给的那一刻，不换算；「体验还剩几天」不满一天算一天，但不超过体验本身的天数（`trial_ends_at − trial_started_at`）。2026-10-28 真服务器上回答晚到 4–5 秒，刚开始的体验显示成 8 天、开通到 12-31 显示成 1 月 1 日（[案例](../bugfixes/2026-10-28-trial-and-pro-dates-shown-a-day-late.md)） |
| 什么时候问 | 纯规则 `SkyStudioRefresh`：启动时、回到 SkyCut 时，按 `SkyCutLicense.evaluate` 算出的此刻授权，**不是正式版时距上次问到至少 1 分钟就问，正式版照旧 30 分钟**；账号层只传触发场景和存的回答，不另判套餐。每小时看一眼，距上次问到至少 6 小时才问；没问到过 / 过期了马上问；没问成至少隔 5 分钟再试，优先于以上规则。设置里「再查一次」随时问 |
| Key 作废了 | 后台问到 `invalid_key`：清掉存的回答（这把 Key 的授权不再作数，不等到 `valid_until`），设置里说 Sky Studio 不认、请粘一把新的 |
| 版本太老 | `upgrade_required`：设置里照服务器的话说，带下载链接（`download_url`）；存的回答照旧用到 `valid_until` |
| 体验给不了 | `/me` 回 `plan: free` + `trial_unavailable: machine_used`. Since 2026-12-11 (no trial) nothing shows it; it is still decoded (`SkyCutLicense.trialUnavailable`). Until then Settings said this Mac had already had a SkyCut trial |
| 开通正式版 | 免费 / 体验且**没有台数拒绝**时，设置、导出面板、AI 被挡时的话都优先给 `/me.skycut.upgrade_url`：非空并通过既有 `SkyStudioLinks.webURL` 校验才用，**不拼接、不硬编码购买页**。缺失 / null / 空串 / 不可用网址时照旧给 support@skystudioai.com（`SkyStudioLinks.supportEmail`），界面保留可选中邮箱和「复制邮箱」，不做 mailto。购买目标由此刻授权的 `proActivationURL` 共用；已是正式版但 features 被单独关闭时，不因此叫用户再买 Pro；无 Key / 回答已过期时不用旧购买链接 |
| 台数满了 | 有效回答的 `plan_reason == machine_limit_reached` 优先于购买入口：设置、导出面板、AI 拒绝、`get_status.next_step` 和水印说明都明确「账号已经在 N 台 Mac 上使用，这台 Mac 现在是免费版」，N 只取 `machines.limit`，不取 used、不写死 2；缺 limit 时只说达到台数上限。管理链接只用 `manage_machines_url`；缺失 / null / 空串 / 不安全网址就给客服邮箱。**即使 upgrade_url 非空也不给购买按钮或叫用户再买**（`proActivationURL` 返回 nil）。界面用自己的英语 / 简体中文 / 西班牙语文案；未知 plan_reason 的非空 plan_message 原样显示，不从文字里取链接。原因、台数和管理地址只是说明，不能改 plan / features / valid_until；无 Key、缓存过期或钟往回拨时，连这些提示一起丢弃 |
| Pro 快到期 | 有效回答且当前 Mac 为 Pro、没有台数拒绝：只有 **auto_renews 明确为 false**、`0 < stored.local(paid_until) − now ≤ 7 × 86,400 秒` 才提醒「Pro 还有 N 天到期，不会自动续费」，不足一天算一天。七天整提醒，七天多一毫秒不提醒，刚好到期 / 已过期不提醒；**不按 paid_until 自行降级**。缺失 / null 的 auto_renews 不猜成 false。`pro_source == manual` 始终改为「续约请联系 support@skystudioai.com」，即使 upgrade_url 有值也不用；其余来源（含未知 / 缺失）用经校验的 upgrade_url，没有就给邮箱。设置和导出共用 `SkyCutProNotice` / `SkyStudioProNoticeRow`，邮箱可选中、可复制 |
| 续费扣款失败的宽限 | 同一份有效 Pro 回答里 `grace_until` 非空时优先于快到期提醒，说明「续费扣款没成功，Pro 保留到某天，请更新付款方式」；不依赖 auto_renews 是否为 true，paid_until 已过去也不撤销服务器给的 Pro。入口只写「更新付款方式」，使用经校验的 upgrade_url（购买页负责只显示原订阅的付款方式更新），没有就给可选中 / 可复制的邮箱，**不建议重新购买订阅**。客户端不创造宽限、不把 grace_until 写进 paid_until、不延长 valid_until。台数满了不叠加两种提醒；无 Key / 缓存过期 / 钟回拨后提醒随授权说明一起丢弃 |
| 提醒里的时间 | 「还有几天」先用现有 `stored.local` 把 paid_until 换成本机钟，再与本机 now 比；只显示日历日期的 paid_until / grace_until 保留服务器时刻，让现有日期格式按本机时区 / 界面语言显示，**不能把请求在路上的几秒挪过午夜**（同「断网」一行）。七天是提醒窗口，不是授权或宽限规则 |
| AI 的续约状态 | `get_status.skycut_plan.pro_notice` 可选对象：`state=expiring` 带 days_left，或 `state=payment_grace` 带 until（沿用 pro_until 的 ISO 日期）；两者都带英文 message / next_step，和界面同一份提醒及入口。普通 Pro 没有其他 next_step 时也将提醒动作放进外层 next_step。台数拒绝保留管理 Mac 的下一步；未知续费状态 / 老回答没有此对象。`export_watermark` is unchanged by it (`ai_tools` is gone since 2026-12-11) |
| 服务器的网址 | 只认 https（本机的假服务器给的 http://127.0.0.1 也认），读不成就当没有（`SkyStudioLinks.webURL`） |
| 读回答 | 读得宽：认不出的字段不管、少了可选的不算错、日期带不带毫秒都认（Foundation 自带的 `.iso8601` 不认毫秒，JS 的 `toISOString()` 带毫秒）；少了必须的（`features`、`valid_until`）就不算回答 |
| 自助购买说明字段 | `account_plan`、`pro_source`（subscription / one_time / manual / null）、`upgrade_url`、`manage_machines_url`、`plan_reason`、`plan_message`、`auto_renews`、`grace_until`、`machines` 全部可选，Mac 信息里的 limit / used / window_days / current_allowed 也可缺。随现有 `SkyStudioStoredAnswer` 一起缓存；未知套餐 / 来源 / 原因原样保留。**不能用 account_plan、paid_until、grace_until 或台数说明自行开启功能**，仍只听 plan / features / valid_until；grace_until 保留服务器时刻，比较时沿用 `stored.local` 换算，不另造钟差规则 |
| 报错的话 | 服务器的 `message`（英文、写给人看）原样显示；没连上、回的不像话这两种是 SkyCut 自己的话，经 `L10n` 按界面语言 |
| **照授权拦默认打开** | Since 2026-12-11 this is only the **watermark** rule (there is no AI gate). `SkyCutGates.enforcedByDefault = true`（2026-10-28 起，`checks/SkyStudio/GateChecks.swift` 钉着）。合进来时先关着：接口上线、用户给自己开了正式版之前谁都问不到授权，开早了用户自己的 AI 剪辑也被挡住。测试开关 `skystudio.testGates` 只能打开、**不能用它关掉**（不然一条 `defaults write` 就绕过去了），默认开着之后它不起作用，留着给哪天又得先关上时用 |
| AI editing on every plan (2026-12-11) | **No AI tool is ever refused for the plan, the key or the licence**: no key, not checked, expired, the Mac limit, the free plan, a trial, Pro all run every MCP tool (plan items 39–45). There is no gate in `AIToolRouter` or in the helper, and SkyCut does not read `/me`'s `features.mcp` (older builds read it, and Sky Studio turns it on for the free plan): the stored answer keeps it as sent, `true` when missing, so an older SkyCut of the same identity can still read that answer offline. `get_status` reports `skycut_plan`: plan, source, `export_watermark`, the trial days an account may still hold, Pro until, a problem, a renewal. `next_step` only when the user has something to fix (keychain permission, a refused key, an old SkyCut, no answer from Sky Studio in force, the Mac limit) or a Pro renewal; on a plain free plan or a trial, how to get Pro is in `pro`, to mention only when the user asks (as a `next_step` the AI would pitch Pro at every session start). Sky Studio's editing styles and craft cards still need `features.recipes` (SkyCut Pro) and say so; Sky Studio-only work (generation, upscales, Sky Studio's voices, the voice library, change voice) asks for the key when used. The sentences are in the pure `SkyCutGates` (English; details written in the interface's language never reach the AI) |
| The account check (PR #603 review round 3) | **No AI call waits for the account** (the waits of review rounds 1–2 were deleted, not guarded; the user approved it on 2026-12-11). Right after the argument check the router makes one synchronous check from memory (`AIAccountStep.check`, reading `SkyStudioAccount.aiReadiness`), only for the calls whose code reads the key, `/me` or Sky Studio first. Its states: **checking** while the launch's first look runs (`start()`: the keychain, then `/me` when due), while an ask, Allow or a key change is in flight, or when an answer that ran out is being asked again (`refreshIfDue(.beforeUse)` started in the background, never waited for): the call answers at once, before any line, claim, round, window or quote, with `{"code": "account_checking", "retry_after": 2, …}` (`AIToolError(details:)`); it did nothing, so the AI's retry is a new call (no token, no schema change). **Failed**: a key, no answer in force, and either the last ask failed under 5 minutes ago (SkyStudioRefresh's backoff; then one new ask) or the keychain wants the user (needs Allow, or refused: never asked again by AI calls): the real reason, as `skycut_plan.next_step` says it (`SkyCutGates.accountFailure`). An answer already run out when it arrives (its `valid_until` not after the server's own time) is such a failure too (review round 4): the backoff and a reason (`.unreachable`, worded in Settings), the answer in force kept, so AI calls are never asked to call again for ever. **Ready**: no key (a paid tool answers its own missing-key error; nothing reaches the network), or a key with an answer in force, offline too until `valid_until`. The class (swept 2026-12-11; `AIAccountStep.need` lists every tool, no default): generate_media, upscale_clip, change_voice (paid), craft_cards, list_voices / manage_voices, list_characters / get_character / manage_characters, save_recipe, set_settings when it really changes the permission mode (the voice consent; the current mode sent again, alone or with local settings, takes no check), add_voiceover with a Sky Studio voice or a recovery (a voice download and a Kokoro voice by name take no check). Decided by the real branch, still without waiting: export_video (the next row), recipes (the list from this Mac while checking; reading a Sky Studio style answers account_checking), get_job (only for a Character receipt, after reading it and before restore compares the accounts). get_status and get_settings answer from memory: one plan JSON (`planJSONForAI`) that says only `checking: true` and `retry_after` while the account is being checked, `api_key_configured` null then, `models: true` flagged the same way; every other field as usual. Edits, reads and skycut_guide never touch the account ([case](../bugfixes/2026-11-10-guide-waits-for-license.md)). Only a started account is ever checking (the App starts it in the same main-actor step as the AI bridge, `SrtFlowApp.startServices`); a check that calls tools without starting it gets the account as it is in memory. Stop, the lines and the 10 s rule are main's (`AIRound`, `AISession`, `AIToolRouter`). `checks/sky-studio-wiring/ai-for-everyone.sh` pins the place, the class and that nothing on the router's path awaits the account |
| export_video and the account | When its project's line reaches it, export_video takes the real snapshot once, without claiming (`AIProjectSessions.target(claims: false)`, `AIExportTools.snapshot`): a sound-only export goes on whatever the account; a video while the account is being checked answers account_checking before the claim (failed: its reason). The export uses that very snapshot. When the encode really starts (`AIWorkQueue.submit(.export)`; export_video and quick_review alike), the job takes one licence result (`SkyStudioAccount.licenceMoment()`: the licence evaluated once at one moment, the readiness from it and the watermark it decides; review round 4) and uses it for the whole job: the readiness, the exporter's `WatermarkPolicy.mark` (handed in as `licensedWatermark`) and the job's note. An answer that runs out a moment later changes nothing for that job. An account being checked at that moment: the reserved name is freed for the next export, the job ends `failed` with the same `code` / `retry_after`, no file is written and existing files keep their bytes (when the encode queue was free, the call itself answers that way). The export panel decides from the licence of its moment, as before |
| 导出水印 | 带不带听服务器的 `watermark`：`SkyStudioAccount.exportsWithWatermark`，导出器、导出面板那一行、`export_video` 都问它（[导出水印](export-watermark.md)）。要带却读不出 logo 就不导 |
| 导出面板那一行 | 会带水印时底栏说明水印：台数满了给「管理 Mac」，否则给可用的「购买 SkyCut Pro」链接；各自的目标地址不可用就给邮箱 +「复制邮箱」。和设置共用 `SkyStudioContactRow`，英文 / 简体中文 / 西班牙语都走本地化。Pro 的续约提醒另用共享 `SkyStudioProNoticeRow`，没有水印时仍显示；只出声音时隐藏水印说明，续约提醒仍显示。**不拦导出**（方案第 19 条）。只订阅 `SkyStudioAccount` |
| 告诉 AI 带了水印 | The watermark is decided when the export starts (the exporter asks the licence then) and kept for its job (`WatermarkDecision`, PR #603 review): `export_video` says it in its answer (a queued one says it is decided when it starts), `get_job` while it runs and when it is done says what the file got, never a reason worked out again from a later licence. The note (`SkyCutGates.watermarkNote(license:problem:)`, from the licence and problem of that moment): with something for the user to fix first (a refused key, an old SkyCut, the keychain, no answer in force, the Mac limit) the action `skycut_plan.next_step` gives; else Pro exports without it and how to get Pro (a purchase address, or the email). AI 用 `look` 看成片会看到它，要能跟用户说清楚 |

### 新构建的钥匙串授权（2026-11-07）

固定自签名证书没有 Team ID，512 格式钥匙串的分区名单仍按 cdhash 记。每个新构建首次
读取可能需要授权，这一点继续保留。只用 `kSecUseAuthenticationUIFail` 会漏掉分区密码框；
探针已证明进程交互关闭可以拦住，详见[钥匙串阻塞案例](../bugfixes/2026-11-07-keychain-prompt-blocks-ai-calls.md)。
Since 2026-11-26 builds carry the Team ID 26TVX3S9FR ([code signing](code-signing-and-permissions.md)): after one more
Allow… / Always Allow on the first Developer ID build, the partition list should hold `teamid:26TVX3S9FR` and later builds
should not ask (to be confirmed on the second install). The silent reads, the banner and the per-build prompt stay as
they are: they cost nothing when the keychain does not ask.

- `KeychainSecret` 的原生调用只在 `KeychainSecretExecutor` 的串行 `OperationQueue` 上执行。
  静默读先保存 / 关闭交互，原生调用返回后恢复。交互读和所有写入 / 删除使用同一个执行器，
  不能在超时的一侧恢复进程开关，也不能换成 `Task.detached` 承接阻塞调用。
- `KeychainSecretCache` 的静默调用最多等 3 秒；已有原生读取时，其他调用立即回、不排在后面。
  超时只结束等待，不保证能中断系统调用；迟到读到 Key 仍缓存。存换删增加 generation，
  迟到旧结果不得覆盖新 Key 或复活已删除的 Key。交互读等待期间 actor 继续服务静默调用。
- **慢不是要授权**（2026-11-11）：要授权时静默读零点几秒就被拒（`errSecAuthFailed` 等），期限到了还没回答只说明钥匙串忙。
  期限到了、或那次读还没过期限就有人问，回 `.slow`：AI 收到 `keychainSlow`（「过几秒同样的调用再来一次」、不叫用户点 Allow…），
  不挂「允许…」的提示；后台 / 启动等 5 秒再静默读一次。回过一次「慢」之后那次读还没回来又有人问，回需要授权，
  这时才提示用户点「允许…」。用户点「允许…」时静默读慢也照样进交互档。[案例](../bugfixes/2026-11-11-keychain-slow-read-told-to-click-allow.md)。
- 启动先静默试一次，即使 `/me` 还没到刷新时间。后台刷新和设置的“再查一次”同样不弹框。
  需要授权时，设置保留“允许…”，全 App 非模态 notice 提示更新后需要允许一次读取 Key，
  并带同一个授权按钮。复用主窗口和所有工程窗口的 notice 挂点，不抢焦点、不弹模态框。
- 只有真正显示后，才按 cdhash 写入 `SrtFlow.skystudio.keychainNoticeBuilds.v1`。每构建最多
  自动提示一次，可关闭；没有窗口时不消费机会，关闭后设置入口仍可用。录屏结果提示同时保留。
- 用户点“允许…”才进入账号交互档。设置、notice 和手动 upscale 的提示都说明：在 macOS
  框里输入 **Mac 登录密码**并选**始终允许**；只选“允许”下次启动还会再问。所有 App 语言
  都有文案。手动发起的付费任务仍可使用交互档，AI 付费任务只用静默档。
- AI 需要授权时直接回可执行的下一步：请用户点提示条的“允许…”，或设置 → Sky Studio →
  “允许…”，再选“始终允许”。`get_status.skycut_plan.keychain_permission=required` 及
  `next_step` 在缓存的 Pro 套餐仍有效时也出现；不改变套餐 / 水印，台数限制说明继续保留。
- 探针用假数据和一次性证书，不碰用户 Key 或发布签名身份。**杀掉进程不会关闭已经弹出的
  SecurityAgent 框**，临时钥匙串密码也不是用户的 Mac 登录密码。用户已禁止继续运行会弹框
  的探针 / 测试；自动检查仅用注入读取器，真钥匙串自检全程关闭交互。实际新构建验收由用户操作。

### Sky Studio's editing styles on this Mac (2026-11-19, SS-5)

Sky Studio publishes editing styles for SkyCut (the recipes tool's side is [AI control](ai-control-mcp.md) section 4, item 32).
The contract is in the Sky Studio repo's `docs/agents/skycut-api.md` ("Editing styles and craft cards", as of c9a7ce5d): `GET /content` is the current
release's manifest (titles, versions, checksums, no text; any valid key); `GET /content/styles/{id}?version=` is one style
(needs `features.recipes`, else `403 not_entitled`). Only ids `[a-z0-9][a-z0-9-]{0,59}` and versions of digits with up to two dots ever go
into an address (`SkyStudioContentRules`).

| Rule | How |
| --- | --- |
| Who may read | `SkyCutLicense.recipes` = the server's `features.recipes` (missing = false; no key, not checked or expired = false). The AI path asks `SkyStudioAccount.styleRefusal` (text in `SkyCutGates.styleRefusal`); `SkyStudioStyleLibrary.read` checks the licence again before serving a copy and after a fetch (a licence that ended meanwhile keeps nothing). `valid_until` never passes the trial's or Pro's end, so copies stop being served then, offline too. Free keys still see the titles (locked); that leak is accepted. |
| Copies | `~/Library/Application Support/SrtFlow/SkyStudioContent/` (identity-class SrtFlow name; shared by the release and the beta like `Recipes/`; any other app, smoke apps included, keeps its own under `Application Support/<bundle id>/`: `AppDataFolder`, [case](../bugfixes/2026-12-03-test-apps-used-the-users-data.md)): `manifest.json` (the answer as sent, its ETag, when fetched or last confirmed) and `styles/<id>@<version>.json` (one version of one style with its own fields, when fetched). **A copy is found only by id + version (+ checksum when the caller knows it), and its contents must name that id and version**: two versions may share a text, so a checksum never names a version (Codex review CXS1 #5: the first layout kept answers by checksum and served 1.0 for 1.1). Writes are atomic; a copy whose text no longer matches its checksum is ignored. Never in a project, a log or the app bundle. |
| Deleting | `SkyStudioAccount.replaceStored` calls `licenceChanged`: an answer without `recipes`, or none (a new or rejected key), deletes every text and keeps the manifest for the locked list; removing the key deletes everything. |
| When to ask | The manifest is asked again when 10 minutes old, with `If-None-Match` (usually a 304). A failed ask uses this Mac's copy (dated) and does not ask again for a minute; with nothing here the list is unreachable, or, after `503 content_unavailable` (nothing published yet), simply empty. No key: no Sky Studio styles. A style is read from this Mac's copy when it holds exactly that id and version (and the checksum the list or the film's record names), else fetched by `?version=`, its checksum checked against its text and the expected one; the answer always reports the version served. The key is read silently (`SkyStudioJobKey.key(.silent)`): never a keychain prompt. |
| No system URL cache | Content requests use `SkyStudioAPI.uncachedSession` (ephemeral, no URL cache): a URL cache would keep a copy SkyCut cannot delete and would serve an `immutable` answer without asking whether the key may still read it. |
| Sky Studio checks too | Sky Studio sends a text only to a Mac registered within the account's limit, and every answer (a pinned version's too) is `private, no-cache` with the licence checked before a 304. So while online a copy is confirmed with its ETag on every read, and served without asking only when Sky Studio cannot be reached (offline, a 5xx); a refusal is never answered with the copy. `403 not_entitled` is said in plain words by `plan_reason`: `machine_not_registered` (Check Again registers this Mac), `machine_limit_reached` (remove a Mac, its link or the support email), otherwise the plan (`SkyStudioStyleLibrary.notEntitledWords`). On day one only `film-trailer` may be published: an empty or missing cards part reads fine. |
| `min_skycut_version` | When this SkyCut is older, the read answer carries a `note` (a call the style suggests may fail; update SkyCut). A hint, not a gate. |
| `expects_music` | Read from a manifest entry when it is a JSON boolean (2026-11-20; Sky Studio does not publish it yet): whether a film cut in that style with no music is inspect_video's suspect. Until then SkyCut's list by id decides ([finished-video inspection](finished-video-inspection.md), "No music where the style expects it"). |
| Craft cards (2026-11-20, SS5 plan 5.6) | The same manifest's `cards` part (`SkyStudioCardCatalog`: the entry page, each group's catalogue, each card, versions and checksums) and the card routes: `GET /content/cards` (entry page), `?group=<key>` (catalogue), `/content/cards/{id}` (card; three digits), each asked with `?version=` from the list. Same licence (`features.recipes`, `SkyStudioAccount.cardRefusal`), same read flow as a style (`SkyStudioStyleLibrary.readText`: ETag, copy only when unreachable, refusal never answered with the copy), copies at `cards/<kind>/<id>@<version>.json` (kind entry / group / card) deleted with the texts. A page's identity is checked on every answer and hit (the entry page carries no `id` / `group`, a catalogue no `id`). Nothing published (503, or a list without cards: day one publishes only `film-trailer`, and the server then answers a card route with 404) and unknown pages are said without asking for a page (`SkyStudioCardWords`). |

### One-click Connect (2026-12-11, CONNECT0)

The user's one click instead of making and pasting a key (paid-plans plan item 45). The contract is in the Sky Studio repo's
`docs/agents/skycut-api.md` «Connect» (from the plan `impl-briefs` CONNECT0, Revision 2 §2): `POST connect/start`, `connect/poll`
(no key), `connect/cancel` (no key, or the candidate's own Bearer whenever SkyCut holds one, so Sky Studio can tell its real state
after its daily purge; never the daily key), `connect/confirm` (the candidate key) and `key/revoke` (the committed key).

| Rule | How |
| --- | --- |
| Who starts it | Only the user's click on **Connect Sky Studio…** in Settings → Sky Studio (and Connect again after a refused key). No AI tool, no background path, no launch: the guide tells the AI so (`rules`, "Plan"). Opening the browser is the only thing that comes forward, because the user clicked |
| The attempt | One at a time, numbered: a verifier (32 random bytes, base64url) and its S256 challenge; start; the browser opens **exactly** `<the API's origin>/app/skycut/connect#<request_id>` (`SkyStudioConnectFlow.verificationURL`: another id, scheme, host, port, path, user info or `javascript:` is never opened; a loopback address only with a loopback API); poll every 2 s. A superseded attempt's late key is never kept, only cancelled with its verifier |
| The code | 6 digits from start, shown **only in SkyCut** (`482 913`) and typed on the Allow page; Allow and Deny both need it (5 wrong per link, 20 per account per hour: Sky Studio). The page never shows it |
| The wait | Lives in the Settings runner; the account itself is never `checking` for it. AI calls see a Connect or a Disconnect in progress, or a step of the resolver (a request, a promote, a delete), as unsettled: `aiReadiness` answers `checking` (account_checking, retry_after 2; nothing waits, #603 round 5); a candidate waiting for Allow… as the keychain reason. Any interactive keychain call — Allow…, the resolver's write or promote after Allow…, Disconnect's key read, the install proof at start, a paste's save — is counted in `KeychainDialogs` while it runs, and while it does `aiReadiness` answers the keychain reason before anything else, also over `checking` from work it blocks (a /me queued behind it); get_status and get_settings report the same reason (Codex on PR #604, round 1 finding 7, round 2 finding 8 and note 2). slow_down adds 2 s (at most 10); after 3 polls without an answer Settings says there is no connection and keeps trying, up to the server's latest deadline (+ one pickup grace of at most 2 minutes when no Allow extension was seen), then a cancel |
| No redirects | Every Connect request refuses redirects (`SkyStudioConnectRedirects`): a 3xx comes back as itself, never followed, so the verifier and the key never go to another address. Connect's requests use `SkyStudioAPI.uncachedSession` (no URL cache) |
| The candidate | `approved` gives a **candidate** key that authenticates nothing until confirmed. From then on it belongs to one resolver loop (`SkyStudioConnectResolver`), which writes it into its own keychain item `<bundle id>.skystudio` / `connect-candidate` (JSON: key, request id, verifier, attempt, machine hash, confirm_by, `daily_before`: what the daily key held when the attempt began — its SHA-256 or `none` — read at Connect after it finished an older Disconnect's refused delete (below), interactively only from that click), silently and only where no item is (a leftover is never overwritten); `.needsPermission` shows **Allow…** (the candidate waits in memory until confirm_by), a refusal cancels. What the user asks of it lives in `SkyStudioConnectIntents`, never in the item. The daily `api-key` is untouched until the confirm: the old connection keeps working |
| Confirm and promote | `connect/confirm` (Bearer = the candidate, the version gate applies). Every reply is read by `SkyStudioConnectMatrix`: only the exact (status, code / fields) pairs of Sky Studio #293 are definite — 200 `{confirmed: true, revoked: n}` or `{confirmed: true, repeat: true}`, 410 `connect_revoked` / `connect_expired` / `connect_cancelled`, 403 `connect_denied` / `connect_locked`, 409 `too_many_keys`, 404 `not_found`, 426 — and anything else (no reply, another 2xx, a 3xx whatever its body says, a code with the wrong status, fields that disagree, any 5xx) is no answer: asked again (2, 4, 8 … 60 s; `retry_later` / `rate_limited` after their `retry_after`) while SkyCut runs; "Finishing the connection…", and after 3 failed tries or past confirm_by "Not sure yet…" (grey; the old connection still works) (Codex on PR #604, round 1 finding 4, round 2 finding 5). Confirmed (now or `repeat`, however late) → the account's **promote**, one keychain job: allowed only while the daily item still holds the candidate's `daily_before` (or already holds this very key: its own earlier promote, promoted again, never stale and never revoked), the key into `api-key` with origin `connect`, the candidate deleted while it holds what the resolver wrote or read, the generation advanced in that job; then every cached answer dropped, `/me` asked. Otherwise stale: a paste or Disconnect since the attempt began always wins — the candidate's key revoked and the candidate dropped. A promote the keychain refuses keeps the candidate (it holds the confirmed key) for the next launch or **Allow…** |
| A definite no | `connect_revoked` (and a cancel's `status: revoked`): the candidate deleted and the daily key's generation ended ("This connection ended…"); `connect_expired` / `cancelled` / `denied` / `locked`, `too_many_keys`, 404 `not_found`: the candidate deleted, the old connection untouched, the matching line. A cancel is definite only by its 200's pairs (`cancelled: true` with `cancelled` / `expired`; `cancelled: false` with `confirmed`, `revoked`, `cancelled`, `denied`, `failed`) or a 404 `not_found`; a revoke only by 200 `revoked: true` (`already: true` allowed), 409 `not_connect_key` or 401 `invalid_key`. A poll's unknown reply keeps polling (nothing is committed before a confirm) |
| A newer SkyCut needed (426 on confirm) | Never a delete on its own: an earlier confirm may have committed with its answer lost, the old key revoked (Codex on Sky Studio #293, finding 1). Cancel is recorded and asked in the same step (exempt from the version gate), and its answer decides: cancelled or ended → the candidate deleted, the old key kept, the update line; `status: confirmed` → promoted; no answer → the candidate kept and asked again (Not sure yet), the update line meanwhile |
| Asked again later | One rule for a candidate left over, at each launch (`SkyStudioConnect.resolveAfterLaunch`, after the account's first look), each time Settings → Sky Studio opens, at Connect (which promotes one that turns out confirmed instead of starting over) and at Disconnect: its one resolver loop. Those entry points only record what the user asked, wake the loop or wait for the result of its next step (a step that begins after the call: never a second loop, never a second request at once, Codex on PR #604 round 2, finding 4); a resolved attempt is recorded done and leaves the loop before anything else. Silent reads only; while its item can't be read (needs permission: **Allow…**; or unavailable) nothing new starts — its key may be the only working one (round 1, finding 1) — and Settings says Not sure yet. A step that needs Allow… (storing the candidate, the promote) keeps its row on screen until the user clicks, also when Connect found it (round 2, finding 6). A resolved attempt's leftover is garbage: one the keychain would not delete silently is deleted from the Connect click (the keychain may ask); refused there too, "macOS did not let SkyCut remove an old key from this Mac…" and nothing starts — the next click asks again, and a paste keeps working (round 3, finding 5) |
| What the user asked, in one order | `SkyStudioConnectIntents` (UserDefaults `SrtFlow.skystudio.connectIntents.v1`; attempt ids, words and numbers, never a key or a verifier): an attempt's start (`began`), Cancel while finishing (`cancel`), Disconnect (`disconnect`, at the click, before anything acts) or a paste (`disconnect` once the keychain stored it: a paste refused, cancelled or invalid records nothing — round 3, finding 1) — both for the pending attempt and for whatever candidate is left, read, unread, in flight or unreadable — and the attempt resolved (`done`), each numbered in one monotonic sequence. The latest record wins (never a precedence between kinds); a record for whatever is left applies only to attempts begun before it; `done` is sticky: a leftover item of a resolved attempt is deleted, never confirmed again (Codex on PR #604, round 1 finding 2, round 2 findings 1 and 2). Records go with the item; an empty item clears them all |
| Cancel while finishing | Cancel recorded, then the loop asks `connect/cancel` (a confirm already on its way is read with the latest intent): cancelled → deleted; `status: confirmed` (too late) → promoted and Connected shows; no answer → "Not sure yet…", resolved later the same way |
| Account work in flight | A promote or Disconnect's delete waits (in the resolver or Disconnect, at most a minute) for the launch's look, an ask, Allow or a key change to end (`isBusy`), so a read on its way never brings an old key back; the account itself never waits |
| Content-checked keychain jobs | Every write and delete of the daily item and the candidate item names the content it expects (`KeychainSecret.Content`: the SHA-256 of the stored secret, or absent) and is checked, done and the key generation (`SkyStudioKey.generation`) advanced in the same executor job, so nothing can change the item, and no main-actor step can sit, between the check and the act (Codex on PR #604 round 2, findings 1, 3 and 4). Only the user's paste writes over whatever is stored. A mismatch is `.stale` with the item untouched. A delete can also name the generation it was read at (the dead-key retry: refused after any write since, the very same key re-pasted too), and a paste's own step (dropping the dead-key mark) runs in its job before the generation moves (round 3, finding 3). `/me` answers and the voice grant's late result are applied only if the generation is unchanged. The install proof's replace names the record it read |
| The install proof | 32 random bytes in `<bundle id>.skystudio` / `connect-install` (JSON: proof, uid, bundle id, created_at; never synchronised), made only when absent (`SecItemAdd`, a duplicate reads back the winner), sent only in start: Sky Studio keeps its SHA-256 so a confirm replaces only this install's older Connect key. Read silently first; only the user's click may let the keychain ask; a slow read says try again (no new proof); damaged or another user's / app's → replaced. It stays through Disconnect. SkyCut Beta, another macOS user or another Mac has its own |
| The key's origin | Written into the key's own keychain item (`kSecAttrGeneric` = `{"origin":"connect","v":1}` / `{"origin":"paste","v":1}`) in the same call as the key; no attribute = a legacy key from a build before Connect; an unknown origin is a paste. Read from the attributes only (no secret, no dialog: `KeychainSecret.storedOrigin`). Even a Connect key pasted again is a paste |
| Silent writes and deletes | `KeychainSecret.save` / `promote` / `add` / `remove` answer what happened (`.needsPermission`, `.stale`, `.failed(status)`), never a silent early return. `.silent` switches the process's keychain interaction off for each native call and back after it, like the silent read — deletes too (a background candidate delete, the launch's dead-key retry, a promote's candidate delete: round 1, finding 6); only the user's clicks go interactive. Every native call goes through `KeychainNative` (one boundary; the real keychain private to it): an in-process check locks it as its first statement, and from then on the real keychain can't be selected at all, an explicit stand-in or not (`checks/keychain-unreachable-from-checks.sh`, which also reads every check's real compile list). check-e2e's App is a separate scratch process: under its scratch bundle id it does one silent launch query of its own scratch service (no dialog, never the installed SkyCut's service). A process without a bundle identifier is never handed the real keychain (`KeychainNative.layer`): its services would fall back to the installed SkyCut's names, so the bare SwiftPM App that `check-preview-perf.sh` and `check-playback-start.sh` start simply has no key; `check-keychain.sh` (by hand) embeds its own bundle id (round 3, finding 6) |
| Disconnect | One button for every origin (its tooltip says which). Recorded first for the pending candidate and for whatever is left; then the leftover's loop gives the result of its next step (a cancel; too late → that key revoked; no answer → kept and resolved later the same way). Then the daily key and its origin, read together in one keychain job at the click (`SkyStudioConnectDisconnect`): a Connect key `key/revoke` (10 s; revoked / already / 409 / 401 all end in the delete); a pasted or legacy key deleted here only, "It still works in Sky Studio…". The delete names the key read and runs only while the item still holds it (checked in the delete's job): a key pasted meanwhile stays (Save Key also waits while Disconnect runs). A revoke Sky Studio does not confirm — the daily key's or a committed candidate's — is remembered and has its own line ("Sky Studio did not confirm that the key was revoked…" with **Open Sky Studio**), beside any other line (a refused delete shows both: round 2, note 1), until a later connection revokes it. The keychain refusing the delete: the key leaves daily use at once (the key cache refuses it), `SrtFlow.skystudio.deadKeyPending.v1` remembers its SHA-256 and the next launch's delete names that key and the generation read before the mark — never one stored since, whenever it landed, the same key re-pasted too; one Disconnect could not read stays out of use, never deleted unverified. Connect finishes that delete first, silently and then from its click, before it records the daily item, so a later retry can never make the attempt stale; refused, nothing starts and the line says so (round 3, finding 4) |
| Paste during an attempt | Enter obeys the Save Key button (a key, no account work in flight, not while Disconnect runs). Recorded as for Disconnect (for the pending attempt and for whatever is left) only once the keychain stored the paste; one refused, cancelled or invalid records nothing (Codex on PR #604 round 3, finding 1). A candidate that turns out committed is revoked, and its promote would be stale anyway. A paste written while Connect is still starting ends that attempt at once (it has no request whose key could come yet; a late start reply is cancelled); one written before the click is replaced by Connect, as asked (finding 2) |
| Voice standing grant | `SkyStudioVoiceStanding.migrateIfNeeded` runs only for a **legacy** key (no origin attribute), at every read of it (launch, silent, Allow…); Connect keys and new pastes never migrate (their grant is read per account; first use asks as today). Its late result is dropped once the generation moved on |
| An older Sky Studio | start answered 401 `invalid_key`, 404 or 503 `connect_unavailable`: "One-click connect is not available right now. Paste a key instead." and the paste field opens. Manual paste works as before |
| The smoke identity | Only a bundle id ending in `.skystudiosmoke` with `SRTFLOW_SMOKE_CONNECT_URL_FILE` set to an absolute path: Connect writes `{"verification_url", "user_code"}` to that file (this user only) instead of opening the browser, so a real smoke drives the page itself and no browser comes forward (`SkyStudioConnectBrowser`, the same gate as the smoke key hook); release, Beta and every other id open the browser as always |
| What the AI is told | "click Connect Sky Studio in SkyCut Settings → Sky Studio, then enter the code SkyCut shows and click Allow in the browser that opens (pasting an API key there also works)" (`SkyCutGates`); the paid tools' missing-key answer, the voice library's and add_voiceover's notes and the Character refusal say the same; `get_settings`' `account_actions` "Connect or disconnect Sky Studio…" |
| The computer name | The one exception to "SkyCut never sends the computer name": start sends it (trimmed, no control or bidi characters, at most 40 characters) so Sky Studio names the key `SkyCut · <Mac>`; Sky Studio shows it only to the account that allowed it |

The plan's candidate JSON names two intents (`confirm`, `cancel`); SkyCut adds `disconnect` for the Disconnect and paste rows, whose
too-late answer revokes the key instead of promoting it (the Cancel row promotes), so a candidate resolved after a restart still
does what the user last asked.

## 二、文件

| 文件 | 管什么 |
| --- | --- |
| `KeychainSecret.swift` / `KeychainSecretExecutor.swift` | 一条通用密码项的异步存 / 读 / 删、两档读法、进程交互开关和唯一串行执行器; every write and delete content-checked in its own job |
| `KeychainNative.swift` / `KeychainDialogs.swift` | The only native keychain calls (the real keychain private; a check's lock always wins); interactive calls running now (macOS's dialog may wait) |
| `KeychainSecretCache.swift` | 3 秒静默期限、并发快回、迟到缓存、存换删后旧结果失效；注入读取器自检 |
| `SkyStudioKeychainNoticePolicy.swift` / `SkyStudioKeychainNoticeView.swift` | 每构建一次提示、英文 AI 下一步、全语言非模态呈现；`AppNotices` 共用窗口挂点 |
| `SkyStudio/SkyStudioKey.swift` | 钥匙串那一条叫什么、粘进来的话怎么整理 |
| `SkyStudio/SkyStudioMachine.swift` | 硬件 UUID → 机器号 |
| `SkyStudio/SkyStudioAPI.swift` | 请求（地址、四个头）、`GET /me`、错误分成三种（`SkyStudioFailure`：服务器的错 / 没连上 / 回的不像话） |
| `SkyStudio/SkyStudioMe.swift` | `/me` 的回答、怎么读怎么存、存下来的那份（`SkyStudioStoredAnswer`）、几个网页（`SkyStudioLinks`） |
| `SkyStudio/SkyCutLicense.swift` | 此刻的授权（纯）、什么时候再问（`SkyStudioRefresh`，纯） |
| `SkyStudio/SkyCutProNotice.swift` | 非自动续费七天提醒 / 扣款失败宽限、商务邮箱和台数优先级（纯）；只作说明，不改授权 |
| `SkyStudio/SkyStudioProblem.swift` | 问不成 / 存不了 Key 时为什么（纯；设置最后一行、AI 被挡时的话都照它说） |
| `SkyStudio/SkyCutGates.swift` | What the licence decides (pure): the watermark rule and whether it is on, the sentences for the AI (an export's watermark note, Sky Studio's style and craft-card refusals, `get_status`' `skycut_plan`); no AI gate (2026-12-11) |
| `SkyStudio/SkyStudioAccount.swift` | 存 / 删 Key、问 `/me`、存回答、启动 / 回到 SkyCut / 每小时看一眼；what the licence decides is asked here (`exportsWithWatermark`, `styleRefusal`, `cardRefusal`), and whether an AI call can rely on the account now (`aiReadiness`, from memory; `planJSONForAI` for get_status / get_settings)。`@MainActor` 的小对象，只有设置那一节和导出面板那一行订阅 |
| `AIAccountStep.swift` | The account check: which AI calls need the key, `/me` or Sky Studio (the class, by branch), checked in the router right after the argument check, from memory: `account_checking`, the failure's reason or a paid tool's missing-key answer; never a wait |
| `SkyStudio/SkyStudioSettingsSection.swift` | 设置里的「Sky Studio」一节 |
| `SkyStudio/SkyStudioProHints.swift` | 开通正式版怎么说：设置和导出共用 `SkyStudioContactRow`（服务器购买地址 / 邮箱回退），`ExportWatermarkNotice` 挂水印说明和续约提醒 |
| `SkyStudio/SkyStudioProNoticeRow.swift` | 设置和导出共用的到期 / 宽限本地化呈现、续约 / 更新付款方式链接及可复制邮箱 |
| `SkyStudio/SkyStudioContent.swift` | Sky Studio's content for SkyCut (pure): the manifest, one style's text, id / version shapes, SHA-256, comparing SkyCut versions |
| `SkyStudio/SkyStudioContentAPI.swift` | `GET /content` (with If-None-Match) and `GET /content/styles/{id}?version=` over `SkyStudioAPI.request` / `conditionalGet` |
| `SkyStudio/SkyStudioContentCache.swift` | The copies on this Mac: manifest and texts by id + version (identity checked on every hit), atomic writes, deleting texts or everything |
| `SkyStudio/SkyStudioStyleLibrary.swift` | When to ask, who may read, reading a style or a craft-card page (one flow), deleting on a licence change; `@MainActor`, Settings' style list subscribes to `listing` |
| `SkyStudio/SkyStudioCards.swift` | Craft cards (pure): the manifest's cards part, what craft_cards may ask for (shapes, padding), one page read and written back |
| `SkyStudio/SkyStudioCardWords.swift` | What the AI is told when a card page is not read (nothing published, unknown page, unreachable, refused, withdrawn) |
| `AICraftCardsTool.swift` / `AICraftCardsAnswer.swift` | craft_cards: the order of one call (licence, shape, list, page) / the answer (pure) |
| `SkyStudio/SkyStudioConnectFlow.swift` | One-click Connect (pure): the verifier and challenge, the Mac's name, the exact address, the code as shown, the wait's deadline and pace, what each answer means |
| `SkyStudio/SkyStudioConnectAPI.swift` | Connect's five routes over `SkyStudioAPI.request`, never redirected |
| `SkyStudio/SkyStudioConnectAnswers.swift` | What each Connect answer leads to (pure): the lines, poll / confirm / cancel / revoke, the next step for a candidate, Disconnect's note |
| `SkyStudio/SkyStudioConnectInstall.swift` | This install's proof: its keychain item, read or made once (add only) |
| `SkyStudio/SkyStudioConnectCandidate.swift` | The candidate key between `approved` and the confirm: its record and keychain item |
| `SkyStudio/SkyStudioConnectBrowser.swift` | Where the Allow page goes: the default browser, or (the `.skystudiosmoke` identity only) a JSON file a smoke reads |
| `SkyStudio/SkyStudioConnectServices.swift` | What the runner uses (the API, the install proof, the browser, the clock, the candidate item) and the account port it promotes through |
| `SkyStudio/SkyStudioConnectResolver.swift` | One loop per attempt: stores, confirms or cancels, promotes or deletes a candidate, and resolves one left over; everyone else records, wakes it or waits for its next step |
| `SkyStudio/SkyStudioConnectMatrix.swift` | What a reply to poll, confirm, cancel and revoke means, by its exact (status, code / fields) pair (pure) |
| `SkyStudio/SkyStudioConnect.swift` | The Settings runner: one numbered attempt (its daily key's content, start, browser, poll), the clicks recorded first, the rows' state, Allow…, Disconnect |
| `SkyStudio/SkyStudioConnectIntents.swift` | What the user asked of an attempt, recorded before acting, in one monotonic order (`done` sticky), and an unconfirmed revoke still to be said |
| `SkyStudio/SkyStudioConnectDisconnect.swift` | Disconnect's daily-key half: the key and its origin read in one job, the delete naming that key; the committed candidate's revoke |
| `SkyStudio/SkyStudioKeyWrites.swift` | The daily key's writes (save, promote, remove) and its content, each checked and done in one keychain job; checks replace them |
| `SkyStudio/SkyStudioConnectSection.swift` | Settings' Connect rows (not connected, the code, finishing, Allow…, the lines after an attempt or a Disconnect) and the paste fallback |

## 三、还没做的

- *(Moot since 2026-12-11: AI editing needs no key.)* **发第一个带照授权拦的正式版之前**：正式版和测试版的 Key 各存各的（钥匙串按 bundle id 分开），用户要先在正式版的设置里粘一次 Key，
  不然装上之后用户自己的 AI 剪辑也被挡住（正式版 0.18.47 还没有「Sky Studio」这一节，要先装一个有这一节的版本再粘）。
- 第 6 / 7 刀已完成：生成、upscale、旁白、克隆全部走 Sky Studio，旧 fal Key / 设置 / 请求 / 模型表已删。定稿里和 SkyCut 现在做法不一样的地方记在收费方案「Sky Studio 定稿之后」一节。

## 四、已知能绕过去的（不防）

- 改 UserDefaults 里存的回答（把 `valid_until` 改到很久以后）、仓库公开期间自己编一份去掉判断（收费方案第 3 条）。真正收得住的是服务器那一侧：积分、体验按账号和机器记。

## 五、守卫

- `scripts/check-sky-studio.sh`（`check-all.sh` 第 2 组，不碰网络、不碰钥匙串）：Key 的整理和钥匙串那一条的名字；机器号钉死一组值、这台 Mac 读得到、发出去的不是原样的 UUID；
  `/me` 照合同里的样例逐字段读、带毫秒的日期、读得宽、少了必须的不算回答、网址只认 https 和本机、存了读回来一样、服务器时间换本机时间；
  自助购买 v1 的普通 Pro / 免费购买 / 第三台 Mac / 宽限 / 购买未配置 fixture：所有新字段缺失 / null、pro_source 已知与未知值、部分 Mac 信息、缓存往返、购买地址进入此刻授权及 AI 下一步、空或不安全地址回退邮箱；账号 Pro 不能提升当前免费 Mac，过期 paid_until 不能推翻仍有效的服务器 Pro；
  反向验证（2026-11-06）：暂时不把 upgradeURL 传入此刻授权，40 条新增断言变红（退出 1）；按钮接到建 Key 页时接线守卫变红（退出 1），恢复后再跑完整本地检查。
  台数提示另含 `me-machine-limit-purchase-v1`（满台数但 upgrade_url 非空）：不同 limit / 缺 limit、管理链接 / 邮箱、未知原因原话、缓存作废后不留旧提示；AI 拒绝、get_status、水印说明均不得推荐重购，普通购买地址也进入水印说明。
  反向验证（台数提示，2026-11-06）：恢复旧 proActivationURL 条件，50 条断言变红；水印说明改回固定 `.free(.noKey)`，172 条变红；导出真实调用改用无 Key 快照、管理按钮断开，各自的接线守卫退出 1。均恢复后，3,122 条 Sky Studio 断言通过。
  续约提醒在 `ProNoticeChecks.swift`：one_time / manual / grace fixture 缓存往返，七天整及两侧一毫秒、一天边界、刚好到期 / 已过期、跨时区钟差 / 回答延迟、商务 / 已取消订阅 / 未知来源、无地址 / 不安全地址、宽限优先 / 台数优先、丢弃失效说明、英文 AI 状态；遍历 plan 和 features 的组合证明说明字段不参与功能判断。反向验证证据见[续约提醒案例](../bugfixes/2026-11-06-pro-renewal-and-payment-grace-notices.md)。
  假 URLSession 上看 `/me` 的地址、方法、四个头，401 / 426 / 429 留着 code 和附加字段，502 的网页 / 2xx 读不成 / 断网各是哪一种，环境变量只能指到本机；
  授权：没有 Key / 没问到过 / 过期都按免费版、钟差换算、往回拨不作数、开关只听服务器的；什么时候再问（`RefreshChecks`）：免费 / 体验前台 1 分钟、正式版 30 分钟的边界，后台仍是 6 小时，没问到过 / 过期马上问，5 分钟失败退避不会被前台规则绕过；
  What the licence decides (`GateChecks`, rewritten 2026-12-11): the watermark rule on by default, its testing switch unable to turn it
  off; the watermark per licence; `skycut_plan` under every licence × every problem never says an AI tool is refused and has no
  `ai_tools`, keeps how to get Pro out of `next_step` on a plain free plan or a trial, and gives `next_step` for what the user must fix;
  the export's watermark note per licence; Sky Studio's styles and craft cards need SkyCut Pro, never "a trial". (Before 2026-12-11 it
  checked every tool's gate under every licence; reverse check 2026-10-28: a rule that ignored the licence turned 97 red.)
- `checks/sky-studio-wiring.sh`（扫描守卫）：地址和 URLSession 只在 `SkyStudioAPI`、环境变量只认回环地址；硬件 UUID 只在 `SkyStudioMachine` 读、`X-SkyCut-Machine` 只在 `SkyStudioAPI` 写；
  原生读写只在专用执行器，静默档关闭 / 恢复进程交互；`SkyStudioAccount.allowKeychain()` 只由设置 / 全 App notice 的按钮调用，后台和启动只静默；设置窗口挂着这一节、启动时 `start()`；
  设置和导出提示必须传当前授权，管理按钮打开 manageMachinesURL、购买按钮打开共用的 proActivationURL，AI 下一步也按当前授权选管理 / 购买 / 邮箱；export_video 开始与完成的水印说明必须传此刻授权；
  设置和导出必须挂同一份 Pro 提醒，续约 / 更新付款方式按钮只读提醒选好的 actionURL；邮箱保留选中和复制；导出始终挂提示组件，仅在组件内按只出音频隐藏水印；get_status 接上 pro_notice。
  What the licence decides: whether to watermark is asked only in `SkyStudioAccount`; the export panel shows its line; `export_video` says the watermark when it starts and when it is done; `get_status` reports `skycut_plan`.
  AI editing on every plan (`checks/sky-studio-wiring/ai-for-everyone.sh`, 2026-12-11): no gate in the router (it names nothing about the plan, the key or the licence), the gate's symbols gone from every source, `mcp` only kept in the stored answer, the helper reads no plan; the one synchronous account check right after the argument check, export_video's snapshot before its claim and its encode-start decision in one step with the exporter, get_job's check only after a Character receipt, recipes' check before a Sky Studio style is read, get_status / get_settings from `planJSONForAI`; no `await` on the account anywhere on the router's path and none in `AIAccountStep` / `aiReadiness`; the waits of review rounds 1–2 stay deleted; the class exactly the tools above (no default); the licence is read only where it decides something; no sentence says AI editing needs a plan or names the SkyCut trial.
  With real App objects (`checks/ExportProfile/PlanChecks.swift` and `Plan*Checks` in `scripts/check-export-profile.sh`): every tool gets past `AIToolRouter.handle` to `execute` under every licence (no key: the paid tools answer their own missing-key error, nothing brought forward, nothing on the network); at the launch (its keychain read held) and at Allow (`/me` held), an edit, skycut_guide, get_status and get_settings answer from memory while every cloud call answers account_checking at once with zero requests, claims, rounds and windows, a video export is answered before its claim, a sound-only one and a voice download go through; ready, the same generate_media quote really reaches the fake's price (the positive control); exports at the project's line and at the encode queue, switching sound ↔ video and free ↔ Pro, for export_video and quick_review, with the logo checked in the files' pixels; an account being checked when the encode starts fails the job, writes nothing, frees the name for the next export and leaves the user's same-name file byte for byte; a refused key, Sky Studio unreachable with an answer in force, an answer that ran out, get_job's Character receipts; Stop and a replaced main-window project as on main; the account writes nothing under the login home (scratch defaults, this run's providers marker). A fake Sky Studio on a loopback address that counts every request, and a fake keychain read: no keychain, no network.
  反向验证（2026-10-27）：别处写 `X-SkyCut-Machine`、把后台的取法改成会弹框的 —— 各自红；（2026-10-28）拆掉路由的门、门挪到排队之后、面板不挂那一行、get_status 不报 —— 各自红；恢复后转绿。
- `checks/export-watermark-wiring.sh`：导出器拿 `exportsWithWatermark` 问 `WatermarkPolicy`、读不出 logo 时报错不导、每一处问 `WatermarkPolicy` 都传授权；`scripts/check-export-watermark.sh` 的纯值验加不加。
- `checks/product-name.sh`：钥匙串的服务名 `.skystudio`、UserDefaults 的键 `SrtFlow.skystudio.me.v1`。
- `KeychainCacheChecks` 注入卡住的读取器，验证并发快回、期限、迟到缓存、失效、交互等待与每构建一次提示；不碰系统钥匙串。
- Sky Studio's editing styles (2026-11-19): `StyleContentChecks` (in `scripts/check-sky-studio.sh`) reads the manifest and a style
  (checksums, shapes that may go into an address, a changed text refused), asks both routes on the fake server (paths, the four
  headers, If-None-Match / 304, `not_entitled` kept), round-trips the copies (two versions with one text kept apart, a copy under another
  version's name refused, a text changed on disk ignored, deleting texts or everything), reads `features.recipes` into the licence (missing / expired / no key = off) and checks what the AI is told without
  it. `StyleLibraryChecks` runs the library on the fake server: locked titles and no fetch without the licence, the first read
  fetched and the second this Mac's copy, the list asked again only after 10 minutes with its ETag, a new release, older versions
  by version, offline copies dated, a minute without asking after a failure, no copy past valid_until, nothing kept when the
  licence ends during a fetch, texts and then everything deleted on licence changes, a text that is not the listed one refused,
  1.1 with 1.0's text read as 1.1 (and 1.0 kept), a film's pin matched on id + version + checksum, a copy confirmed with its
  ETag while online (a 403 `machine_not_registered` refuses it in plain words, a 503 serves it). Reverse check: serving the copy
  without asking turned five red. Reverse check (Codex #5): the
  checksum-keyed layout failed four of these (1.1 served as 1.0); fixed, green.
  `checks/sky-studio-wiring/styles.sh` pins the hook in `replaceStored`, the router through `AIRecipeSkyStudio`, the one library over
  `uncachedSession` with a silent key, and `styleRefusal` only through `SkyStudioAccount`. Reverse check (2026-11-19): removing
  the `licenceChanged` line and routing recipes straight to `AIRecipeTools` turned the scan red (three failures); restored, green.
- Craft cards (2026-11-20): `CardContentChecks` (the cards part and each page with checksums and identity, the request shapes and
  padding, the card routes on the fake server with `?group=` / `?version=` / 304, copies by kind / id / version incl. two revs with
  one text, the refusal text) and `CardLibraryChecks` (readCard on every path: not entitled, nothing published as 503 or as a list
  without cards, the three pages fetched and kept, read again by ETag, unknown group / card without asking, offline copy or plain
  words, 403 `machine_not_registered` / `machine_limit_reached` over the copy, 503 serving the copy, 404 withdrawn, a text not the
  listed one, the licence ending mid-fetch, licence changes, a new rev; the craft_cards answer) in `scripts/check-sky-studio.sh`;
  `RecipeSkyStudioChecks` (the recipes pointer only while cards are listed; craft_cards' catalog entry) in `scripts/check-mcp.sh`;
  `checks/sky-studio-wiring/cards.sh` (router and Policy row, licence → list → page order, one library, `cardRefusal` only through
  `SkyStudioAccount`, the card routes only in the library).
- One-click Connect (2026-12-11), in `scripts/check-sky-studio.sh`: `ConnectChecks` (the RFC 7636 vector, the Mac's name, the exact
  address and every refused variant, the wait's deadline / pace / offline line, every answer's meaning, the origin attribute; the five
  routes on the fake Sky Studio: method, address, headers, no key on start / poll / cancel, the key's own Bearer on confirm / revoke,
  10 s, and no route following a 307), `ConnectRunnerChecks` (the runner with a fake account and clock: the happy path and its order
  candidate → confirmed → promoted, every ending with or without a cancel, Cancel mid-flow, a superseded attempt's late key never
  kept, the candidate's write refused or asking, the deadline + grace, slow_down), `ConnectCandidateChecks` (every confirm answer,
  asked again and Not sure yet, Cancel while finishing, the promote's answers, a candidate left at launch and at the next Connect) and
  `ConnectInstallChecks` (Disconnect for each origin and answer and with a candidate, the install proof made once / raced / replaced /
  slow, stale writes refused). In `scripts/check-export-profile.sh`, `ConnectAccountChecks` on the real account and router: the wait
  never holds it, the promote (one generation-checked write, a new generation, `/me`), the voice migration only for a legacy key, late
  `/me` and grant answers dropped, a refused delete out of daily use at once, macOS's dialog waits as the keychain reason, a
  Disconnect's delete naming its key, the launch's retry naming the marked key, get_status giving the dialog's reason.
  `ConnectLeftoverChecks` (check-sky-studio, review round 1 of PR #604): an unreadable leftover never overwritten, what the user
  asked recorded before acting across a restart (a promoted attempt's leftover too), an old Disconnect never deleting a key stored
  since, answers SkyCut can't tell keeping the candidate, an unconfirmed revoke's own line, the resolver's activity.
  `ConnectRaceChecks` (round 2): a paste over an unreadable leftover recorded and winning, a promote never over a paste even with
  nothing recorded, the latest action winning over an earlier Cancel, done sticky, one loop per attempt (one confirm however many
  entry points; nothing during or after the promote), its own promote never revoked, a promote's Allow… staying after Connect;
  round 3: a paste written while Connect starts ending it, a resolved leftover deleted from the click (refused: its line, a paste
  still recorded, the next click starting). `ConnectHandoverChecks` (check-export-profile, round 3): a paste recorded only once
  written, the launch's retry never deleting the same key re-pasted, Connect finishing an older Disconnect's delete first.
  `ConnectKeychainChecks`: the keychain jobs on an in-memory stand-in (content checks with no write on a mismatch, promote's
  baseline and own-key cases, the generation inside the job, tiers and dialogs, the locked process; round 3: a delete naming an
  older generation refused, a paste's own step before the generation moves, a process without a bundle id never handed the
  real keychain). `ConnectMatrixChecks`: every
  exact pair and the unknown cases, route by route. `checks/keychain-unreachable-from-checks.sh`: every compile list read and
  resolved, the lock as each entry's first statement, no check calling the keychain or building a `KeychainSecret` without its own
  stand-in. `checks/sky-studio-wiring/connect-structure.sh` pins the content-checked jobs, the one resolver, the ordered intents and
  the matrix. `checks/sky-studio-wiring/connect.sh` pins the routes in `SkyStudioConnectAPI` through the
  redirect-refusing sender, the browser only after the address check and only from the Settings rows, no AI or MCP file naming the
  runner, the install proof and candidate items and the origin attribute each in their files, the daily key written only through
  `SkyStudioKey.writes`, `migrateIfNeeded` only behind the legacy check, and nothing Connect keeps in UserDefaults.
- 钥匙串的真读写在 `scripts/check-keychain.sh`（本机手动，不在 `check-all` 里），检查进程全程禁用交互，仅存读改删专用假项，不运行弹框变体。

## 六、人工回归（Sky Studio 的接口上线之后，发版前）

2026-11-06 本轮已在独立 `.skystudiosmoke` 真 App、本机 fixture 服务上检查英语 / 简体中文 / 西班牙语 × 设置 / 导出面板 × 购买链接 / 邮箱回退共 12 种呈现，默认窗口下文案完整；购买按钮实点只访问本机 `/purchase-fixture`，请求不带认证头。复现时向本机服务 `/__control` 传 `me_fixture`（上述 fixture 文件名去掉 `.json`）；`local_purchase_page: true` 将非空购买地址替换为本机页面。未使用真实 Key、真实支付或真实 Sky Studio 请求。

台数提示本轮另在独立 `com.srtflow.SrtFlow.prb.skystudiosmoke` + 回环假服务中检查 12 种呈现（三语言 × 设置 / 导出 × 管理链接 / 邮箱回退），主窗口 1180×740、设置默认宽度 750 下文案完整，无购买入口。先由电脑控制读取英语设置，随后全部走仓库 `SmokeDriver` 的进程内 `show` / `snapshot`、按窗口号截图，不接管全局输入；仅测试包临时将设置初始分类改为 Sky Studio，截图后源码逐字节恢复。`local_machine_page: true` 把管理地址换成本机 `/machines-fixture`，`no_machine_management: true` 验邮箱回退；管理链接仅核对目标，实点 / 复制操作仍按下表人工验证。真实测试 MCP 的 get_status / seek 拒绝已验两种下一步且始终英文；临时体验回答导出的合成 1 秒视频，export_video 和完成 get_job 的 watermark 均使用当前购买地址。夹具和假凭据用后恢复 / 清理，不把本机结果当作真实服务器已上线。

PR C（2026-11-06）在独立 `com.srtflow.SrtFlow.prc.skystudiosmoke` 真 App / 回环假服务中验证七种到期 / 宽限 / 商务 / 邮箱回退 / 台数 / 旧回答场景；15 组三语言 get_status / seek 序列通过，状态固定英文，正常 Pro 的 AI 仍放行、台数满了仍拒绝。`no_purchase_page: true` 可在假服务中验无购买地址。**本轮机器锁屏，computer use 报 cgWindowNotFound，未能检查新提醒的真实窗口排版、按钮实点和复制**；下方新增 GUI 项目仍待人工完成，MCP 冒烟不能代替 GUI 通过。详细自动检查与反向验证见[续约提醒案例](../bugfixes/2026-11-06-pro-renewal-and-payment-grace-notices.md)。

- [ ] 没有 Key 时点「去 Sky Studio 建 Key」：浏览器打开 Sky Studio 建 SkyCut Key 的那个窗口（登录后）。
- [ ] 设置 → Sky Studio 粘一把新账号的 Key：「账号」是这个账号的邮箱、「套餐」是「体验 · 还剩 7 天」（不是 8 天：回答晚到几秒，见「断网」一行）、积分对得上网站；钥匙串访问里多了「SkyCut Sky Studio API key」一条。
- [ ] 同一台 Mac 换一个新账号的 Key：「免费版」，下面一句说这台 Mac 已经体验过。
- [ ] 粘一把作废的 Key：说 Sky Studio 不认、Key 没存下；网站上作废正在用的那把，点「再查一次」：同样，存的授权清掉。
- [ ] 断网点「再查一次」：说连不上、照上一次的用到什么时候；72 小时之后（或把 `valid_until` 很近的回答存进去）变成免费版。
- [ ] 免费 / 体验账号在后台设 `paid_until`：距上次成功问到至少 1 分钟时切回 SkyCut，不点「再查一次」也变成「正式版 · 到 …」，写的就是后台选的那天（不是第二天），开通的那一句不见了；1 分钟内反复切回不再问。已经是正式版的仍等 30 分钟，设置里「再查一次」随时问。
- [ ] 「复制邮箱」之后粘出来是 support@skystudioai.com，这个邮箱收得到信。
- [ ] 本机假服务分别给 `me-free-purchase-v1` 和 `me-purchase-unavailable-v1`：英语 / 简体中文 / 西班牙语下检查设置和导出面板。前者有「购买 SkyCut Pro」并使用回答里的地址；后者没有购买链接、仍显示邮箱且能复制。默认窗口宽度下文案完整、链接不被截断；只出声音时不出现水印提示。
- [ ] 本机假服务给旧回答（所有新字段缺失）或 upgrade_url 为 null / 空串 / 不可用网址：设置 / 导出仍保留邮箱；AI 被挡和 get_status 的下一步也是英文邮箱提示。给有效购买地址时 AI 的下一步改为这个地址，不再叫用户发邮件。
- [ ] 本机假服务给 `me-machine-limit-purchase-v1`：英语 / 简体中文 / 西班牙语的设置和导出面板均写账号已在 2 台 Mac 上使用、这台免费；只有「管理 Mac」，没有「购买 SkyCut Pro」。将 limit 改成 5、used 保留 2，文案改为 5 台；缺 limit 时不编造台数。默认窗口下长文案完整，无省略号。
- [ ] 台数满了时实点「管理 Mac」：只打开回答里的 manage_machines_url（验收用本机页面），不带 Key；管理地址缺失 / null / 空串 / 不安全时显示客服邮箱且「复制邮箱」有效，即使 upgrade_url 可用也不出现购买链接。
- [ ] 未知 plan_reason 给一条服务器 plan_message：设置 / 导出按原文显示；已是 Pro 的设置也保留该说明。已知 machine_limit_reached 不直接显示服务器英文，而用各语言本地化。
- [ ] 台数满了时真实 MCP 调用 get_status 和一个编辑工具：next_step 说明账号台数、当前 Mac 免费和管理地址 / 邮箱，不叫买 Pro (since 2026-12-11 the edit itself runs)。体验导出开始和 get_job 完成时的 watermark 按当时授权给购买地址；用台数 fixture / 无地址 fixture 验纯值与接线，不把拒绝的 export_video 当作真的导出。
- [ ] `me-pro-expiring-v1` / `me-pro-manual-expiring-v1`：英语 / 简体中文 / 西班牙语 × 设置 / 导出，默认窗口下完整显示「还有 3 天到期，不会自动续费」。one_time / 已取消订阅有续约入口；manual 即使有 upgrade_url 也只有「续约请联系」邮箱，可选中且「复制邮箱」有效。地址缺失 / 不安全时普通续约也回退邮箱。
- [ ] 将 paid_until 调到服务器 now + 七天整、七天多一毫秒、一天内、恰好 now、已经过去：依次是 7 天 / 不提醒 / 1 天 / 不提醒 / 不提醒；auto_renews 改为 true / null 或删除该字段时不提示。功能仍只跟 plan / features / valid_until，不跟提醒倒计时。
- [ ] `me-grace-v1`：三语言的设置 / 导出说明扣款失败、保留到服务器给的那天、请更新付款方式；按钮为「更新付款方式」，无「购买」/「续约」按钮。地址为空时可选中 / 复制邮箱。无水印和只出音频也看得到提醒，只出音频不出现水印说明。
- [ ] 把 grace_until 放到本机时区的 23:59:59、回答延迟五秒：日期不跳到下一天；改系统 / App 语言后日期仍按现有日期格式显示。正常补扣的下一份回答清空 grace_until 后宽限提示消失。
- [ ] 台数 fixture 同时带近七天 paid_until 和 grace_until：设置 / 导出只显示管理 Mac / 邮箱，不叠续约提醒。失效缓存 / 删 Key 后旧提醒消失；全无新字段的旧服务器呈现照旧。
- [ ] 真实测试 MCP 的 get_status：到期 / 宽限的 skycut_plan.pro_notice 和 next_step 始终英文、入口和界面一致；manual 无购买 URL，宽限只建议更新原订阅付款方式。随后 seek 照常 (every plan runs every tool since 2026-12-11)。
- [ ] 新构建、旧分区授权、已存 Key：启动和后台 `/me` 不弹系统框；出现一次非模态提示。英语 / 简体中文 / 西班牙语下默认窗口完整显示，主窗口和其他工程窗口均可见，与录屏结果不重叠。此项由用户在新版 App 中验证。
- [ ] 关闭提示后反复切回 App、等后台刷新、重开同一构建：不自动再提示，设置 → Sky Studio 仍有“允许…”。升级到另一个构建又能提示一次；后台无窗口时不提前消费提示机会。
- [ ] 用户点“允许…”：设置 / notice 说明 Mac 登录密码和“始终允许”；只点“允许”下次启动仍会问。等待或取消系统框时 UI 可操作，AI 付费工具不等待系统框、不提交收费任务，立即给出相同恢复步骤。
- [ ] `get_status` 的 `keychain_permission=required` 和英文 `next_step` 能在套餐缓存仍为 Pro 时显示；正常编辑 / 水印仍按原授权判断。用户允许后真实 Key 能缓存，后续任务正常。
- [ ] 真实 Security 调用若在无 UI 下仍迟迟不返回：首个静默调用最多等约 3 秒，其余调用快回；之后原生读取成功时可复用缓存。不得宣称看门狗或调用者超时已经硬中断系统调用。
- [ ] 删 Key：钥匙串里那一条没了，「套餐」那几行回到粘 Key 的那一行。
- [ ] Sky Studio's editing styles (SS5-E, the isolated smoke app and a test account; ops flips its overrides with the user's OK):
      `recipes` off → recipes lists the published style with `available: false` and reading it is refused with what to do;
      `recipes` on → the style reads, its checksum matches and Settings shows "Sky Studio · <version>"; the forwarder stopped → this
      Mac's copy, labelled with its date; `recipes` off again and Check Again → the copy is no longer served and the texts under
      the smoke app's own `~/Library/Application Support/<its bundle id>/SrtFlow/SkyStudioContent/` (`styles/`, `cards/`) are gone.
- [ ] Craft cards (once Sky Studio publishes the first cards; same isolated smoke app and test account): `craft_cards` → the entry page
      with its `groups`; `group=<key>` → that catalogue; `id=<number>` → the card and `related`; read again → `cached` + `fetched_at`;
      the forwarder stopped → this Mac's copy; `recipes` off → refused with what to do. Before the first card release: "Sky Studio has
      not published any craft cards yet", and recipes' read answer says nothing about craft_cards.
- [ ] No key (2026-12-11): the AI edits and exports; the video carries the watermark and export_video / get_job say so; `get_status` reports `skycut_plan` with `pro` and no `next_step`; `skycut_guide` answers at once.
- [ ] 粘体验账号的 Key：AI 照常剪；导出面板底栏有「会带水印」那一行、「复制邮箱」粘出来对；导出的成片带水印，AI 的 `get_job` 里有 `watermark`。
- [ ] 后台给账号开正式版、点「再查一次」：导出不带水印，面板那一行没了。
- [ ] 存的回答过期（或刚粘上 Key 还没问到）时: an edit runs at once; the first export_video (and get_status) waits for the answer (within 20 s) and decides the watermark from it.
- [ ] One-click Connect (2026-12-11): Connect Sky Studio… opens the default browser at the Allow page (Safari and Chrome as default);
      SkyCut shows the 6-digit code, the page has none; signing in first returns to the page; a wrong code twice then the right one
      connects; Settings then shows the account, plan and credits, and nothing popped up or came forward but the browser.
- [ ] While waiting, switch apps and back; close and reopen Settings: the wait goes on, the code stays the same.
- [ ] The key's silent write on a locked keychain and after an older build's grant: no dialog by itself; Allow… asks once.
- [ ] Deny, Cancel before Allow, the 10 minutes running out, the network off during the wait: each line as written, nothing connected.
- [ ] Disconnect a Connect key online (Sky Studio's window shows it revoked) and offline (the line says Sky Studio did not confirm the
      revoke, with Open Sky Studio; the next connect revokes it); Disconnect a pasted key (the line says it still works in Sky Studio).
      The same key pasted again is a paste: Disconnect removes it here only.
- [ ] SkyCut and SkyCut Beta side by side: each connects with its own key; disconnecting one leaves the other working.
- [ ] Network off right after Allow: "Finishing the connection…", then "Not sure yet…" while the old key keeps working; network back
      and Settings reopened (or SkyCut restarted): connected, the key in Sky Studio's window named after this Mac, no dialog.
- [ ] Cancel while finishing (network off), quit, network on, launch: the connection is cancelled, or connected if it was too late.
- [ ] A Disconnect the keychain refuses (lock the item in Keychain Access): the line says SkyCut no longer uses the key; the next
      launch deletes it.
- [ ] Review round 1 of PR #604, on the signed build with the login keychain locked: a background promote (Settings closed, the
      network back) and the launch's retry of a refused delete bring up no dialog by themselves; with the candidate item locked,
      Connect starts nothing and Settings says Not sure yet with Allow…; while macOS's dialog waits after Allow…, an AI call
      answers the keychain reason, not account_checking.
- [ ] Review round 2 of PR #604, same build: with the candidate item locked, paste a key, then unlock and reopen Settings: the
      leftover is cancelled (revoked if committed), never promoted over the paste; a plain Disconnect whose key read waits on
      macOS's dialog: an AI call and get_status give the keychain reason while it waits; a refused delete whose revoke Sky Studio
      did not confirm shows both lines, with Open Sky Studio.
- [ ] Review round 3 of PR #604, same build: a Disconnect the keychain refuses, then Connect: macOS asks to remove the old key
      first (allowed: the browser opens; denied: "macOS did not let SkyCut remove an old key…", nothing opens, Save Key still
      works); pressing Enter in an empty API key field does nothing.


工具提供方标记由 `SkyStudioAccount` 在启动和 `hasKey` 变化时同步；文件位置、bundle id 与 Keychain service 保持原样。`MCPProvider` 只剩 skystudio，旧标记里的 fal 会被忽略，skystudio 保留。清理不删除用户历史 fal 钥匙串项 / UserDefaults；只是停止读取和显示。
