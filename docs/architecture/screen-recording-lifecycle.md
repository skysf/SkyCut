# 录屏生命周期：状态机、提交 journal 与请求快照

> 2026-08-07 随录屏 Phase 2 地基落地。案例背景（三轮复审各抓出什么）见
> [bugfixes/2026-08-07-screen-recording-foundation-review.md](../bugfixes/2026-08-07-screen-recording-foundation-review.md)。
> 状态与恢复值类型在 `Sources/SrtFlowCore/ScreenRecordingModels.swift`；账本存储在
> `ScreenRecordingManifestStore.swift`。自检在 `SrtFlowCoreChecks/ScreenRecordingChecks.swift`
> 与 `ScreenRecordingManifestStoreChecks.swift`。

## 状态机（`ScreenRecordingState`）

1. **写盘期（starting / recording / stopping）没有直达 `.failed` 的边。**
   `.failed` 是解锁工程切换的终态；stream/writer 出错也必须走
   `stopping → finishing`，把 stream、writer、manifest、控制窗收干净后由
   finishing 决定 `partialRecovery` 还是 `failed`。错误由 coordinator 随路携带，
   不靠状态编码。**给状态加锁只堵一半 —— 新增迁移边时必须审「会不会绕过锁态
   直达解锁态」**，自检里有全部反例。
2. **`.importing` 与 `.partialRecovery` 仍持有工程锁。** 文件提交完 ≠ 流程完：
   入轨事务未提交、partial 决策未做时切工程，素材会进错工程。
3. 工程切换（New / Open / Open Recent / Finder 打开）的**执行入口**必须再校验
   `locksProjectSwitching`，不能只靠按钮 disabled（计划 §3.4）。

## 提交 journal（`ScreenRecordingManifest` + `ScreenRecordingManifestStore`）

### 构建身份与旧账本（2026-11-06）

- **账本必须按完整 bundle id 隔离**：`~/Library/Application Support/<bundle id>/active-recording-manifest.json`，
  与 `mcp.sock` 的正常位置同目录。正式版 `com.srtflow.SrtFlow`、Beta `com.srtflow.SrtFlow.beta`、Dev、
  冒烟构建各用自己的身份；同一身份升级后继续恢复自己的账。身份沿用 SrtFlow，见 [产品名与代码名](product-name.md)。
- App 只经 `ScreenRecordingManifestStore(applicationSupport:bundleIdentifier:)` 定位，both from `AppDataFolder.current`: a process
  without a bundle id (`swift run`, the performance and playback benches) keeps its journal in its own scratch folder. Until
  2026-12-03 it fell back to the release's and, with its main window up, ran the launch recovery on the release's journal
  ([case](../bugfixes/2026-12-03-test-apps-used-the-users-data.md)).
  **启动恢复、开录前的未结账检查、持久化与清账只能碰自己的 store**。
  本进程处于 `.idle` 不能证明别的构建没有在录；不能用这道状态闸代替身份隔离。
- **彻底停止读取旧共用位置 `Application Support/SrtFlow/active-recording-manifest.json`**：
  不回退、不迁移、不清账，也不探测或删除它点名的临时媒体。旧格式没有构建归属，可能仍由旧版本写盘。
  SkyCut 目前只有本机用户，选择保留原样，不自动恢复这份历史账本；确需找回时等相关 App 全部停止录制后人工处理。
  这不更名或搬动 `SrtFlow/` 下的配音、风格等共享资源。

回归：核心自检在临时目录中实写四种身份，验证各自重启读取、写入和清账互不干扰，旧账本及临时媒体字节不变；
`checks/screen-recording-ai-wiring.sh` 第 14 条钉住生产入口，避免纯值测试通过但协调者仍读旧位置。
案例见 [不同构建接管正在录制的账本](../bugfixes/2026-11-06-screen-recording-manifest-cross-build.md)。

### 持久化与恢复合同

1. **每次 rename 之前先持久化意向**（committingMain / committingMicrophone），
   之后再推进到已提交阶段。协议全文见 `CommitStage` 的文档注释。
2. **持久化栅栏必须是 `ManifestStore.persist()` 成功返回，不许用 UserDefaults**：
   `UserDefaults.set` 内存立即生效、磁盘**异步**写入，「set 返回 → rename → 崩溃」
   时意向可能没落盘。store 用单文件原子写（写临时 + 原子 rename），persist
   返回后进程级崩溃（含 kill -9）不可能撤销。威胁模型是 App 崩溃，不含整机掉电
   （那需要 F_FULLFSYNC，计划未要求）。
3. **恢复裁决 = stage × 目录观察，不能只看 stage**：
   - committing 阶段靠 rename 的同卷原子性判定（临时还在 = 没发生；
     临时没了且最终在 = 发生了）；
   - 已提交阶段也要实测 final 是否还在 —— 在 → `committed`，
     不在（卷可达）→ `committedButMissing`，**如实报告，不拿别的文件顶**；
   - **「文件缺失」和「卷不可达」必须分开**：`volumeUnavailable` 时什么都不决定、
     不清 manifest，卷回来后重新裁决（`observationIsInconclusive`）。
4. **manifest 身份与四条路径全是 `let`，只有 `stage` 可变。**
5. 恢复只处理 manifest **点名**的精确路径（`owns(path:)`），禁止 glob；
   损坏的 manifest 文件 `load()` 抛错 → 如实报告，也不许退回 glob 扫描。

## 清账合同（`ScreenRecordingRecoveryLedger`）

**「文件现场」和「能否清账」是两件事，不许用前者代替后者。**
`FileResolution` 只描述现场（`observationIsInconclusive` 仅表示卷不可达）；
清 manifest 的唯一判据是 `canClearManifest` —— 每一路都要既**现场有结论**
又**处置已了结**（`RecoveryDisposition.settled`）。

必须保留 manifest 的典型场景（都有自检反例）：

| 场景 | 现场看起来 | 为什么不能清 |
| --- | --- | --- |
| writing 崩溃留下 partial，恢复 UI 还没弹/用户没选 | `notCommitted(tempExists: true)`，正常 | 清了账，那份隐藏临时文件就无人认领 |
| allCommitted 之后、入轨事务提交之前崩溃 | `committed`，正常 | 文件已是用户的但没进轨道，清了账再也提示不了 |
| 卷不可达 | 无结论 | 什么都断定不了，等卷回来重裁 |

`settled` 的含义：入轨成功、或用户明确选择「仅保留文件」/「删除」、
或错误已呈现并被确认。

**裁决必须两路都看，动作走纯函数。**
`ScreenRecordingRecoveryPlan.make(manifest:mainObservation:microphoneObservation:)`
是唯一的动作来源，产出 `waitForVolume / offerSalvage / offerImport /
reportMissing / discardTemporaries`。只按主文件裁决分支会把「主文件已提交、
麦克风临时文件还在」的可恢复录音当垃圾删掉；任一路卷不可达就整体
`waitForVolume`，不许半边裁决。清账只经 `clearManifest(plan:disposition:)`
这一个入口，判据仍是 `canClearManifest`。

**光有纯函数不算数 —— 要查它真的被生产代码调用了。**
`canClearManifest` 上一轮就写好并有自检，但整整一轮里生产代码一次都没调用过
（见 [Phase 2–4 复审](../bugfixes/2026-08-07-screen-recording-phase2-4-review.md)）。

## 文件覆盖与命名（`ScreenRecordingFileNaming`）

1. **验证在破坏之前。** 任何 rename/替换之前，先 probe **临时文件**；
   通过了才提交。反过来做，一个损坏的临时文件会先覆盖用户选中位置上的
   原有文件，之后才发现它不能用。
2. **只有主文件的覆盖是被授权的**（用户在 NSSavePanel 里确认过那一次）。
   麦克风 sidecar、崩溃恢复出来的文件一律
   `availableURL(like:isTaken:)` 避让到 `名字 2.ext`，绝不替换。
3. 临时文件不存在时**不许推进到 `committed` 阶段** —— 否则最终路径上的
   旧文件会被当成本次录制导入。
4. 按钮文案就是合同：「Keep file only」不得删除文件。删除只能由明确的
   Discard 触发。
5. **The replacing commit is chosen by the person's decision, never by a file being at the name** (2026-11-19,
   [case](../bugfixes/2026-11-19-free-save-name-treated-as-replace-consent.md)). `replacesExistingOutput` is true only when the
   save window asked about a file that was there ([system file windows](system-file-windows.md) rule 9). Then
   `replaceItemAt` runs, in `ScreenRecordingFileCommit` only. Every other commit goes through
   `ScreenRecordingFileCommit.commitNew`: the main file, each numbered name, the microphone sidecar, and the crash recovery's
   two (`commitRecovered`). It journals each name first, then makes one rename that fails when the name is taken
   (`ExclusiveInstall.renameIfFree`); a name taken meanwhile moves on and is journaled again. On a drive without the
   exclusive rename (exFAT) it looks and then calls `moveItem`, which refuses a taken name too; a file appearing in the
   instant between the two could still be replaced. **The commit is always a rename, never a copy**: after a crash
   mid-copy, the journal (temporary file still there = not committed) could not tell a half-written file at the name from
   a finished one. Checked by `scripts/check-screen-recording-feedback.sh` (`RecordingCommitChecks`) and pinned by
   `checks/screen-recording-ai-wiring.sh` section 3.

## 退出协调

1. `prepareToTerminate()` 必须**穷举状态**，不能留 `default: return`：
   配置期（configuring / choosingSource / choosingDestination / preparing /
   countingDown）走 `invalidateSession()` 后放行，写盘期才 `.terminateLater`。
   静默 return 会让 `.terminateLater` 永远收不到 reply —— App 退不掉。
2. **reply 的值必须来自 `VideoEditProject.prepareToCloseDocument()`。**
   录制侧收干净不等于可以退出：未命名工程要问保存，自动保存有 2 秒防抖。
   收口在 `settleTerminationIfPossible()`，由 `transition()` 每次落到非忙状态
   时触发；`releaseResources()` 不得直接 reply（那会在 `.importing` 期间就答复）。
3. `start()` 每个 `await` 之后都要 `isCurrent(epoch)`：会话被撤销后，
   仍在飞行的 setup 流程会把刚清干净的 writer / manifest 重新造出来。
4. UI 的显隐要是**状态的投影**，不要第二份 `@State`。设置页 =
   `state == .configuring`；因此 `startRecording()` 里不能再 `dismiss()`
   （那会先把状态打回 `.idle`，`start()` 的入口 guard 随即失败）。

> 既有行为（非本模块引入）：**任何 sheet 开着时
> `applicationShouldTerminate` 根本不会被调用**，⌘Q 无反应。用 Export sheet
> 对照确认过。不是死锁，只是拒绝退出。

## 请求快照（`ScreenRecordingRequest`）

1. **全字段 `let`。** 叫快照就要类型上不可变 —— source、像素尺寸、帧率、
   generation 若可变，录制中就可能被改成互相不一致的组合。
2. **`sessionID` 无默认值**：进入 `.configuring` 时显式生成一次，贯穿 picker
   回调直到最终 request。`= UUID()` 默认值会让每个构造点各造一个身份。
3. 捕获像素尺寸开录前冻结（`capturePixelSize`），显示器中途换分辨率不追。
4. 临时文件名含**完整 UUID**（8 位短码在「残留 + 新会话」并存目录里会撞名）。
5. 麦克风是 `MicrophoneConfiguration.disabled / .device(id:)` ——
   设备 ID 是「开启」的固有组成部分，类型上不存在「开了但没设备」。

## 产物合同（`ScreenRecordingWriter` 交出去的文件）

下游（时间线预览、导出、缩略图）默认成立、生产端必须保证的两条：

1. **画面轨自己要盖到 T1。** 不是「容器时长到 T1」就算数 ——
   `AVMutableCompositionTrack.insertTimeRange` 只能取到画面轨真实存在的那段，
   差多少，预览和导出里就有多少纯黑。SCK 静止期只发不带像素的 idle 帧、一帧
   都不写，所以收尾必须由 `holdLastFrame(untilT1:)` 把最后一帧补到 T1。
   `endSession(atSourceTime:)` **不是补帧**：它只延容器时长，而且分片写入
   （`movieFragmentInterval`）下连最后一帧的时长都改不动。
   事故见 [录屏静止期尾部黑屏](../bugfixes/2026-08-11-screen-recording-idle-tail-black.md)。
2. **验收产物要逐轨看 `AVAssetTrack.timeRange`，不能只看 `asset.duration`。**
   播放器会把最后一帧冻在屏幕上播到容器末端，画面轨提前结束这件事在播放器里
   完全看不出来，只有进合成才现原形。同理，复现这类问题必须**按真实时间**跑
   并且**让第二条轨（电脑声音）持续在写** —— fragment 没被冲出去时，收尾还能
   把最后一帧延长，问题不出现。

## AI 起的会话（2026-10-03，record_screen）

AI 用 `record_screen` 起的录制和手动录的**是同一条流程**，差别只在 `ScreenRecordingSession`（`ScreenRecordingSession.swift`）：
谁起的（driver）、倒数几秒、录完入不入轨、撞上已有文件能不能替换、浮窗放哪、入轨那一下怎么提交（landing）、结局告诉谁（observer）。
产品口径见 [录屏进 MCP](../plans/2026-10-03-screen-recording-mcp.md)，AI 那一侧的规矩见 [AI 接口（MCP）](ai-control-mcp.md) 第四节第 45 条。

1. **协调者不按「是不是 AI」写第二套流程**，只问会话：设置页、系统的选择窗口、为拖区域激活 App —— 只给手动的会话
   （`asksTheUser`）。设置页是 `showsSetupSheet`（`.configuring` **且**手动）的投影：AI 的会话也路过 `.configuring`。
   设置页的关闭回调也必须查 `showsSetupSheet`，不能仅查 `.configuring`，否则没呈现的手动 sheet 能撤销 AI 会话。
2. **AI 的会话带着挑好的来源**（`ScreenRecordingOptions.preset`：整屏 / 窗口是现取的 `SCShareableContent` filter，区域只有显示器几何）；
   `chooseSource` 头一行就认它，建系统选择窗口之前先挡住 AI 的会话（用户：「授权了以后，日后就不要再自己弹了」）。
3. **状态机一条边都没加**：AI 的会话照样 idle → configuring → choosingSource → … → finishing → importing → finished → idle；「只留文件」也经
   `.importing` 收尾（那时文件早已提交，处置算了结）。工程锁、journal、清账合同、退出协调全都照旧。
4. **AI 起的从不覆盖**：手动的那次「替换」是用户在保存面板里点过的，AI 没有这一步。`ScreenRecordingFileCommit` 在不许替换时先避让到「名字 2」、
   **先把新目标写进 manifest、持久化，再挪文件**（同麦克风 sidecar 那一路的 journal 身份，复审二 P1-3）。
5. **残缺的结果 AI 起的不弹框**：照样入轨（或只留文件），原因写进结局。手动的残缺结果自 2026-11-06 起在全 App 录屏 notice 内
   选「加入时间线 / 仅保留文件」，不再弹模态 sheet；选择前工程锁保留，notice 不能关闭，选择后更新原 notice。
6. **入轨的提交跟着会话走**：`importScreenRecording` / `importRecoveredRecording` 的那一次 perform 都经 `landing.commit`
   （AI 的包 `AIUndoGrouping.step` —— 落地时不在用户事件里，不包就撤一步全退），返回入轨的片段 id；后台模式不选中、不挪播放头。
7. **结局交给观察者**：每条收尾路径（入轨、只留文件、残缺待决、没录成、失败）各告诉一次，**在状态回到空闲之后**（它可能马上开下一段）。
   AI 去停一段手动起的录制、去处置手动的残缺结果时用 `handOver` 接过来（结局 + 它的 landing）。
8. AI 的会话不写回手动记住的偏好（目录、麦克风），浮窗放主屏左下角（AI 截屏看不见浮窗，顶部正中压着浏览器的地址栏）。

守卫：`checks/screen-recording-ai-wiring.sh`（扫描）+ `scripts/check-mcp.sh` 的 `ScreenRecordingToolChecks`（纯值）。

## 收尾回执、界面与 AI（2026-11-06）

**每次结束都必须有用户看得见的结果，包括后台工程。** 工程自己的 `notice` 不能承担这条合同：后台工程没有窗口，
普通成功入轨还会清空它。`ScreenRecordingCompletion` 在释放资源前快照会话和目标，在状态回到空闲后统一发布
`ScreenRecordingReceipt` 并通知观察者；残缺待决也发布同一份回执。`ScreenRecordingFeedback` 管全 App notice 和按 AI 会话留的记录。

- `MainWindowView` 与每个 `ProjectWindowRoot` 都挂 `ScreenRecordingNotice`，当前是哪个工程、主窗口在哪个工具页均可看见。
  提示常驻到用户关闭，展示完整路径、真实目标工程短 id / 名字、实际轨道；后台工程明确说没有窗口。
  「在访达中显示」只在用户点后打开 Finder；「打开录制工程」只在同一工程代号仍开着时可用，点后才开窗 / 切过去。
  不自动抢前台，不为收尾结果弹模态框；所有固定文案进入每张语言表。
- **While the next take is set up, captured and saved the notices are off screen** (`ScreenRecordingNotice.isHidden(during:)`,
  `choosingSource` … `importing`; UI-2, 2026-11-18): a notice lives inside the window, so recording SkyCut's own window recorded
  the previous result into the new take ([case](../bugfixes/2026-11-18-recording-notice-captured-in-next-take.md)). Hidden, never
  dismissed — they return with the new result on top. The setup sheet (`.configuring`), a pending decision (`.partialRecovery`,
  its notice holds the buttons) and resting states show them. A projection of `state`, like the setup sheet; no second flag.
- 成功、仅留文件、残缺、失败、未开录取消都经回执。失败必须给原因以及有无可用文件；提交后入轨失败仍要给已保存文件。
  文件按本次 journal 的阶段和精确路径核对并真实 probe；`.writing` 的最终位置可能是用户原有文件，不能认作本次结果。
  卷不可达是「无法核对」，不能说没留下文件；无法读的残留也不能说可用。
- **停止来源在第一次停止时锁定**：`stopped_by` 为 `user / ai / automatic`，`stop_method` 区分
  `control_panel / record_screen / duration / quit / ai_activity_stop / cancel_job / stream_error / low_disk_space / writer_error / setup_error / source_picker_cancelled`。
  晚到的 Stop、迟到的取消与重复回调都不能改写已经完成的回执或 job。
- `current` 只代表最近一次 AI 尝试，**不是完成历史**。空闲时 `record_screen action=stop` 读回原会话的最近录制回执
  （手动录制可作回退），带原 job id、状态、文件、clip id、轨道和停止来源。后续没开录的重试取消不覆盖真正录好的那段。
  `get_job` 冻结同一组事实，`get_status.screen_recording.last_recording` 也公开最近回执。
- 用户停止 AI 起的录制，按发起时的会话号留附言；原会话下一次**任意工具调用**开始时取走，再经 `MCPBridge.addingNote`
  附到结果最前面，错误回答也带，图和 `isError` 不变。其他会话不消费；已经在执行的调用不抢走这条说明。
  说明包含原 job、文件、工程、clip 与实际轨道，一次交付；不把本地化提示条当作 AI 已读到的证据。

回归：`scripts/check-screen-recording-feedback.sh` 链接真实 App 对象，在独立 bundle / 临时目录中验证后台目标、真实 Stop / get_job / get_status、
原会话附言、失败媒体回读和中英西文案，不捕获真实屏幕、不显示窗口。生产窗口接线由 `checks/screen-recording-ai-wiring.sh` 第 15 条守住。
The same check lays out the real notice off screen at every state of a take (`NoticeVisibility.swift`); section 16 of the
wiring guard pins the condition and that the coordinator never dismisses notices.
完整案例与反向验证见 [录完了却没有清楚告知结果](../bugfixes/2026-11-06-screen-recording-completion-feedback.md)。

## 自检纪律

- 每个守卫/断言组都要**反向验证**（注入该抓的错误，确认变红）。
- **自检覆盖的是「函数算得对不对」，不是「有没有被调用、调用时参数对不对」。**
  纯函数全绿之后，要另外查一遍生产调用点：Phase 2–4 复审的 8 个 P1 里，
  两个是「函数是对的，但没人调用 / 调用时给错了坐标系」。
  坐标类接线尤其危险 —— 主屏原点为零，给错坐标系在主屏上完全看不出来。
- 自检二进制的清理**不能用顶层 `defer`** —— 结尾是 `exit()`，而 `exit()` 不跑
  defer（previewcheck 曾因此攒了 52 个临时目录）。统一走显式清理出口。

## 人工回归：多构建并行录制

发版前在允许操作 App 时实机验证（本次任务禁止碰用户窗口，未执行）：

1. Beta 用 `record_screen` 录制至少一分钟；期间首次打开正式版，Beta 必须持续录制、停止后文件可读且正常入轨。
2. 对调正式版与 Beta 再走一次；账本只出现在各自 bundle id 的目录，另一构建的启动、开录与清账均不动它。
3. 同一构建真实崩溃后重启仍提示自己的可恢复结果；旧共用账本和点名的临时媒体始终保留原样。
4. AI 在后台工程录制，用户先按浮窗 Stop：另一个前台工程窗口和主窗口必须显示路径、后台工程与 V1，两个入口可用；
   `record_screen action=stop`、`get_job`、`get_status` 的 job、路径、clip 和停止来源一致；原会话下一次任意工具只收到一次附言。
5. 换成 MCP Stop、自动时长、仅留文件、不可用视频、部分可用文件、入轨失败、手动残缺待决各走一次；没有成功静默、假成功或模态结果框。
   在另一个工程窗口点「加入时间线 / 仅保留文件」仍只处置原工程；双击按钮不重复处理。
6. 英 / 中 / 西三种语言，默认窗口宽度、长路径与多条录制结果：文案可读、能滚动看全，关闭新消息后仍可看前一条；
   后台工程不因通知自动开窗，只有用户点入口才切过去。真实 GUI / TCC 矩阵仍需获准操作时实测，自动化对象回归不冒充它。
7. With a result notice on screen, record SkyCut's own window (manual, then `record_screen`): the notice is gone once the source
   is being chosen (before the countdown), is not in the new file, and comes back after the take with the new result on top;
   with a partial result the Add / Keep buttons stay visible until chosen.
