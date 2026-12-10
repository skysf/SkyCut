# Sky Studio 的任务：生成、upscale、克隆走 Sky Studio

> 2026-10-28 引入（[收费方案](../plans/2026-10-27-paid-plans-and-sky-studio-key.md)第 6 刀）。改 `Sources/SrtFlow/SkyStudio/` 里的
> `SkyStudioAPI`（`/models` 之后的那几个接口）、`SkyStudioJob`、`SkyStudioModels`、`SkyStudioJobRun`，或者往 upscale / 生成 / 配旁白里接 Sky Studio 之前必读。
> 接口合同在 **Sky Studio 仓库**（本机 `SkyStudio_APP_Master/cursor-skystudios-app-cinematic`）的 `docs/agents/skycut-api.md`，
> 2026-10-28 上线；2026-10-30 多模型 / 多参考合同在 Sky Studio PR #228、main `bfc5860e` 更新并上线；
> 2026-10-31 七模型 / 结算政策已随 PR #229 的 exact main `3df55d654628bb4f199f9914f9fa996046e3f291` 通过受控生产发布；正式域名已指向该构建。生产原始 `/models` 在 18:30:42 +08:00 核验为 HTTP 200、27 条及全部七个新 ID，根与 27/27 模型的 `billing_policy.version` 均为 `2026-10-31`。发布与客户端验证证据见 [本次案例](../bugfixes/2026-10-31-sky-studio-model-expansion.md)。Key、`/me`、授权见 [Sky Studio 账号](sky-studio-account.md)。

## 一、规矩

官方原创短片的附加合同见 [官方原创短片](official-film.md)。普通请求保持本页规则；带 `film` 的报价还必须携带实际 inputs，提交携带不透明 pin 和两侧接缝审查。

| 决定 | 口径 |
| --- | --- |
| 谁碰地址 | **只有 `SkyStudioAPI`**（和 `/me` 同一处：认证头、版本号、机器号、错误怎么分）。上传的签名地址、成品地址是服务器给的，**不带 Key**：认证头只在 `request()` 里写一次（`checks/sky-studio-wiring.sh` 第 7 条） |
| 能用什么 | 模型、给人看的价、参数的取值、上限从 `GET /models`（`SkyStudioCatalog`）读；原生角色另读 `/characters/capabilities`，**SkyCut 不写死**。id 是 Sky Studio 自己的名字（`topaz-starlight`、`bytedance-upscaler-pro`、`seedream5-flash`、`minimax-h3`、`lyria-3-pro`、`eleven-v4`、`sonilo-sfx`、`zonos2`），不是 fal 的端点号；一个模型做两种事就列两次（`minimax-h3` 的文生视频、图生视频） |
| 扣多少 | **一律问 `POST /quote`**（和 `/jobs` 扣钱同一个计价函数：宽于 16:9 按高一档、4K 封顶、按 0.1 秒计都在服务器上）。面板、AI 的确认码显示这个数，交任务时把它当 `max_credits`：服务器算出来更贵回 `price_changed`、一分不扣 |
| 领槽 | **交之前先在本机的池里领槽**（`SkyStudioJobSlots`，全 App 一份；2026-11-10 声音 PR 4，SkyCut 声音方案 8.2）：声音池（`voice`、`voice_clone`、`voice_enroll`、`voice_design`、`voice_convert`、`sound_effect`，槽数 = `/me` 的 `max_running_audio_jobs`，8）和共用池（其余：图片、视频、upscale、对口型、音乐、角色，`max_running_jobs`，3），和服务器 `skycut_begin_job` 一样分；服务器还没报声音池时声音任务也进共用池。槽数只照 `/me`（`SkyStudioAccount` 每次存下回答都 `adopt`，范围外夹到 1–50）。同一个池先来先得；在等的时候被停 = 没交、一分没花（报一次 `waitingForSlot`，状态写「排队」）；这一单结束（做完、没做成、停了）就还；恢复原单（只 GET）不领；停不下来、交给后台接着查到底的那单也不再占着。**只管本机交的**：网页、别的电脑上开着的看不见，下面的 429 照旧兜底（看 `pool`，拿着本机的槽等） |
| 交任务 | `POST /jobs`，每件活一个 `idempotency_key`（`SkyStudioJobRequest` 建的时候生成）。**同时开着的满了**（`too_many_jobs`，每个账号每个池最多 `max_running_jobs` / `max_running_audio_jobs` 个，带 `pool`）：本机等 15 秒、用**同一个 key** 再交，服务器回原来那个任务、不再扣钱。**交的时候断网、超时或回答损坏不自动再 POST**：保留同一 key；有任务号只查原单，没有任务号保留待核查。**交的请求不跟着取消**（发出去一半被掐断，服务器那边可能已经扣钱建了任务）：回来后先把任务号报告给调用方，再检查取消并按这个任务号停（不能先抛错丢掉 ID）。这一个请求等 120 秒（`submitTimeout`，别的 20 秒）：Sky Studio 在本机 vercel dev 上量到图片、音乐的提交等到做完才回（55 秒、40 秒），线上还没量过 |
| 等 | 没有长轮询：照 `poll_after_seconds` 再问，夹在 2–60 秒（没说按 15 秒）。**问的时候断网不算失败**（活在服务器上照做），连着 10 次问不到才算。最多等 5 小时（未知供应商结果由服务端继续核查，经过多久都不证明失败或退款） |
| 停 | Task 被取消 = 用户要停：**只有排着队的能取消**（`POST /jobs/{id}/cancel`，退钱）；已经开始的回 `not_cancellable`，照实说「已经开始了、取消不了、积分花了、成品照样会进用户的 Sky Studio 作品库」；取消请求没送到就说不准。取消在不继承取消的 Task 里发（`SkyStudioJobError.Stop`）。**取消不了、说不准的那单接着在后台查到 done / failed**（`SkyStudioJobRun.followToEnd`，不继承取消的后台任务里、照 `poll_after_seconds`、不下载不换源；连着 10 次问不到、等满 5 小时就算了）：Sky Studio 在有人查的时候才去服务商那里取成品、存进作品库、把这一单从「同时开着的」里拿掉，没人查要等它的兜底几个小时、还一直占着 3 个名额中的一个（2026-10-28 真积分测试撞上的，[案例](../bugfixes/2026-10-28-uncancellable-upscale-left-unfinished.md)）。SkyCut 退出前还没查完的单只能靠 Sky Studio 的兜底 |
| 成品 | upscale、图片、视频、音乐、旁白、音效都**永久存进用户的作品库**（只有用户自己删），`result.url` 是永久地址、另带 `generation_id`；克隆的声音不进作品库，留 60 天（`expires_at`）。SkyCut 照旧下到本机。宽高、时长、帧率服务器没记的是 null（MiniMax H3 的视频不记像素和帧率）：从文件读，**别当 0** |
| 阶段 | 服务器的 `phase` 只有 `queued` / `processing` / `saving`（存进作品库）；裁 / 上传 / 下载 / 封声是 SkyCut 自己的阶段。没有百分比，照旧是阶段 + 排队位置 + 已用时间 + 典型时长（`typical_seconds`，从 `/quote` 和任务的回答来），不画假进度条；远端 done / failed / cancelled 丢弃旧 phase / 阶段用时 / 排队位置。get_job 最后统一清理终态的 phase、phase_seconds、queue_position、transfer_percent、progress、waiting_for_user，即使完成快照 / 后续刷新又带回来也不报进行中 |
| 话 | 服务器的 `message`（英文、写给人看）原样给 AI；SkyCut 自己说的（停了、没连上、等太久）在 `SkyStudioJobError.message`。界面上的话在各自的调用方按语言换 |
| 只经一处 | `SkyStudioAPI` 的 `submit` / `cancel` 只许 `SkyStudioJobRun` 调（满了等着再交、停的规矩只在那一处；`checks/sky-studio-wiring.sh` 第 6 条） |

### Generated duration notices

For generated timed media, `get_job` reports `requested_duration` and `duration` side by side.
The requested value is Sky Studio's own `result.requested_duration` when the result carries one
(since 2026-11-19), otherwise the numeric duration submitted in `generation.params`, after existing
request normalization; automatic length has no numeric target and reports null. The actual
value comes only from the existing Sky Studio `result.duration`; absent, non-finite, or
non-positive values remain null with `duration_note` saying the delivered length is unknown.
The requested value must never stand in for an unknown result duration. Since 2026-11-19 Sky
Studio's `duration` is the delivered length only (the file's track, or the provider's report;
never the request standing in), and `duration_source` (`file` / `provider`) is passed on beside
it; an unknown length has no source.

`SkyStudioGenerationDuration` adds `duration_warning` only when both values are known and their
absolute difference is **greater than 1 second**, in either direction. Exactly 1 second does
not warn. `SkyStudioGenerationRun` uses this same projection at terminal completion and when
refreshing the original job. Refreshes explicitly clear a stale warning when the original
result changes. Image results have no duration projection. These fields only report the
existing result: they do not measure the downloaded file or its audible content, change the
request or media, add timeline content, consume an undo step, or submit another paid job.

Regression coverage is in `GenerationDurationChecks` within `scripts/check-sky-studio.sh`;
`checks/sky-studio-wiring.sh` requires the projection in both completion and refresh.

### Generated music is measured (2026-11-18, MCP-43)

When a `music` generation has downloaded its file, `SkyStudioGenerationRun` adds `music` to the job's result: exactly what
`listen file=<that file> beats=true` answers (accents, strongest accents, stops, ends_at, tempo, levels; `AIGeneratedMusicReport`,
[the listening engine](listening-engine.md) section 9), so the AI can place it with `add_clips hit_at`. It is measured once, on
this Mac, after delivery: it never changes the request, the billing or the file, and a file that cannot be measured says so in
`music` without failing the paid job. The wiring is pinned in `checks/MCP/listen-wiring.sh`; the measurement itself in
`checks/ParameterLimits/MusicPlacementChecks.swift`.

### Music length and video sound (2026-11-19, MCP-18 / MCP-42)

Sky Studio's contract is in its `docs/agents/skycut-api.md`, "Music length, delivered lengths and video sound" (Sky Studio
PR #256). On SkyCut's side these rules hold:

1. **No music range or model id is written in SkyCut.** Each music record's `length` block (`control` exact or approximate,
   `auto`, `default`, `min_seconds` / `max_seconds` / `step_seconds`, `typical_error_seconds`) is read by `SkyStudioMusicLength`;
   a catalog without the block falls back to `params.duration` (["auto", 60, 180]). The scan guard refuses a music model id
   written in App code.
2. **The model is the first in the server's order that takes the ask** (`SkyStudioModelPolicy.problem` asks
   `SkyStudioMusicLength.problem` for every candidate): a length inside its range, `auto` only where `length.auto`,
   `exact_length=true` only on an exact model (it needs `duration`), vocals (`instrumental=false`) only where
   `params.instrumental` lists false. So with Lyria 3 Pro first and Stable Audio 3 Medium second: no length, `auto`, a song,
   or a 60-180 s piece stays on Lyria; a cue under a minute, past three minutes, or exact goes to Stable Audio. A named model
   is never swapped. When no music model takes the ask, the tool refuses before any quote with each model's reason, said once
   (`SkyStudioMusicLength.refusal`); nothing is charged.
3. **The request's length is in the chosen model's steps** (whole seconds for Lyria, 0.1 s for Stable Audio, rounded as Sky
   Studio rounds), and with none asked the model's own `length.default` is sent unless it chooses its own length (Lyria's Auto
   sends nothing, as before). `instrumental` keeps SkyCut's default of true.
4. **A music model priced per song or per clip costs the same at any length**, so its length never counts as going beyond the
   draft (`AIDraftPolicy.lengthIsFree`); a music model priced by the second would still need approval past its default.
5. **A video's `audio_mode` is sent only when the AI asks for one** (`SkyStudioVideoSound.apply`), so a default request stays
   exactly what it was (an official shot's pinned digest too). `none` is accepted only where the model's
   `params.audio_mode` lists it (Seedance 2.0 Pro / 2.5 and Wan 3.0 on 2026-11-19; H3, Omni and Veo always make sound; Veo is
   not offered `none`, the user chose not to test it); elsewhere it is refused before the quote in plain words. **The mode
   never takes part in choosing the model**: both generate tools check it on the model already chosen. Otherwise `none` with
   no model named would move to a model several times the price (Seedance 2.0 Pro 720p 76 credits/s against MiniMax H3 768p 16
   on 2026-11-19) while muting the clip gives the same silence for nothing; the refusal says so, and a named model that lists
   `none` goes through the draft price comparison like any pricier model. Where the model also has `generate_audio`, it is
   sent agreeing with the mode (Sky Studio refuses the two disagreeing); `generate_audio` alone keeps its old meaning (on a
   model without that switch it is ignored with a note). Lip-sync takes no mode. A catalog without `audio_mode` gets nothing
   new: `full` is accepted without being sent, `ambient` / `none` are refused.
6. **A finished video's `audio` block reaches `get_job`** with a note (`SkyStudioVideoSound.resultDetail`, merged in
   `SkyStudioGenerationRun.succeed`): when `may_carry_bed` is true, Sky Studio's note plus "listen describe=true with this file
   before laying narration over it, then lower or mute the clip"; Sky Studio's own note otherwise; without a block (an older
   server) the general note as before.
7. **Sky Studio's own refusals** of these (`auto_not_supported`, a length outside `limit`, vocals on an instrumental-only model,
   `audio_always_on`) only come back when SkyCut's cached catalog is older than Sky Studio's; their message goes to the AI as
   it is and `SkyStudioGenerationRefusal` gives a plain next step instead of "inspect the billing".

Checks: `MusicLengthChecks` and `VideoSoundChecks` in `scripts/check-sky-studio.sh` read Sky Studio's own catalog records
(`checks/SkyStudio/Fixtures/models-music-video-2026-11-19.json`, written by PR #256's `buildSkycutModelCatalog()`) and send
requests through the fake Sky Studio (`SkyStudioStub`); `GenerationDurationChecks` covers the asked / delivered fields;
`checks/sky-studio-wiring/generation-length-sound.sh` pins the wiring. No full App run against a fake server was done for
this change; nothing paid was called.

### Uploads that the network interrupts (2026-11-23)

A file goes to Sky Studio's storage as one PUT to the signed address `/uploads` returned, and the system never replays a body
upload by itself. The uplink to that storage can be slow and unstable with or without a proxy (an ops probe on 2026-11-23: 18 to
1,448 KB/s on both paths, 3 to 90 s for 1.6 MB), so a long PUT can be cut. These rules hold
([case](../bugfixes/2026-11-23-upload-lost-connection-no-retry.md)):

1. **The PUT exists once, in `SkyStudioAPI.upload`, and a try the network breaks is tried again** on a fresh task after 1 s, then
   2 s: three tries in all (`SkyStudioUploadRetry`). "Broken by the network" is URLError -1005 (connection lost, also a reset
   mid-transfer), -1001 (timed out) and -1009 (offline: Wi-Fi or VPN changing), or POSIX ECONNRESET, ECONNABORTED, EPIPE, ETIMEDOUT,
   ENETDOWN, ENETUNREACH or ENETRESET (`classify`: `Broken`). **Never tried again:**
   - **an answer the storage began.** It stands even when its body then broke or stalled (the review of PR #549 found a 403 whose
     body stalled being retried and the second try's 200 taken as success). The answer is read before the error that followed it: a
     2xx is success, anything else ends the upload as refused.
     - When only the answer's head came, the system holds the answer back (`task.response` stays nil while it waits for body bytes to
       sniff), so "began" comes from the task's metrics (`responseStartDate`, `CloudTransferDelegate.answerStarted`). That answer ends
       the upload as refused with its status unread (0): "the answer did not come through";
   - **a redirect.** The signed PUT never follows one, since a signed address does not redirect and following would send a second
     PUT. A 307 / 308 is refused, so one try is always one PUT;
   - a cancel (during the PUT or the pause);
   - a connection that does not work at all (`Unreachable`): an address that cannot be found or connected to, a certificate or TLS
     failure, on the PUT or while renewing the address;
   - a file that cannot be read.
2. **The same signed address while it is known to stay valid** (a PUT to it is idempotent: another try overwrites the same object).
   - It is renewed from `/uploads` before a try when less is left than the last try took plus 60 s. `expires_at` is on Sky Studio's
     clock, so it moves onto this Mac's clock with the answer's `Date` header.
   - **An answer without a readable `expires_at` is renewed before every new try**: an address of unknown validity is never reused.
   - A renewal the network broke costs one of the three tries but is not a PUT: **`upload_attempts` counts PUTs only**.
   - The `file_url` returned is the one from the ticket whose PUT worked. The first `/uploads` ask is not retried.
3. **Progress starts again from 0** after a broken try (those bytes are lost). No progress is invented.
4. **Giving up is `SkyStudioFailure.uploadFailed(SkyStudioUploadFailure)`**, of four kinds, at whatever step it happened.
   - The kinds and their codes:
     - **interrupted:** the network broke every try (`upload_network`);
     - **could not connect** (`upload_network`), also on the first `/uploads` ask;
     - **refused by the storage**, with its HTTP status, or 0 when it did not come through (`upload_refused`);
     - **declined by Sky Studio** (`upload_declined`): `/uploads` refused it (such as a file too large, or the voice library
       unavailable) or answered without an address. Sky Studio's own refusal is kept (`server`; `server_code` for the AI), so the
       voice library still names its refusals in its own words.
   - Nothing was submitted, so nothing was charged, and every job releases its reservation as before.
   - The AI gets the English `message`, the code, `upload_attempts`, `upload_error` (the system's code, or "HTTP 403"),
     `charged: false`, and a `next_step` that never says to query an original job.
   - The user reads one line per kind in every UI language (`SkyStudioUploadWords`): which file, what happened (after how many tries
     when it was interrupted more than once), that nothing was charged, and what to do. **It names the network, never a proxy.**
   - **A file too large for Sky Studio is said so**, whatever the kind: a 413 from `/uploads` or the storage, or Sky Studio's reason
     `upload_too_large` (`isTooLarge`). The user's line and the AI's next step ask for a smaller file, never "try again later".
   - A cut sent under a temporary name is named after the file the user knows (`upload(named:)`: upscale, voice change, voice
     samples).
5. **Every job that uploads says it:**
   - generate_media: the task row shows the localized line for all four kinds, and get_job carries the fields. **Any generate_media that
     ended before its request left this Mac** (an upload, the key, a frame, a check) gets a next step that says nothing was submitted,
     instead of "query this original job"; the upload fields then go in last;
     an official film's way on (that step, a balance refusal, a refund-proven failure) is a new quote, seam review and
     idempotency_key (`SkyStudioGenerationRun.newRequest(film:)`), and after a too-large-together refusal the changed request is
     prepared and saved in the production plan before the quote (a quote must match the saved render); never a call without a key,
     which is refused, nor the old quote, which this job's key claimed. A refused character, price change or not_found keeps its own
     step, with no new request: the order may already be accepted and charged (MCP-41 fix rounds 4 and 5);
   - upscale_clip and the upscale panel;
   - change_voice and its panel / notice;
   - the voice library and manage_voices;
   - manage_characters;
   - the official film's reference preparation, whose task row stays with the line and whose get_job carries the next step, for all
     four kinds.

Checks in `scripts/check-sky-studio.sh` run the real transfer against a local 127.0.0.1 server (`checks/SkyStudio/UploadServer.swift`,
no proxy):
- `UploadRetryChecks`:
  - one or two drops (or a reset) after the body, then success at the same address with pauses of 1 s and 2 s and progress back to 0;
  - three drops ending as interrupted;
  - the pure rules and words.
- `UploadAnswerChecks`:
  - a 403, and a 403 whose body was reset or stalled into a timeout, each refused after one PUT;
  - a 403 whose head came and whose body never did: refused (status unread) after one PUT;
  - a 307 and a 308, each refused with no second PUT;
  - `/uploads` answering 413, a 200 without an address, Sky Studio's own 503 refusal, or its 400 `invalid_request` with reason
    `upload_too_large`: declined before any PUT. The refusal is kept, and the voice library still names it. The 413 and
    `upload_too_large` are too large, and the others are not;
  - a 200 whose body was reset or stalled counts as success after one PUT;
  - a TLS failure on the PUT (an https address on the plain server) ends the upload as could not connect, with no second try;
  - a cancel and a stop during the pause;
  - renewal near expiry, an unknown expiry renewed, a skewed server clock;
  - a renewal broken once (the next try renews and sends) or twice (interrupted, `upload_attempts` 1);
  - a renewal whose certificate is not trusted (-1202, from a fault the pause arms in front of the session) ends the upload. A server
    that stops listening is no stand-in: the system reports a refused loopback connection as -1005 ("connection lost") in a few tries
    out of a hundred.

`checks/sky-studio-wiring/upload-retry.sh` pins:
- the single PUT, never redirected, with any answer that began read first;
- each job's wiring;
- the next-step order, including that the unsubmitted-job step is set right inside its `if`.

**Smoke tests against the real Sky Studio: `SRTFLOW_TEST_UPLOAD_DROPS=N`, debug builds only** (2026-11-23, for the post-merge smoke).
- In a debug build such as the smoke app, the first N PUT tries of the process lose their connection after part of the body went
  out (`CloudUploadFault`, reached only from `SkyStudioAPI.put` inside `#if DEBUG`).
- A dropped try is the same PUT sent as a stream that holds only the first quarter of the file (at most 256 KB), while its
  Content-Length is the whole file's, so the storage can never take it as complete on any link.
- The try is cancelled once that part is out (or after 5 s) and ends as URLError -1005, through the same classification as a real
  lost connection.
- The watcher that cuts it sleeps between looks. It stops as soon as the try has ended, for example when its connection failed before
  the body, and it honours cancellation; it never spins.
- With `N=1` the next try works; with `N=3` the upload ends with the localized line and `upload_network`, and nothing is charged.
- Uploads after the N tries are not touched, the variable is read once per process (relaunch to change it), and no network setting
  is ever touched.

**Release builds carry none of it.** The file is inside `#if DEBUG` from its first line to its last. `scripts/debug-hook-probe.sh`
refuses a binary in which `strings` finds the hook's names:
- `scripts/build-app.sh` runs it on the release binary before packaging;
- `scripts/check-sky-studio.sh` runs it on its build without DEBUG, which must pass, and on a debug build, which must be refused. That
  control turns red if the probe ever stops refusing.

The hook's own checks (`checks/UploadFault/main.swift`, compiled with `-D DEBUG`, against a slow-reading server) cover:
- a cut try arrives with at most its part and never whole, and the next try arrives whole;
- three cuts end as interrupted;
- a drop whose connection failed before the body leaves nothing spinning: under 0.3 CPU s over the next second.

Manual regression before a release (the checks cannot cut a real uplink):

- [ ] Turn Wi-Fi off for a few seconds while a large reference uploads (generate_media with a big image or video): the task row's
      upload percentage goes back to 0, climbs again and the job goes on.
- [ ] Keep the network off for the whole upload: after about 3 s the task row shows the upload line in English, 简体中文 and Español,
      not cut off at the default window size. get_job has `code: upload_network`, `upload_attempts: 3` and `charged: false`, and
      no credits move.

### Downloads that the network interrupts (2026-11-24, narrowed 2026-11-25, rounds 4 and 5 2026-11-26)

Every paid output comes to this Mac through `SkyStudioAPI.download` (which hands it to `CloudResultDownload`) after Sky Studio made
it: a generation and its caption sidecar, the official recovery, voiceover batches, an upscale, a voice change's files. A dropped
connection there used to fail the job at once, so the user paid for a result SkyCut never saved
([case](../bugfixes/2026-11-24-download-lost-connection-no-retry.md); the reviews of PR #554 found the gaps listed there). These rules
hold:

1. **Three GETs in all, redirects included** (`SkyStudioDownloadRetry`), 1 s then 2 s apart after a broken one. "Broken by the
   network" is the upload's own rule (`SkyStudioUploadRetry.isTransient`). Every GET asks for the bytes as they are
   (`Accept-Encoding: identity`; a resume keeps the request).
   - **Resumed** from where it stopped when the system kept what had arrived: the error's own resume data, sent as `Range` with
     `If-Range`. Progress goes on from the bytes already here, counted against the whole length (a 206's Content-Range total).
     Resume data is only ever the system's own, from that error: data from anywhere else can crash `downloadTask(withResumeData:)`.
     An answer with any Content-Encoding but identity is never resumed: its next GET starts again without a Range.
   - **Started again** when nothing was kept (no ETag / Accept-Ranges, or the server sent everything again): progress back to 0.
   - **Only the whole result is the result.** It is written into a private file next to where it goes and placed only when whole
     (`SkyStudioDownloadRetry.wholeness`) and usable by the flow's own check (`check:`: an image's bytes must decode, and they name
     its extension; a length-less answer holding only a PNG header once passed): never an empty body; a resumed 206 must reach the last byte (`bytes a-b/total`,
     b = total - 1) with `total` bytes on disk; a 200 with a length must hold exactly it. The system decodes a Content-Encoding even
     when identity was asked for and reports the decoded size as the length (a probe), so an encoded answer can never be checked:
     an encoded 206 is never the result (a gzip 206 `bytes 29-52/53` decoded to exactly 53 bytes and overwrote a whole 2,000-byte
     file on the first GET), and an encoded 200, like a 200 without a length, is whole but unchecked. Anything else is thrown away,
     the result started again, and three of them end `download_incomplete`.
   - **It takes its name without replacing or removing anything** (`CloudResultPlace`, through `ExclusivePlacement.placeOwned`, the
     same placement as exports: an exclusive rename, else a hard link, else an `O_EXCL` copy): `stem.ext`, or the next free number of
     that series at that moment. A name taken by anything (a file, a folder with its contents, a name that differs only in case, a
     file SkyCut Beta or another process just placed) is never touched; names are never claimed only in memory. The placed file is
     the flow's own by device and inode (`CloudResultFile.file`): a flow that gives it up removes it with
     `ExclusivePlacement.discard`, only while it is still that file. Placing a WebM's editing copy and an upscale next to its
     original go the same way. (Replacing a file at the name once overwrote a whole file with a gzip 206 and removed a folder that
     had taken the name; two voice changes in SkyCut and SkyCut Beta overwrote each other's voice.) The download's own private files
     (its partial, a flow's temporary files) are removed by name only while they are regular files, never recursively
     (`CloudResultPlace.removePrivateFile`: a folder that took a `.part-*` path between two GETs was once removed with its contents).
   - **The system never follows a redirect** here: a 3xx with a Location is followed by the next GET, which counts as one, and later
     tries go to the target directly (three tries were once six GETs).
2. **An HTTP answer is never tried again as it is**, even when its body broke afterwards (a 403 whose body broke is a 403).
   - What URLSession does (local probes): an error answer whose body is cut (FIN or RST) completes **without** an error, with its
     status. An answer whose body stalls before any of it flows times out with its status held back: `task.response` is nil and the
     task's metrics carry no status either, only that an answer began. That held-back answer counts as an answer (a 500 whose body
     stalled looks the same): it asks the job for its current address once and goes there when it differs; the same address is
     never fetched again after it, so at most that one more GET, then the result is held.
   - **403 / 404 / 410** (the address expired or was withdrawn) asks the original job once for its current address (`renew`:
     `GET /jobs/{id}`, only a read) and tries it when it differs and a try is left. The same address again, a second refusal or a
     failed renewal ends the download as refused; the words say "also at the fresh address" only when a GET went to one.
     **Nothing is ever submitted again.**
   - Any other answer (a 500 too) and a connection that does not work at all (TLS, address) end it at once.
3. **Giving up, or a stop, is `SkyStudioDownloadFailure`**, an error of its own (it only comes after a job is done, never through
   `SkyStudioJobRun`); only `CloudResultDownload` builds one, and a flow stopped outside a GET says `.stopped(attempts:)` with the GETs
   it had sent:
   - kinds and codes: interrupted and could not connect are `download_network`, not whole is `download_incomplete`, refused (with its
     status) is `download_refused`, stopped is `download_stopped`, and this Mac could not keep it (moving the system's download in,
     placing it, the disk, an output folder that cannot be made: a flow says `.notSaved`) is `download_not_saved`; `download_attempts` is the GETs really
     sent (a stop once always said 0), all of a flow's GETs when it downloads more than one file (a voice change's stop during its
     background once said 1 of 2);
   - the AI gets the English `message`, the code, `download_attempts`, `download_error`, and a `next_step` that says the result was
     made, nothing more was charged, the exact way back to this job's result (below), and what a new call would do instead (a new
     paid job). Neither asserts the charge: billing may still be pending, and each job's own billing fields say it;
   - the user reads one line per kind (`SkyStudioDownloadWords`, English, 简体中文, Español): the result is ready on Sky Studio, what
     kept it from this Mac, nothing more was charged, and "use Download again on this task in the generation task list". It never
     suggests asking for the same thing again, and it names the network, never a proxy.
4. **The paid result is kept for Download again on its own job until it has come down**, whatever kept it from landing: the download
   gave up, it was stopped, it could not be saved here (a file where the output folder should be once ended the job and lost the way
   back), or a local step after it failed (an upscale's sound or save, a voice change's files). The job ends failed
   (stopped: cancelled) and its task row stays with the line and a **Download again** button. Download again reads the original job's
   current result first (fresh addresses for expired ones; when the job cannot be read now, the held result is used), then downloads
   it, only GETs, under the same AI job id (`AIJobs.reopen`, so get_job follows it). While it runs, asking again starts nothing more;
   if it fails again, the result stays held. Never charged again: no quote, upload, reservation or POST happens. Only the job's own
   identity reaches it:
   - generate_media (`SkyStudioGenerationRun`, the delivery in `SkyStudioGenerationDelivery`): the row's button, and generate_media
     called again **with that job's idempotency_key** and the same arguments, which answers `downloading_again` with the same job id.
     It stays held until the result is placed after its check (an image that decodes): a result that fails the check is a failed
     download, never an arrived one.
     The key is part of what a request is bound to, as before this PR, as SkyCut reads it: trimmed, the same at intake and in the
     receipt (a key sent with spaces, then copied from the receipt, was once refused as other inputs), or the one SkyCut made for a
     call without one, so the key it returned names that same request. It works after the row is dismissed: held results are registered by job id
     (`SkyStudioHeldDownloads`, released only once the result came down). An optional SRT that did not come down leaves the video
     saved with `caption_issue`, and that key fetches only the SRT;
   - official film generation and the official recovery: the row's button, and generate_media with the same film arguments and that
     operation's own key (its cached answer names the held job); a recovery after a restart reads the receipt as before. A film
     submission without a key is refused before anything is sent, so its next step never says that one is charged;
   - upscale (`UpscaleJob`, `UpscalePipeline.deliver`): the job's own task row; Cancel during the paid download keeps the job there,
     stopped and held. Sky Studio's charge reaches the day's books as soon as it is made (`onMade`) once its bill is final, from
     whichever field it sends (`UpscaleDelivery.charge(of:)`: the bill's net `credits_charged`, else the top-level one), and again
     when Download again's re-read carries a final charge the first answer did not; the saved upscale reports that same charge.
     While the bill is under review, a refund is pending or it is still reserved, the reservation stays (a bill under review once
     settled at its 72 of 75 and was reported as charged), also when the first download succeeds: the receipt says
     `billing_pending` with `credits_reserved` (never the quote as the charge), and get_job reads the original job again
     (`UpscaleJob.refreshBill`) until the bill is final, then the books and the receipt take that charge;
   - voice change (`VoiceChangeJob`): the job's own task row (the result stays on Sky Studio for 60 days); the job no longer loops on
     its own (that multiplied the GETs). Its files belong to its own cloud job: each takes its name on disk when it is whole
     (`VoiceChangeOutputName.places` → `CloudResultPlace`; the background numbers from 2 when its stem matches the voice's in case
     only), and a failure or a stop deletes only a file that download placed, while it is still that file and no open project's
     timeline uses it (two jobs once chose the same two paths and a cancel deleted the other's files; across SkyCut and SkyCut Beta
     a new job overwrote the old one's voice; a cancel deleted a file that had replaced its own). Its bill settles only once final,
     as an upscale's (`SkyStudioJobStatus.finalCharge`, get_job reads it again), and every receipt after that says the settled bill
     (a Download again once showed it pending again);
   - voiceover batches: the row's button runs the same local recovery as `add_voiceover resume=recovery_file` (only GETs the original
     jobs; `generate_missing` stays off), as a new job, from the record as it is on disk (a resume that already landed the voiceover
     leaves it inserted, so the row adds nothing); a user's stop during the batch download keeps the button. A batch file that does
     not decode is forgotten (and removed), so the resume downloads it again from its original job (a 4-byte WAV once made the paid
     batch unreachable); a batch recovered while its bill is under review keeps its unknown amount (`SkyStudioJobStatus.finalCharge`).
   - **Asking again for the same thing is a new request** (user, 2026-11-25: "an identical paid request sent again is a deliberate new
     version"): generate_media without that job's key (or with another), upscale_clip, change_voice and the upscale / voice change
     panels start a new paid job, even for identical input; nothing maps a new request to an old held job by its parameters (that
     once handed a 9:16 request the old 16:9 image, a Chinese voice change the old English one, and project B's upscale to project
     A's clip). The upscale inspector shows the download line but offers no Download again (it finds jobs by their source file). The
     panels' paid button is labelled "Make a new version" next to their own clip's Download again, and the 5th identical AI request in
     a row asks first: "Identical paid requests in a row" below.
   - Dismissing the row keeps generate_media's key as a way back; quitting SkyCut gives it up (the result stays in the user's Sky
     Studio library; a voice change's 60 days; voiceover's recovery file; the official receipt).

Checks:
- `DownloadRetryChecks` and `DownloadEdgeChecks` in `scripts/check-sky-studio.sh`, against the local server (`UploadServer.swift` serves
  results with an ETag and Range support):
  - one drop mid-body: the second GET resumes (Range, If-Range), every GET asks for identity bytes, progress never goes back, the
    file is byte-identical;
  - without validators the next GET starts again (progress back to 0); a reset then a cut then the rest;
  - three drops: interrupted after three GETs, nothing left, and a later download of the same address gets the identical file;
  - a short 206: thrown away (it never reads 100%) and the next GET fetches the whole result; a gzip 206 for the second half, and one
    decoding to exactly its total (`bytes 29-52/53`): never the result, three of them `download_incomplete`, the 2,000-byte file at
    the destination untouched; a whole gzip 200 takes the next free name beside that file; a gzip 200 the network broke starts again
    without a Range; an empty 200: never the result;
  - a folder at the name (with a file in it) and a name differing only in case are left whole, the result takes the next number; a
    folder SkyCut may not write, before the GET and once the result is whole, ends `download_not_saved` after one GET (the real write
    errors, which a reverse check maps back to a network failure);
  - a 403 whose body stalls: the job's fresh address at once; a 500 whose body stalls with the same address from the job, or with no
    way to ask: one GET; stalled at both addresses: two GETs, never a third;
  - a redirect, a cut, then the rest: three GETs; a redirect then drops: three GETs, not six;
  - a 403 renewed once to a fresh address that works; a 404 without renewal, a 404 whose body broke after its head, the same address
    again (never called a fresh one), a second refusal and a 500 each end refused; a TLS failure ends as could not connect; a stop
    mid-body, during the pause and during the second GET stops promptly, leaves nothing and says the GETs it sent;
  - the wholeness rule, Content-Range and redirect targets as pure checks;
  - `ImageResultChecks`: an image's check names its extension; a PNG header alone is thrown away and the next GET's image is saved,
    three of them end `download_incomplete` with nothing placed.
- `ExclusivePlacementChecks` (`swift run SrtFlowCoreChecks`, also on exFAT): `placeOwned` leaves a folder at the name whole and says
  which file it placed; `discard` never removes a file that replaced it.
- `HeldDownloadChecks` in `scripts/check-sky-studio.sh`: the key is part of a request's identity (trimmed; SkyCut's own key filled
  in); only that key's cached answer reaches the held job, which stays held while it downloads again and until it is released;
  another key is a new request.
- `scripts/check-voice-recovery.sh` (real App objects, fake Sky Studio):
  - `PaidToolEntryChecks`, through the tool entries with POSTs counted: generate_media's returned key downloads the held job's
    identical file with no POST after its row was dismissed, a key-less call and another key are each exactly one new POST, 9:16
    after 16:9 is a new job asking for 9:16; a key sent with spaces, sent back as the receipt gives it, is the same request; an
    output folder a file stands in for holds the result (`download_not_saved`, no file GET), and once it is fixed the job's own key
    downloads it with no POST; so does an output folder SkyCut may not write (after its one GET); upscale_clip from project B for
    project A's held source is B's own new job (A's clip untouched, A still held); an upscale saved while its bill is under review
    keeps 75 reserved with `billing_pending`, and get_job settles it at 72 once the bill is final;
  - `GenerationDownloadChecks` (held after three drops, held again after a failed Download again, nothing started twice, the key path
    after the row was dismissed, a stop with its one GET, empty answers, PNG headers held until the image is saved, a folder at the
    name left whole, a missing SRT), `VoiceChangeDownloadChecks` (the same change and Chinese after English are new jobs; the held
    row's Download again, a stop, an expired address; a bill under review kept reserved until get_job reads it final),
    `UpscaleJobDownloadChecks` (the books at 72 of 75 from each charge field alone and from Download again's re-read; 75 kept while
    the bill is under review, 72 once it is final; Cancel while downloading again), `VoiceoverDownloadChecks` (the row's recovery,
    never twice after a resume, a stop keeps the button), `OfficialRecoveryDownloadChecks` (through generate_media with film
    arguments and the operation's key: held, held again through a 503 while reading the job, then downloaded by that key, nothing
    quoted or submitted), `OfficialFilmRunChecks` (a real official film generation, its production plan and authority, held after
    three drops: its next step says a key-less film call is refused, never charged), `VoiceChangeOwnFilesChecks` (the background's
    stem never matches the voice's; cancelling a new change while the held one's Download again lands leaves the held one's files on
    the timeline; another process's file at the voice's name is never replaced or deleted; a voice called like the background lands
    as its own file; a stop during the background says both GETs, keeps a voice a timeline uses, never deletes a file that replaced
    its voice, and deletes a voice nothing uses); and the paid jobs of all these download checks give their job slots back (a held
    download, Download again, a stop, a pending bill never keep one: a slot goes back when the Sky Studio job ends).
- `runUpscaleDownloadChecks` in `scripts/check-upscale.sh`: a charge counts only once its bill is final (under review, a refund pending,
  still reserved: none), the bill's net first.
- `DownloadChecks` in `scripts/check-upscale.sh`: the charge handed over before any download (each field alone), held after three
  drops, Download again with no new upload or job, a stop held with its GETs.
- `checks/sky-studio-wiring/download-retry.sh` pins the single GET inside the loop, identity bytes, the answer read first, the
  held-back rule, the wholeness check, `renew:` on every paid download, holding until the result came down, the key in a request's
  identity, no lookup of a held job by parameters and no Download again on the tools or inspector (the panels' own-clip Download
  again is pinned in `repeat-requests.sh`), the rows' buttons, the hook's fence and the probe.

**Smoke tests against the real Sky Studio: `SRTFLOW_TEST_DOWNLOAD_DROPS=N`, debug builds only** (`CloudDownloadFault`, reached only
from `CloudResultDownload.fetch` inside `#if DEBUG`). The first N GETs of the process are cut once a quarter of the body (at most
256 KB) arrived: cancelled with the system's resume data and ended as URLError -1005, so the next GET resumes. A body that arrived
whole before the cut is still dropped (the next GET starts again); an HTTP answer stands. With `N=1` the job completes with the file
whole; with `N=3` it fails with the line and `download_network`, and Download again gets the same file with no new job. The hook's
checks (`checks/UploadFault/DownloadFaultChecks.swift`, in the `-D DEBUG` binary) and the release probe (`scripts/debug-hook-probe.sh`,
whose refusal of the debug build must name both hooks) are as for uploads.

Manual regression before a release (the checks cannot cut a real link):

- [ ] Turn Wi-Fi off for a few seconds while a generated video downloads: the row's download percentage pauses, then goes on from
      where it was (or from 0) and the job completes.
- [ ] Keep the network off through the download: after about 3 s the row shows the line in English, 简体中文 and Español with
      Download again, get_job has `code: download_network`, `download_attempts: 3` and the job's idempotency_key; network back,
      Download again: the same job id completes, the file is there and Sky Studio's billing shows one charge.
- [ ] With a held upscale and a held voice change, open their panels on that clip: Download again is the default button and the
      paid one reads "Make a new version (… credits)"; on a clip of the same source in another project, the panel offers only its
      usual paid button. ("Identical paid requests in a row" below has the panels' own checklist.)

### Identical paid requests in a row (2026-11-26)

User, 2026-11-25 (the coordinator's refinements approved on 2026-11-26): an identical paid request sent again is a deliberate new
version, a new paid job, charged; SkyCut only guards against a runaway loop (`SkyStudioRepeatGuard`, `SkyStudioRepeatWords`,
`SkyStudioRequestDigest`; backlog B47 / B51):

1. **Identity is the resolved request** (`SkyStudioRequestDigest`): the body SkyCut sends to Sky Studio (kind, model, prompt and every
   param it worked out: the aspect and resolution from the canvas, the duration, language, voice, every option), a character's
   revision, an upscale's source range, and each uploaded local file by its bytes (SHA-256; a file over 256 MiB by its size and 48 MiB
   of samples), in order and with its role. Never the tool's raw arguments (an output name or folder is not sent), the
   `idempotency_key`, `max_credits` or upload addresses. A call with an earlier job's key is that job (#554), not a repeat.
2. **In a row per project + tool**: identical requests to one tool in one opening of a project (`documentGeneration`), one after
   another. Calls to other tools in between do not break a run; a different request to that tool starts a new one. Only a request
   that started a job counts: a quote, a question, a refusal or a same-key call neither counts nor breaks a run. In memory for the
   App's run.
3. **The AI hears early**: from the 2nd request of a run on, the tool's result carries `repeat_request` (`identical_in_a_row`,
   `credits_each`, `asks_user_at` 5, `user_agreed`, a `note` to relay).
4. **The 5th asks once**, before anything is uploaded, reserved or submitted, through the gate in every permission mode: inside
   `SkyStudioJobGate.decide` (generate_media with its image operations, upscale_clip, manage_characters' create / headshot) or
   `voiceOneTime` (manage_voices design, also under a standing grant) as one question with the draft or fee question when SkyCut asks
   that anyway, so one token answers both and a token for the draft question alone never does; alone through `repeatConfirmation`
   right before the reservation (change_voice, which now takes `confirm_token`, and add_voiceover with a Sky Studio voice). Over the
   daily limit the result is `daily_budget_exceeded`, with no question. A yes covers the identical-request question for the rest of
   that run (until a different request), nothing more: a draft or fee question it was merged into is still asked for each identical
   request when its own yes covers only that one (this task's draft approval, a fee in ask mode), and the question says so; a
   project approval or a standing grant covers them. A no starts nothing (the same call sent again gets the same question).
5. **Panels are not counted** (a person's click is deliberate). After a failed download, the upscale and change-voice panels opened on
   that clip make **Download again** (free: that job's own Download again) the main button and label the paid one "Make a new version
   (N credits)" ("up to N credits" for a voice change), under one line saying which is which, in every UI language. The held job is
   the clip's own, in that opening of the project (`SkyStudioPanelHeldDownload`: an upscale job covering the clip, the voice change last
   started for it), never one found by a request's parameters or source file. An upscale held before a later upscale of the clip
   landed is not offered: it is no longer the clip's last, and its Download again would swap the older result in over the newer
   one (only its own row offers it; `UpscaleActivity.landedAfter`).
6. No money threshold: the daily credit limit caps expensive loops.

Not counted, by decision: the official film's submissions (each needs its own quote token from a separate quote with a seam review,
and a caller-chosen key, so it cannot repeat by sending a call again); voice_enroll one-time fees (Sky Studio merges an open build of
the same voice and language and charges once, and a built version has no fee); add_voiceover's recovery (`resume`,
`generate_missing`: the same job's batches); free writes.

Checks: `RepeatGuardChecks` in `scripts/check-sky-studio.sh` (counting, the words, identities with real files, the gate's questions in
both modes and what a yes covers in each, design under a standing grant and its yes approving the run); `RepeatRequestChecks` and
`RepeatPanelChecks` in `scripts/check-voice-recovery.sh` (the tool entries with POSTs counted: generate_media in both modes with the
same key and another project, upscale_clip's one merged question, add_voiceover's 5th and its token, change_voice's own question,
another language or voice, panels never counted, the panels' Download again after a failed download, not once a later upscale of
the clip landed); `checks/sky-studio-wiring/repeat-requests.sh` (where each tool counts, asks and adds the line; only the gate
approves; nothing on the panels' path counts; how the panels find a held job).

Manual regression before a release:

- [ ] Ask an AI client for the same image five times in one project: the 2nd–4th results carry `repeat_request`, the 5th asks in the
      chat in both permission modes, and after a yes the 6th and 7th start without asking.
- [ ] The panels' new buttons in English, 简体中文 and Español at the default window size: the line, Download again as the default
      button and "Make a new version (…)" not clipped (both panels put the paid button on its own row; `scripts/render-paid-panels.sh`
      draws them, though off-screen the default button is not tinted).

## 二、Sky Studio 那边实测的细节（2026-10-28 真服务器跑过 8 种活）

- `/uploads`：PUT 时**原样带上回答里 `headers` 的每一项**，少带或改了签名对不上。PUT 成功后 `file_url` 马上能读。`purpose`：`video`（mp4 / mov，≤ 200 MB）、`image`（jpeg / png / webp，≤ 30 MB）、`audio`（wav / mp3，≤ 15 MB），60 天后自动删。
- upscale：`params.source` 用**导出那个文件**探出来的宽、高、时长（两位小数）、fps，不用时间线上的数；服务器会自己再读一遍上传的文件，差太多回 `price_changed`。832×480、1.0 秒、24 fps 的片子 `/quote` 18、`/jobs` 扣 18。
- 图生视频：`params.aspect_ratio` 必须带（挑 `/models` 里离首帧最近的），不带在扣钱之前就 400；视频的形状跟着首帧走。
- 克隆（zonos2）：冷启动常在队列里等 3.5–4 分钟（queued、queue_position 0、phase_seconds 一直涨），所以 typical_seconds 是 240；连着发几个，后面的通常秒出。
- 第 4 个同时开着的任务回 429，error 里带 `limit: 3`、`running: 3`；同一个 idempotency_key 再交回同一个 job_id、不再扣钱。
- 旁白回 MP3，`words` 是字符级的时间（Eleven v4 的 timestamps 原样）；音效回 WAV，不满 3 秒按 3 秒收钱。

## 三、文件

| 文件 | 管什么 |
| --- | --- |
| `SkyStudioAPI.swift` | 请求：`/models`、`/quote`、`/uploads` + PUT、`/jobs`、`/jobs/{id}`、`/jobs/{id}/cancel`、下载成品（传文件经 `CloudTransferDelegate`：流着发 / 收、字节进度） |
| `SkyStudioUploadRetry.swift` / `SkyStudioUploadWords.swift` | A PUT the network breaks: which errors are tried again, the pauses, the `/uploads` ticket and when to renew it, the error after the last try (English and fields for the AI) / the user's localized line (section 1, "Uploads that the network interrupts") |
| `SkyStudioDownloadRetry.swift` / `SkyStudioDownloadFailure.swift` / `SkyStudioDownloadWords.swift` | A paid result's GET the network breaks: tries, pauses, which answers renew the address, one try's outcome, wholeness and redirect targets / the error after the last try (English and fields for the AI) / the user's localized line (section 1, "Downloads that the network interrupts"); the GETs themselves are `CloudMedia/CloudResultDownload.swift` |
| `SkyStudioHeldDownloads.swift` / `SkyStudioGenerationDelivery.swift` | Paid generation results held for Download again by their own AI job id until they came down (the job's own idempotency_key finds them after the row is dismissed) / a generation's delivery (download, image format, WebM copy, SRT, official receipt, music), which Download again runs again |
| `SkyStudioJob.swift` | 纯值：请求体（`/quote` 的那一份去掉 inputs、max_credits、idempotency_key）、报价、任务的状态、成品、取消的结果 |
| `SkyStudioModels.swift` | 纯值：`/models` 读成 `SkyStudioCatalog`（按 kind 找、上限、参数的取值） |
| `SkyStudioJobRun.swift` | 交一件活、等它做完：交之前领槽、满了等着再交、照 `poll_after_seconds` 问、断网几次不算、停的规矩；`SkyStudioJobError` |
| `SkyStudioJobSlots.swift` | 同时开着的任务按池领槽（全 App 一份）：两个池和服务器一样分、槽数照 `/me`、同一个池先来先得、等的时候被停就离队（第一节「领槽」） |
| `SkyStudioJobAccess.swift` | 交活之前要的两样：Key（`SkyStudioJobKey`：`.prompting` 只给用户点了按钮起的、`.silent` 别的都用）、`/models` 记一份（`SkyStudioCatalogCache`） |
| `SkyStudioSpend.swift` | 积分的每日上限和按天的账（`SkyStudioSpendStore`）、积分怎么写（`SkyStudioCredits`） |
| `SkyStudioJobGate.swift` | AI 起的活花积分之前那一关（先守每日硬上限，超了回 `daily_budget_exceeded`；预算内的草稿越档按权限模式发确认码，第十一节）；不问、只守上限的一次预留（`reserveWithoutAsking`：旁白、变声、面板 / 按钮起的） |
| `SkyStudioRepeatGuard.swift` / `SkyStudioRepeatWords.swift` / `SkyStudioRequestDigest.swift` / `SkyStudioPanelHeldDownload.swift` | Identical paid requests in a row: the run per project + tool, the words and token actions, the resolved request's identity (files by their bytes), the panels' own-clip held result (section 1, "Identical paid requests in a row") |
| `SkyStudioApproval.swift` | 确认码对应的完整请求身份、输入文件身份；摘要只用于显示 |
| `SkyStudioHeldCredits.swift` | 一单活记在本机积分账上的那一笔：没花出去退回（只退一次）、做完按实收换（实收记在预留的那一天，跨零点也不挪到今天，2026-11-11）；upscale 和生成共用 |
| `SkyStudioSubmission.swift` | 交上了没有、任务号是多少（分清「没交上就停了」和「交上之后停不下来」，get_job 报 `skystudio_job_id`）；upscale 和生成共用 |
| `SkyStudioGeneration.swift` | 纯值：generate_media 的参数换成 Sky Studio 的 kind / prompt / params（默认值、取整、用不上的说一句；目录没给取值时的兜底）、问句和状态行上的记号、离谁最近的画幅、成品的扩展名 |
| `SkyStudioImageOperation.swift` / `SkyStudioImageResult.swift` | 图片操作的离散移动 / 单图 / 倍率合同；下载后按实际字节确认格式并纠正扩展名，不重编码 |
| `SkyStudioGenerateTool.swift` / `SkyStudioGenerationRun.swift` / `SkyStudioGenerationActivity.swift` / `SkyStudioGenerationFrame.swift` | generate_media：工具（挑模型、问价、把关、回任务号）、任务（传首帧、交、等、下载）、状态行订阅的那张表、图生视频的首帧（宽高比、传哪个文件） |
| `SkyStudioVoiceCatalog.swift` | 纯值：`/models` 顶层的预设声音（属性按语言分开）、角色 → 预设、授权文案；声音模型记录上的一次性费用价目、Eleven 支持的语言、分批的字数上限（第十四节） |
| `SkyStudioVoiceLibrary.swift` / `SkyStudioVoiceAPI.swift` | 声音库：用户自己的声音（只认 `voice_…`，没有服务商 id）、长期授权的状态、建声音 / 加录音的请求体；`/voices`、`/voices/consent-grant` 的请求（第十四节） |
| `SkyStudioVoiceQuote.swift` / `SkyStudioVoiceResults.swift` / `SkyStudioVoiceRequests.swift` | 声音任务：`voice_plan`、每批的价、一次性费用；做完的结果（变声的两个文件、建 / 设计回的声音）和错误码；整段报价和每批 `/jobs`、建 MiniMax 版 / 设计 / 变声的请求、两个上传用途、语言提示（第十四节） |
| `SkyStudioVoicePick.swift` | 纯值：add_voiceover 的 `voice` 在 Sky Studio 上是谁（SkyCut 声音方案 4.3：默认预设、角色只认 `voice_roles`、`gemini:` / `eleven:` / 不带前缀的预设名、英式男声读非英文）、本机退档用哪个角色（第五节） |
| `SkyStudioVoicePlan.swift` / `SkyStudioVoiceoverStart.swift` | 一段旁白怎么交：报价之前分批、整段报价的请求，报价之后每批的请求（同一个 `params.plan`）、要不要本机转写（纯值）；回任务号之前的那几步：读 Key / 目录、认声音、量本机转写、整段报价、整体预留、起任务；任务里装不上转写模型时按「转写不了」再报一次价（第五节） |
| `SkyStudioVoiceReading.swift` / `SkyStudioVoiceTranscription.swift` | 报价之前定怎么读：合不合批、交哪个 model（转写不了的预设要字幕整段点名 eleven-v4）、字幕时间从哪来（纯值）；这台 Mac 转写不转写得了这种语言、装转写模型（第五节「字幕时间」） |
| `SkyStudioVoiceSplit.swift` / `SkyStudioVoiceSplitEstimate.swift` / `SkyStudioVoiceLineAudio.swift` | 批回到本机之后（纯值）：一批几句按词对回原文切开（不计较繁简）；没有词可对、这台 Mac 又转写不了时按字数估句界；一句的几片接成一条（采样率不一样换成一样的）（第五节「本机切句」） |
| `SkyStudioVoiceBatchQueue.swift` / `SkyStudioVoiceCloudBatches.swift` / `SkyStudioVoiceBatchBoard.swift` | 一段旁白的几批怎么拿到本机：按原来的顺序领槽、同时交，一批出了事后面没交的不再交（队列）；一批怎么交 / 只 GET 原单 / 下载、中途换备用（批次）；几批各走到哪一步（纯值：状态行和 get_job 的「几批好了 / 在跑 / 等空位」，第五节） |
| `SkyStudioVoiceLibraryTool.swift` / `SkyStudioVoiceRecordingTool.swift` / `SkyStudioVoiceDesignTool.swift` / `SkyStudioVoiceLibraryJob.swift` / `SkyStudioVoiceOneTimeStep.swift` | 声音库（声音 PR 6）：`list_voices`、`manage_voices` 的列、建 / 加录音（先问授权）、设计（先问一次性费用、起任务）、改名、删除；设计和建 MiniMax 版的任务；配旁白碰上一次性费用时问 / 跳过 / 起建的任务（[声音库](voice-library.md)第八节） |
| `SkyStudioVoiceStanding.swift` / `SkyStudioVoiceStandingNotice.swift` / `FullAccessConsentSheet.swift`（不在 SkyStudio 目录） | 全部权限下的长期授权（声音 PR 7）：声音那几件事此刻怎么问（`.ask` / `.standing` / `.once`）、`/voices/consent-grant` 的记 / 撤、升级时补记、打开全部权限时那段说明（价目从 `/models` 读）和设置里的那张（[声音库](voice-library.md)第八节第 7、9 条） |
| `SubtitleGen/QueuedAudioWindow.swift` / `VoiceLibrary/VoiceLibraryTemp.swift` | 配旁白的转写、检测录音语言要的 16 kHz 音频：读取在 `MediaReadQueue` 上（字幕生成那个写在 async 里的读取器不借）；声音库三种临时文件夹的名字和启动时的清理（[声音库](voice-library.md)第十节） |
| `VoiceChange/VoiceChangeSource.swift` / `VoiceChangeOrder.swift` / `VoiceChangeJob.swift` / `VoiceChangeLanding.swift` / `VoiceChangeOutputName.swift` / `VoiceChangeTool.swift` | 变声（声音 PR 9）：截这一段的声音、定语言和报价用的那一份、任务（传 → `voice_convert` → 下两个文件 → 一步落地）、落地的规则（纯值）、文件叫什么、AI 的 `change_voice`（[声音库](voice-library.md)第十一节） |
| `SkyStudioVoiceListing.swift` / `SkyStudioVoiceApproval.swift` / `SkyStudioVoiceLibraryErrors.swift` | 纯值：`list_voices` 回什么、声音库三件事的令牌绑什么和问句、错误码换成能照做的话（声音库用不了不退本机、删除时存储一时不可用再发一次） |

### 模型目录的缓存与换账户

`SkyStudioCatalogCache.cachedCatalog` 只读十分钟内、时间未倒退的热目录，不发 HTTP；
新制作 render 要求先显式取得公开目录，已有制作计划的读取和原样保存不依赖联网。
换 Key 的 `forget` 推进 invalidation epoch；旧异步加载既不能迟到回填 stored，也不能在 defer 清掉后继 loading。
旧调用者可收到它自己那次结果，但共享缓存只认当前 epoch。回归及反向证据见
[换 Key 后旧目录回填](../bugfixes/2026-11-04-catalog-cache-key-change.md)。

## 四、谁在用

- **upscale**（6a-2，2026-10-28）：面板和 `upscale_clip`，规矩见 [视频 upscale](video-upscale.md)。模型从 `/models`（`SkyStudioCatalogCache`：这一次运行里 10 分钟内不再问，换了 Key 作废）；
  价问 `/quote`；`params.source` 照送上去的那个文件探；Key 面板起的可以弹授权框、别的不弹（`SkyStudioJobKey`）。
- **积分的每日上限**（`SkyStudioSpendStore`，默认 1,000 积分 ≈ 原来 fal 那一档的 10 美元，设置 → Sky Studio 里改）：2026-11-01 起是硬上限（第十一节）。
  AI 起的过 `SkyStudioJobGate`：超了回 `daily_budget_exceeded`、什么都不起；预算内的草稿越档在请求批准模式下发确认码（和删文件同一套 `AIConfirmations`；用户原话点了名的规格、本工程批准过的不再问，[统一设置](workbench-and-settings.md)）。
  面板起的面板本身就是确认：超了那一行标红、按钮灰着，开跑时再核一次。做完按实收改账，没花出去的退回。（2026-11-01 之前超了是发确认码问一次、面板只标红，[案例](../bugfixes/2026-11-01-ai-approval-and-draft-budget.md)。）
  账按本地时区的自然日，`DailySpendLedger` / `DailySpendPolicy` 是共用纯值，序列化格式保持不变。
  **确认码绑完整请求**（2026-10-29，`SkyStudioApproval`）：kind、model、prompt、全部参数 / 输入、精确报价，加首帧或原片的文件身份和落点；
  生成还绑文件夹 / 名字，upscale 还绑源范围 / 被替换的段 / 工程。显示摘要只给人看，不能拿它当 action；提交的随机 key 不参与。
  同一件事重问回同一码，换 kind / 提示词 / 参数 / 输入 / 价格就另发，串码不消费、不记账。
- **生成**（6b，2026-10-30 更新）：`generate_media` 收可选 `model`，不再取目录第一条；能力、默认时长 / 分辨率 / 画幅只读 `/models`，价格只问 `/quote`。
  图片亚洲人物、地点或文化主体优先 Seedream 5 Flash；非亚洲、混合、不明确优先 Nano 2。按主体判断，不按提示词语言；AI 用 `image_context` 表达判断。
  普通视频依次 H3、Omni 1.2 Flash、Veo Fast、Seedance 2.0；明确不计成本 / 时间追求最高质量才 `quality=highest`，用 Seedance 2.5。
  2026-11-10（Sky Studio PR #245）：Omni 的公开 id 换成 `gemini-omni-1.2-flash`（3–15 秒，首尾帧 3–10 秒），`veo-pro`（Veo 3.1）下架。
  自动挑模型只挑 `/models` 列着的 id，顺序里写旧 id 会悄悄跳过那个模型（`SkyStudioModelPolicy`，`ModelPolicyChecks` 钉着）。
  点名模型优先；默认只从完整兼容输入的候选里挑。没有兼容模型就报告，不能丢引用、裁短时长来凑。
  `get_status models=true` 是只读目录（可 `model=<id>` 过滤），回所有默认值和输入限制，不生成、不记账。
- **参考素材**：`image` + 可选 `last_image` 是首尾帧；`reference_images` / `reference_videos` / `reference_audio` 是有序多模态引用，不能和首尾帧混用。
  图片生成也能收多张参考图。所有路径先过同一份 `confirmReading`，再测量、按目录检查数量 / 字节 / 长度 / 组合限制；图片转码走 `MediaReadQueue.analysis`。
  例：H3 多模态最多 9 图 / 3 视频 / 3 音频，但总数最多 12，音频不能独用；首尾帧只有 2 图。H3 多模态支持 2K / 4K，首尾帧不支持。
  限制只从服务端读，不能抄一份常量冒充模型能力。报价带实际图片数量、参考视频总秒数；有序上传后经 `inputs.references` 原样发；审批身份绑所有本机文件与顺序。
  服务端自己探真实素材并在扣费前核对 `max_credits`。成品下载到「生成」文件夹，作品库也永久保留。
  Since 2026-11-23 a reference image goes up unchanged when it meets the strictest published limits of the chosen model and its
  fallbacks (`fit_images` in `/models`), and is otherwise converted, re-encoded or downscaled just enough, never upscaled; since
  2026-11-24 a total for all the images of a request (`max_total_image_bytes`) is shared, the largest made smaller first
  ([Reference-image fitting](reference-image-fitting.md)); videos, audio and documents go up as they are.
- **不自动替换**（2026-10-31 用户要求，覆盖 10-30 的自动切模型策略）：任何模型失败、拒绝或状态未知都不自动重生成、切模型或重放收费 POST。
  `auto_fallback=true` 明确拒绝，false 只为旧客户端兼容。用户另行批准的新生成使用新 key / 新预算。`get_job` 在本机任务结束后也只 GET 原服务器任务，更新 billing 与原结果地址。
- **变声**（声音 PR 9，2026-11-11）：`change_voice` 和片段右键的面板，规矩见 [声音库](voice-library.md)第十一节。kind `voice_convert`、`model: auto`
  （服务器用 `chatterbox-hd`，出错自己换 `chatterbox`，结果的 `model` / `fallback_used` 照报）；先 `/quote`（`params.source.seconds`，可带
  `params.target_language`），过每日硬预算（只判这一样、不问），再传 `voice_convert_source`（单声道 WAV，≤ 35 MB）、交一次 `/jobs`
  （`inputs.source_audio_url`、`max_credits` = 报价）；在声音池领槽；结果是两个文件（`voice_url`、`background_url`，留 60 天），下到原素材旁边；
  账按结算证据改。任务浮层里是一行 `SkyStudioMediaStatus`（音频）；没有恢复记录。
  2026-11-21: `params.skip_separation` (a direct change: only Chatterbox HD runs and is charged, the result is `voice_url` alone, the quote's
  `voice_plan.skip_separation` must confirm it) and the job end code `separation_failed` (the separation kept, the conversion returned; a failed
  job is settled at its net charge): [voice library](voice-library.md) section 11 item 12.
- **清单**（2026-10-30）：`generate_media`、`upscale_clip` 都属于 `skystudio` 提供方，但不再按 Key 隐藏；工具及总说明末尾的「Paid」一行始终存在。
  Key、套餐、积分都在执行时核对；不能要求客户端在会话中添加 Key 后重新发现工具。`SkyStudioAccount.hasKey` 仍同步小文件供旧 helper 使用；
  新清单给旧 helper 不携带过滤条件，新 helper 读取旧清单也不隐藏。旧 fal Key、模型、设置、网络路径已删除。

## 五、云端旁白与失败恢复

云端配音（6c，2026-10-29）由 `SkyStudioVoiceoverRun` 执行；本机 Kokoro / macOS 仍走原来的同步路径。2026-11-10 起（声音 PR 3，[SkyCut 声音方案](../plans/2026-11-09-voice-features.md) 4.2–4.4、8.4）：

- **认声音**（`SkyStudioVoicePick`）：不点名 = `/models` 里 `default: true` 的预设（现在是 `gemini:Charon`）；角色只认 `voice_roles`（本机不再抄 Eleven 的角色表）；
  `gemini:<名字>` 或不带前缀的预设名；`eleven:<名字>`；英式男声读非英文改用那种语言的男声角色并说一声。声音库的 `voice_…`（声音 PR 6）：
  读稿 kind `voice_clone`、`params.voice` 原样，**从不退本机**（Key / 目录 / 报价读不到、声音库用不了都报错、一分不花）。
  `model` 不给是 `auto`（服务器选，`voice_plan` 原样报给 AI）；点名的要是 `/models` 里这个 kind 的模型。
- **先报价、再回任务号**（`SkyStudioVoiceoverStart`）：静默读 Key → `/models`（`SkyStudioCatalogCache`）→ 量这台 Mac 转写不转写得了这种语言、定怎么读
  （`SkyStudioVoiceReading`，下面「字幕时间」）→ 分批（下面「合批」；上限是这个 kind 下各模型 `limits.max_characters_by_language` 里最小的，`model: auto`
  时还不知道选哪个）→ **整段 `POST /quote` 一次**（`params.batches`、拉丁字母的非英文稿带 `params.language`；读稿不再发 `language_code`）→ 核对报价
  （有 `voice_plan`、批数对得上；报价要一次性费用（`one_time`，声音库的声音要先建 MiniMax 版）时交给 `SkyStudioVoiceOneTimeStep`（声音 PR 6）：
  `skip_one_time=true` 照 selection 里不花钱的那个读；没带就经 `SkyStudioJobGate.voiceOneTime` 问（全部权限 + 长期授权不问，声音 PR 7）；点过头 / 不用问就记账、起 `voice_enroll` 任务回它的任务号，
  做完叫 AI 再调一次；别的一次性费用不交）→ 要转写的记下语言，模型没装的交给任务在交第一批之前装 → 按每批的 credits
  整体预留：不够当场回 `daily_budget_exceeded`、什么都不起、不换声音 → 起任务，回 `job_id`、`voice_plan`、`voice.note`、`credits` / `credits_expected`、
  要字幕时定下的 `subtitle_timing`。
  一次性费用要在花钱之前问（决定第三节第 4 条），所以报价不能留在任务里；只多一个请求（一段一次）。
- **退本机只在付费请求之前**：读不到 Key / 目录 / 报价（断网、5xx、Key 不认、目录还没有声音）就当场换本机的声音（角色照旧，预设按它在这种语言里的性别挑角色，
  没点名用旁白角色 `zh_male` / `en_male`），`voice.note` 说为什么；服务器明说这个请求不行（4xx 除 401 / 403 / 426 / 429）原话转给 AI、一分不花、不换声音；
  每日硬预算不足不换声音（2026-11-01 定）。任务里不再退本机。
- **整批预留、逐批结算**：每批 `/jobs` 带同一个 `params.plan`（`voice_plan.selection`，整段一个模型）、这一批报价的 credits 当 `max_credits`、各自的幂等 key；
  每批复用 `SkyStudioJobRun`、同一幂等 key 重试。未提交的退回，取消 / 失败明确没花钱的退回且只退一次；提交结果未知的保留账，报告 `credits_unknown`、
  `submission_keys` 和已知服务器任务号，不自动重生成。每批实际跑的模型和服务器有没有在这一批里换备用（`fallback_used`）记进恢复记录、`get_job` 报。
- **几批同时交**（2026-11-10 声音 PR 4，SkyCut 声音方案 8.2–8.4）：任务里先把要的几批都拿到本机（`SkyStudioVoiceBatchQueue`），再按原来的顺序切句、
  对字幕，全部好了一次落地。要交的批按原来的顺序在声音池领槽（第一节「领槽」；服务器还没有声音池时是共用池），领到一个交一个、几批同时跑，回来的顺序不管；
  有原单的只 GET、下好的直接用，都不领槽。**一批出了事**（没做成、结果说不准、下载失败、工程换了）：还没交的不再交（留成 missing、预留退回），交出去的等它们
  做完、音频照样存进恢复记录，然后以第一件事结束（可恢复）；先记下出了事、再还这一批的槽，排在后面的批领到槽时一定看得见。用户停：等槽的离队，交上的照
  第一节「停」。**停下之后结果那句话逐批说清**（`SkyStudioVoiceStopSummary`，2026-11-10，[案例](../bugfixes/2026-11-10-voiceover-stop-reports-one-batch.md)）：
  按 `batch_index` 说每一批是做完了（恢复直接用、不再花钱）、在 Sky Studio 已经开始了取消不了（积分可能花了、恢复只取回原单）、开始之前停下（积分退了）、
  还没交（没花钱）、还是交了没拿到任务号（结果不明、不会再交）；以前只有最先出事的那一批的话，哪一批先出事看调度。只有一批的照旧用那一批自己的话。
  状态行写「几批好了 / 共几批 · 几批在跑 · 几批等空位」（`SkyStudioVoiceBatchBoard`，不造百分比；只剩一批时照那一批的阶段），`get_job`
  报 `batches_done`、`batches_running`、`batches_waiting`。
- **中途换备用**（8.4）：某一批做完说服务器在它里面换了备用（`fallback_used`），还没交的批（包括明确没扣钱、要重交的）改带 `voice_plan.fallback.selection`
  （服务器合同：它自己的 `fallback` 是 null；每批报的 credits 本来就按默认和备用里预留大的那个算，照样当 `max_credits`），已经做好的、已经交出去的不重做；恢复记录照记下的 `fallback_used` 现算
  （`pendingSelection`，不加字段），恢复补批次也照它再报价。各句不全是同一个模型时结果带 `line_models`（每句的 `model`、`fallback_used`），`voice.note`
  说前后可能听得出差别、要统一只能整段重读（另报价），`next_step` 叫 AI 先转告。
- **备用要先花一次性费用**（任务结束码 `fallback_needs_one_time`，带 `one_time`，钱退了；SkyCut 声音方案 4.5）：这一批停下、留成 missing，别的批照上一条收好，
  任务以可恢复的 `failed` 结束，`failure.one_time` 原样给 AI。**问用户（声音 PR 6，`SkyStudioVoiceFallbackFee`）**：结束那一刻补上价（结束码没带就 `/quote`
  一次 voice_enroll）和声音（照恢复记录），记进恢复记录（`fallbackFee`），经 `SkyStudioJobGate.voiceOneTime` 发问句和 `confirm_token` 并进 get_job；
  `resume` + 那张令牌 = 过闸记账、起 `voice_enroll` 任务，做完 `resume` + `generate_missing=true` 读没做成的几批（MiniMax 版有了，默认再出错服务器能换上备用）；
  `resume` + `skip_one_time=true` = 不建、照原来的选择重试（同 `generate_missing=true`）；普通 `resume` 照旧只恢复已有的、这一笔留着等答复（get_job 再给一遍同一个问题、同一张令牌）。
  `resume` 那一次要是先问了「读别处的文件」，令牌就不当这一笔的答复。问不了（读不到 Key、报不出价）就照旧只说重试的办法。
  **这一笔在建的那一单被 Sky Studio 受理之后才清**（2026-11-11，[案例](../bugfixes/2026-11-11-voice-library-review-followups.md)）：受理之前没做成
  （改价、断网、等不到槽）问题留着、普通 `resume` 再问；`price_changed` 把新价记进恢复记录；这个声音这种语言的 MiniMax 版已经在建
  （早先点过头的那一单）就跟着它、不再问不再记账（[声音库](voice-library.md)第十节）。
  **全部权限 + 长期授权**（声音 PR 7）：不问，结束那一刻直接建（每日硬预算照拦），get_job 带 `enroll_job_id` 和 `full_access`，工程的提示条说一句；
  还没有长期授权就照上面问一次、问句带打开全部权限时那段说明、点过头补记。
- **旁白词时间**：`SpeechWordTimes` 拼接所有字符 chunk，时间都是全局秒数，跨 chunk 的词继续拼；坏的后半段不能只丢掉后半段。转成字幕时按实际解码时长夹住尾端，开始已超时长的词丢掉，20ms 最短词不能突破音频尾巴。
- **合批**（声音 PR 5 起普通旁白和声音库的声音一样，方案 8.1）：这台 Mac 切得开（转写得了这种语言）、或者读的模型报字的时间（eleven-v4），`SkyStudioVoiceBatch`
  就按上限装批，整句往里装、**批只在两句之间分**；切不开的一句一单（要不要字幕都一样）。一句本身超过上限：先在句末标点（。！？.!?）分，一个句子都放不下才在逗号类、
  空白分，再不行才按字切；同一句放得下的几个句子留在同一片里（原文照抄）。计数用 Unicode code points（`unicodeScalars.count`），保持完整字形，包含句间换行。
  **上限按每句自己的字**（2026-11-10，`SkyStudioModel.characterLimit(text:)`）：服务器按每一批自己的主要语言卡、不是整稿的，哪种算主要是它按语速估的，
  SkyCut 不抄 —— 取这一句里出现了的每种文字（汉字 `zh`、假名 `ja`、谚文 `ko`、别的 = 表里其余的键）的上限里最小的，一批的上限是它装着的几句里最小的
  （[案例](../bugfixes/2026-11-10-voiceover-review-followups.md)）。
  长句拆片记原句索引，不按每句收一次钱。参考录音不再随读稿上传：`clone_from` 2026-11-10 去掉了，参考进声音库（[声音库](voice-library.md)，声音 PR 6）。
- **本机切句**：一批几句、模型又不报字的时间时，用这台 Mac 的转写和 `SubtitleCueWords` 字符对齐认出每句是哪几个词，每句必须覆盖足够原文；
  不按字数猜时间。切不准保留完整批次文件并报错，禁止再次收费生成来掩盖失败。eleven-v4 读的批按它报的字符时间切（同一个 `SkyStudioVoiceSplit`），不转写。
  **Where a cut goes comes from the audio, never from the word times** (2026-12-10, [case](../bugfixes/2026-12-10-voiceover-batch-cut-inside-words.md)):
  the recognizer folds the pause before a sentence into that sentence's first word and ends the sentence before it 0.1–0.5 s early, so the
  gap between two lines' word times sits before the real pause, often inside the last word (79% of the cuts on the user's Mac until then).
  The pause (a quiet run of 0.1 s in 10 ms windows under `AIVoiceWords.silenceRMS`, measured whole, and only one the earlier line's
  last word sounds before, where that word was heard: never a comma pause folded into it, never the rest of the previous pause) is searched from the start of the earlier line's last word to the end
  of the later line's first word, and the one ending nearest the later line's first word wins, the earliest of equals
  (`SkyStudioVoiceSeam`): never the longest, since a comma pause folded into either boundary word can be longer. Only with the
  model's exact times (`timing` provider) does a pause spanning the gap between the two words' times win first, with 50 ms of
  tolerance at the later word: this Mac's times run early, and that gap sits on a comma pause (CXVO1–CXVO4). Where two lines meet with no such pause, the cut goes in the quietest full 10 ms window
  there (with fewer than three, where the words' times meet) and both lines are reported (`unclear_seam_line_indices` in get_job and the result, a sentence in
  `voice.note`, `next_step`) so the user listens there; the two lines are never merged into one clip (user, 2026-12-10: the less
  error-prone of the two, one clip per line is what subtitles, recovery and landing rely on). Each slice keeps its line's words by text
  (`Slice.words`, by its letters): the later line's first word starts before the cut and must not land in the earlier line's subtitles.
  A very short batch shrinks each line's minimum piece and word times that overlap in order are searched: paid audio never gets stuck.
  切句在几批都拿到本机之后按原来的顺序做（一句可能跨两批）；前面那批这一次没让补（missing）就停在那里，后面的留到补齐了再切。
  **付过钱的声音不许在本机卡死**（2026-11-10 审查后定的三条，各有案例）：
  - 对字不计较繁简（`foldsChineseScript`，切句和 `SpeechWordAlignment` 同一个口径）；问这台 Mac 转写用哪种语言时带字形
    （`AITextLanguage.speechLanguage`：繁体稿是 `zh-Hant` → zh_TW 的模型；`input.language` 的 `zh` 只管目录上限、预设、语言名）。
    [案例：繁体稿切不开](../bugfixes/2026-11-10-traditional-chinese-batch-split-fails.md)。
  - 一句的几片采样率不一样（一片 Gemini 的 24 kHz WAV、一片换了备用的 Eleven 44.1 kHz：几批同时交，换备用只管得到还没交的批）：
    都换到高的那个再接（`SkyStudioVoiceLineAudio`，时长不变、词的时间不动），不报错。
    [案例：两半接不起来](../bugfixes/2026-11-10-long-line-halves-with-different-sample-rates.md)。
  - **计划里定的是这台 Mac 转写不了**（`plan.reading.transcribes == false`）而一批有几句：不去转写；模型报的词切不开（`words` 是 null、
    字数对不上、时间倒退、对不回原文）就按字数估句界（`SkyStudioVoiceSplitEstimate`：估的位置前后找最长的安静窗），这几句记
    `estimatedSplit`、`get_job` 和结果报 `estimated_split_line_indices`、`voice.note` 叫 AI 转告用户听一下头尾。转写得了的 Mac 上
    切不准照旧报错、能恢复（重试有意义）；只有重试多少次都一样的这条路才估。
    [案例：拿不到字的时间卡死](../bugfixes/2026-11-10-packed-batch-without-word-times-stuck.md)。
  - **转写得了、但这一批就是对不回原文**：第一次照旧报 `local_split`、能恢复；恢复记录记下这一批的 `splitFailures`，**第二次**还切不开
    就同样按字数估、结果照样报 `estimated_split_line_indices`，`voice.note` 说试了两次（同一段音频、同一个模型，再试多少次都一样；
    2026-11-11 审查的残留，`PaidAudioChecks.neverMatchesChecks`）。
- **字幕时间**（声音 PR 5，方案第七节；约定第 5 条：由 SkyCut 定，服务器只照点名的模型读）。`subtitle_timing` 报在回任务号、`get_job` 和落地的结果里：
  - `provider`：模型报的字的时间（eleven-v4，本机的 Kokoro / macOS 声音的词标记）；`aligned`：这台 Mac 转写成品再对齐；`estimated`：按字数估，可能差半秒左右，
    `voice.note` 叫 AI 转告；`mixed`：几句不一样，`subtitles.estimated_line_indices` 列出估的那几句。
  - **字幕的字永远是稿子的字**：转写听成的、模型报的词都只是时间的来源，每句都先对到原文上（`SpeechWordAlignment`：原文按 `SpeechWordTokens` 切词，
    时间照对上的字取；对上的字不到原文字母数字的 65% 算对不上）。[案例：字幕显示的是听成的字](../bugfixes/2026-11-10-voiceover-subtitles-show-transcribed-text.md)。
  - 「这台 Mac 转写得了」= macOS 26、SpeechTranscriber 支持这种语言（`SkyStudioVoiceTranscription`）；模型没装也算，**任务在交第一批之前明着装**
    （和生成字幕同一个 `ensureModel`；状态行「准备本机转写 N%」、`get_job` 的 `local_step` / `local_step_percent`）。装不上当作转写不了：还一分没花，
    照下一条重新定、**再报一次价**（`SkyStudioVoiceoverStart.withoutTranscription`），先在 `prepared` 上原地退掉第一笔预留、再留新的，`voice.note` 说为什么。
  - 转写不了又要字幕：预设声音整段点名它的备用模型（`voice_presets[].fallback.model`，现在是 eleven-v4，服务器换成这个预设的 Eleven 声音，一段里不出现两种声音；
    `voice.note` 说声音不一样了）；eleven-v4 也不读这种语言（`/models` 的 `languages`）、点名了别的模型、声音库的声音（换了就不是那个人）都按字数估（`SpeechWordEstimate`：
    开口和收尾按响度找，中日韩一个字 / 数字一份、字母 0.3 份、句末停 2 份、逗号类停 1 份）。
  - 一句对不上（或长句跨批时有一片没拿到词）：这一句按字数估、整段不失败；一批几句切不开仍是上面「本机切句」的规矩。恢复时照记录里定的（`plan.reading`）：
    当时转写不了的不再去试。
- **落地**：各句都经 `AIAudioFileWriter.writeVoiceover` 写到配音目录；Lines without a given start go back to back (`AIVoiceoverPlacement.cloudGap`,
  user 2026-12-10): the audio already holds the pauses, inside a batch the voice's own and around each request the silence it starts and ends
  with (measured 0.1–0.3 s and 0.2–0.4 s); the 0.3 s gap is for this Mac's voices only. 最后核对原工程和 generation，一次 `AIUndoGrouping.step` 同时入轨 / 字幕、记本轮改动、未保存工程落盘。工程已换 / 关闭只留文件，不改别的工程。`get_job` 报批次、阶段、服务器任务号、文件和已收积分，**运行中和没做成之后也带 `voice`**（名字、`note`：任务里重新报过价、整段换了读的模型时 AI 看得到为什么；点名的模型读的是预设的替身时 `note` 说实际是谁读的）；状态行与生成共用 `SkyStudioMediaStatus`。

**2026-11-01：后续本地失败不否定已成功的生成。**

- `SkyStudioVoiceCheckpoint` 将原始输入、原工程、原播放头、每批原文 / 原句索引、请求 key、服务器任务号、成品地址与元数据、完整原音频、本地切点 / 词时间、已完成成句文件和入轨回执记在配音目录的 `Voiceover-<UUID>.recovery/voiceover-recovery.json`。目录 700、记录 600；串行原子写，IO 经 `MediaReadQueue.voice`。原始批次不再由临时目录 defer 删除。
  **version 2**（2026-11-10）：另记整段报价时服务器的选择（`plan.voicePlan`，每批的请求带着它）和每批实际跑的模型、`fallback_used`；**只认 version 2**（只有用户本人在用，升级前没做完的配音先做完或放弃，用户 2026-11-09 定）。
  声音 PR 5 加的都是可选字段、版本号不变：怎么读（`plan.reading`）、每批的词从哪来（`Analysis.timing`）、每句的字幕时间（`Output.timing`）。
- POST 前先持久化 `submitted`；云端成功先持久化原结果，再下载，再做本地分析；成句完成即保存进度。长句跨批时保留原音频与分析，恢复按批次原序重建未完成句；已完成句子不重复写文件。付费生成不在分句 / 字幕重试路径上。
- `failure_stage` 区分 `cloud_generation`、`local_split`、`subtitle_alignment`，另有 `download`、`file_write`、`checkpoint`、`insertion`。要求字幕但没有可信词时间时明确留待恢复，不能把“音频成功但无字幕”当整项成功。
- MCP 继续用 `add_voiceover` 和 `get_job`，不增加平行任务系统。`add_voiceover {resume: <recovery_file>}` 默认仅处理已有音频或 GET 已知原单，不重新报价、上传或 POST 生成；完整原音频在本机时连 Key 都不读。`generate_missing:true` 才会为明确未生成的批次报价 / 预留 / 提交。两种调用都回新 `job_id`，用 `get_job` 等；同一恢复文件并发请求复用正在跑的任务。
- `generate_missing` 补没生成的批次：照记录里的选择（`model: auto` 时 `params.plan` = 那份 `selection`）把这几批再报一次价、整体预留，只换这几批的 `max_credits`；
  服务器回的选择和记录的不一样就一批都不交（恢复不重新选模型，SkyCut 声音方案 8.4）。
- “未生成”只能是从未提交，或失败 / 取消有明确无扣费、全退证据且没有成品。未知结果有原单号只复用 `SkyStudioJobRun.resume` GET 原单；无原单号保留原 key 待核查，显式补生成也不重放它。成功后下载 / 本地处理失败不能退款、不能退回 missing。
- 结果给出 `recovery_state`、`completed_line_indices`、`pending_recovery_line_indices`、`not_generated_line_indices` / `not_generated_batch_indices`、`unknown_batch_indices` / `unknown_line_indices`（结果不明的那几批的句子，2026-11-10 起；以前哪个句子列表都不列它们）、每批 `parts`（原文与 `line_index`）、原音频 / 成句文件、原单身份与可执行 `recovery.arguments`。列表中的索引从 0 起；顶层历史 `batch_index` 仍从 1 起。可恢复的未完成任务仍以 `failed` / `cancelled` 结束，通过 `recovery_state` 与方法继续，不能再次提交原稿。
- 入轨仍复用 `AIVoiceoverTool.plan/apply`、`AIVoiceoverSubtitles`。提交前先写稳定的片段 UUID；提交完成记回执。重复恢复不再插入，用户之后撤销也不自动补回；工程已存在那组 UUID、但最终回执没写成时认已有插入，不再生字幕。只存在部分 UUID 时拒绝自动补插，交还现有内容让调用方检查。
- 恢复记录与音频是用户输出，持续保留；记录不是整份工程备份。已保存工程可在重开后按原路径核对恢复；未保存工程只能认原运行代号。收到结果前就退出且没有服务器任务号的未知提交不能凭 key 自动查单（服务端没有该端点）。

仍未实施：
- App 启动时自动枚举 / 接管全部历史云任务（旁白现可显式传恢复文件取回已记下的原单）。
- 第 7 刀已删除旧 fal 路径；`CloudMedia/` 保留阶段、状态行、传输和每日账，历史工程的 `costUSD` 用 `USDollarText` 显示，不改工程字段或身份键。

## 六、守卫

- `scripts/check-sky-studio.sh` 第 7 组（`checks/SkyStudio/JobChecks.swift`、`JobRunChecks.swift`）：`/models` 照合同的样例读（认不出的 kind 留着、没有 id 的跳过、上限和取值）；`/quote` 去掉 inputs / max_credits / idempotency_key、读回 credits / typical_seconds / plan、没有 credits 不算回答；`/jobs` 带上 inputs / max_credits / idempotency_key、这一个请求等 120 秒、202 读成排队中；做完的状态和成品（null 的宽高是不知道、克隆的过期时间、旁白的字符时间原样）、没做成的两种写法、认不出的状态；任务号只当一节路径；取消的两种结果；`/uploads` 之后 PUT 只带服务器给的头、不带 Key、文件原样、进度只升不降到 1；下载成品不带 Key、下到一半不留半个文件。`SkyStudioJobRun`：一路做完（每一份都报、照服务器说的间隔问、夹到 2 秒）、满了等 15 秒用同一个 key 再交、提交断网只 POST 一次并保留原 key、问的时候断网几次不算 / 连着 10 次才算、没做成 / 做完没成品 / 认不出的状态 / 余额不够（服务器的话原样）、停的三种（排队中退钱、开始了取消不了、取消没送到）且后两种把任务号交出去接着查、服务器那边已经取消、等太久；接着查到底（问到 done / failed 就停、不下载不取消、照服务器说的间隔、断网几次照问、连着 10 次问不到就算了）。全程走假协议，不碰真的网络。
- `scripts/check-sky-studio.sh` 第 8 组（`SpendChecks.swift`）：积分的每日上限默认 1,000、额度内照做 / 超了不做、记账退回按那一天、上限夹住取整、存下来读回来一样。
- `scripts/check-sky-studio.sh` group 13 (`UploadRetryChecks.swift` with `UploadServer.swift`, a real local 127.0.0.1 server and no proxy):
  uploads the network interrupts, as listed under section 1, "Uploads that the network interrupts". `checks/sky-studio-wiring/upload-retry.sh`
  checks that there is one PUT and how each job that uploads is wired. Downloads the network interrupts (`DownloadRetryChecks.swift` and
  `DownloadEdgeChecks.swift`, the same server) and their wiring (`checks/sky-studio-wiring/download-retry.sh`): section 1, "Downloads that the network interrupts".
- `scripts/check-sky-studio.sh` 第 9 组（`GenerationChecks.swift`）：generate_media 种类的词表和 `SkyStudioGeneration` 对账、每种的默认值（画幅跟画布 / 首帧、
  目录没给取值时视频 5 秒 768p、音效 5 秒 wav、音乐纯音乐不给时长）、秒数取整、用不上的参数说一句不送、请求体（首帧放 `inputs.image_url`、`/jobs` 才带 `max_credits`）、
  问句和状态行上的记号、离谁最近的画幅、成品的扩展名。
- `checks/sky-studio-wiring.sh` 第 6、7 条：交任务 / 取消只经 `SkyStudioJobRun`；认证头只在 `SkyStudioAPI.request()` 里写一次。第 6b 条（声音 PR 4）：
  领槽只有 `SkyStudioJobRun.run`（交之前，`resume` 不领）和 `SkyStudioVoiceBatchQueue`（各批按顺序）调、`SkyStudioJobSlots` 全 App 只有一份、
  槽数只有 `SkyStudioAccount` 照 `/me` 改、各批的槽交给 `SkyStudioJobRun` 拿着、出了事先记下再还槽。第 8 条（upscale）：把关在建任务之前、
  积分的账只在 `SkyStudioJobGate` 和 `SkyStudioHeldCredits` 里动、只有面板起的任务可能弹钥匙串授权框、清单里它属于 skystudio（2026-10-30 起始终列出）。第 9 条（生成）：把关在建任务之前、
  任务用记好的那一笔、Key 不弹框、清单属于 skystudio、路由只起任务不包撤销分组、get_job 有阶段和 `skystudio_job_id`、状态行订阅生成任务、能取消、不弹模态框。


## 七、配音验证与人工回归

- `scripts/check-sky-studio.sh` 的 `VoiceChecks`：动态上限、code points、合批 / 长句拆片、所有 chunk 的全局词时间、实际时长、切句拒绝不可靠转写、整批配额与未知账；报价之前分批（上限读 `/models`、转写得了的普通旁白也合批、切不开的一句一单）、整段报价的请求、报价之后每批带同一个 `params.plan` 和自己的 `max_credits`、批数对不上 / 要一次性费用不交、要不要本机转写；`VoiceTimingChecks`（声音 PR 5）：一句超长先在句末、再在逗号 / 空白分、批只在两句之间分，报价之前怎么读（对着目录快照：转写得了合批对齐、转写不了的预设整段 eleven-v4、Eleven 不读的语言 / 点名的模型 / 声音库的声音一句一单按字数估），原文切词、对到原文上（听成「Sky cut」的显示「SkyCut」）、按字数估，Eleven 的字符时间切句；`VoicePickChecks` 对着目录快照认声音（4.3 的顺序、默认 Charon、角色只认 `voice_roles`、英式男声、本机退档按性别）；`JobRunChecks` 覆盖 POST 返回瞬间取消仍先报告 ID。
  `VoiceSlotChecks`（声音 PR 4，方案 9.1 第 4 项）：SkyCut 的活名对上服务器的声音池名单（读稿、克隆读稿、建 MiniMax 版、设计、变声、音效进声音池，别的进共用池）、
  读不到 `max_running_audio_jobs` 都进共用池、`/me` 的两个数、范围外夹住；同一个池先来先得、等的时候被停就离队、还两次只算一次、放掉的槽自己还、`/me` 后来才报声音池时
  在等的马上领到；对着假 Sky Studio 数同时开着的单（12 个声音 + 5 个别的：声音最多 8、别的最多 3、两个池同时在跑；老服务器上一共最多 3）；429 带 `pool` 时拿着本机的槽
  等 15 秒、同一个 key 再交、认不出的 `pool` 不重交；本机的槽满了报等空位、等的时候被停什么都没交；调用方先领好的槽不另领也不还；恢复原单不领槽；几批各在哪一步只往前走、
  合出来的阶段、`get_job` 的几个数。`VoiceRecoveryChecks` 另验恢复记录的 `pendingSelection`（有一批换了备用就是备用的那份）和 `line_models`。
- `scripts/check-mcp.sh` 的 `SkyStudioVoiceChecks`：参数名（`clone_from` 那三个不收、`model` / `confirm_token` 收）、本机这一档挑谁（不点名是旁白角色）、词时间各种合同格式，名片必含 / 说明书必含（固定说法、默认 gemini:Charon、失败了别重发、主题照声音方案 4.10 分节）；名片长度、按性质的固定说法、参数说明 ≤ 120、参数定义 ≤ 4,500 字节、主题里的名字都存在、例子过参数核对和试点的五个工具一起在 `GuidePilotChecks` / `GuideContentChecks`，会问的工具收 `confirm_token` 在 `ArgumentCheckChecks`。
- 声音库（声音 PR 6）和全部权限下的长期授权（声音 PR 7）：`scripts/check-sky-studio.sh` 的 `VoiceLibraryToolChecks`（列出来的、令牌绑的身份、`SkyStudioJobGate` 三件事在 `.ask` / `.standing` / `.once` 下、错误的话）、`VoiceStandingNoticeChecks`（打开全部权限时那段说明）、`AccessChecks`（set_settings 的问句带说明、令牌绑那一版）；
  `scripts/check-voice-recovery.sh` 的 `LibraryChecks`（真 App 对象 + 假协议：列、建声音先问授权、删除按模式、设计、用声音库的声音配旁白的一次性费用）与 `FallbackFeeChecks`（旁白中途备用要先花一次性费用：get_job 带价和令牌、普通 resume 留着、`skip_one_time` 重试、令牌起 `voice_enroll` 再 `generate_missing`）；
  与 `StandingChecks`（真 App 对象：全部权限 + 长期授权什么都不问、没有就问一次并补记、Sky Studio 拒了再问、set_settings 记 / 撤、升级补记）；
  `checks/sky-studio-wiring/voice-library.sh`（主脚本第 11 节 source 进来）；细节见 [声音库](voice-library.md)第八节。
- `scripts/check-voice-recovery.sh`（`check-all` 第 1 组）：链接真实 App 目标文件，只注入假 HTTP 与转写结果。回任务号之前（`StartChecks.swift`）：不点名用 gemini:Charon、整段 `/quote` 一次（kind voice、model auto、params.batches、英文不带提示）、回 `job_id` 带 `voice_plan`、每批同一个 `params.plan` / 各自的 `max_credits` / 各自的 key、记录记下选择和每批的模型、服务器在某一批换了备用也记下；额度不够 / 服务器拒 / 要一次性费用 / 没有这个预设或模型都在花钱之前停下、什么都不交，服务器不答当场退本机；英式男声读中文、warnings 进 `voice.note`、`next_step` 叫 AI 先转告。字幕时间（`TimingChecks.swift`，声音 PR 5）：三句合一批、转写切开、字幕是稿子的字；转写不了的预设整段 eleven-v4（不转写）、点名的模型和声音库的声音一句一单按字数估；模型没装在第一批之前装、装不上再报一次价（第一笔预留退回）；一句对不上按字数估（`mixed`）。恢复（`Main.swift`）：模拟第二批云端成功后真实 `SkyStudioVoiceSplit` 拒绝空词表，验证原音频 / 映射保留、本地恢复零新增生成、只补第三批（照记录的选择再报价：服务器这时自己选会选成别的，不带选择就被认出来）、最终 6 段 / 6 字幕、重复恢复及回执写失败窗口不重复、一步撤销 / 重做。另测云端部分失败 / 退款、跨批长句在句末分开且第二批转写落空时按字数估（不再失败）、未知提交拒绝重放。`VoiceRecoveryChecks` 在 `check-sky-studio` 中真写读恢复记录（只认 version 2），验证原单恢复只 GET。
  几批同时交（声音 PR 4，`ConcurrencyChecks.swift`，假协议先回排队、问的时候才回结局，声音池 2 个）：四批里同时开着的最多 2 单、后交的先回（完成顺序只断言假服务按住的那一对：第二批先于第一批；第三批和第一批谁先回看调度，不断言，[案例](../bugfixes/2026-11-10-voice-concurrency-check-finish-order.md)）、切句和落地照原来的顺序、
  一步撤销 / 重做；第二批换了备用，之后才交的两批带 `voice_plan.fallback.selection`、先交的不改，结果的 `line_models` / `voice.note` / `next_step`；第二批以
  `fallback_needs_one_time` 结束：后面等槽的不再交、先交的收好、可恢复的 failed 带 `one_time`，`generate_missing` 照原来的选择补齐。老的恢复场景用 1 个槽（交的顺序就是批的顺序）。
  停下几批（`StopChecks.swift`，五批、声音池 2 个：一批做完、一批在 Sky Studio 已经开始（取消回 409）、一批排着（取消退钱）、两批等槽）：结果那句话逐批说清、结果不明那批的句子在 `unknown_line_indices` 里、等槽的两批没交、放开之后普通恢复只 GET 那一单；纯值的五种停法在 `check-sky-studio` 的 `VoiceStopChecks`。
  付过钱的声音不卡死（2026-11-10 审查，`PaidAudioChecks.swift`，每个场景自己接住错误、互不遮挡）：繁体稿三句合一批、假转写写成简体（`simplifies`）照样切开、
  字幕是稿子的繁体字、问转写带的是 `zh-Hant`（起任务和 `resume` 都是）；长句两批一片 24 kHz 一片 44.1 kHz（`lowRate`，两种先后）接成 12 秒、文件 44.1 kHz；
  转写不了的 Mac 上 eleven-v4 合批而 `words` 是 null / 对不回原文（`brokenWords`）按字数估句界并报 `estimated_split_line_indices`；重新报价之后运行中、
  失败后的 `get_job` 带 `voice.note`；点名 eleven-v4 说替身是谁。纯值的一半在 `scripts/check-sky-studio.sh` 的 `VoiceSplitChecks`（折叠繁简的切句、
  `speechLanguage`、估句界挑哪个安静窗、每批按自己的文字定上限）。假协议别再「整齐」：按模型回不一样的格式、转写写出来的字和稿子不一样是常态。
- 免费端到端：`scripts/gui-smoke/sky-studio/run.sh`，再用 `SRTFLOW_FFMPEG=<ffmpeg> python3 scripts/gui-smoke/sky-studio/voice.py`。独立 `.skystudiosmoke` App、回环假服务和假 Key，真实 MCP / 本机合成 / 转写 / 文件 / 入轨 / 字幕 / 撤销。`run.sh stop` 只清理这个测试身份；不使用生产 Key。假 Key 钩子同时要求测试 bundle 和回环地址，Beta / 正式包不认。
- [ ] 真实 Key：普通旁白跨多个 chunk、字幕尾端不超音频；两句克隆只付一批并切成两段，听接缝无截字；一步撤销音频字幕一起消失。
- [ ] Real key (2026-12-10): a narration of 8 lines or more read in two batches: every cut lands in a pause (measure the level at each
  cut), no line starts with the end of the line before, the clips sit back to back and play like the uncut read; a script that runs
  two lines together reports `unclear_seam_line_indices`.
- [ ] 有窗口 / 后台工程：状态行显示积分、阶段与停止；取消 queued 只退一次，409 已开始继续查到结局；切 / 关工程不落到另一工程。
- [ ] 声音 PR 4（真 Key，先请用户批准预算）：多批旁白几批同时跑，状态行写「几批好了 / 共几批 · 几批在跑 · 几批等空位」（英 / 中 / 西三种界面不截字）；
  跑着时起一个 upscale 两边互不挡；停的时候排着队的退钱、只退一次；服务器中途换了备用的那段整段听一遍，`line_models` 和听到的对得上。
- [ ] 每日额度为 0：新配音收费前暂停；本地已有音频的恢复不受付费额度影响；恢复原设置。
- [ ] 真服务的多批克隆失败后，保持原恢复文件，用本地恢复确认句界听感；重开原已保存工程后仍能恢复，用户原有音频 / 字幕和声音不受影响。真实提供方生成质量与 ASR 识别率不由假夹具替代。
- [ ] 字幕时间（声音 PR 5，方案 9.3）：Gemini 中文 / 英文几句合一批，切开的接缝不吞字、`subtitle_timing` 是 aligned，字幕开头结尾和声音差不超过 0.3 秒，
  稿子里的品牌名 / 数字（SkyCut、2026）字幕照稿子写。
- [ ] 第一次用这台 Mac 没装转写模型的语言（照支持表挑一种）：任务先装模型（浮层里「准备本机转写 N%」、`get_job` 的 `local_step`），装完才交第一批；
  断网让它装不上：整段改按「转写不了」再报价（预设换 eleven-v4 并在 `voice.note` 说声音不一样了），积分只记新的那一笔。
- [ ] 繁体中文的旁白两句以上（真 Key、macOS 26）：切成几段、字幕是稿子的繁体字；`get_job` 不出现 `local_split`。
- [ ] 一句超过上限的长句（中文 320 字一整段）：两片接缝不吞字；要是其中一批换了备用（`line_models`），整句听一遍两个声音的接缝。
- [ ] 转写不了的 Mac 上合批的 eleven-v4：看一眼真的 `words`（Eleven 的 `timestamps`）读不读得出来；读不出来时结果带
  `estimated_split_line_indices`，那几句的头尾听一遍估得准不准。
- [ ] 这台 Mac 转写不了的语言（或 macOS 15 的机器）：预设要字幕整段换 Eleven 并说一声；点名模型 / 声音库的声音一句一单、`subtitle_timing` 是 estimated、
  听一遍估出来的字幕差多少。

## 八、多模型 / 多参考验证

- `ModelPolicyChecks`：目录顺序不改变用户偏好；模型专属默认值 / 画幅；完整参考限制；不丢输入 / 不裁短；通用安全拒绝、未知退款均不能替换。
- `JobRunChecks`：退款晚到只查原单，断网不重放收费 POST。`SpendChecks` 保留历史预算上限回归；生产路径不再自动申请替换预算。
- 免费真实 App / MCP：`scripts/gui-smoke/sky-studio/run.sh` 后运行 `SRTFLOW_FFMPEG=<ffmpeg> python3 scripts/gui-smoke/sky-studio/media.py`。
  假 Key / 回环服务 / 独立 bundle：查询目录、亚洲 / 默认图片模型、图片视频音频的有序上传、尾帧、提交时 / 查询时拒绝只查原单、退款晚到、未知结果不重交。
- [ ] 正式 Key 人工抽查：`get_status models=true model=minimax-h3` 报出当前限制；普通 / 最高质量 / 点名模型按要求选中；真实多参考文件在消费前给出正确报价。
- [ ] Seedance 真人拒绝后只查原单；核对 `submission_keys`、`billing` 和 Sky Studio 明细，确认没有替换或重复扣费。

## 九、工具栏任务浮层（2026-10-31 轻盈卡片定稿）

- 右上角入口明确写「全部生成任务 N · 本工程 M」，各窗口共享总量，M 只算所在窗口那一次工程的进行中任务。失败 / 未知扣费另标需处理；完成的 upscale 保留比较入口，但不加入进行中数量或预计积分。
- 浮层从上到下为全局汇总、当前工程卡片、其他工程卡片。当前工程始终展开，没有任务也写明；其他工程默认折叠，按工程代号记住展开状态。标题保留数量和异常提醒，进度变化不重排工程。
- 每项前用 `CloudTaskMediaKind` 的视频 / 音频 / 图片图标区分，不能按翻译后的 `kindLabel` 或文件名猜。阶段与积分常驻，详情展开才看完整说明、关闭问题提示或比较 upscale 成片。**浮层暂不放取消按钮**（2026-10-31 用户定）；停止 / `cancel_job` 的现有任务取消和退款规矩照旧。
- 起任务时用 `CloudTaskOwner` 固定工程代号、原身份 token、短 id 与名字快照。生成、配音、AI / 面板 upscale 全部必须提供；`CloudTaskGrouping` 只按代号分组。换窗口、同一工程对象换内容、保存时改名字都不能把旧任务认到新工程上。
- 开着的工程显示实时名字；关闭后的任务留名字快照及异常，不能消失或挪到主窗口名下。后台工程的「打开此工程」与已有窗口的「切换到此工程」都复用 `OpenProjects.focus`，按钮动作时现核对原工程代号；已关 / 已换内容的工程没有打开按钮。注册表窗口状态要可观察，打开 / 收到后台后的标记立即更新。
- `CloudTasksActivity` 只订阅生成 / 配音与 upscale 的活动及状态。列表 / 阶段 / 模型不驱动整个编辑器，只有分组汇总变化发布给入口；每行自己订阅任务，时钟只在打开浮层的行或详情内运行。
- 未知报价写待确认，已失败 / 已完成不算预计积分。上传 / 下载显示真实字节比例，处理只显示已用时间，不能造百分比。关闭浮层不取消，关闭异常提示只移除提示，不重交或改账。
- MCP 的 `get_status.cloud_tasks` 从 `CloudTaskStatusSnapshot` 现读，再经 `CloudTaskReport` 报同一份分组和计数：任务名、媒体类型、模型、报价、阶段、排队位置、实际传输比例、阶段秒数、问题及可用的真实 `job_id` / `skystudio_job_id`。原工程 token、是否仍开着、窗口位置一起报；面板任务没有 AI 任务号时不伪造，不能拿界面 UUID 调 `get_job`。
- `projects[*].cloud_task_summary` / `cloud_task_ids` 对应各工程自己的那次打开。查询不提交任务、不取消、不打开工程、不改会话归属；AI 可直接把这些进展转述给用户。
- 浮层自己注入 `.appLanguage()`，英 / 中 / 西文都要核对。`CloudPhaseText` 继续与检查器共用；`scripts/check-cloud-media.sh` 验分组 / 报价 / MCP 详情，`checks/cloud-task-projects.sh` 验生产接线，禁止任务横幅回来。
- 卡片边框与当前工程的顶部强调线分别叠放，强调线只贴顶，不与填满卡片的边框共用默认布局容器；装饰层不接鼠标。

人工回归（独立假服务，不花生产积分）：

- [ ] 两个可见工程及一个后台工程各起视频 / 图片 / 音频任务：总数相同，本工程数量不同；当前卡片展开，其他默认折叠，媒体图标正确。
- [ ] 没有任务的窗口打开浮层：明确写当前工程暂无任务；失败 / 未知扣费保持原工程归属，折叠标题仍有提醒。
- [ ] 展开后台工程点打开：真实工程窗口出现、预览重建；已有窗口点切换：该窗口前置。关 / 换过原工程后按钮不误开新工程。
- [ ] 展开 / 折叠、看详情、关 / 重开浮层不影响云端请求与积分；浮层没有取消按钮，原停止 / `cancel_job` 仍按真实任务号工作。
- [ ] `get_status` 的工程、总量、分组、类型、阶段、报价与界面相符，后台任务可查询；按详情里的真实 `job_id` 调 `get_job` 能继续等，面板任务不伪造 AI id。
- [ ] 失败只退出进行中总数，异常提示保留到关闭；完成 upscale 的比较 / 关闭仍可用。
- [ ] 超过五项在浮层内滚动，900pt 窗口仍能打开；长名字中间截断并可查看全文，英 / 中 / 西文无重叠；当前卡片强调线只贴顶部，详情按钮可点。

## 十、七个新增模型与结算证据（2026-10-31）

- Wan 三个公开 ID 分别为 `wan-3.0-text-to-video`、`wan-3.0-image-to-video`、`wan-3.0-reference-to-video`，不改变普通视频的默认优先级。
  首尾帧用 `image` / `last_image`；参考模型用 `multimodal` 与有序参考数组，也能用 `document` 或 `web_url`。音频 / 文档 / 页面可单独参考。
  分辨率、智能时长（`duration=null` / `auto`）、种子、思考 / 扩写 / 安全开关以及文件、像素、时长、组合限制只读目录，报价用实际测得的视频参考总时长。
- `kind=lipsync`：HeyGen Speed / Precision 收本机 `video` + `audio`，按 `inputs.*.upload_purpose` 上传；七个附加参数全部开放，动态时长默认 false 必须显式发送。
  目录没有公布的数值上限是 null，不自行猜一个时长差容差；建议两份素材长度接近，不裁短、不垫长。
  MiniMax H3 Max 收 `image` + `audio`，分辨率大小写按目录规整；不误收 HeyGen 的时段 / 动态时长等参数。
- `kind=image operation=remove_background`：只收一张图片，无 prompt / 分辨率 / 画幅 / 参考数量参数。使用目录的十进制字节上限，PNG 原字节保存；不转 JPEG、不铺白底。
  透明图片入轨复用已有 `StillImageClipFactory` 的透明视频 / 遮罩；没有第二套图片合成实现。
- `/models` 的 operation、input_mode、参数说明、outputs、notes、billing_policy 以及根政策完整透传给 MCP；不能只保留旧的几个字段。模型格式由实际 ImageIO / 媒体探测识别，全部文件先授权、测量、验证，再报价 / 预留。
- 本机可选 `idempotency_key` 绑定全部 MCP 参数和原工程，同 key 的并发准备请求拒绝、已经返回过的请求复用原本机 job_id，不再报价、上传、记账或 POST。
  没提供时仅在起操作时生成一次并返回；AI 必须用 get_job 等。服务端仍负责每账号幂等；App 重启后不承诺恢复本机去重表。
  **当前 API 没有按幂等 key 的只读查单端点**：提交应答完全丢失且无 job_id 时，只保留 key / 预算待服务端核查，不自动 POST 寻找它。
  `GET /jobs/{id}` 的回答必须包含同一个任务号；在 API 边界拒绝错号，再允许进度、账务、下载或回执更新。
  官方镜头的持久回执与重启恢复另见 [官方原创短片](official-film.md)，不能把普通内存去重表当作持久恢复。
- `billing` 是唯一结算证据：只用最终净 `credits_charged` 调整本机账；reserved / pending_review / refund_pending 保持预留并报待核查。
  旧 error.refunded 与 cancelled 应答不能覆盖 billing，退回未用预留不代表整单免费。生成成功后下载、保存、入轨失败不退款。
  `get_job` 即使本机已失败，仍可 GET 原单更新账务 / remote_result；反复查询不会再次退款。需要恢复文件时使用原结果地址，不重生成。
- 返回实际 content_type / 宽高 / duration / fps、seed、计费时长与透明标记；计费时长不作为时间线时长。可选 SRT 失败只报 caption_issue，不否定已保存的视频。
  macOS 无法原生打开部分 HeyGen WebM：保留 `original_file` 原字节，借既有 `FFmpegProcess` 生成 H.264/AAC `file` 编辑副本，并明确标记 file_content_type / import_note。
  副本按其本身探测的几何入轨，原 WebM、原结果地址和实际远端元数据继续可恢复；本机转码失败也不退款。

验证入口：`scripts/check-sky-studio.sh` 的 `ModelExpansionChecks` 从本次后端目录快照读七条完整记录，检查参数 / 限制 / 结算 / 幂等。
实际 App：先 `scripts/gui-smoke/sky-studio/run.sh`，再 `SRTFLOW_FFMPEG=<ffmpeg> python3 scripts/gui-smoke/sky-studio/model_expansion.py`。
此流程只用假 Key、回环服务、合成素材和独立 bundle，覆盖模型发现、七种请求、上传用途、重复不记账、WebM 副本、透明 PNG、SRT、入轨与导出、下载失败不退款和原单结算刷新。
付费提供方的输出质量、长时长 / 大文件边界、Wan 智能时长与高分辨率仍需另行授权的真服务抽查，不能把免费夹具冒烟称为付费联调通过。


## 十一、草稿审批与硬预算（2026-11-01，取代旧越额询问规则）

AI 权限与设置确认合同见 [统一设置](workbench-and-settings.md#ai-操作权限与草稿2026-11-01)。`SkyStudioJobGate` 先检查每日硬预算，再检查草稿越档审批；全部权限和旧确认码均不能让日预算超额。`reserveReplacement` 同样遵守预算。配音超预算现在暂停并提示设置，不再悄悄退到本机音色；手动 upscale 按钮与任务开跑时都核对硬预算。余额不足保留服务器 `balance/needed/recharge_url` 并给出充值入口。未知结果只查原单；本次不改变服务端退款政策。

**What a daily-limit refusal says** (2026-11-24, MSG1, [case](../bugfixes/2026-11-24-daily-limit-refusal-unclear.md); reviewed
2026-11-25). Every refusal by the daily limit is built from `SkyCutDailyLimit` only: the AI's `daily_budget_exceeded`
(`SkyStudioJobGate.budgetBlocked`, all paid tools), the paid panels' line (`DailyCreditLimitNote`: Upscale, Design a Voice, Change
Voice) and an upscale that loses the race to the limit (`SkyCutDailyLimit.userLine` in its task row). It must:

1. name the limit as SkyCut's own setting, not the Sky Studio balance (`blocked_by: skycut_daily_credit_limit`);
2. give the numbers as they were when the request was refused (a voiceover's missing batches carry them in
   `SkyStudioVoiceBudgetProblem`, read at the refusal and not when the result is built): the limit, used today, left, this
   request's estimate, and when the ledger's next day starts (`resets_at`: the end of today's calendar day. It is 00:00 even after a
   day that skipped its midnight (America/Santiago 2026-09-06), and it is not "this time tomorrow" rounded down: America/Nuuk at
   2026-03-27 23:30 has no 23:30 the next day);
3. offer the ways on:
   - (a) raise it now: `options[0]` is the exact `set_settings` call with a friendly suggested value
     (`suggested_daily_limit_credits`, enough for this request rounded up: 988 used + 36 needed suggests 1,500). It carries SkyCut's
     question and a confirm_token for exactly that raise from this limit and permission mode (`AISettingsApproval.limitRaise`, the
     same identity `check()` computes). The user decided on 2026-11-25 to be asked once (「只问一次」): their yes to that question
     is the approval. Any other value is asked by set_settings as before, in every mode. The token raises the limit only, never
     admits the refused request, and is good for one call. It is void once the limit moved: a late yes to 1,000 → 1,500 after the
     user set 2,000 is asked again, because writing it would lower the limit;
   - (b) change it at the path the app shows in its own language (`settings_path`, labels read from the string tables, plus
     `settings_path_english` when the app is not in English). The panels' Change Limit… edits that same row in a popover, in
     place: it never switches the Settings pane, because Design a Voice is a sheet of the Editing pane and leaving the pane would
     close it and lose its draft;
   - (c) wait for the reset, offered only when a whole day's limit covers the request (a limit of 0 or 20 never fits 36).

A panel that loses the race redraws from the store: its note says it, with no second line left over once the limit is raised.

A reservation's check, booking and refund day are one moment, and the day key it was booked on travels with it:
- `SkyStudioJobGate` passes `now` through;
- `Reservation.dayKey` is set at booking;
- `SkyStudioVoiceLibraryOrders` persists it as `reservedDayKey`;
- a refund and a settlement use that key.

So a reservation booked a second before midnight and refunded after it, or after the Mac's time zone changed, goes back to its own
day, not the next one.

Third check (Codex CXM3, 2026-11-26):

- **The raise token.** It is bound to the limit's revision (`SkyStudioSpendStore.limitRevision`), so any change of the limit since
  its question voids it, also a change back to the same value. A call that carries a token has it checked before anything in the
  call is written. A token that was used, expired, not issued or issued for another change authorizes nothing: set_settings asks
  again when the call changes the mode or the limit, and otherwise writes nothing and says to repeat the call without the token.
- **Reservations without a day key.** A voice library order from an older SkyCut has none. It refunds or settles only into a day
  the ledger proves holds it: of the two or three days its moment falls on around the world (`DailySpendLedger.possibleDayKeys`),
  the only one that still holds that much. Otherwise the books stay as they are, counting more rather than less, and the log says
  so. A day worked out in today's time zone once took the next day's 80 down to 20.
- **One write per settlement** (`SkyStudioSpendStore.settle`). Written as a refund and then a booking, a kill between the two left
  the refund without the charge. A voice library order is still deleted before the books change: a kill in between can only count
  more. Deleting the order after the write would let a restart follow the order again and settle it twice.

**What a balance refusal says** (the same day, its twin). Sky Studio's `insufficient_credits` (402 at `/jobs`; `/quote` does not check
the balance) is said by `SkyStudioBalanceRefusal` in every paid job: generate_media, upscale_clip, add_voiceover, change_voice, voice
design and MiniMax versions, manage_characters. The AI gets:

- `blocked_by: sky_studio_balance` (the user's Sky Studio account, not SkyCut's daily limit);
- `balance_credits` and `needed_credits` when Sky Studio sent them;
- `recharge_url` (Sky Studio's, else the account's);
- a next step that depends on admission:
  - **A plain refusal** was not charged. Once the user says they added credits, it follows the job's own retry: a new quote, seam
    review and key for an official film, and the caller's own step for a voice library job. A MiniMax version mid-voiceover resumes
    from its recovery file; that step is persisted with the order as `failureStep`, so it holds after a restart.
  - **A refusal that may have been charged**: one that came with a job id or billing (`billing.status: pending_review`), or one
    for a job Sky Studio had already accepted (`refusal(of:accepted:)`; a balance error while polling carries no billing). The AI
    queries that original job and never submits it again. get_job on a failed voice change GETs that job and settles the books by
    its billing.

A voice change's books move only by its final charge (`SkyStudioJobStatus.finalCharge`, as above; `VoiceChangeBilling.charge`,
2026-11-26):
- a bare top-level `credits_charged` of 0 with no bill at all is not one: it is neither settled nor reported as the charge;
- a refusal's final bill for the original job counts (a 402 billed 6.5), and get_job's reply then reads the books after settling;
- a default change whose result lacks its background keeps its reservation until a bill comes;
- get_job's one refresh (`refreshBill`) reads the original job while the bill is pending or after the change failed or stopped.

The task row shows the localized line with the numbers and the path to Add Credits (SkyCut → Settings → Sky Studio → Add Credits,
or the pane when Sky Studio sent no address). Only `SkyStudioBalanceRefusal` names the code, apart from `SkyStudioJobAdmission`'s
list (`checks/sky-studio-wiring/daily-limit.sh`). `BalanceRefusalChecks` checks the words and the line in every string table, and
`scripts/check-voice-recovery.sh` (`VoiceChangeBalanceChecks`) runs change_voice into a plain 402 and into one with pending billing,
using real App objects. `SpendChecks` covers the reservation across midnight. `LimitTokenChecks` covers the token's revision and
replays, and `SettleChecks` covers settling on the booking's day, keyless reservations and the one write. `VoiceChangeSettleChecks`
(real App objects) covers the voice change's bills: a polled 402, a refusal's final bill, no final bill, and a result without its
background.

Manual regression for both (before a release; no automated check opens a real window or client):

- [ ] With the daily limit below a quote, open Upscale, Design a Voice and Change Voice in English, 简体中文 and Español at the default
      window size: the red line names SkyCut's limit, the numbers, the path and the reset time, and is not cut off. Change Limit…
      opens a popover with the limit's row. Raising it there (Return or clicking away) enables the panel's button without reopening
      the panel, and a Design a Voice draft is still there.
- [ ] In a real MCP client, a request over the limit: the AI says it is SkyCut's limit (not the balance), with the numbers, and
      offers the options with SkyCut's question. A yes to that exact value raises the limit with no second question; another value is
      asked first; nothing changes before the user agrees.

## 十二、图片目录、换机位与图片放大（2026-11-07 客户端合同）

本节对应 Sky Studio `feat/skycut-image-model-catalog` 的最终 image catalog 合同（Commit 2），角色操作另见第十三节。
客户端完成不代表服务器已上线；生产启用和 App 发版另行安排。回归 fixture `models-image-2026-11-07.json`
从该服务端实现的 `buildSkycutModelCatalog()` 导出九条 image 记录（服务端 `af648a67`），不是在线生产目录的证明。
Its `qwen-angles` record was hand-updated on 2026-12-05 to the contract of Sky Studio's move to the 2511 endpoint (camera stops,
description, `max_calls` 1, below), from that PR's decisions rather than an export; the other eight records are unchanged.

- 普通图片生成可点名 `nano2-lite`、`nano-banana-pro`、`gpt-image-2`、`seedream5-pro`，以及原来的 `seedream5-flash` / `nano2`。
  不发送内部 `pro` 或已停售的名字。未点名模型仍按原 `SkyStudioModelPolicy.ordered` 的 Seedream Flash / Nano 2 顺序，
  不把新模型插进默认优先级。所有画幅、档位、参考 MIME / 数量 / 字节限制只从目录读：Nano 2 目录已去掉 `1:4` / `1:8`，
  Lite 的这两项仍可用。`credits_with_references_by_resolution` 只展示；实际价格只问 `/quote`，不乘参考图片数量。
- `generate_media kind=image operation=camera_angle`：换机位、换角度，匹配目录中的 `qwen-angles`。
  用 `camera_angle:{rotate,tilt,zoom}`，缺的轴为 0；rotate 收 `-180,-135,-90,-45,0,45,90,135,180`，
  tilt takes `-30,0,30,60` and zoom `-1,0,1` (since 2026-12-05; until then `-45,0,45` and `-1,0,1,2`)。全零、非离散值先在客户端拒绝；还要核对所选模型公布的轴取值。
  只收一张 `image` 或一项 `reference_images`，不收 prompt；画幅和 `1K` / `2K` 档位仍读目录。
  `/quote` 与 `/jobs` 都显式带顶层 operation 和完整 camera_angle，不发普通生成的 reference count 提示；不在客户端组供应商提示词。
  ±135° 的多步执行（until 2026-12-05; since then every move is one call）和全部价格由服务器决定，客户端不拆单、不计算、不重试付费调用。
- Camera stops since 2026-12-05: fal retired the endpoint Sky Studio ran `qwen-angles` on, and Sky Studio moved the model to
  fal's `qwen-image-edit-2511-multiple-angles`: one provider call for every move (±135° included); the price still comes only
  from `/quote`. What the stops mean: rotate in degrees around the subject, positive moves the camera to the viewer's right,
  ±180 is behind; tilt −30 low angle (the strongest low angle the endpoint makes), 0 eye level, 30 elevated, 60 high angle;
  zoom is the absolute shot distance, not a step from the source's framing: −1 wide shot, 0 medium shot, 1 close-up, so 0
  (also when zoom is left out) re-frames a headshot wider (half body) and a headshot that should stay one needs 1. Sky Studio
  still accepts and maps the old stops (tilt 45 → 60, −45 → −30, zoom 2 → 1) for other callers (an open web page, a card's
  stored settings); SkyCut 0.18.79 and earlier check the published stops first, so against the new catalog they refuse ±45 and
  zoom 2 themselves and are left with tilt 0 until they update. SkyCut now offers and sends only the new stops and refuses an
  old one with what the stops mean, since a client may keep the old tool list until it reconnects
  ([MCP discovery](mcp-discovery.md)). The schema's note, the guide's `kinds` section, the refusal and the approval summary
  ("rotate 45, tilt 30, zoom 0 (medium shot)" in the approval question) say the same. The stops are Sky Studio's, so the parser must offer exactly the
  catalog's (`ImageOperationChecks`), and an app with them is released only after Sky Studio's change is live: SkyCut also
  checks the chosen model's published stops, so against the old catalog it would refuse tilt 30 and 60, and the old endpoint
  reads zoom as steps ([case](../bugfixes/2026-12-05-camera-angle-stops-new-qwen-endpoint.md)).
- `generate_media kind=image operation=upscale`：放大一张图片，匹配 `image-upscale`；
  `upscale_factor=x2|x3|x4`，默认 x2，只发这一项 params。不收 prompt / aspect_ratio / resolution；也不收 film。
  未给 `name` 时，两种操作按源图短名加 `angle` / 请求倍率起名（如 `小屋 angle.png`、`小屋 x2.png`）；显式名字优先、撞名照旧加编号。
  单图与读取授权走同一条参考路径；`upscale_clip` 继续只管视频片段，图片不走其换源或视频导出路径。
  服务器可能为输出像素上限下调有效倍率；结果按实际返回的宽高报告，不能用请求倍率推算尺寸。
- 两种新操作均不收 film，先于官方短片分派拒绝。报价只使用原 `/quote`；消费仍经 `SkyStudioJobGate`，
  确认身份通过 `SkyStudioApproval` 绑定 operation、全部角度 / 倍率、模型、精确积分、输入文件身份和输出落点。
  参数、文件、模型或报价变了，旧确认码不消费也不记账；每日硬预算照旧先于令牌和全部权限。
- 任务继续走 `SkyStudioGenerationRun` / `SkyStudioJobRun`，复用任务号、稳定 key、`get_job` 和原单 GET 恢复；
  generation / delivery / billing 分开读。中间步骤成功后失败可能仍有供应商成本，只认 billing 的最终净扣费，不能报整单退款。
  图片放大 inline 结果未持久保存时保留待核查，不重新收费生成。
- 下载初始名字读 `result.content_type`，最终经 ImageIO 读取实际图片格式再定扩展名；JPEG 用 `.jpg`，PNG 用 `.png`，
  原字节不重编码。图片同时从这份 ImageIO 元数据读取考虑 EXIF 方向的实际宽高，写进 get_job 顶层；不由请求倍率推算，也不依赖服务器漏掉的尺寸。`file_content_type` 报本机实际格式，远端 `content_type` / `remote_result` 原样保留。
  无法确认图片格式时保留已下载文件并报本地交付失败，不退款、不自动重生成。案例见 [图片扩展名](../bugfixes/2026-11-07-generated-image-extension-from-bytes.md)。

验证：`scripts/check-sky-studio.sh` 的 ImageOperation / ImageApproval / ImageResult 组覆盖实际目录、全部离散角度、
两种请求的精确 HTTP body、校验、报价 / 文件身份、硬预算、错误码、部分扣费与只 GET 原单，以及真 JPEG / PNG 下载落盘。
`scripts/check-mcp.sh` 核对 schema、嵌套参数名与前 512 字用法；扫描守卫确认生产下载之后真的调用格式收口。
Since 2026-12-05 ImageOperation also requires the schema's and the catalog record's stops to equal the parser's as whole JSON
arrays, every tilt and zoom stop to have its words, the old stops (tilt ±45, zoom 2) to be refused with what the stops mean,
the approval summary to name the distance, every published move's `/quote` body to carry exactly that move, and a record
without tilt 60 to refuse 60 and still take 30; `ProviderChecks` (check-mcp) pins the schema's tilt and zoom stops, its note
and, in the guide's `kinds` section, the words for each stop and "one provider call per move, including ±135°".

上线后另行授权的人工回归：各一张真实换机位 / 放大结果核对画面、±135° 的账单和实际尺寸，
Lite JPEG 能正常预览 / 入轨；服务器保存失败时只核查原单及 billing。免费假服务通过不等于真实提供方输出质量或生产联调通过。
For the release with the 2026-12-05 stops (paid, once Sky Studio's change is live and only with the owner's approval): one
headshot moved with tilt 30 or 60 and each zoom, checking the direction, that zoom 1 keeps a headshot and 0 widens it, and
that a ±135° move is billed as one call.


## 十三、Sky Studio 角色 A/B（2026-11-07）

客户端依据同日最终角色合同 Commit 3 / 4；服务器 PR #242（角色 A `eab6b978`，B 定稿 `b4e7a376`；开 PR 前复读时 head `1b90c1c8` 仅补测试 / 文档，接口未变）的上线、客户端 CI 和 App 发版分别验收，不能把假服务通过称为生产可用。

- `list_characters` 是账户的免费只读分页，limit 1–100（默认 50）、UUID cursor、ready（默认）/ draft / generating / failed / all；`get_character` 现读完整详情、可用视图与不透明 revision。列表仅回 id / name / status / revision、`available_roles`、default_generation_model / default_generation_resolution 与服务端有的 created_at / updated_at，不带图片 / 缩略图地址或 prompt；分页与 capabilities=true 的能力对象保持。每条摘要最多 1,024 UTF-8 字节（含 JSON 转义）：名字按 JSON 字节预算裁短，异常过长的可选模型身份 / 日期省略而不裁成另一个身份；完整 DTO 和缓存不变，详情照原样取。28 / 50 条合成样例的整页分别 10,364 / 18,460 UTF-8 字节（约 10.1 / 18.0 KiB），另有控制字符、emoji 和组合字符的边界回归。不自行算 revision。
- `generate_media` 的 `character_id` / 可选 `character_roles` 是服务器引用，不进入本机路径表，也不下载再上传。普通图片与视频支持；媒体专用操作 / 音乐 / 音效不收。显式视图不得重复、缺失或静默丢弃；省略时由 `/quote` 在剩余组合容量里决定。
- 本机参考数量与角色数量分账：`params.reference_image_count` 只报本机图；`character_usage.roles` 是实际角色视图，usage 的 count 是合并后的图片数。最终 mode 和 revision 从报价取，提交发选择、`character_revision`、精确 `max_credits` 与稳定 key。无显式帧的多模态模型可用全部可用视图；frames 只让服务器提供一张 front，不能把 side/back 自动变成尾帧。
- 确认身份包含角色、视图、revision、mode、全部本机参考与精确价格；角色的项目批准也绑定完整身份，不复用别的角色 / 旧 revision 的宽泛模型批准。换图后重新报价；旧确认不能消费或预留。每日硬预算仍先于确认和全部权限。
- Key / 账户变化清角色缓存、待确认收费身份和官方准备 / 报价；缓存 epoch 阻止旧 Key 的晚到请求回填。任务收费 POST 前重新核对 Key 和 epoch。持久原单证据不删除，换账号不能拿它重新生成。
- `character_not_ready` 等原单，`character_changed` / `price_changed` 现读并重报价，`not_found` 重新列当前账户；`character_checkpoint_failed` 保留原 job_id/key 和明确的零预留 / 未提交证据，只查原单。`get_job.character_usage` 报实际角色与视图，billing 单独处理；角色不授权自动付费替换或模型 fallback。
- 官方短片准备从本账号 DTO 取实际角色资产声明，加入公开 render / reference sources；报价仍由服务器解析 ownership、真正选图并绑定 pin。原本机输入只收 uploads，公开邻镜声明可以含角色资产 URL，但单有 URL 不代表获准使用；新 quote 的 usage 与准备声明不一致就拒绝，要求重做制作图和两侧审查。客户端不下载这些图。

验证：`scripts/check-sky-studio.sh` 的 Character / CharacterApproval 组覆盖精确请求体、只读报价、分页与 Key 变化、迟到缓存、组合上限、实际模式、revision 和确认闸、各错误码；生产接线由 `checks/sky-studio-wiring.sh` 与完整 App 编译核对。

发版前真服务回归：各一张角色图片、H3 多模态视频和 frames 视频，核对实际视图 / 价格 / billing；换图后旧码拒绝、重新报价；官方短片核对真实角色声明、pin 和左右接缝。免费假服务不证明提供方的人物一致性。


### 角色库写入 B 与恢复

- 三个 MCP 工具最终为 `list_characters`、`get_character`、`manage_characters`；前两个只读，list 的 `capabilities=true` 额外返回独立原生角色目录。写工具按 action=create / import / update / replace_view / headshot / delete 分派，不新增同用途的平行工具。三个说明全文均放在前 512 字内；清单上限 **110,000** 是用户 **2026-11-07** 批准。
- 能力、默认模型 / 档位、按文字 / 照片计价的格子和免费写入费均读 `/characters/capabilities`。不把原生模型混入普通 `/models`、不把 `character-import` 内部标记当成新模型。头像默认使用角色里仍受支持的档位；旧值不支持时按当前能力默认值回退。
- 文字 / 单照片创建走原生 `/characters/create`，先 `/quote`，只发送 `params.resolution`；21:9 源图和 1:1 头像的固定形状只展示，不回传 aspect_ratio。原生提示词限能力给出的 UTF-16 单位（当前 25,000），不复用普通图片的 4,000 code-point 门槛。创建先用服务器共享的本地化未命名名称，改名另外 PATCH。
- 照片 / 视图统一用真实 ImageIO 元数据测量，JPEG / PNG / WebP、静帧、≤30 MiB；照片还限 64,000,000 像素。不会把 BMP 当作可接受原生角色格式，也不转码缩图以绕过限制。测图由 `SkyStudioReferenceImage` 与普通本机参考共用；上传前后核对已批准文件身份。
- 导入要求能力表中的 front / side / back，headshot 可选；先问免费 import quote，上传 purpose=character_role，再用 file_url 的路径生成 assetKey / publicUrl / mimeType / sizeBytes，只 POST `/characters/import`。每张上传描述立即存回执，不用任意外部 URL 冒充库资产。
- 免费 PATCH 名字 / 声音描述、PUT 某个视图、DELETE 都发送最新 `character_revision`。重做头像先现读详情 / front、再报价，提交 `/characters/{id}/headshot` 只发模型、resolution、报价 revision、上限和 key，无调用方 prompt / media。角色换图 / 头像完成 / 删除会清此角色相关的待确认 / 官方报价，不误清其他任务的批准。
- **权限**：付费原生创建 / 头像复用 `SkyStudioJobGate` 的报价、规格确认和每日硬预算；全部权限或旧令牌不越硬预算。免费导入 / 改资料 / 换图直接写库，外部本机文件仍走原有读取授权。删除复用 `AIFileTools` 的确认入口：请求批准先问，全部权限直接执行并通知。服务器删除不伪称进本机废纸篓，也不称可用时间线 undo 恢复；进行中删除由服务端保护，不能退款已成功的源图。
- **持久回执**：创建 / 导入 / 头像 / 换图调用前必须选稳定 idempotency_key；本机 job_id 是账户 + key 的摘要，跨 App 重启不变。`Application Support/<原 bundle id>/CharacterReceipts/` 目录 700、文件 600，存原账户、操作、key、确认身份摘要、固定请求 / 已上传描述、原 job_id / character_id 和独立状态；API Key 不落盘。与官方回执共用 `SkyStudioReceiptFile` 的锁、原子写与 fsync，正式 / Beta 按原 bundle id 隔离 (the folder comes from `AppDataFolder.current.own`: a process without a bundle id keeps receipts in its scratch folder, never the release's)。
- 先找持久原单，再读当前文件 / 角色 / 目录、报价或预留。重复 key 只能取原操作，不因源图被删或角色后来被换 / 删除而新建。`get_job` 找到持久角色 id 后只读原服务器 job；`manage_characters {action,resume:job_id}` 可显式继续原单轮询，不重报价格、不上传、不重新预留。跨重启的本机预算不重复扣退，无法证明旧聚合账结算时报告 `local_budget_reconciliation=pending`；服务器 billing 仍单独展示实际净额。
- **恢复合同与原规则的差异**：服务端没有按 idempotency_key 只读找单的端点。付费丢答且未拿到 job_id 保留原 key 待核查，继续遵守不重放付费 POST 的原规则。唯一新增例外是用户显式恢复**免费导入**：保存的同一 import body / key 可再送 `/characters/import` 取回已持久角色，绝不重传图或请求供应商；只读 get_job 不做这个 POST。换图丢答只 GET 当前角色，把 current_character、原 revision 与上传描述交给调用方核对，不自动重 PUT。原生角色任务不支持服务器取消，停止只是停本机等待 / 交后台查原单；带角色的普通 generate_media 仍沿用普通任务的排队取消规矩。
- `get_job` 分开显示 `generation_status`（源图）、`character_status`（角色整理）和 `billing`，另报 character_id / operation / 实际 character_usage。源图 succeeded 且角色 finalizing / failed 时保留源地址和实收，提示只查原单重试整理（服务端至少 60 秒间隔），不能说退款、重生成源图或再建一个角色。ready 只返回可复用角色 id / DTO，不自动将四视图放进时间线。正常完成与随后重复查询均说 Character ready；只有真正 resume / 重启读原单，或失败整理后来查回成功时才说 recovered。

验证：CharacterNativeChecks 真跑生产 `SkyStudioCharacterWorkflow` / API，逐字段比对六动作、照片 / role 上传、报价零写入、动态能力、UTF-16 长度、禁止字段与免费请求；CharacterRecoveryChecks 真写读私有回执、新实例只 GET 旧单、删除原本机照片后恢复、错误响应保留原任务号、未知免费导入的显式同 key 恢复、角色整理失败仍保留实收、免费换图只读恢复和禁止 `/cancel`。CharacterApprovalChecks 核对精确身份、预算、Key 变化与相关角色批准失效。隔离源码反向验证：角色 A 撤掉 revision 身份 / 提交和 epoch 写回保护，实际 8 项断言红；角色 B 撤掉头像提交 revision、放开未知收费重交与已提交回执覆盖，实际 3 项断言红。生产源码均恢复后正向检查通过。全清单连 tools envelope 实测 **106,306 / 110,000 UTF-16 单位**（结果说明更新前 106,166），总说明 **2,012 / 2,048**。

上线后仍须真服务核对：文字 / 照片创建的四视图质量、头像一致性、同 key 丢答恢复与账单、进行中删除保护、免费导入 / 换图 / 改名、原生任务整理失败只恢复原单。未连接生产或使用真实 Key，本轮通过不代表服务端 PR 已部署。

本轮结果合同与五处修复的反向验证证据见 [0.18.62 真积分验收后的工具结果](../bugfixes/2026-11-07-ai-tool-results-after-character-smoke.md)。


## 十四、声音的接口合同（声音 PR 1，2026-11-10）

依据 [SkyCut 声音方案](../plans/2026-11-09-voice-features.md)（2026-11-09 批准：第二节约定、第三节「SkyCut 需要 Sky Studio 接口提供的东西」、第十节 PR 1、9.1 第 1、2 项）和
Sky Studio 声音方案（接口的主人：3.3、4.1、5.3、5.4、5.6、文末「名字对照」）。**PR 1 只有纯值和 `SkyStudioAPI` 的请求，没接任何入口**；
**声音 PR 3（2026-11-10）把 `add_voiceover` 的读稿接上了**：预设 / 角色从这里的目录认、整段报价和每批的 `params.plan` 照这里的请求拼（第五节）。
**声音 PR 6（2026-11-10）接上了声音库**：`list_voices` / `manage_voices`（列、建、加一种语言、设计、改名、删）、`voice=voice_…` 读稿、建 MiniMax 版的一次性费用、
`voice_library_unavailable` 怎么说（规矩在 [声音库](voice-library.md)第八节）。**声音 PR 8（2026-11-10）接上了界面**：设置里的声音库、声音选择器、
新建 / 设计声音的对话框，和 AI 的工具共用建声音（`SkyStudioVoiceRecordingSubmission`）、删除（`SkyStudioVoiceDeletion`）、设计（`SkyStudioVoiceDesignOrder`）那几步
（[声音库](voice-library.md)第九节）。**声音 PR 7（2026-11-10）**：全部权限下有有效的长期授权就不问（打开时的说明、`/voices/consent-grant` 的记 / 撤、升级时补记，
`SkyStudioVoiceStanding`）。**声音 PR 9（2026-11-11）接上了变声**（第四节「变声」、[声音库](voice-library.md)第十一节）。
写这一节时（2026-11-10）Sky Studio 的声音接口还没上线；2026-11-11 的[真实冒烟](../reports/2026-11-11-voice-real-smoke.md)已经对着真 Sky Studio
走通了建 / 设计 / 删声音、变声、读稿和长期授权。客户端检查通过照旧不代表服务器已上线。

- **目录**（`SkyStudioVoiceCatalog`，`catalog.voices`）：`/models` 顶层的 `voice_presets`、`voice_roles`、`voice_rules`、`voice_consent`
  原样留在 `SkyStudioCatalog.voiceSection`（只用模型目录的自检不用编声音那一摊），`voices` 现读成类型。预设的性别 / 说明 / 打分 /
  在不在名单 / 样音**按语言分开**（Gacrux 中文男、英文女），别的语言照 `other_languages`；名单只收 `listed`、按打分高到低、同分按名字；
  角色表只在服务器（平的 `{角色: 预设 id}`）；性别是 `male` / `female` / `unknown`（Despina）；`voice_rules` 只给人看，SkyCut 不照着算。
  模型记录上：一次性费用的记录带 `one_time: true`、价目是 `price.typical_credits`（打开全部权限时照它列，不写死 id）；`languages`（`eleven-v4` 的
  94 种、Qwen3 设计的 10 种）；`limits.max_characters_by_language`（其余语言的键是 `other`；报价前分批取同一个 kind 里最小的那个）。
- **声音库**（`SkyStudioVoice`、`SkyStudioVoiceAPI`）：只认 Sky Studio 自己的 `voice_` + 32 位小写十六进制，路径里的 id 拼地址之前就核对；
  DTO 只留认得的字段（不存原始 JSON），`languages[].minimax` 是布尔，**服务商的 id 永远不进 SkyCut**（约定第 3 条）；试听链接是 1 小时的临时链接，
  不往外报。建声音带名字（1–80 个字，按 Unicode code point 数，和 Sky Studio 的 `characterCount` 一样）/ ISO 639-1 语言 / 上传地址 / 幂等 key /
  用了哪一段（`source`：`file_name`、`start_seconds`、`end_seconds`、`auto_selected`，认不出的键服务器不报错、只是记成空的）/ 授权：这一次的
  `consent: true`（+ 文案版本）或长期的 `consent: "standing_grant"`；加录音不带幂等 key（重复回 409 `reference_exists`）。长期授权 `GET / POST / DELETE /voices/consent-grant`：`active` 已含「文案过期」，记了却不有效、撤了却还有效都不算回答。
- **读稿整段报一次价**：`SkyStudioVoiceRequests.segmentQuote` 带 `params.batches`（不带 prompt）、`model` 是 `auto` 或点名；回答里的 `voice_plan`、
  `credits` / `credits_expected` / `settlement`、每批的价、`one_time` 读成 `SkyStudioQuote.voice`。**和钱有关的读得严**：顶层 `one_time` 的每一笔都要有价、
  每批的积分少一样或不像样，整份报价不算回答（不能悄悄丢掉一笔一次性费用）；带 `params.batches` 的报价要回 `voice_plan` 且批数对得上。备用要的那一笔
  （`voice_plan.fallback.one_time`，服务器给一项或 null、只说要建哪种语言、不带价）只是说明，读不出来当没有。**每批 `/jobs`**（`batch`）：这一批的字、
  这一批报价的 `credits` 当 `max_credits`、每批一个幂等 key、`params.plan` 原样带回 `voice_plan.selection`（中途换了备用就带 `fallback.selection`）。
  **点名的模型每批照样点名、也带 plan**，`plan.model` 必须就是点名的那个（服务器同样卡）：克隆靠它整段用同一段参考（不带的话服务器按每批自己的字挑参考），
  读稿靠它定住声音；点名的出错不自动换。（PR 1 合进去时还是「点名不带 plan」：那时的服务器只在 `auto` 时认 plan，2026-11-10 Sky Studio 改成收它。）
- **语言提示**（`SkyStudioVoiceLanguageHint`）：只看字母全是拉丁字母的那几句，用 `AITextLanguage` 判出来、而且不是英文才带 `params.language`
  （ISO 639-1）；带汉字 / 假名 / 谚文的句子交给服务器自己判，英文是服务器的默认。
- **三种新活**：`voice_enroll`（建 MiniMax 版，模型从 `/models` 挑、要点名：记录上 `accepts_auto: false`）、`voice_design`（描述当 prompt，`params.name` / 可选的 `sample_text`）、
  `voice_convert`（`params.target_voice` = `voice_…` 或 `gemini:`、`params.source.seconds` 到毫秒只用来报价、可选的 `target_language`，传完才带
  `inputs.source_audio_url`）。结果没有 `url`：`SkyStudioVoiceJobResult`（变声的人声 + 背景两个文件，背景不是 WAV 时另有 `background_content_type`；
  建 / 设计回的声音、样音链接和它过期的时刻 `sample_expires_at`、`warnings` 如 `keep_alive_failed`），
  `SkyStudioJobRun` 把它也当「做完了」；读稿 / 克隆的结果照旧有 `url`，另带实际跑的 `model`、`fallback_used`、`voice_plan`（`SkyStudioVoiceOutcome`）。
- **两个上传用途**：参考录音的 `voice_reference` 只写在 `VoiceReferenceSample.uploadPurpose`（[声音库](voice-library.md)）；变声素材的 `voice_convert_source`
  和两种共用的上限（十进制 35,000,000 字节）在 `SkyStudioVoiceUpload`；照旧经 `SkyStudioAPI.upload`。这两种回的 `file_url` 不是链接，是私有桶里那份的
  名字 `skystudio-private://voice/uploads/<用户>/<uuid>.<ext>`（文件 PUT 到 `upload_url`）：服务器只认它自己发的整串，SkyCut **原样交回**
  （`reference_url`、`inputs.source_audio_url`），不当网址校验、不改写（`VoiceJobChecks` 钉着）。
- **并发**：`/me` 的 `max_running_audio_jobs`（声音池，读不到 = 服务器还没上新池）；429 `too_many_jobs` 多了 `pool`（`audio` / `default`）照旧算容量拒绝、
  同一个 key 等着再交，**认不出的 pool 不算**（不能冒充未准入）。按池开槽在声音 PR 4 接上了（第一节「领槽」、第五节「几批同时交」）。
- **错误码**（`SkyStudioVoiceCodes`）：`one_time_required`、`minimax_voice_exists` 合同写明不扣钱，503 `voice_library_unavailable` 在建任务、扣钱之前就回
  （#246 先查私有声音桶再 begin_job / 扣钱），三个都进了 `SkyStudioJobAdmission.rejectedCodes`（本机记的那笔能退、不重交）；它们和 `fallback_needs_one_time` 带的 `one_time`（一项或一串）读进 `SkyStudioJobFailure.oneTime`；`voice_limit`、`reference_exists`、
  `voice_library_unavailable` 和 `invalid_request` 的几种 `reason` 声音 PR 6 起换成能照做的话（`SkyStudioVoiceLibraryErrors`）：声音库用不了（`not_configured`）不退本机、
  删除时存储一时不可用（`storage_unavailable`）再发一次 DELETE。

**目录快照**：`checks/SkyStudio/Fixtures/models-voice-2026-11-10.json` 原样拷自 Sky Studio 声音 PR #246（`feat/voice-service`）的
`tests/fixtures/skycut/models-voice-2026-11-10.json`：最先拷的是 `6793b038` 的临时导出（sha256 `ec8604d8…`），2026-11-10 换成 #246 的最终导出
`9babdcfa`（head `84b74d96` 里同一份，sha256 `6460fafb…`；和前一份只差 `params.plan` 的说明文字：点名的模型也能带 plan），#246 合并后换成**最终导出**
`6c08d0f0`（sha256 `26831ec8…`）：`params.plan` 的说明加了「原样带回、带着整段的 fallback」，用户听过样音后重新打分的五个预设 —— Enceladus、Sadaltager
进了中英两种名单，Orus 中文、Schedar 英文仍不在名单上（各自另一种语言在），Despina 定为女声、仍藏着 —— 中文名单 21 → 23、英文 27 → 28、两种都藏的只剩 Despina，
已经没有性别 `unknown` 的预设（「不明就退旁白角色」改用改过的目录钉，`VoicePickChecks`）。Sky Studio #247 合并后（`c050d948`，sha256 `3db3eb98…`）
重新导出，只改了 Qwen3 设计：`price.per` 从 `request` 改成 `1000_characters`（`counted`：`prompt` 和 `params.sample_text`，`minimum_credits` 22.5），
`sample_text` 的说明加了「字数算进价里」；SkyCut 从来照 `/quote` 给 `max_credits`（`scripts/check-voice-recovery.sh` 的 `LibraryChecks` 用一段超过 1,000 字的描述钉着报价 45、任务
`max_credits` 45），打开全部权限时那段说明照 `per` 改说「描述加试读句每开始 1,000 字多少」（`SkyStudioVoiceStandingNotice`）。写这一节时（2026-11-10）`/models`
的声音那部分还没上线；2026-11-11 的[真实冒烟](../reports/2026-11-11-voice-real-smoke.md)已经对着真 Sky Studio 用过声音目录：繁体旁白用的预设
`gemini:Charon`，打开全部权限时列出的一次性费用是 MiniMax 设计约 751.4、Qwen3 每开始 1,000 字 22.5、MiniMax 版约 377.6（快照里也是这组数）。
目录改了 Sky Studio 会重新导出，到时原样换掉再跑 `scripts/check-sky-studio.sh`。PR 1 先按两份方案手写过一份，换成导出之后
对上的：预设 30 个、名单、角色、授权文案的形状和值，Eleven 的 94 种语言；没对上、照 Sky Studio 改了 SkyCut 的：其余语言的字数上限键是 `other`（不是手写时猜的 `default`）、
一次性费用 377.6 / 751.4 / 22.5、Despina 的性别（当时是 `unknown`，最终导出改成女声）、一次性费用的记录带 `one_time: true`、`voice_enroll` 不收 `auto`；照 Sky Studio 的代码
（`shared/voiceSelection.ts`）改的：点名的模型每批不带 plan、`fallback.one_time` 是一项或 null 且不带价。

2026-11-10 对过 Sky Studio 的接口代码（`feat/voice-service` 工作区里还没提交的 `api/_utils/voice/quote.ts`、`library.ts`、`api/_utils/skycut/voiceJobs.ts` 等）：
`voice_plan.languages` 是 `[{language, share, seconds}]`（另有 `estimated_seconds`）、`batches[]` 是 `{characters, credits, credits_expected}`；`/voices` 的列表
`{voices, next_cursor}`（游标是上一页最后一个 `voice_…`）、取 / 建 / 加录音 / 改名回 `{voice}`、删回 `{deleted: true}`；长期授权 GET / POST 同一个形状、
DELETE 多一个 `revoked: true`；`/me` 的 `skycut.max_running_audio_jobs`；429 的 `limit` / `running` / `pool`；顶层和备用、409、任务结束码的 `one_time`
每项都带 `credits` / `why` / `then`（后三处是一项的数组或 null）—— 都和这里读的对上。不一样的三处已照它改（`fix/voice-contract-follow-server`）：
`source` 的字段名、名字按 code point 数、点名的模型也带 plan；另补读了变声的 `background_content_type`、建 / 设计的 `warnings`、`sample_expires_at`。
同日 #246 提交后（head `84b74d96`）对着已提交的代码和合同（`docs/agents/skycut-api.md`「Voice …」一节）再核一遍：上面这些都没变，私有 `file_url` 原样交回也对上。

验证：`scripts/check-sky-studio.sh` 第 10 组（`VoiceCatalogChecks` 344 条对着快照、`VoiceLibraryChecks` 86 条、`VoicePlanChecks` 117 条、
`VoiceJobChecks` 89 条，假协议不碰网络）。反向验证（2026-11-10，对着导出的快照，每项改完跑一遍、红了再原样恢复）：快照里 `zh_female_lively` 指向藏起来的
Despina → 1 条红；只给第一批带 `params.plan` → 3 条红；中文稿也带 `params.language` → 4 条红；429 的 `pool` 不认 → 6 条红；`SkyStudioJobRun` 只认带 `url`
的结果 → 1 条红；读不出来的一次性费用悄悄丢掉 → 1 条红；`/quote` 不核对整段报价的批数 / voice_plan → 4 条红；`one_time_required` 不算未准入 → 2 条红；
每批都拿整段的 credits 当 `max_credits` → 2 条红；只带一个 `model` 的结果也当声音的结果 → 1 条红；点名的模型每批也带 plan → 3 条红；其余语言的上限照手写时的
`default` 读 → 3 条红；顶层一次性费用不带价也收 → 1 条红；`voice_enroll` 收 `auto` → 1 条红；声音的 DTO 报原始回答 → 2 条红。
（「点名的模型每批也带 plan → 红」那一条随服务器改了方向。）对齐 Sky Studio 接口代码那次（2026-11-10）的反向验证：`source` 用回 `filename` / `start` / `end` →
1 条红；名字按 UTF-16 数 → 2 条红；点名的模型不带 plan → 2 条红；点名时收别的模型的 plan → 2 条红；只给第一批带 plan → 5 条红；不读 `background_content_type` →
1 条红；丢掉 `warnings` → 1 条红；丢掉 `sample_expires_at` → 1 条红；快照里 `zh_female_lively` 指向 Despina → 1 条红。
