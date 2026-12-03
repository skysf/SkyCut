# 声音库：克隆的参考录音、声音库的工具和界面、变声

> 2026-11-10 起生效（SkyCut 声音 PR 2 `feat/voice-reference-sample`）。方案：[SkyCut 声音方案](../plans/2026-11-09-voice-features.md)
> 第六节、9.1 第 3 条；拍板在仓库外的 `SkyVoiceForClone/决定汇总-2026-11-09.md` 第三节第 3 条、第七节第 2 条；服务器那边怎么查录音见
> Sky Studio 那份方案（在 Sky Studio 仓库）3.3、3.4。这里只放长期约束。
> 声音库的两个 AI 工具（`list_voices` / `manage_voices`）和用声音库的声音配旁白是声音 PR 6（2026-11-10），全部权限下的长期授权是声音 PR 7
> （2026-11-10），都在第八节；设置里的声音库、声音选择器、新建 / 设计声音的对话框是声音 PR 8（2026-11-10），在第九节；变声（`change_voice` 和
> 片段右键「换成我的声音…」）是声音 PR 9（2026-11-11），在第十一节。2026-11-11：`manage_voices` 的 `language` 改成可选、不给就本机识别（第八节第 3 条）。
> 相关：[Sky Studio 的任务](sky-studio-jobs.md) 第五节（云端旁白 / 克隆）、[阻塞的媒体读取](blocking-media-reads.md)、[写代码的规范](coding-standards.md)。
> 案例：[克隆的参考录音被降到 16 kHz、默认只截 10 秒](../bugfixes/2026-11-10-voice-reference-16khz-short-sample.md)。

## 一、参考录音的规格（和 Sky Studio 3.4 同一个口径）

| 项 | 规矩 | 为什么 |
| --- | --- | --- |
| 格式 | **44.1 kHz 单声道 16-bit PCM WAV**（`VoiceReferenceSample.wavData`，44 字节的头） | 同一段 10 秒中文参考：16 kHz 版 zonos2 读出 44 秒、后半段跑稿，44.1 kHz 版正常（`zonos2-test-2026-11-08` zh-A / zh-B）；之后各轮实测都用这个规格 |
| 最短 | 至少 **10 秒有效人声**（第二节） | MiniMax 克隆的硬要求（`round5-2026-11-09` B 节「接口文档的参考要求」） |
| 最长 | 3 分钟；超过就挑一段（第三节），终点在 3:00 前后 1 秒内，整段**不到 181 秒** | 决定第三节第 3 条；服务器只守上限 180 秒、容差 1 秒 |
| 上传 | `/uploads` 的 purpose **`voice_reference`**、`audio/wav`（`VoiceReferenceSample.uploadPurpose` / `contentType`，只在这里写） | 决定第七节第 2 条：上限 35 MB（十进制）；3 分钟单声道约 16 MB |
| 存几段 | 每个声音按语言各存一段（声音库，PR 6） | 决定第三节第 3、7 条 |

不做：判断有没有背景音乐、是不是一个人在说（本机没有可靠的办法），只在界面和说明书里写提示（方案第六节）。

## 二、有效人声怎么数（SkyCut 和服务器必须一样）

- 要上传的 16-bit 采样按服务器解码的方式换回 Float（÷ 32768），从文件开头起 **20 ms 一格**（44.1 kHz 是 882 个采样），
  一格的**均方根 ≥ 0.0056**（均方 ≥ 3.136e-5，约 −45.04 dBFS，不是精确的 −45 dBFS）就算有声；
  **有效人声 = 有声的整格数 × 20 ms**，不满一格的尾巴不算。
- **门限是和 Sky Studio 的跨仓库合同**：SkyCut 0.0056，服务器的 `too_little_speech` 兜底故意放宽到 **0.0055**（同一个 20 ms 的格子、
  只数满格），吃掉两边浮点和取整的差别，保证服务器只会比 SkyCut 宽、不会更严。SkyCut 这边是单独写死的常量
  `VoiceReferenceWindow.speechRMSFloor`，不借配音响度的 `AIVoiceLevel.activeFloor`——调配音的门限不许把合同带着变
  （扫描守卫 `checks/MCP/voice-reference-wiring.sh`；案例：[门限借了配音响度的常量](../bugfixes/2026-11-10-voice-reference-floor-borrowed-from-voice-level.md)）。
- 规则只在 `VoiceReferenceWindow` 一处（`Meter` 量响度、`voicedFrames` 数格、`minimumVoicedFrames` = 500）。挑段时按它数，
  写好的 16-bit 采样再按它数一遍（`VoiceReferenceSample.voicedSeconds(of:)`；浮点源刚过门限的格子量化之后可能就不够了，以后者为准）：
  不到 10 秒不写文件、不上传，报错说还差几秒，`AIToolError` 带着结构化的 `reason: too_little_speech`（和服务器同名）、`voiced_seconds`、`missing_seconds`。
- 重采样过来的素材（48 kHz、16 kHz、AAC）**正好 10.0 秒**的会被拒：重采样器在结尾少吐约 1 ms，第 500 格不满、不算。服务器数的就是上传的文件，
  结果一样，不算破坏合同；录音要留余量，别卡着 10 秒。

## 三、挑哪一段（`VoiceReferenceWindow.choose`，纯值）

1. 不到 3 分钟（≤ 180 秒）用整段，`autoSelected` = false。
2. 超过 3 分钟：
   - **起点**：这段声音的开头，或一个停顿之后的开口前 40 ms（开口 = 停顿后第一个有声的格）；
   - **终点**：落在 3:00 前后 1 秒内的停顿里、离停顿两头至少 40 ms（取最早够得着的那个格子边）；或者就是这段声音的尽头（够得着的话，用真实时长）；
   - **停顿** = 连续 ≥ 0.2 秒（10 格）都低于门限，开头、结尾的静音也算；更短的小停顿不切（`round5-2026-11-09` B 节「切口修正」：60 ms 的短静音切出过半个词）。
3. **打分**：有效人声多的赢；一样多比前 15 秒谁更密（IndexTTS2 上游只用参考的前 15 秒）；再一样取早的、短的。
4. 哪个起点都找不到自然的终点（一直有声、没有 0.2 秒的停顿）才退一步：终点放在 3:00 前后 1 秒里最安静的格子边上（两边两格加起来最轻，一样轻取早的）。
5. 结果说清用了哪一段：`VoiceReferenceSample.Sample` 带原文件里的起止秒、有效人声、`autoSelected`，`summary(name:)` 是写给 AI / 用户的那一句
   （「Voice sample: 1:12–4:12 of talk.mov, 2 min 41 s of clear speech, picked automatically …」）；以后 `POST /voices` 的 `source` 带起止秒和 `auto_selected`（PR 6）。
   时间都向下取整到秒：180.5 秒的样本写成 3:00、3 min 0 s，不会在「最长 3 分钟」旁边显示 3:01。

和方案的一处不同：方案写「每 0.5 秒滑一次」，实现直接枚举全部合格的起点（开头和每个停顿后的开口）——那种滑法挑得到的起点都在里面，结果只会更好；
每个起点二分找终点，几小时的文件也只是「停顿数 × log」。

## 四、读和写（`VoiceReferenceReader` / `VoiceReferenceSample`）

- AVAssetReader 直接按 44.1 kHz 输出 Float；立体声取左右平均，多于两声道先让 AVFoundation 按立体声布局混下来（同 `AIListenAudioWindow`）。
- 按 PTS 落到采样格上：第 n 个采样就是 `from + n / 44100` 秒，缺的补零、重叠的丢掉——AAC 的编码延迟、包边界都不挪时间，挑段算的时间和截出来的采样对得上。
- **两遍**：先把给的那一段整个读一遍、只留 20 ms 的响度（几小时的视频也只占几 MB），挑完再只截那一段写 WAV；
  44.1 kHz 16-bit 单声道的源一个采样都不变（量化是 ×32768 四舍五入，和解码时的 ÷32768 互逆）。
- 量化（`VoiceReferenceSample.quantize`）先排除坏采样再转整数：浮点源里的 NaN、±Inf 记成 0，特别大的数先在浮点上夹到满幅；
  直接 `Int(_:)` 会让整个 App 崩掉（[坏采样让 App 崩掉](../bugfixes/2026-11-10-voice-reference-nan-sample-crash.md)）。
- 阻塞的读取只在 `MediaReadQueue.analysis` 上跑；reader 的 `cancelReading` 只在读取体自己的 defer 里，外面的取消只置停止标记
  （[阻塞的媒体读取](blocking-media-reads.md)「读取中的取消与释放」）。字幕生成的 `AudioWindowReader`（16 kHz、async 里读的那个例外）不许再拿来做参考录音。
- 文件写在调用方给的文件夹里，名字 `reference.wav`；被拒、被取消都不留文件（读完到写之间再看一次取消，晚到的取消也不写）。

## 五、谁在用

- **现在没有生产入口**：`add_voiceover` 的 `clone_from`（参考录音随读稿现做现传一次）**2026-11-10 在声音 PR 3 里去掉了**（决定第七节第 8 条；
  方案原排在 PR 6，PR 3 改写读稿的流程（先整段报价再回任务号）和恢复记录（version 2）时一起去掉，免得把一条哪个服务器都走不通的旧路搬进新流程：
  线上的 Sky Studio 不认 `voice_reference` 这个用途，新的声音服务的 `voice_clone` 不再收 `inputs.reference_audio_url`）。带 `clone_from` / `clone_start` /
  `clone_seconds` 就是说明上没有的参数名，整个调用不做。过渡期不能克隆，用户已接受（决定第十二节）。同一天 PR #350 加的「报价之前做好参考录音、
  人声不够当场拒并把 `reason` / `voiced_seconds` / `missing_seconds` 带进 get_job」那一段随之删了；`AIToolError.details` 进 get_job 的那一手留着，声音 PR 6 用。
  `VoiceReferenceSample.prepare` 这段时间只有自检在调（第六节）。
- **`manage_voices create` / `add_reference`（声音 PR 6）**：只调 `VoiceReferenceSample.prepare`，在问授权之前就做好（人声不够当场拒、什么都不传）；
  授权的令牌绑做好的那段 WAV 的内容哈希（第八节）。用声音库的声音读稿（`voice=voice_…`）不再传参考，参考从声音库拿。
- **设置里的新建声音对话框（声音 PR 8，第九节）**：选的文件、现录的那个文件都只过 `VoiceReferenceSample.prepare` 这一遍（`NewVoiceModel`），
  没有第二份「够不够格」的算法；界面上「用了哪一段、有效人声多少」就是它回的 `Sample`。

## 六、回归

| 检查 | 守什么 |
| --- | --- |
| `scripts/check-mcp.sh` 的 `VoiceReferenceChecks`（纯值） | 门限是 0.0056（0.0056 和精确的 −45 dBFS 算有声，再小一点和服务器的 0.0055 不算）、10 秒下限、3 分钟上限（正好 3 分钟、结尾有停顿还是整段）；整段、人声多的那段、一样多比前 15 秒、再比早；切口只在 ≥ 0.2 秒的停顿里且离两头 40 ms、尽头能当终点、一直有声时退到最安静的格子边；和照规矩直写的穷举对 16 组随机样本（含只有小停顿的）；分块量的响度 = 一口气量的；WAV 头、量化往返、NaN / ±Inf 记 0 且特别大的夹住、写给 AI 的那一句（时间向下取整）、上传用途 |
| `scripts/check-mcp.sh` 的 `VoiceReferenceFileChecks`（真读真写） | 现写素材走生产的 `prepare`、把写出来的 WAV 按字节读回来：44.1 kHz 16-bit 的源逐采样不变；48 kHz 立体声 4 分钟挑在说话密的 3 分钟、开口前 40 ms 起、停在最后一个字后 40 ms（和读到尽头人声一样多，取短的）、不到 181 秒、左右取平均；点名的一段原样截、采样数正好；AAC 的时间对得上；只有 8 秒人声的拒、说还差 2 秒、不留文件；取消不留文件；照审查的 `borderline.wav` 现写的贴边样本（9.9 秒 + 5 格 ±184）正好 10.0 秒、收；浮点刚过门限、量化后不够的 10 格按写出去的数（9.9 秒、拒）；带 NaN / ±Inf / 1e20 的浮点素材不崩、那几处写成 0 / 0 / 0 / 满幅 |
| `checks/MCP/voice-reference-wiring.sh`（扫描，`check-mcp` 和 `check-guards` 都跑） | 门限是写死的 `speechRMSFloor = 0.0056`，`VoiceReferenceWindow` 的代码里不碰 `AIVoiceLevel` |
| ~~`scripts/check-voice-recovery.sh`（真 App 对象）~~ | 2026-11-10（声音 PR 3）去掉 `clone_from` 时这几条一起删了：读稿不再上传参考、不再在任务里做参考录音。上传用途、WAV 规格、人声不够的原因仍由上面三项钉着；声音库建声音的真 App 检查在声音 PR 6 加回来了（第八节） |

反向验证（2026-11-10，每一处临时改回去、跑、再恢复）。PR #346：

| 临时改成 | 红了什么 |
| --- | --- |
| `VoiceReferenceReader.sampleRate` = 16 kHz | `check-mcp` 12 条：采样率、有效人声的换算、整段 12 秒、WAV 头、逐采样往返、48 kHz 立体声、点名的一段、AAC 的长度和时间；`check-voice-recovery`：传上去的不是 44.1 kHz |
| `minimumVoicedFrames` = 150（3 秒） | 10 秒的常量、9.98 秒不够、8 秒人声被拒且不留文件 |
| `uploadPurpose` = `audio` | 上传用途那一条；`check-voice-recovery`：上传不是 `voice_reference` |
| `pauseFrames` = 9（0.18 秒也算停顿） | 停顿的定义、「小停顿不能切」（终点挪到 180.84 秒）、穷举对账的 3 组只有小停顿的样本 |
| `cloneSource` 换回「默认 10、夹在 5–30」 | `check-voice-recovery` 3 条：5 秒不拒、不给时成了 10 秒、45 秒被夹到 30 |
| 去掉落地前从恢复记录同步声音说明的那一行 | 一次就做完的克隆，结果不说用了哪一段（恢复出来的那次照样有：说明从记录里读） |

审查之后的修正 PR：

| 临时改成 | 红了什么 |
| --- | --- |
| `quantize` 换回 `Int16(clamping: Int(…))` | `check-mcp` 当场崩（Double value cannot be converted to Int…，SIGTRAP，退出码 133） |
| `speechRMSFloor` = 0.0056234（精确的 −45 dBFS） | 扫描守卫先红；摘掉扫描再跑，运行时三条红：常量、边界两格、贴边样本（只剩 9.9 秒、被拒） |
| `speechRMSFloor` = `AIVoiceLevel.activeFloor`（数值一样） | 只有扫描守卫红；摘掉扫描，运行时 4371 项全过 —— 比数值查不出耦合，所以要那条扫描 |
| 写出去的采样不再数一遍（用挑段时的数） | 浮点刚过门限的样本没被拒；带坏采样的那份算成 14.98 秒 |
| 3 分钟的边界 `>` 改成 `>=` | 正好 3 分钟、结尾有停顿的那份变成挑段（179.54 秒） |
| 去掉报价之前做参考录音那一步 | `check-voice-recovery` 3 条：6 秒的素材没在报价之前拒、发了 POST、写了恢复记录 |
| `fail()` 不把结构化的原因带进 get_job | `check-voice-recovery`：6 秒素材的 get_job 里没有 `reason` / `missing_seconds` |

全部恢复后转绿。读完到写之间再看一次取消（第 6 条）没有确定的触发办法，没做反向验证。
两张表里牵涉 `check-voice-recovery` 的几行是当时的记录；那几条检查在声音 PR 3 随 `clone_from` 一起删了。

## 七、人工回归（真 Key；声音库上线、新建声音的界面做好之后）

- [ ] 新建声音：录 10 秒（刚够）、录 45 秒、选一个 3 分 30 秒的文件：说出用了哪一段，试听那一段（方案 9.3，声音 PR 8）。
- [ ] SkyCut 算出刚好 10 秒多一点有效人声的样本，服务器不回 `too_little_speech`（两边口径一致）。
- [ ] 一段 3 分钟以上、背景有一点噪声（比 −45 dBFS 响）的录音：噪声也会被当成「有声」，挑段只按响度——确认界面的提示（一个人说、没有背景音乐）写到了。

## 八、声音库的工具（`list_voices` / `manage_voices`，声音 PR 6）和全部权限下的长期授权（声音 PR 7）

> 方案 4.5、4.6、9.1 第 8、9、12 项；AI 那一面的规矩在 [AI 接口](ai-control-mcp.md)第四节第 58 条（第 6 条：两种权限模式），用声音库的声音配旁白在
> 第 40 条和 [Sky Studio 的任务](sky-studio-jobs.md)第五节。接口合同在 Sky Studio 仓库 `docs/agents/skycut-api.md`「Voice library」。

1. **读和写分开**（同角色 A/B 的先例）：`list_voices` 只读免费，`manage_voices` 写（服务器上的事，**不登记时间线撤销**；删了就是没了，结果说清楚）。
   路由里 `list_voices` 不排队、`manage_voices` 排队但不摆剪辑页、不算这一轮；两个都不碰工程（不收 `project`）。
2. **列出来的**（`SkyStudioVoiceListing`）：预设一种语言一份（`listed` 的、按打分高到低、默认的标出来，性别和说明按这种语言报：同一个预设中英文可能是两个人），
   没有自己名单的语言照 `other_languages`（英文那份）并写 `list_language`；我的声音只有 `SkyStudioVoice.json` 那几样，**没有任何服务商 id**。
3. **用录音建声音 / 加一种语言**（`SkyStudioVoiceRecordingTool`）：参数核对 → 点名文件夹以外的先过 `AIWorkspace.confirmReading` → 本机做参考录音（第一到四节）→
   **问授权**（`SkyStudioJobGate.voiceConsent`，问句带 `/models` 的 `voice_consent.per_recording` 英文原文和版本，AI 照会话语言转述）→ 点过头才传
   `voice_reference`、`POST /voices`（`consent: true` + 版本、`source` 写用了哪一段、`idempotency_key` 从令牌绑的身份算）或 `POST /voices/{id}/references`。
   令牌绑**完整身份**（`SkyStudioVoiceApproval.Recording`）：文件路径、大小、修改时间、做好的那段 WAV 的 SHA-256、用的那一段、语言、名字 / 声音、版本，外加账户戳；
   换任何一样另发一张。全部权限 + 有效的长期授权不问，带 `consent: "standing_grant"`（第 7 条）。**加一种语言**（`add_reference`）读到 Key 先 `GET /voices/{id}`：
   已经有这种语言就当场说（`SkyStudioVoiceLibraryErrors.referenceExists`，和服务器的 409 同一句）、什么都不问不传；问句写声音的**名字**，令牌照旧绑 id
   （[案例](../bugfixes/2026-11-10-add-reference-asks-before-reading-the-voice.md)）。AI 这一路的 `consent: true` 和 `"standing_grant"` 只在这个文件、
   `voiceConsent` 放行之后造（`checks/sky-studio-wiring/voice-library.sh`；`consent: true` 另一处是对话框里用户自己勾了那一句之后，第九节）。
   身份和「传、建 / 加」那一步在 `SkyStudioVoiceRecordingSubmission`，两个入口共用。
   **录音的语言可选**（方案 4.6；2026-11-11，`SkyStudioVoiceRecordingLanguage`，[案例](../bugfixes/2026-11-11-manage-voices-language-required.md)）：
   - AI 给了 `language`：核对写法、照它的，**不识别、不拿识别的结果盖掉**（识别只在这台 Mac 装了的语言里裁决，认错的正是没装的那一种）；
     写错的照旧报错，给空的算没给。
   - 没给：在做好的参考录音上识别，和对话框**同一份**（`SkyStudioVoiceServices.detectLanguage` 的默认值就是 `VoiceSampleLanguage.detect`，
     第九节第 4 条；不另写候选 / 裁决）。识别成了什么写进授权的问句和结果（`language`、`language_detected: true`，做成之后再加一句
     `language_note` 叫 AI 转告：这一版换不了一段录音的语言，认错了只能删了重建）。
   - 识别不出来（把握不够、一个模型都没装、macOS 15）：**不猜**，一样都不问、不传，报 `reason: language_undetected` 和「带上 language 再调，
     不确定就问用户」；不叫 AI 去点界面（同 `AIHarvestFailure`）。
   - 识别在参考录音做好之后、问授权之前。令牌照旧绑语言：点过头照原样再调（再识别一次）和带上识别出来的 `language` 再调，认的是同一张。
     全部权限 + 长期授权不问的那一路（第 7 条），识别成了什么只在结果里（`language_detected`、`language_note`），AI 照转告。
   - 加一种语言时「这个声音已经有这种语言」分两处查，都在问之前、同一句（`SkyStudioVoiceRecordingLanguage.refuseExisting`）：AI 给的语言读到声音就查
     （不读文件）；识别出来的语言识别完再查，并多说一句它是识别出来的、认错了带上 `language` 再调。
4. **设计**（`SkyStudioVoiceDesignTool`）：先 `/quote`（`voice_design`、`model: auto`，描述的语言决定 MiniMax / Qwen3，SkyCut 不挑），再问一次性费用
   （`SkyStudioJobGate.voiceOneTime`：先判每日硬预算，问句「约多少（最多多少）」），点过头记账、起任务（`SkyStudioVoiceLibraryJob`：`get_job` 报新声音、
   1 小时的 `sample_url`、实收；账按服务器的结算证据改，没花出去的退回）。价格一律从报价来，名片和说明书不写数。
5. **建 MiniMax 版**（配旁白碰上 `default_needs_one_time`，`SkyStudioVoiceOneTimeStep`）：问、`skip_one_time` 照不花钱的那个读、点头起 `voice_enroll` 任务、
   做完再调一次 `add_voiceover`（见 [AI 接口](ai-control-mcp.md)第 40 条）；全部权限 + 长期授权不问、直接起（第 7 条）。旁白中途某一批的备用要先建（任务结束码 `fallback_needs_one_time`，
   `SkyStudioVoiceFallbackFee`）：get_job 带问句、价和令牌，`resume` + 令牌建、做完 `resume` + `generate_missing=true`，`resume` + `skip_one_time=true`
   照原来的模型重试（[Sky Studio 的任务](sky-studio-jobs.md)第五节）；全部权限 + 长期授权直接建（get_job 带 `enroll_job_id`）。
6. **删除**：请求批准模式问一句（问句写名字；正在删的声音 GET 不到，写 id）、全部权限直接删；存储一时不可用（503 `voice_library_unavailable` +
   `reason: storage_unavailable`）再发一次，还不行就说「已经看不见了，再调一次 delete 接着删」。
7. **两种权限模式**（声音 PR 7 起，方案 4.5）：照 `SkyStudioVoiceStanding.voiceAsk`（`SkyStudioJobGate.VoiceAsk` 三种）——
   - 请求批准模式（`.ask`）：授权、一次性费用、删除都问；
   - 全部权限 + 这个账号有有效的长期授权（`GET /voices/consent-grant` 说 `active`，`.standing`）：**不问**。建声音带 `consent: "standing_grant"`，设计、
     建 MiniMax 版（配旁白开头和旁白中途的那一笔）直接做，删声音直接删；结果带 `full_access`（做了什么、最多花多少，AI 照转告），工程的提示条也说一句；
   - 全部权限、还没有有效的长期授权（读不到、没记过、别的 Mac 关了全部权限撤了、文案升了版本，`.once`）：用录音建声音、设计、建 MiniMax 版**第一次照请求批准
     模式问一次**，问句后面接打开全部权限时那段说明（`SkyStudioVoiceStandingNotice.missingText`：价目、额度、长期授权那句），令牌另绑那一版（请求批准模式发的码
     答不了它）；点过头先记长期授权（`POST`，记不上不挡这一次），这一段录音照问过的带 `consent: true`；以后不再问。删声音不花钱、不要授权，照全部权限直接删；
   - 带 `standing_grant` 被 Sky Studio 拒（`no_standing_grant` / `consent_outdated`：GET 之后刚被撤）：照 `.once` 问一次。
   每日硬预算两种模式都拦（一次性费用先判预算）。问用户只经 `SkyStudioJobGate`（不另开确认入口，扫描钉着）。
8. **声音库用不了**（503 `voice_library_unavailable`，`reason: not_configured`：Sky Studio 的私有声音桶没配）：`list_voices` 照回预设、`mine` 写一句；
   `manage_voices` 各个动作、`add_voiceover voice=voice_…` 都报「暂时用不了、一分没花、稍后再试、预设照常」，**不退本机**（`SkyStudioVoiceLibraryErrors`）。
9. **长期授权怎么记、怎么撤**（`SkyStudioVoiceStanding`，方案 5.6；`/voices/consent-grant` 只经它，扫描钉着）：
   - 设置里选「全部权限」先弹说明（`FullAccessConsentSheet`：不再先问的几件事、一次性费用价目从 `/models` 的 `minimax-voice-design` / `qwen3-voice-design` /
     `minimax-voice-clone` 读 —— 按次收的写「约 `typical_credits`」，按字数收的（`price.per == "1000_characters"`，Sky Studio #247 起的 Qwen3 设计）写
     「描述加试读句每开始 1,000 字 `credits`」，读不到写「以报价为准」；实际多少照旧只问 `/quote` —— 每日额度、打开即确认的那句 —— SkyCut 认识的版本显示译文，不认识的显示服务器的英文原文），
     按「同意并打开」才写 Store、`POST` 用户看到的那一版；「取消」什么都不改；每次切到全部权限都弹。记不上（没 Key、没连上、Sky Studio 不收）照样打开，设置里写一行
     「还没记上，第一次会问一次」。切回请求批准立刻写 Store、`DELETE`。
   - `set_settings ai_access_mode=full_access`：照旧永远先回确认码（`AISettingsApproval`），问句后面接 `SkyStudioVoiceStandingNotice.turnOnText`，令牌另绑
     那一句的版本；点过头写 Store、`POST`，结果报 `voice_standing_consent`（`recorded` / `not_recorded` + 原因）；关掉 `DELETE`、报 `revoked`。
     **先记 / 撤、再拍设置**：同一个回答里 `sections.ai.voice_standing_consent` 和顶层那一份必须一样（2026-11-11 之前先拍后记，关掉之后设置那一处还写
     `recorded`，[案例](../bugfixes/2026-11-11-set-settings-stale-standing-consent.md)；`StandingChecks` 两处都查）。
   - **升级前就开着全部权限**：新版第一次读到 Key（启动时静默读到、或存下新 Key）时 `migrateIfNeeded` 替用户记上、不问（用户 2026-11-09 定）；这台 Mac 上只做一次
     （`SrtFlow.skystudio.voiceStandingConsentMigrated.v1`），开着的是请求批准就记成做过、什么都不发；已经有有效的不再记；记不上下次读到 Key 再试。
   - 换了 Key：设置里那一行的状态清掉（账号不同，Sky Studio 那边各记各的）。

| 检查 | 守什么 |
| --- | --- |
| `scripts/check-sky-studio.sh` 的 `VoiceLibraryToolChecks`（纯值 + 真走 `SkyStudioJobGate`） | 预设名单（默认的标出来、没有名单的语言照英文并说明、性别按语言）；授权的令牌换路径 / 大小 / 修改时间 / 内容 / 起止 / 语言 / 名字 / 版本 / 账户都另发一张，一次性费用换价 / 语言 / 声音 / 模型、设计换描述 / 试读句 / 价都另发，全都以 `skystudio:` 开头；授权 `.ask` / `.once` 都问、同一件事回同一张、只收一次，`.once` 的问句带说明、请求批准模式的码答不了它，`.standing` 不问；一次性费用三种都先判每日额度（超了不发码不记账）、问的时候不记账、点过头按报价记账，`.standing` 不问直接按报价记账；删除请求批准问、全部权限不问；`voice_library_unavailable` 两种 reason 分开说、`voice_limit` / `reference_exists` / `too_little_speech` 的话 |
| `scripts/check-mcp.sh` 的 `SkyStudioVoiceChecks` / `GuidePilotChecks` | 两个工具的参数名、动作词表就是 App 分派的五样、只读 / 写 / 会删；`manage_voices` 只有 `action` 必给、`language` 的说明写着可选和不给会怎样、`create` 一节照可选写、有一个例子不带 `language`；名片必含、说明书必含（分节照 4.10、设计一节不写价）、地图的 Voices 一行和 Paid 一行；名片 ≤ 450、按性质的固定说法、新工具没有迁移前的原文 |
| `scripts/check-voice-recovery.sh` 的 `LibraryChecks`（真 App 对象 + 假协议 `VoiceLibraryHTTP`） | 列出（声音库用不了照回预设、只要预设不问声音库）；建声音没点头什么都不传、点过头传 `voice_reference` 一次、`POST /voices` 带授权和版本 / 私有上传名 / 用了哪一段 / 稳定的 key，换一段的令牌不认；删除请求批准问了才发、全部权限直接发、存储失败再发一次；设计没点头不起任务不记账、点过头 `max_credits` 是报价、get_job 报新声音和样音、账按实收；用声音库的声音配旁白：要建 MiniMax 版先问（一批都不交）、`skip_one_time` 每批 `voice_clone` 带同一个 plan、点头起 `voice_enroll`、声音库用不了报错不退本机 |
| `scripts/check-voice-recovery.sh` 的 `LibraryLanguageChecks`（真 App 对象，识别换成假的、数它被叫了几次） | 不给 `language`：识别一次、问句和结果写识别成了什么、没点头什么都不传、照原样带令牌再调建成且 `POST /voices` 带识别出来的、带上识别出来的 `language` 再调认同一张且不再识别；识别不出来回 `language_undetected` 和「带上 language 再调」、话里没有界面的词、什么都没传；给了就照给的（识别一次都不叫）、写错的照旧报错、给空的算没给；`add_reference` 同一条路，识别出来的语言那个声音已经有时问之前就拒、说它是识别出来的、什么都不传 |
| `scripts/check-voice-recovery.sh` 的 `FallbackFeeChecks`（真 App 对象） | 旁白中途备用要先花一次性费用：get_job 带价（结束码带的、声音照恢复记录）和令牌、两条路都写在 next_step、恢复记录记下这一笔；普通 resume 不建、这一笔留着且 get_job 再问一遍（同一张令牌）；`skip_one_time` 不建、照原来的选择重报价、全部落地；别的令牌再问（同一张）；那张令牌按报价记账、`voice_enroll` 带模型 / 声音 / 语言 / max_credits，之后 `generate_missing` 读完 |
| `scripts/check-sky-studio.sh` 的 `VoiceStandingNoticeChecks` / `AccessChecks`（纯值） | 说明的价目照目录快照读（751.4 / 22.5 / 377.6，没有 typical 用 credits、少了的模型那一行不写）、额度、授权那句和 Sky Studio 导出的 v1 一字不差、读不到 `/models` 的退路；给 AI 的两段英文；`set_settings` 打开全部权限的问句带说明、令牌绑那一句的版本（新版本另问）、关掉的问句不带 |
| `scripts/check-voice-recovery.sh` 的 `StandingChecks`（真 App 对象 + 假协议） | 全部权限 + 长期授权：建声音不问、带 `standing_grant`、结果和提示条说一句，设计直接起任务，每日额度照拦，配旁白建 MiniMax 版直接起（`skip_one_time` 照收），旁白中途那一笔直接建（`enroll_job_id`）再 `generate_missing` 读完；没有长期授权：问一次（这段录音那句 + 说明）、点过头先 `POST` 问句里那一版再带 `consent: true` 建、之后不再问；Sky Studio 拒 `standing_grant` 时问一次；`set_settings` 打开问句带价目和那句、点过头记、关掉撤、记不上照样打开并报 `not_recorded`；升级补记：请求批准什么都不发、记不上下次再试、记上了只做一次、已经有有效的不再记 |
| `checks/sky-studio-wiring/voice-library.sh`（`checks/sky-studio-wiring.sh` 第 11 节 source 进来，扫描） | `consent: true` 和 `standing_grant` 只在建声音的工具里、过了 `voiceConsent` 之后造，`standing_grant` 只在 `.standing` 时用；`/voices/consent-grant` 只经 `SkyStudioVoiceStanding`；改权限模式的文件和告诉长期授权的文件对得上、设置里只有「同意并打开」写全部权限、读到 / 存下 Key 时都补记；`/voices` 的路径只在 `SkyStudioVoiceAPI`；没有 MiniMax voice_id 的样子；声音库的工具和长期授权问用户只经 `SkyStudioJobGate`；声音库的声音不退本机 |

`language` 可选那一条的反向验证（2026-11-11，八处各临时改坏、看红、恢复）记在[案例](../bugfixes/2026-11-11-manage-voices-language-required.md)。

人工回归（真 Key、要花积分的先请用户批准预算）：

- [ ] 请求批准模式：用一段录音建声音，问句是 Sky Studio 那句授权（照会话语言转述）、点头后建成；换一段录音另问；删声音问一句、删了 `list_voices` 里没了。
- [ ] 设置里切到全部权限：弹说明，价目对得上 `/models`（中 / 英 / 西三种界面、默认窗口大小下无截字）；取消就不改；同意之后 AI 用录音建声音、设计、建 MiniMax 版、
      删声音都不问、做完说清楚花了多少，提示条也说一句。
- [ ] AI 用 `set_settings` 切全部权限：问句里带同一段说明；同意之后记上授权（`voice_standing_consent: recorded`）；切回请求批准撤掉。
- [ ] 换一个 Sky Studio 账号：全部权限下第一次用录音建声音会问一次（问句带说明），之后不问。
- [ ] 升级前就开着全部权限：装上新版、第一次连上 Sky Studio 就记上长期授权，用录音建声音不问。
- [ ] 设计一个英文描述的声音（Qwen3，便宜的那个）：报价、点头、`get_job` 给样音链接、听一遍；再用它读一句中文、一句英文。
- [ ] 用自己的声音读一段英文：第一次问要不要建 MiniMax 版；不建（`skip_one_time`）照 IndexTTS2 读完；建了之后再调一次照默认读。
- [ ] 旁白中途某一批的备用要先建 MiniMax 版（服务器回 `fallback_needs_one_time`；真遇上时）：get_job 问价、`resume` + 令牌建、再 `generate_missing` 读完；
      另一次照 `skip_one_time` 用原来的模型重试。
- [ ] Sky Studio 没配声音桶时（或断网）：`list_voices` 照回预设，用 `voice_…` 配旁白报错、没换成本机的声音。
- [ ] 不带 `language` 建声音（macOS 26、中文和英文的转写模型都装了）：一段中文录音、一段英文录音，问句里写的是识别出来的那种语言，建成后
      `list_voices` 里那个声音的语言对；一段这台 Mac 没装模型的语言（比如日语）：报 `language_undetected`、没有问句，带上 `language=ja` 再调能建。
- [ ] 带着 `language` 建（故意和录音不一样，比如中文录音写 `en`）：照写的建，问句里没有「detected」。

## 九、声音库的界面（设置里的一节、声音选择器、新建 / 设计声音，声音 PR 8）

> 方案 5.1–5.4、5.7、9.1 第 13 项、9.3「界面」。文件在 `Sources/SrtFlow/VoiceLibrary/`。相关：[顶部工作台与统一设置](workbench-and-settings.md)（「剪辑与声音」那一类）、
> [本地化](localization.md)、[预览性能 ratchet](preview-perf-ratchet.md)、[即时提示](instant-tooltips.md)、[签名与系统权限](code-signing-and-permissions.md)（麦克风）。

1. **界面和 AI 的工具是同一条路，不另写一份逻辑**（扫描守卫钉着）：
   - 建声音 / 加一种语言的录音：参考录音只经 `VoiceReferenceSample.prepare`，交只经 `SkyStudioVoiceRecordingSubmission`（身份、`voice_reference` 上传、
     `POST /voices` / `…/references`、用了哪一段、从身份算的 idempotency_key）。同一段录音、同一个名字和语言，对话框和 `manage_voices` 发的是同一个 key。
   - 删除只经 `SkyStudioVoiceDeletion`（存储一时不可用再发一次只有这一份）；设计只经 `SkyStudioVoiceDesignOrder`（核对、起 `SkyStudioVoiceLibraryJob`）。
   - 服务器的错误是哪一种只在 `SkyStudioVoiceLibraryErrors.kind` 分一次：给 AI 的英文（`message`）和界面上照语言写的那一句（`VoiceLibraryText.message`）都从它来；
     界面上的话不许出现「去调某个 AI 工具」。
   - 「声音库变了」（`SkyStudioVoiceLibraryChange`：建、加录音、改名、删、设计好了，AI 做的也算）一声，开着的那一节自己再取一遍。
2. **授权是对话框里的一勾**（方案 5.3：这是用户自己在操作，不是 AI 在问，两种权限模式都有）。**只有勾上了才造 `consent: true`**（带 `/models` 那一句的版本）：
   `NewVoiceGate` 没勾就不让按，`NewVoiceModel.submit` 里 `guard agreed` 之后才造（两道，守卫钉着后一道）。勾的那句是 `voice_consent.per_recording` 的本地化版本：
   **认得的版本（`voice-consent-v1`）显示译文，服务器换了新版本而表里还没有译文时显示服务器的英文原文**——用户同意的必须是交上去的那个版本说的话；
   加一版译文 = `VoiceLibraryText.knownConsentVersion` 和三张表一起改。开了全部权限、`GET /voices/consent-grant` 说这个账号有有效的长期授权时默认勾上（用户动过就不替他改；
   交的仍是这一次的 `consent: true`，长期授权那一种是声音 PR 7 的事）。
3. **声音库的几种样子**（`VoiceLibraryStore.Phase`）：没有 Key →「接上 Sky Studio 才能用」+ 去「设置 → Sky Studio」的按钮；钥匙串要授权 → 同一个按钮（去那一页点「允许…」）；
   `voice_library_unavailable` →「声音库暂时用不了，稍后再试」，新建、设计灰着（列表是空的，改名 / 删除无从点起），**预设照样能浏览、试听**；别的毛病 → 那一句 +「重试」。
   Key 只静默读（打开设置不弹钥匙串框，`.prompting` 仍只有面板起的 upscale 任务用）。
4. **录音的语言**先替用户选好、可改（`VoiceSampleLanguage`）：macOS 26 上用生成字幕那套两段式检测——候选和裁决 2026-11-10 从 `TranscriptHarvester` 原样挪进了
   `SpokenLanguageProbe`，两边共用（只在已装的语言里裁决、不为它下载模型，探针是参考录音的前 20 秒）。检测不出来、一个模型都没装、macOS 15：**那一行空着、要用户选，不许猜**
   （语言记错了，服务器选模型跟着错）。用户选过就不再替他改；加录音时检测出这个声音已有的语言也不替他选。能选的是一份常用语言的名单（检测出名单外的照样能用）。
   `manage_voices` 没给 `language` 时用的也是这一份（第八节第 3 条）：检测不出来时界面是留空等用户选，AI 那一路是报错叫它带上 `language` 再调。
5. **现在录**（`VoiceSampleRecorder`）：第一次按「录」才请求麦克风授权（和录屏同一个请求口 `ScreenRecordingPermissions.requestMicrophoneAccess`）；被拒了说去
   「系统设置 > 隐私与安全性 > 麦克风」打开、给一个打开系统设置的链接。录成和参考录音同一个规格的 WAV（44.1 kHz 单声道 16-bit），到 3 分钟自己停；录下来的文件
   和选的文件一样过 `prepare`。一秒十次的电平只叫醒录音那一小块视图。麦克风的用途说明（`InfoPlist.strings` 三种语言 + `packaging/Info.plist`）写了「录屏的解说」和「新建声音时的样本」两样。
6. **「新建」为什么还灰着**一次只说最要紧的一样（`NewVoiceGate`，纯值）：声音库用不了 → 满了（每个账号 50 个；服务器另外卡 `voice_limit`）→ 没起名字 → 还没有能用的录音
   （人声不够的那一句由 `prepare` 给：有多少秒、至少要 10 秒）→ 没选语言 → 这种语言已经有录音了（加录音时；已有的语言本来就不列）→ 没勾授权。加录音不问名字、不数上限。
   费用一行写明新建免费、MiniMax 版第一次用到再说（方案 5.3）。
7. **设计声音**（`DesignVoiceModel` / `DesignVoiceSheet`）：填好描述和名字、停 0.6 秒才问 `/quote`（免费、不建任务）；显示「将用 MiniMax / Qwen3 设计 · 约 X 积分（最多 Y）」
   （大概和最多一样时只写一个数）；按钮「设计（最多 Y 积分）」**按下就是确认**（和 upscale 面板同一个口径，不走确认码）：照报价先过每日硬预算
   （`SkyStudioJobGate.reserveWithoutAsking`，超了那一行标红、按钮灰着）、记账、起任务。**报价对的是哪一份就交哪一份**：改了任何一个字，手里的报价作废、重新问。
   设计是任务：关掉对话框不取消，云端任务浮层里看得见（挂在菜单作用的那个工程名下），做完自己出现在声音库那一节；没做成那一节说一句（任务自己的原话，不另编「没扣钱」）。
   价只从报价来，界面和表里不写数。**用哪家只在报价的 `voice_plan.selection.model`**：声音的报价顶层没有 `model`（Sky Studio 的合同），
   `SkyStudioQuote` 顶层没有时读它；面板、AI 的问句、任务浮层的标题都从这一处拿。假服务的报价照真的形状写（不补顶层的 `model`），
   不然这一条测不出来（[设计的报价说不出用哪家](../bugfixes/2026-11-11-design-quote-model-name.md)）。
8. **声音选择器**（`VoicePickerView`，共用组件，变声面板也用它）：一排语言（中文 / English / 其他语言）+ 三组（我的声音、设计的声音、预设排最后）。列什么在
   `VoicePickerRows`（纯值）：预设只列这种语言 `listed` 的、和 `list_voices` 同一个顺序；性别、说明、样音取**这一排的语言**的那一套；说明按界面语言挑（中文界面 `zh`，
   英文、西语界面 `en`）；「其他语言」照 `other_languages`；默认哪一排：中文界面中文，其余 English。给了 `selection` 能点选，不给只浏览。
9. **试听**只经 `VoiceAudition`：一个播放器、同一时间只放一个、面板关掉就停。预设的样音是公开地址；我的声音的试听是 1 小时的临时链接，
   **只留在内存里、不存盘**，还剩不到一分钟就重取那一个声音（`VoiceLibraryStore.previewURL`）。
10. **删除**先确认一句「删除『X』？」，不另加说明（决定第三节第 7 条）；删了立刻从列表消失。改名是一张小 sheet。这些都不碰时间线、不登记撤销。
11. **界面的规矩**：每张 sheet 各套 `.appLanguage()`；确认框的标题和按钮走 `L10n`；新文案三张表都有；每个视图 body 第一行计数；提示用 `instantHelp`；
    声音库的视图不读工程、不订阅播放器的时钟（只订阅 `VoiceLibraryStore` / `VoiceAudition` / 各自的小模型）；录音语言那一行的键是「Recording language」
    （`"Language"` 在表里是「界面语言」，一个键一个含义）。新加的界面文件都在 400 行以内。

| 检查 | 守什么 |
| --- | --- |
| `scripts/check-sky-studio.sh` 的 `VoiceLibraryUIChecks`（纯值，47 条） | 选择器三组的顺序、预设名单和 `list_voices` 同序、按这一排的语言取性别 / 样音、说明按界面语言挑、「其他语言」照英文、默认标出来、默认哪一排、我的声音试听哪种语言；`NewVoiceGate` 的顺序、50 个上限、加录音不问名字；错误分成哪一种、给 AI 的英文没变 |
| `scripts/check-voice-recovery.sh` 的 `LibraryUIChecks`（真 App 对象 + 假协议 `VoiceLibraryHTTP`） | Store：取到了 / 用不了（预设还在、什么都不发）/ 没有 Key / 要授权；改名；删除再发一次、立刻消失；临时链接没过期不重取、快过期只重取那一个；「声音库变了」自己再取。新建：**没勾授权什么都不传**、勾了传一次 `voice_reference`、`POST /voices` 带 `consent: true` + 版本 / 用了哪一段 / key，和 `manage_voices` 同一个 key；人声不够当场说、不碰网络；语言照检测预选、用户选过不改、检测不出来留空；加录音不列已有的语言；那一勾的默认。设计：填够才问价、改字作废报价、按下去记账并起 `voice_design`（`max_credits` 是报价）、做完进列表、超了每日额度不记账不起任务、太长不问价。录音机：电平换算、规格、3 分钟、被拒不录。话：授权那句的两种版本、语言名照界面语言、界面不叫人去调 AI 工具 |
| `checks/sky-studio-wiring.sh` 第 11、12 节（第 12 节拆在 `checks/sky-studio-wiring/voice-library-ui.sh`） | `consent: true` 只在两处造且各在问到之后；建 / 加 / 删的请求只从 `SkyStudioVoiceRecordingSubmission.swift` 发；设计只经 `SkyStudioVoiceDesignOrder`、先过每日硬预算再起任务；界面不用确认码、不弹钥匙串框、不直接动账；视图不读工程 / 时钟；拆出去的那一节在总闸之前装进来 |
| `checks/project-file-wiring.sh` | 语言检测搬家之后守卫跟着走：候选去重 / 排序 / 不许单候选捷径钉在 `SpokenLanguageProbe`，生成字幕和参考录音都只走它 |
| `checks/sky-studio-wiring/voice-library-ui.sh` 末尾一段（2026-11-11） | 录音的语言识别只有一份：`SpokenLanguageProbe` 只有生成字幕和 `VoiceSampleLanguage` 调，`VoiceSampleLanguage.detect` 只有对话框和 `SkyStudioVoiceServices`（`manage_voices`）用；工具里 `language` 不许再当必填、识别在做参考录音之后问授权之前；`SkyStudioVoiceRecordingLanguage` 不许自己识别、给了就在识别之前回去 |
| `scripts/check-localization-coverage.sh`、`checks/presented-views-app-language.sh`、`checks/preview-perf-wiring.sh`、`checks/instant-tooltip-wiring.sh`、`checks/source-file-size.sh` | 三张表、sheet 的语言、body 计数、提示、行数（方案 9.1 第 13 项，各自已有） |
| `scripts/render-voice-library.sh <输出目录>`（要图形会话，**不在 check-all 里**） | 不判对错，只出图：生产的视图 + 假 Sky Studio，英 / 中 / 西各一套 PNG（设置那一节的三种样子、浏览预设、新建声音空着 / 填好、加录音、设计带报价），发版前和改这些视图之后看排版 |

反向验证（2026-11-10，每一处临时改坏、跑、看红、再恢复）：

| 临时改成 | 红了什么 |
| --- | --- |
| `NewVoiceGate` 不看那一勾、`submit` 里去掉 `guard agreed` | `check-voice-recovery` 4 条（缺的不是授权了、没勾也传了、传了两次、同一个 key 出现三次）；只去掉 `guard agreed`：扫描守卫红 |
| 试听的临时链接永不重取 | 「快过期的重取那一个」 |
| 声音库用不了当成普通失败 | 「用不了是单独一种样子」 |
| 设计按 0 积分过每日额度 | 「按报价记账」「超了额度不记账不起任务」 |
| 改字不作废手里的报价 | 「改了字报价作废」「交的就是报价的那一份」 |
| 检测盖掉用户选的语言 | 「用户选过不改」（连带等样本超时） |
| 录音上限改成 10 分钟、麦克风被拒照录 | 录音机 2 条 |
| 选择器把预设排第一、说明一律 `en`；上限改 100；存储失败不单独分 | `check-sky-studio` 15 条（顺序 / 名单 / 默认 / 中文说明 / 上限 / 存储失败，连带旧的「再调一次 delete」那条） |
| 删除不再发一次（`SkyStudioVoiceDeletion`） | `check-voice-recovery`：旧的 AI 删除那条先抛错（界面和 AI 共用这一份） |
| 另一个文件里造 `consent: true`；Store 直接调 `deleteVoice`；对话框自己 `createVoice`；设计先起任务后过额度；视图里读 `OpenProjects`；界面里用 `AIConfirmations`；拆出去的那一节挪到总闸后面 | `checks/sky-studio-wiring.sh` 各红一条 |
| `SpokenLanguageProbe` 里已装语言不排序 / 加单候选捷径；生成字幕不把元数据交给候选 | `checks/project-file-wiring.sh` 各红一条 |
| sheet 去掉 `.appLanguage()`；一个 body 去掉计数；西语表删一条；`instantHelp` 换成 `.help` | 各自的守卫红 |

全部恢复后转绿。

人工回归（自动化够不着的；真 Key 的几条要花积分，先请用户批准预算）：

- [ ] **第一次按「录」**：系统弹麦克风授权框，文案是新的那一句（提到录声音样本）；点允许后直接开始录，电平条跟着声音动、时间在走；录到 3 分钟自己停。
- [ ] **拒绝麦克风之后**：那一块写「去系统设置 > 隐私与安全性 > 麦克风打开」，链接能打开那一页；打开之后回来再按「录」能录（不用重开 SkyCut；要重开的话把文案改掉）。
- [ ] **装下一个版本之后**（固定签名）：麦克风不用再授权（[签名与系统权限](code-signing-and-permissions.md)）。
- [ ] 新建声音：录 10 秒出头（刚够）、录 45 秒、选一个 3 分 30 秒的文件：「用的」那一行说出用了哪一段（自动挑的写明）、▶ 放的就是那一段；录 5 秒：说还差多少、「新建」灰着。
- [ ] 语言：中文录音自动选中文、英文选英文（macOS 26、两种模型都装了）；一段这台 Mac 没装模型的语言：那一行空着、要手选；手选之后换一个文件不被改回去。
- [ ] 不勾授权建不了；勾上、新建之后声音出现在列表里，▶ 能听到自己的录音；给它加一段另一种语言的录音，列表里多一种语言。
- [ ] 改名、删除（确认一句、删了立刻消失）；同时让 AI 用 `manage_voices` 建 / 删一个：设置开着时列表自己跟着变。
- [ ] 设计：英文描述（Qwen3，便宜的那个）报价 → 按下 → 对话框收起、设置里「正在设计…」、云端任务浮层里有这一条 → 做完出现在列表、▶ 能听样音；
      每日额度调到比报价低：那一行标红、按钮灰着。中文描述看到的是 MiniMax 和「约 X（最多 Y）」（只看报价，不必真设计）。
- [ ] 浏览预设：中文 / English / 其他语言三排，逐个 ▶ 能听、同一时间只响一个、关掉面板就停；Charon 标着「默认」。
- [ ] 没有 Key：那一节写「接上 Sky Studio」，按钮跳到 Sky Studio 那一类；钥匙串要授权时同样。Sky Studio 没配声音桶时：写「暂时用不了」，新建 / 设计灰着，预设照样能听。
- [ ] 英 / 中 / 西三种界面（系统语言设成英文再切）：设置那一节、选择器、三个对话框、删除确认框无截字、无漏翻；900 pt 高的窗口里对话框完整（方案 9.3）。

## 十、收费单只下一次、账只记一次（2026-11-11 审查之后）

> 案例：[设计声音连按下了好几单](../bugfixes/2026-11-11-design-voice-ordered-twice.md)、[声音库审查的后续](../bugfixes/2026-11-11-voice-library-review-followups.md)、
> [重启之后不记得在建的那一单](../bugfixes/2026-11-11-voice-library-job-after-restart.md)。
> 相关：[Sky Studio 的任务](sky-studio-jobs.md)第五节（旁白中途那笔费用）、[阻塞的媒体读取](blocking-media-reads.md)「例外」。

1. **会花钱的按钮按下去那一刻就锁**：设计声音的对话框一份报价只下一单（`DesignVoiceModel.ordered`，在起任务之前置上；按钮跟着灰）。
   改了字是另一份报价，才能再下。新加收费按钮照 `submitting` / `saving` / `ordered` 的样子加闩。
2. **一份报价一个 idempotency_key**，问价时随 `draft` 定下，交的时候不另起（`SkyStudioVoiceDesignOrder`）。**不从内容算**：
   Sky Studio 的 key 永远绑着它那一单（做完的、失败的都是），按内容算的话同一份描述就再也设计不了第二次。
3. **同一件事只开一单**（`SkyStudioVoiceLibraryJob.running(identity)`）：设计 = 这一份订单的 key；建 MiniMax 版 = 账户 + 声音 + 语言
   （服务器对开着的建单按声音 + 语言去重，不看 key）。任务 `start()` 先看，还开着就回那一单、这一笔预留退回。**要问用户 / 记账的地方
   在过闸之前先看**（`SkyStudioVoiceOneTimeStep`、`SkyStudioVoiceFallbackFee`；读长期授权那个 await 之后再看一次，从那里到起任务之间
   没有 await）：在建就回它的任务号和 `already_building: true`，不问、不预留、不交。本机的账和服务器的账是两本：服务器去重只保它那一本。
4. **问题答没答完以服务器受理为准**：旁白中途那笔一次性费用（恢复记录的 `fallbackFee`）在建的那一单被受理（回了任务号，
   任务的 `onAccepted`）之后才清；受理之前没做成（改价、断网、等不到槽）问题原样留着，普通 `resume` / `get_job` 再问；受理之后才失败的
   放回去；`price_changed` 把新价记进去、下一次按新价问；`minimax_voice_exists` 算答完。改这一个字段只经
   `SkyStudioVoiceRecovery.updateFee`（现读现改现写）。
5. **没做成的单把原因带进 `get_job`**：`failure`（服务器的原样）、`code`；改价的另有 `credits_now` / `credits_approved`；下一步由起它的
   地方说（`onFailure`：重新问价、再问用户，旧令牌不能再用）。
   Since 2026-12-03 (MCP-41 fix round 4, Codex CXE4) every such next step comes from `SkyStudioVoiceRetryWords` and says three things
   the code does: a price-only question is answered from the result (`credits_now`, or `one_time` for a narration's fee still open)
   or said to need a start, never by calling again; a new call (or a plain `resume` with a fee still open) happens only when the user
   asked to go ahead; and that call asks first with the current price in ask mode and in full access without the standing voice
   consent, while in full access with it it starts at once (`SkyStudioJobGate.voiceOneTime`; a design's 5th identical request in a
   row still asks). A step kept with an order for after a restart makes no claim about the fee question (it was cleared when Sky
   Studio accepted the order) and never offers `skip_one_time` (refused with no question waiting). Checked in
   `checks/MCP/RecipePaidRetryChecks.swift` and by the voice recovery suite (design, first MiniMax version and narration fee, each
   refused for its price). Fix round 5 (Codex CXE5): a design whose outcome SkyCut lost (the order is kept: `unresolved`) says the
   order may still be made and charged and not to design it again, since a new design is a new order and a second charge
   (`designPending`; a MiniMax version needs no such step: the next call follows the kept order, or Sky Studio answers with the open
   one); a `minimax_voice_exists` receipt names no call, since this step cost nothing and reading is paid.
6. **每日预算的规矩只有 `SkyStudioSpendStore.decide` 一份**：界面上「超没超」问它，按下去时 `SkyStudioJobGate` 问的也是它。
7. **授权那句升了版本**（`consent_outdated`，这一次的 `consent: true` 被拒）：忘掉目录（`SkyStudioCatalogCache.forget()`）、读新的那一句，
   用新版本、新文案**再问一次**——AI 那一路另发令牌（令牌绑着版本）、结果带 `consent_statement_updated`；对话框显示新的那一句、
   把那一勾拿掉。用户同意的必须是交上去的那一版。
8. **整份读录音不在主线程**：`SkyStudioVoiceRecordingSubmission.make`（`MediaReadQueue.analysis`），同步的 `init` 只许它调。
9. **临时文件夹只在 `VoiceLibraryTemp` 起名**（对话框、AI 的参考录音、语言探针三种），正常收尾各自删，崩溃留下的启动时后台清——
   只清一天以前的（临时目录是几个 SkyCut 共用的）。转写开头那一处的清理（`AudioWindowReader.sweepTempResidue`）不许带上它们。
10. **检测语言、配旁白的转写不借字幕生成的读取器**：走 `QueuedAudioWindow`（读取在 `MediaReadQueue` 上）。
11. **在建的单落盘，SkyCut 重启之后接着跟到底**（`SkyStudioVoiceLibraryOrders`）。账在点头那一刻就记进了 UserDefaults，要结的那一单
    也得在盘上，不然重启把它们拆开：重启前那一笔没人结，再点头又记一笔。设计、建 MiniMax 版的任务**交之前**存一条
    （`SrtFlow.skystudio.voiceLibraryOrders.v1`，按 idempotency_key 记：预留多少、哪一天、Key 的 SHA-256、请求、受理了的任务号），
    有结局才删。**先删记录再改账**。
    - **什么时候接着跟**（`resume`）：读到 Key 那一刻（启动、回到 SkyCut、每小时、点了 Allow，`SkyStudioAccount`）、建 MiniMax 版的
      两处看「已经在建」之前、任务起手（最后一道）。只跟这把 Key 名下、这次运行里没人跟、有任务号的那几单，只 GET
      （`SkyStudioJobRun.resume`），按原来那一笔结账：做完按实收、没做成退回。同一件事再点头时跟着它：不问、不预留、不交。
    - **没有任务号的**（交的回答丢了，或者交的那一刻退出了，收没收不知道）：那一笔照旧算花了，记录留着。同一件事之后被 Sky Studio
      受理时并进来（`accept`，同一次写盘）：服务器对同一个声音 + 语言开着的建单回的就是原来那一单（202、同一个 `job_id`），所以两笔只留
      早先那一笔，这一单自己那一笔退回。
    - **服务器上还没结局的留着记录**（`unresolved`：问不到、等满 5 小时、停不下来、交的回答丢了），下次接着跟。服务器给了结局的
      （做完、没做成、退了、找不到这一单）才删。两天以前的丢掉、账不动；别的 Key 的留给那把 Key。
    - 实收记在**预留的那一天**（`SkyStudioHeldCredits.settle`）：第二天早上才接着跟完的单，不挤占今天的额度。

| 检查 | 守什么 |
| --- | --- |
| `scripts/check-voice-recovery.sh` 的 `LibraryOrderChecks`（真 App 对象 + 假协议，单会排队 / 去重 / 改价 / 退款，实扣 ≠ 上限） | 连按只下一单、同一份直接起两次回开着的那一单、改了字另一个 key；上限 760 实扣 751.4 账按实收、`price_changed` 一分不留且带新价和下一步、失败退款不留账；MiniMax 版在建时再调（不带令牌 / 带用过的令牌 / 全部权限 + 长期授权）跟着那一单、只记一笔；授权那句升版本用新文案再问、按新版本建；临时文件夹只清一天以前的三种；`QueuedAudioWindow` 出 16 kHz、能取消 |
| 同上的 `FallbackFeeChecks.repricedChecks`、`LibraryUIChecks.outdatedStatementChecks` | 建的那一单改价没受理：问题还在、记下新价、普通 resume 按新价再问、新令牌按新价建成才清；对话框换成新的那一句、那一勾拿掉、再勾按新版本建 |
| 同上的 `LibraryRestartChecks`（真 App 对象 + 假协议；旧进程的任务停在下一次问之前，新进程只看盘上的：新建的账本对象、现读的记录） | 建 MiniMax 版在建时重启、AI 再调（带不带用过的令牌）：不问、不预留、不交，跟着那一单，做完一笔；两单设计在建时重启、读到 Key 就接着跟：上限 760 实扣 751.4 按实收、退了的退回、再读一次 Key 不跟两遍；交的回答丢了：那一笔留着，再点头时服务器回同一单、并成一笔；两天以前的丢掉、别的 Key 的不跟；`unresolved` 的纯值；前一天预留今天结、实收落在前一天 |
| `checks/sky-studio-wiring/voice-library-orders.sh`（第 13 节）、`checks/blocking-media-reads.sh` | 上面 1–11 的接线；`AudioWindowReader.extract` 的调用方只在 `SubtitleGen/` |

反向验证记录在三篇案例里（2026-11-11，每条都临时改回去看过红）。

已知不足：交的回答丢了的那一单本机跟不了（没有任务号），同一件事再来时会再问一次价，账在受理时并成一笔。没人再来的话，
那一笔照上限留在那一天。

人工回归（真 Key，先请用户批准预算）：

- [ ] 设计声音：报价出来后双击「设计」、按住回车：只出现一条「正在设计…」，Sky Studio 明细里只有一笔。
- [ ] 用自己的声音配英文旁白、点头建 MiniMax 版，**不等它做完**再让 AI 配一次：AI 说「已经在建」、不再问价；设置 → Sky Studio 里今天只多一笔。
- [ ] 同上，点头之后**马上退出 SkyCut（⌘Q）再打开**：设置 → Sky Studio 里今天的那一笔还在；再让 AI 配一次，说「已经在建」、不再问价；
      做完今天仍只有一笔、按实收（和 Sky Studio 的明细对得上）。设计声音也照做一遍：退出再打开、不做任何事，做完那一笔按实收。
- [ ] （真遇上时）Sky Studio 升了授权那句：AI 和对话框都拿新文案再问一次，不用等十分钟。

## 十一、变声：`change_voice` 和片段右键「换成我的声音…」（声音 PR 9）

> 方案 4.8、4.9、5.5、9.1 第 7、11 项、9.3「变声与口型」；约定第 4 条（服务器只分离 + 变声、回两个文件，混音在 SkyCut 里做）。文件在
> `Sources/SrtFlow/VoiceChange/`。接口合同在 Sky Studio 仓库 `docs/agents/skycut-api.md`（`voice_convert`：fal SAM Audio 分离 +
> Chatterbox HD，人声在结尾补静音到源那么长、长了不裁，成品留 60 天）。相关：[联动](timeline-linkage.md)、[Sky Studio 的任务](sky-studio-jobs.md)、
> [AI 接口](ai-control-mcp.md)第四节第 60 条、[阻塞的媒体读取](blocking-media-reads.md)、[预览性能 ratchet](preview-perf-ratchet.md)。

1. **两个入口同一条路**（扫描守卫钉着）：AI 的 `change_voice`（`VoiceChangeTool`）和右键面板（`VoiceChangePanelModel`）都是
   `VoiceChangeSource.prepare`（截声音）→ `VoiceChangeOrder.spokenLanguage`（这段说什么语言）→ `VoiceChangeOrder.draft`（报价用的那一份）→ `/quote` →
   每日硬预算 → `VoiceChangeOrder.start`（`VoiceChangeJob` 只在那里造）。没有第二份「够不够格」、第二份请求、第二份落地。
2. **哪些段能变**（`VoiceChangeSource`）：有声音、没静音的视频段和音频段（图片段没有声音；已经静音的变出来也听不见）。源秒数不超过
   `/models` 里 `voice_convert` 的 `limits.max_source_seconds`（现在 5 分钟，**SkyCut 不写死**；读不到就不在本机拦）——超了在读文件、报价之前就拒，
   话里叫 AI 先 `split_clip`、面板上说上限；几乎没声音的拒（20 ms 一格、均方根 ≥ 0.0056 的格子加起来不到 0.5 秒；门限是 `VoiceChangeSource`
   自己的常量，不借参考录音和服务器的那个合同）。同一段正在变就不起第二单（`VoiceChangeActivity`）。
3. **传什么**：这一段的源时间范围 `[sourceStart, sourceStart + sourceDuration)` → **单声道 16-bit WAV**，采样率取原素材的、最高 48 kHz
   （5 分钟约 29 MB，在 35 MB 以内；超了本机先拒）。读法和参考录音同一份（`VoiceReferenceReader`，多一个 `rate` 参数：按 PTS 落格、立体声取平均），
   阻塞读只在 `MediaReadQueue.analysis`。素材的声音比这一段先完就补零到这一段的长度（服务器把人声补到源那么长，源短了两条新轨都跟着短）。
   用途 `voice_convert_source` 只写在 `SkyStudioVoiceUpload` 一处；PUT 不带 Key。**截声音在收费之前**（AI 的那次调用里、面板打开时）：
   几乎没声音的要在报价之前拒，本机检测语言也要这段声音；没起任务就把它删掉，起了的由任务删。
4. **用哪种语言的参考**（`params.target_language`，`VoiceChangeOrder.targetLanguage`）：知道这段说的是什么语言、目标声音又有这种语言的参考
   （声音库的看有录音的语言，预设看有样音的语言）才带；不知道、或者没有这种参考就不带，照服务器的默认（中文参考，没有中文就随便一段）。
   语言：AI 给了 `language` 就用它（不叫本机检测）；否则本机检测（和新建声音的对话框、`manage_voices` 同一份：只经 `SkyStudioVoiceServices.detectLanguage` → `VoiceSampleLanguage` → `SpokenLanguageProbe`，
   这里不另调一遍——`checks/sky-studio-wiring/voice-library-ui.sh` 钉着直接调 `VoiceSampleLanguage.detect(` 的只有那两处；只在已装的语言里裁决、不下载模型），
   最多等 20 秒，等不到、检测不出来、macOS 15 都算不知道。结果 / 面板上说清楚用的是不是同语言的录音。界面不加选项。
5. **钱**：先 `/quote`（按源秒数，免费、不建任务），交任务时报价当 `max_credits`。**只判每日硬预算**——变声不是一次性费用，两种权限模式都不问、
   不发确认码（超了回 `daily_budget_exceeded`、什么都不起）；面板上的报价就是确认（那一行标红、按钮灰着）。交和等只经 `SkyStudioJobRun`（声音池领槽、
   满了等、**不重放收费 POST**：提交的回答丢了就是结果不明，那一笔留在账上、照实说；只有排着队的能取消）。做完按服务器的结算证据改账，没做成它退了的退回。
   A failed job that Sky Studio settles above zero (`billing.credits_charged`, such as `separation_failed` keeping the separation) is settled at that
   charge, not kept at the whole quote (item 12). Only the final charge moves the books (`SkyStudioJobStatus.finalCharge`;
   `VoiceChangeBilling.charge`, 2026-11-26). A bare top-level `credits_charged` of 0 with no bill is neither settled nor reported, and a
   result without its background keeps the reservation until a bill comes ([Sky Studio jobs](sky-studio-jobs.md) section 11).
   The one question (2026-11-26): the 5th identical change_voice in a row in a project asks once in both modes (`confirm_token`), and a panel's
   change is never counted ([Sky Studio jobs](sky-studio-jobs.md), "Identical paid requests in a row"). After a failed download the panel on that clip
   offers Download again as its main button and "Make a new version" for the paid one.
6. **落地**（`VoiceChangeLanding`，纯值）：原片段**静音、不删**；**新开两条音频轨**（接在现有音频轨后面），人声、背景各一段，放在原片段同一时间；
   带上原片段的变速、音量、渐入渐出、音量曲线（曲线锚在源时间上，平移到新文件自己的时间）、声音场景；三段同一个链接组（原片段本来就在组里就沿用）；
   人声比原片段长的那几毫秒（Chatterbox HD 实测长 5–35 ms）只在时间线上裁到原长、文件不动。两段都用原片段的音量、不另加增益（导出的限幅器兜底）。
   任务跑了几分钟，这一段可能被动过：**照它现在的样子落**（挪了落到新位置、裁短了只取还用着的那一截）；不在了、换了素材、往外拉出了没送去变声的
   部分、工程换了 / 关了：**只留文件**，结果里 `landed: false`、说为什么，**不落到别的工程**（`CloudTaskOwner`）。
   A direct change (item 12) lands the voice alone by the same rules: one new track and one new clip, the original muted and linked.
7. **一步撤销**（方案 4.9）：落地是异步落账（不是用户事件）——`VoiceChangeJob.land` 里**恰好一次** `perform`、外面包一层 `AIUndoGrouping.step`，
   AI 起的、面板起的都走这一份：⌘Z 一步回到原声，⇧⌘Z 再来。路由只起任务、不包撤销分组。撤销不退钱、不删文件。
8. **联动**：落地本身不动主轨画面，联动什么都不挪。之后照[联动](timeline-linkage.md)的规矩：原片段在主轨上时，两段新音频压在它上面——挪它跟着挪、
   真删它跟着删（规矩 2）；三段又在同一个链接组里，联动开着时裁、分割、变速一起（`linkedClipIDs`）。联动关着什么都不跟（规矩 10）。
9. **文件**（`VoiceChangeOutputName`）：`<原名> - <声音名>.wav`、`<原名> - 背景.wav`（「背景」照界面语言写），放原素材的文件夹，写不进去退到工程的家、
   再退到下载；撞名加编号、不覆盖；扩展名照服务器报的类型（背景不是 WAV 时它另报）。Since 2026-11-24 the download is
   SkyStudioAPI.download's (resumed or retried, three GETs in all, an expired address renewed from the job; the job no longer loops
   on its own). Whatever keeps the files from landing (the download gave up or was stopped, a file could not be saved) keeps the
   result for Download again on the job's own task row (no new charge; the result stays on Sky Studio for 60 days). change_voice
   or the panel asked again, even for the same clip, voice and language, is a new paid change (user, 2026-11-25; [Sky Studio
   jobs](sky-studio-jobs.md), "Downloads that the network interrupts"). Since 2026-11-26 the files belong to their own cloud job:
   each takes its name on disk only when it is whole, never replacing anything (`VoiceChangeOutputName.places` → `CloudResultPlace`,
   the next free number when the name is taken, also by SkyCut Beta or by a name that differs only in case), and a failure or a stop
   deletes only a file that download placed, while it is still that file and no open project's timeline uses it (two changes once
   chose the same two names and a cancel deleted the other's files; SkyCut and SkyCut Beta overwrote each other's voice). Its bill
   settles only once final (get_job reads the job again until it is).
10. **界面**（方案 5.5）：时间线上的块右键「换成我的声音…」**只往 `VoiceChangeActivity` 写一个目标**（块不读工程、不做 IO）；面板由挂在检查器底下的
    `VoiceChangePresenter` 摆（`Equatable` + `.equatable()`，同 `UpscalePresenter`；只在那一段所在的工程窗口里摆）。面板用共用的声音选择器
    （`VoicePickerView`：我的声音、设计的声音、预设排最后——预设的样音只有几秒，当变声目标没验证过）。默认选谁（`defaultSelection`）：我的声音只有一个
    就是它，有几个就是上次用过的那个（`SrtFlow.voiceChange.lastVoiceID`），一个都没有就不选、顶上放「新建声音…」。换了声音手里的报价作废、重新问。
    「开始」按下去那一刻就锁（第十节第 1 条；`VoiceChangePanelModel.started` 在起任务之前置上）：一份报价只起一单、只记一笔，同一段还在变的也不再起。
    面板的视图不读工程、不订阅时钟（工程只在 `VoiceChangePanelModel` 的方法里读）；sheet 套 `.appLanguage()`；不往检查器里加行。
    做完提示条说「已换成『X』的声音，原声已静音，⌘Z 撤回」；没做成那一行留在云端任务浮层里（`SkyStudioMediaStatus`：上传 / 排队 / 处理 / 下载 / 收尾），
    提示条也说一句。AI 起的不往提示条上写（AI 转告）。没有 Key、钥匙串要授权、声音库暂时用不了：面板说和声音库那一节同一句。
11. **AI 那一面**：参数 `clip_id`（方案写的是 `clip`，照全清单的习惯改了）、`voice`（`voice_…` 或预设名）、`language`、`project`；回任务号（种类
    `voice_change`），`get_job` 做完报两段新音频的 id 和轨、两个文件、`model` / `fallback_used`、实收。名片 + 说明书主题（`MCPGuideVoiceChangeTopic`）
    都不写价和上限的数。
12. **Direct change and a failed separation** (2026-11-21, the user's request after the B07 clip whose speech Sky Studio's separation left in
    the background, so the "changed" voice had no speech and the job still landed as a success; [case](../bugfixes/2026-11-21-voice-change-success-without-speech.md);
    the API contract is Sky Studio's `docs/agents/skycut-api.md` "voice_convert"):
    - **One ordering path, one value.** The panel's checkbox 「直接换声（跳过人声分离）」 and `change_voice`'s optional `skip_separation` (default false)
      go into the one draft (`VoiceChangeOrder.draft` → `SkyStudioVoiceRequests.convert`, `params.skip_separation` always sent as a JSON boolean).
      The job is that draft plus the upload, so the quote and the job carry the same value (Sky Studio prices `/jobs` from the job's own params; a
      direct quote followed by a job without it is `price_changed`). Switching the checkbox drops the quote in hand and asks again.
    - **What a direct change is.** Sky Studio runs only the conversion (Chatterbox HD; charged alone, much less than separation + conversion) on
      the clip's sound as it is: nothing can fail at the separation, but music, noise or a second voice go through the conversion too. So it is
      for a clip that is already a clean voice (AI or TTS speech, an isolated dialogue track); the panel's line and the AI's guide say so.
    - **The quote must confirm it.** `voice_plan.skip_separation: true` (`SkyStudioVoiceRequests.quoteConfirms`): a server that ignored the
      parameter would separate, charge for it and return two files, so the AI's call is refused and the panel offers no price, before anything
      is reserved.
    - **Results.** A direct change returns `voice_url` alone (`SkyStudioVoiceConversion.backgroundURL` is optional); only the voice is downloaded
      and it lands on one track (get_job has `skip_separation` and no `background_clip_id` / `background_file` / `background_track`). A default
      change still needs both files: one without `background_url` lands nothing (the background would vanish from the mix) and fails with
      "check this job with Sky Studio".
    - **`separation_failed`** (job end code, default changes only: after the separation the source clearly had speech, the voice stem almost
      none and the background still had speech; the conversion is never called): the job **fails**, never done; nothing lands and the source
      keeps playing. The cloud task row and, for a change started in the panel, the notice bar show 「人声分离失败，可改用直接换声」 (localized
      by the code, `SkyStudioVoiceCodes.separationFailed`; the server's English is not shown). get_job carries `code`, `failure`,
      `credits_charged` and a `next_step` to call again with `skip_separation=true` only for a clean voice. The panel opened again on that clip
      says so above the checkbox and opens with it on (`VoiceChangeActivity`, for this run of the App; a change of that clip that lands forgets it).
    - **Books.** A failed job settles at Sky Studio's final net charge when it reports one above zero (`separation_failed` keeps the separation's
      part and returns the conversion's); otherwise the refund rule of item 5. Before 2026-11-21 a failed job that kept the separation (Sky Studio
      already did this when both conversion models failed) stayed on this Mac's daily books at the whole quote.

**还没做的 / 已知不足**：没有恢复记录——SkyCut 中途退出，这一单在服务器上照样做完、成品留 60 天，但本机不会再落地（同 upscale），
本机账上那一笔照报价留在那一天、不按实收换（声音库的两种收费单重启后会接着跟，第十节第 11 条；变声没有）；
下载两次都失败时任务以失败结束、只报 Sky Studio 的任务号。背景是单声道（决定第三节第 8 条已接受）。分割出来的右半段不继承「正在变声」。
每次变声都新开两条轨（照约定第 4 条；a direct change opens one），一条时间线上变很多段时轨会很多：先变声再分割。
Which clips failed at the separation is remembered only while the App runs (the panel opened after a restart starts with the separation again).

| 检查 | 守什么 |
| --- | --- |
| `scripts/check-voice-recovery.sh` 的 `VoiceChangeChecks`（真 App 对象 + 假协议 `VoiceChangeHTTP`，方案 9.1 第 7、11 项） | 落地的规则（纯值）：原段静音、两条新轨接在后面、三段一个链接组（已有的组沿用）、变速 / 音量 / 渐变照抄、曲线平移、长 20 ms 裁到原长、背景短一点不拉长、被裁短挪走照现在的样子落、不在了 / 换了素材 / 往外拉长了什么都不改；联动开着挪 / 真删主轨的原片段两段跟着。下单的规则：上限从 `/models`（300）、正好等于上限的收、静音 / 没声音的不收、采样率最高 48 kHz、`target_language` 只在知道语言且目标有这种参考时带、文件名和撞名、放不进原文件夹的退路、面板默认选谁。`change_voice` 全程：先报价后上传、单声道 16-bit 48 kHz 正好 4 秒、`voice_convert_source`、一次 `/jobs`（`max_credits` 是报价）、落地的每一样、两个文件、get_job 的字段、账按实收、截好的那段删掉；预设当目标不问声音库；AI 给的语言优先于检测、检测出目标没有的语言不带、检测不出来不带；超上限 / 静音 / 几乎没声音 / 不认识的声音 / 声音库用不了 / 每日额度不够都在收费之前停；**一步撤销 / 重做**、之后的改动是另一步；这一段被删了 / 工程换了只留文件、同一段不交第二次；服务器说没做成退回那一笔、留在任务浮层里；提交的回答丢了不重交、那一笔留在账上。面板：默认选谁、选了才问价、换声音报价作废、超额度按不下去、按下去起同一个任务并自动落地、提示条、记住上次的声音、没有自己的声音不替用户选、超上限说上限。Both orders carry `skip_separation` false. `VoiceChangeDirectChecks` (item 12): a voice-only result lands on one track (pure); `change_voice skip_separation=true` sends true in the quote and the job, downloads only the voice, lands one track with the original muted, get_job without background fields, one undo / redo; an unconfirmed direct quote starts and charges nothing; a default result without its background lands nothing; `separation_failed` fails with nothing landed, the source unmuted, only the separation on the books, the localized line in the task row, a direct retry that lands and forgets the failure; the panel: the localized notice, opened again with the checkbox on, switching re-quotes, an unconfirmed quote offers no price, Start sends the quoted value, one undo |
| `scripts/check-mcp.sh` 的 `SkyStudioVoiceChecks` / `GuidePilotChecks` / `ProviderChecks` | 参数名（`clip_id` / `voice` / `language` / `project` / `skip_separation` (a boolean)，不收 `confirm_token`、不收 `clip`）、名片必含（花积分、任务号、两条新轨、原段静音、一步撤销、每日上限、先读说明书）且不许诺确认、说明书的分节和必含、不写数、地图的 Voices 一行和 Paid 一行、paid 主题；the card's one-track clause, `skip_separation`'s when-to-use words, the `direct_change` section's must-haves (clean voice only, cheaper, same value in quote and job, `separation_failed` and the direct retry) |
| `scripts/check-sky-studio.sh` 的 `VoiceJobChecks` | `skip_separation` false by default and true in a direct quote and its job; `quoteConfirms`; a voice-only (or null-background) conversion is a result, a background that is not a link or no voice is none, also at the job-run level; `separation_failed` reads as a failed job keeping the separation on the bill |
| `checks/sky-studio-wiring.sh` 第 14 节（`checks/sky-studio-wiring/voice-change.sh`）和 `checks/MCP/router-wiring.sh` 的异步落账扫描 | 两个入口都经 `prepare` / `draft` / `spokenLanguage`、都是先过每日硬预算再 `start`；`VoiceChangeJob` 只在 `VoiceChangeOrder` 里造；这一摊不用确认码、不弹框、不直接动账；落地恰好一次 `perform`、上一行是 `AIUndoGrouping.step`、规则只有 `VoiceChangeLanding.land` 一份；路由只起任务；上传用途只写一处；阻塞读在 `MediaReadQueue.analysis`；块只往 Activity 写目标；Presenter 挂在检查器底下且 `.equatable()`；面板的视图不读工程、用共用的选择器 |
| `scripts/gui-smoke/sky-studio/voice_change.py`（真 App + 真 MCP + 本机假 Sky Studio，免费，**不在 check-all 里**） | `change_voice` 走全程：报价 → 上传（不带 Key）→ 一次任务 → 两条新轨、原段静音 → 撤销一步回去；账按实收；不认识的声音收费前拒 |
| `scripts/render-voice-library.sh <输出目录>` 的第 9、10、11 张（要图形会话，**不在 check-all 里**） | 不判对错，只出图：变声面板（选了声音带报价 / 还没有自己的声音 / after a failed separation: the line, the direct checkbox on, the direct quote），英 / 中 / 西 |

反向验证（2026-11-11，每一处临时改坏、跑、看红、再恢复）：

| 临时改成 | 红了什么 |
| --- | --- |
| `targetLanguage` 不看目标有没有这种参考 | `check-voice-recovery` 4 条：纯值两条、「检测出目标没有的语言不带」、任务也不带 |
| 落地不裁到原长 / 不静音原片段 / 曲线不平移 | 各自那几条：「长的那几毫秒」两条、「原段静音」三条、「曲线平移」两条 |
| 默认选择在几个声音里取第一个 | 「几个且没用过：不替用户选」 |
| 采样率上限改成 16 kHz | 「最高 48 kHz」、传上去的 WAV 头（16000、128000 字节） |
| `spokenLanguage` 不认 AI 给的语言 | 「AI 给的语言不叫检测」「AI 的语言优先」 |
| AI 的工具不过每日硬预算 | 「超了什么都不起、不发码」「什么都没传没记账」 |
| 落地不核对工程还是不是那一次打开 | 「工程换了只留文件」「别的工程的时间线不许碰」 |
| 没做成一律退回那一笔 | 「结果不明的那一笔留在账上」 |
| 落地多登记一次 `perform` | 「一步撤销回到原声」「正好一步」「面板起的也是一步」 |
| 面板换声音不作废报价 | 「换声音报价作废」「重新问」 |
| 变声自己直接调 `VoiceSampleLanguage.detect(`（不经 `SkyStudioVoiceServices.detectLanguage`） | `checks/sky-studio-wiring.sh` 1 条：「参考录音的语言识别只许两个入口用」（合 #372 时真撞上的） |
| 面板的「开始」不加闩（去掉 `guard !started`） | 「一份报价只起一单」（撤销回原声之后同一个面板再按，起了第二单、多记一笔） |
| `tooLong` 实际不拦 | 纯值一条、「超上限收费之前拒」「超上限不问价」、面板那一条 |
| 上传用途写成 `audio` | 「以 voice_convert_source 上传」 |
| 去掉落地那层 `AIUndoGrouping.step` | 只有扫描红（`checks/MCP/router-wiring.sh`）。运行时红不了：回归进程的主循环一直在转，按事件自动开的那一组自己会关；那种「关不上」只在后台的真 App 里有（同 upscale 的换源，也只靠扫描） |
| 面板里读 `OpenProjects`；任务里直接写 `"voice_convert_source"`；面板不过预算就起任务；块里直接造面板的模型；工具里用 `AIConfirmations` | `checks/sky-studio-wiring.sh` 第 14 节 7 条 |
| 地图的 Voices 一行删掉 `change_voice`；名片删掉 `One undo step` | `check-mcp` 3 条 |

全部恢复后转绿（`check-voice-recovery` 连跑两遍都绿）。

Reverse checks for item 12 (2026-11-21): each fix undone alone, the check run, red seen, the file restored byte for byte.

| Undone | Red |
| --- | --- |
| The job drops `skip_separation` (sends another value than the quote) | `check-voice-recovery` 8: the default job's "false as quoted", the direct quote / job pair, get_job's one voice clip, the books, the direct retry, the panel's job and its landing |
| `change_voice` ignores `skip_separation` | 9: the direct price and one-track `next_step`, the quote / job pair, get_job, voice-only download, one track, the unconfirmed-quote refusal (3), the direct retry |
| A conversion needs `background_url` again | 6: the direct get_job and landing, "a default result without its background fails and says so", the direct retry, the panel's landing (2) |
| A direct landing adds an empty background track | 3: "exactly one new track" (pure), the tool's one track, the panel's landing |
| `separation_failed` handled like any failure | 8: code, charge and `next_step`; remembered for a retry; the task row's localized line; the panel's notice line; the panel opened again with the checkbox on, and its quotes (3) |
| A failed job keeps the whole quote (the rule before) | 1: "only the separation's part, 6.5 of the 9 reserved" (it kept 9.0) |
| An unconfirmed direct quote passes | 5: the AI's refusal (3), the panel's "no price, starts nothing" (2) |
| A default result without its background lands | 2: "fails and says so", "nothing lands and the source is not muted" |
| The checkbox does not re-quote | 4: switching drops the price, asks again, the panel's unconfirmed quote (2) |
| The panel does not preselect the checkbox after a failed separation | 4: "opens with the direct option on", the direct quote, the switch (2) |
| A landed change keeps the failed-separation mark | 2: the AI's direct retry and the panel's landing forget it |
| The user sees the server's English instead of the localized line | 2: the task row, the notice bar |
| Requests never carry `skip_separation: true`; a conversion needs a background; an unconfirmed quote passes (one run, three edits) | `check-sky-studio` 5, one or more each: "true goes in the quote and in the job"; "a direct change needs voice_plan.skip_separation true"; a voice-only and a null-background conversion read, a voice-only job finishes |
| `change_voice` without the `skip_separation` parameter | `check-mcp` 13: the argument check, the boolean type, the description's five when-to-use words, the example, the card's / overview's / result's / direct_change's names |
| No `direct_change` section, and the card without the one-track clause (one run) | `check-mcp` 14: the section list, the section's eleven must-haves, the reading tip's section, the card clause |

人工回归（自动化够不着的；真 Sky Studio 的变声**要花积分，每次先请用户批准预算**，方案 9.3）：

- [ ] 右键一段有声音的视频段、一段音频段：都有「换成我的声音…」；静音了的段、图片段没有。
- [ ] 面板：默认选中「我的声音」（只有一个时是它；有几个时是上次用过的；没有时不选、顶上有「新建声音…」，点开能建），预设排在最后；▶ 能试听、
      同一时间只响一个；选了声音出现「约 X 积分（最多 Y）」，换一个声音价会重问；每日额度调到比报价低：那一行标红、按钮灰着。
- [ ] 一段超过 5 分钟的段：面板说上限和「先分割」，按钮灰着；一段接近 5 分钟的：能做（测试只做过 5–10 秒）。
- [ ] 点「开始」：面板收起，工具栏的云端任务浮层里有这一条（上传 → 排队 → 处理 → 下载）；期间照常剪辑。做完：原片段静音（块上有静音图标）、
      多出两条音频轨（人声、背景）、提示条说换成了谁；⌘Z 一步回到原声、⇧⌘Z 再来；背景轨的推子能单独调。
- [ ] 三段素材各做一次：纯说话、有配乐、带笑声（同 `round5` A 节）；0.5 倍速看口型，和原片比（实测整体偏移 0 ms，局部差 0.1–0.3 秒以内属正常）。
- [ ] 挑一段立体声背景的片子：背景变成单声道，听一遍能不能接受。
- [ ] 英文片段换成有中、英两段录音的「我的声音」：面板写「用英语的录音」，听像不像；换成只有中文录音的声音：面板写「没有英语的录音…可能没那么像」。
- [ ] 用预设（比如 Charon）当目标变一段：听效果（预设当目标没验证过；不行再给常用预设补 30 秒参考，另批）。
- [ ] 联动开着：挪主轨上的原片段，两段新音频跟着走；删原片段，两段一起删；联动关着：不跟。
- [ ] 任务跑着的时候把这一段删掉 / 关掉工程：做完只留两个文件（在原素材旁边），时间线不动，提示条 / `get_job` 说了为什么。
- [ ] AI：让它对一段调 `change_voice`（先 `list_voices` 挑我的声音）：回任务号和价、`get_job` 的阶段在走、做完时间线上是两条新轨；
      每日额度调到比报价低再调：回 `daily_budget_exceeded`、什么都没起；请求批准和全部权限两种模式都不问。
- [ ] Sky Studio 没配声音桶时（或断网）：面板和 AI 都说「声音库暂时用不了 / 一分没花」。
- [ ] 英 / 中 / 西三种界面：菜单项、面板、提示条无截字、无漏翻（`scripts/render-voice-library.sh` 的第 9、10、11 张先看一遍）。
- [ ] Direct change (item 12), in English / Chinese / Spanish: the checkbox 「直接换声（跳过人声分离）」 and its line fit the panel; turning it on
      changes the top line to one track and asks again for a lower price; turning it off asks again for the default price.
- [ ] A clean AI / TTS clip changed directly (real Sky Studio, spends credits: ask the user for a budget first): one new track holds the voice,
      the original is muted, ⌘Z is one step back to the original sound; the files next to the source are the voice alone.
- [ ] After a 「人声分离失败，可改用直接换声」 (a default change of a clip whose speech the separation leaves in the background, such as the
      user's B07 clip): the cloud task row and the notice bar say it, nothing landed, the source plays; right-click the clip → 「换成我的声音…」
      opens with the checkbox on and the line above it; the day's spend went up by the separation alone.
