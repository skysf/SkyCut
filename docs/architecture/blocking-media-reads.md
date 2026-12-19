# 阻塞的媒体读取不进 Swift 并发的线程池

> 2026-09-23 事故后定下的硬约束。写任何 `AVAssetReader` 读取循环之前必读；在 async 函数
> 或 `Task` 里做其他会卡住线程的事（等信号量、同步 IO、等子进程）之前也要读。
> 案例：[打开工程后缩略图和波形全空](../bugfixes/2026-09-23-waveform-decode-deadlocks-thread-pool.md)。

## 约束

循环调 `AVAssetReaderOutput.copyNextSampleBuffer()` 的读取，**不许跑在 Swift 并发的协作
线程池里**。也就是说，不许写在 async 函数里，也不许包进 `Task { }` / `Task.detached`。
要读的话：

1. 在 async 函数里做完异步的准备工作（`loadTracks`、`load(.formatDescriptions)` 等）；
2. 把「建 reader → `startReading` → 循环读」写成**单独的同步函数**；
3. 交给 `MediaReadQueue`（`Sources/SrtFlow/MediaReadQueue.swift`）去跑：
   - 只要一个结果时：`await MediaReadQueue.run(on: MediaReadQueue.detail) { readTile(…) }`；
   - 读的途中要陆续往外交东西时（比如波形总览边读边画）：在
     `MediaReadQueue.overview.addOperation { … }` 里读，每攒出一份就 `feed.yield`，读完
     `feed.finish()`；async 那一边 `for await` 这条 `AsyncStream`。参照
     `WaveformDecoder.decode`。

## 为什么

- `copyNextSampleBuffer()` 会卡住调用它的线程，一直等到 CoreMedia 在自己那边把下一块
  解出来。CoreMedia 做这份活时，沿用的是调用方的 QoS。
- 协作线程池每个 QoS 只有 CPU 核数条线程，**堵住的不补**。同一档上同时卡着的读取一旦
  凑满核数，这一档就再也派不出线程：CoreMedia 的活排不上队，卡着的读取也就永远等不到
  数据。结果是**死锁**：从此整档 QoS 都不再执行任何东西，同一档的 GCD 活也停，CPU 0%。
- 实测（8 核）：用生产的 `WaveformStore` 同时读 7 个文件，0.23 秒读完；读 8 个就永远不
  返回。同样的循环挪到 `OperationQueue` 上之后，宽度从 1 到 64，43 个文件都能全部读完。
- 跟着一起死的不止读取本身，同一档上的所有 task 都会停。2026-09-23 缩略图就是这样没的：
  取图的 task 在 utility 档，它本身并不阻塞，却一直排不上。要是死的是 userInitiated 档，
  打开工程、扫描字体都会挂住。
- 「限流，但还留在池子里读」不算修好：那是在赌同时卡住的读取永远少于核数。可核数随机器
  变，别处也可能在同一档卡线程。

## 几条队列

| 队列 | QoS | 宽度 | 用途 |
| --- | --- | --- | --- |
| `overview` | utility | 2 | 波形总览，整个文件从头读到尾；打开工程时几十个文件一起排队 |
| `detail` | userInitiated | 2 | 深度放大时读原始采样，一秒一块，用户正盯着看 |
| `export` | userInitiated | 1 | 导出时把整条混音离线读成文件（[成片的声音](export-audio-mixdown.md)）；一次只导一个，单独一条不占波形那两条 |
| `words` | userInitiated | 2 | listen describe's words: the stretch written out for the speech recogniser (`AIListenSourceWords`). Its step answers within a bound, so a read stalled in the framework is left behind and keeps its line until it returns: here that can't stop a look or another listen (until 2026-12-19 it ran on `analysis`) |
| `shots` | utility | 1 | AI 找镜头切换点（`AIShotScan`）：一个视频从头解到尾，1440p 的课 M1 上约 17 倍速、分段并行也不更快（硬件解码器只有一个），长的要几十秒；单独一条，扫着的时候不占 `analysis` 那两条（[AI 接口](ai-control-mcp.md)）。同一次扫描也给放素材时的夹帧提醒和成片逐帧扫（[夹帧提醒与成片逐帧扫](stray-frames.md)），一个文件只解一遍 |
| `voice` | userInitiated | 1 | Sky Studio's voice work (decoding, transcribing, writing lines). SkyCut's own Kokoro voices left it on 2026-12-19: they run on NeuralWork's serial voice queue (below) |
| `proxy` | utility | 1 | 优化媒体的转码（`OptimizedMediaTranscoder`）：读一块、硬编一块，解码器和编码器各只有一个，并行也不更快；在后台转，不和播放抢（[优化媒体](optimized-media.md)）。关键帧间隔和解码速度的探测（`MediaKeyframeProbe` / `DecodeSpeedProbe`）走 `detail`。At launch also the cache housekeeping: the optimized-media expiry and the one-frame rewrite of old transparent stills (`StillCacheSweep`, [still pipeline](freeze-frame.md) 4a3) |
| `alpha` | userInitiated | 1 | 带透明的视频转预乘副本 / 抽遮罩（`AlphaSourceCopies`）：一个源从头读到尾、逐帧换算再写；预览重建等着它，高一档（[定格 / 静帧管线](freeze-frame.md) 第 4a3 节）。Since 2026-11-17 the preview no longer waits (original first, copy swapped in while stopped); export prerender and the AI's look still do, so it stays a notch higher |
| `analysis` | userInitiated | 2 | AI 读文稿：PDFKit 抽大 PDF 的字也要一两秒；listen describe 的 SkyCut 自己的声音特征。AI 的节拍与文件显式短窗也在这里用原生 `AVAssetReader.timeRange` 读采样（[AI 接口](ai-control-mcp.md)）；克隆参考录音的整段量响度和截取（`VoiceReferenceReader`，[声音库](voice-library.md)）也在这里。Vision and the sound classifier never run here since 2026-12-19 (below) |

**Neural Engine work is not media reading and never runs on these queues** (2026-12-19,
[the Neural Engine](neural-engine.md)): Vision's requests, the sound classifier and Kokoro can block for hours behind macOS's
compile service, and while one Vision request waits every other one in the process waits too. They run only through
`NeuralWork` (its own threads; Kokoro on its one serial queue), each caller answered by its deadline; two hung Vision calls on
`analysis` used to stop every job on it
([the case](../bugfixes/2026-12-18-vision-hangs-behind-neural-engine-compiles.md)).

宽度只关系到性能（和播放抢 CPU、内存），和死锁无关。43 个短素材：宽度 1 用 0.92 秒，
宽度 2 用 0.77 秒，3 以上约 0.7 秒。宽度取 2，这样一条被长录屏占住时，另一条照样往下走。

## 读取中的取消与释放

`AVAssetReader.cancelReading()` **不能与输出的 `copyNextSampleBuffer()` 并发**。
本机 Apple SDK 的 `AVFoundation.framework/Headers/AVAssetReader.h:222` 明确写着：
“This method should not be called concurrently with any calls to -[AVAssetReaderOutput copyNextSampleBuffer].”
[API 说明](https://developer.apple.com/documentation/avfoundation/avassetreader/cancelreading%28%29)
中的停止后台预读，不等于允许另一个线程拆掉正在交样本的 reader。

`listen` 的规则是同一个 `analysis` 同步读取体拥有 reader：建立、启动、每次 copy、
唯一的 `defer cancelReading` 和最后释放都在那里。调用方、截止时间 timer 和
`onCancel` 只记停止原因，不持有 reader，也不调用其原生取消。读取体在每次 copy
前后检查停止信号；收尾和 autorelease pool 释放完成后，才恢复等待结果的 continuation。
取消或超时绝不发布半份统计。

metadata 加载阶段仍可立即 `asset.cancelLoading()`；向读取 operation 移交时，在同一锁内
结束这一阶段。取消先发生就留下 failure、不开 reader；移交先发生，之后不能再对读取中的
asset 调 `cancelLoading`。还在队列中的 operation 直接取消、立即回失败，不必等队列空位。

**截止时间的边界**：活动读取在当前一次 native copy 返回后停止，不能把任意卡死的原生
调用硬中断。不得为了让超时看起来准点而跨线程调用 `cancelReading`，也不得提前报告
“已经结束”却把仍在读的对象留在后台。遇到系统解码器不返回时应保留真实的等待状态；
这是原生调用的限制，需要实机核对，不能算作已证明有界的墙钟完成时间。
案例：[取消 listen 时跨线程拆掉正在读的 reader](../bugfixes/2026-11-04-listen-reader-cancel-during-copy.md)。

## 例外

- `SubtitleGen/AudioWindowReader.extract`：字幕生成按窗口抽音频，`TranscriptionTask` 里
  严格一个窗口读完再读下一个，同一时刻最多卡住一条线程，凑不满。**哪天要并行抽，先把它
  挪到 `MediaReadQueue`。** 守卫的白名单里写着同样的理由。
- **这个例外只给字幕生成**：`extract` 的调用方只许在 `SubtitleGen/` 里（守卫钉着）。别处要同样的 16 kHz CAF，走
  `QueuedAudioWindow.extract(…, on: 队列)`：格式、建文件、一块采样怎么落盘用的是 `AudioWindowReader` 的同一份零件，读取是单独的
  同步函数、在点名的 `MediaReadQueue` 上跑，取消只置停止标记。现在三处：配旁白回到本机的音频要转写（`.voice`）、新建声音时检测
  录音的语言（`.analysis`）、listen describe 的词（`.words`）。2026-11-11 之前这两处都借了 `extract`，白名单只看定义、看不见调用方
  （[案例](../bugfixes/2026-11-11-voice-library-review-followups.md)）。

## 同类的别的阻塞

问题不限于 `AVAssetReader`。在 async 函数里等信号量、`waitUntilExit()`、
`readDataToEndOfFile()`，都会占住池子里的线程。要不要死锁，看的是**等的东西需不需要同一档
的线程**：

- 等外部进程（比如 `MediaProbe` 退回 ffmpeg 解析的那条路）不会死锁，只是占着线程；
- 等本进程里别的活（信号量、CoreMedia 解码）会死锁。

拿不准的，一律按「会死锁」处理，挪出池子。

钥匙串也属于此类：`SecItemCopyMatching` 可能等系统授权，不能直接放在缓存 actor 内，
也不能用 `Task.detached` 承接。`KeychainSecretExecutor` 用独立串行 `OperationQueue`
执行存在 / 读 / 存 / 删，互斥保护进程级交互开关；`KeychainSecretCache` 只管理等待和结果。
静默等待最多 3 秒，其他调用快回（期限内没回答是「慢」、叫调用方过几秒重试，回过一次慢之后再问才是需要授权，[案例](../bugfixes/2026-11-11-keychain-slow-read-told-to-click-allow.md)）；原生调用迟到成功仍可缓存，存换删后的旧结果作废。
不能在超时线程恢复交互开关，原生调用未返回时也不能声称已经中断。见[钥匙串阻塞案例](../bugfixes/2026-11-07-keychain-prompt-blocks-ai-calls.md)。

## Destination drives (2026-11-18)

File-system calls on a folder the user picked — `fileExists`, listing, creating a file, moving a finished video onto it —
can block for seconds (a sleeping USB hard drive spinning up), fail late (a read-only NTFS volume) or never return (a stuck
or half-unplugged drive). They are not allowed on the main thread, and a caller never waits on them without a deadline:

- The export panel asks only `ExportDestinationProbe`: the work runs on GCD (never the cooperative pool), the caller gets
  "not responding" at the deadline while the stuck call stays on its own thread, and at most three such checks wait on one
  drive (a stuck drive must not eat GCD's bounded thread pool). A native call that does not return cannot be cut short:
  past the deadline the panel says so and the thread is left to finish; nobody claims it ended.
- Moving the finished video onto the destination (`ExportDelivery`) runs on its own queue: it is a full copy when the
  destination is another drive, so it has no deadline, but it never holds the main thread.
- The AI's `export_video` and `export_subtitles` ask their folder only through `ExportDestinationProbe.run`
  (`AIExportDestination`): choosing it, making it, checking and listing it, and writing the subtitle files, with the
  same deadline and cap ([case](../bugfixes/2026-11-19-ai-export-folder-checked-on-main-thread.md)).
- A Compress / Burn In encode (`EncodeJob`) claims, hands over and removes its own file on GCD or `ExportDelivery`'s
  queue, never on the main thread; at quit the main thread waits at most 2 s for the removal
  ([case](../bugfixes/2026-11-19-compress-burn-overwrite-and-delete.md)). The queue's name pick still asks `fileExists`
  on the main thread, as it did before.
- Rules and checks: [export settings](export-settings.md) §8; case:
  [choosing the export folder froze SkyCut](../bugfixes/2026-11-18-export-folder-chooser-freezes-app.md).
- A project's own file (autosave, ⌘S, Save As, closing, switching, Quit) is written only by `ProjectFileWriter`, on the
  project's own queue, with a 15 s deadline for whoever waits; Quit uses `.terminateLater` and asks instead of hanging
  ([project file](video-edit-project-file.md) §5, [case](../bugfixes/2026-11-19-project-save-blocks-on-slow-drive.md)).
- The web-motion cache's receipts, installs and sidecars beside a project run on `WebMotionCacheFiles.queue`, and so do
  recovery's checks for missing movies (since 2026-11-19: they ran on the main thread on every preview rebuild,
  [case](../bugfixes/2026-11-19-drive-checks-on-main-thread.md)); a re-rendered movie replaces the old one in a single rename,
  never remove-then-move ([web-motion renderer](web-motion-renderer.md) §15).
- Compress / Burn In name their files without the drive on the main thread (since 2026-11-19, same case): an item is named
  against the other items at once and again once its folder's names are back from `ExportDestinationProbe`
  (`EncodeOutputFolder`, 5 s deadline), and the finished file's size is read there too; `compress_videos`, `burn_subtitles`
  and `convert_subtitles` make, check and list their folder through the probe before anything is queued or written
  (`AIEncodeFolder`, 15 s) ([export settings](export-settings.md) §5 item 8). The files they are given go through it too
  (`AIEncodeInputs`, 15 s): found, checked, burn_subtitles' subtitles read, convert_subtitles' files read and written
  ([case](../bugfixes/2026-11-19-ai-encode-inputs-on-main-thread.md)).
- The subtitle editor's Save and Export As (since
  [subtitle and version saves touched drives on the main thread](../bugfixes/2026-11-19-subtitle-and-version-saves-touch-drives-on-main.md)):
  the bytes are made from the document on the main thread, the write runs on `SubtitleFileSave`'s queue with the same 15 s
  deadline; past it the person is told the drive is not responding, and a write that lands later still marks the document
  saved — only if it still is what was written (the result goes to the request that asked, never to whatever is open
  now).
- A saved version around an AI round is written on the main thread into the local Application Support folder
  ([saved versions](project-versions.md)), so it asks the media files nothing: their records come from what the project last
  wrote (`VideoEditProjectIO.save(..., mediaRecords: .known)`). A fresh media record stats the file and makes a bookmark,
  which waits on a sleeping drive; only the project's own file, off the main thread, makes those.

## 子进程的异步退出

`FFmpegProcess` 的退出要在启动前注册 `Process.terminationHandler`，和 stdout / stderr 的排空一起汇合后才返回。
启动失败时解除退出回调、归还计数并关闭写端，让读线程收到 EOF。成功、失败和取消都走这一份生产实现。

这里不用另一个 worker 的 `waitUntilExit()` 当退出屏障：它轮询调用线程的 RunLoop，退出通知依赖启动线程，
本机短进程回归和 CI 原生栈已观察到这种跨线程接法不收尾。
[Apple 的等待说明](https://developer.apple.com/documentation/foundation/process/waituntilexit%28%29)与
[退出通知说明](https://developer.apple.com/documentation/foundation/process/didterminatenotification)分别写明了这两个上下文。
读管道仍在普通 GCD worker 上阻塞读取，退出回调本身不占一条等待线程。
案例：[短导出卡在退出等待](../bugfixes/2026-11-03-ffmpeg-exit-wait-runloop.md)。

## 引擎启动探测

`FFmpegRuntime` 的版本和滤镜查询是短命令。每个候选的两次查询共用 5 秒单调时钟预算，
每条命令 stdout / stderr 合流后的输出最多 256 KiB；任一命令启动失败、超时、超量、
异常终止或非零退出都不能把这个候选发布为可用引擎。正常滤镜清单没有 libass 时仍如实发布能力缺失。
候选按标准化路径去重，保留第一次出现的来源优先级，失败的同一路径也不能再耗一轮探测预算。

探测使用窄用途原生 `posix_spawn`；标准输入接 `/dev/null`，`POSIX_SPAWN_CLOEXEC_DEFAULT`
阻止继承无关文件描述符，并显式重置子进程信号屏蔽和默认处理。管道读端非阻塞，进程退出与
EOF 必须同时成立才能接受输出；后代继承写端时到期拒绝，不能无限排空或假定输出完整。

父进程独占该 PID 的 `waitpid(WNOHANG)` 回收权。失败只向本次探测发送 TERM / KILL，
各轮最多轮询 0.2 秒；未回收的 PID 不会被复用，不按名称或进程组停止引擎。OS 尚未在 KILL
宽限期交付退出时，把回收权交给同一串行 DispatchSource 的注册 / 退出回调，既处理注册前
已经退出的子进程，也处理后来退出的子进程；不再发信号，不占永久阻塞的等待线程。
其他代码不得用 `waitpid(-1)` 回收不属于自己的孩子，也不得全局忽略 SIGCHLD 而破坏此所有权。

这些上限约束应用层的读取、轮询和输出。原生启动、文件系统调用、内核调度和退出交付本身
可能不可中断；不得宣称能硬性保证任何受 OS 阻塞的程序都在 5 秒内完成启动或终止。

定位的阻塞工作走 `MediaReadQueue.analysis`。`MediaToolchain` 继续只由 MainActor 使用，
在首次 await 前同步登记正在进行的任务；后台生成、工程打开和视图出现同时请求时，只启动一轮定位。
定位结果返回前不会把 `isResolving` 写成完成，完成后重复入口不会又开一轮。

`scripts/check-engine-probe.sh` 使用真实生产类和合成命令检查退出结果、双流总量、挂起、
忽略 TERM、文件描述符、回收窗口、继承写端、候选去重、共享预算和并发入口。批量检查的
30 秒独立看门狗只管理自己创建的合成进程树，不替代每条命令的截止时间；失败保留阶段
耗时和可取得的原生栈。故意损坏合成前置检查后不再进入定位兜底，防止反向验证误探测真实候选。
案例：[后台引擎短探测无限等待且重复启动](../bugfixes/2026-11-04-engine-probe-hangs.md)。

## ffmpeg never outlives SkyCut (2026-12-05)

Since [an export's ffmpeg ran on for 5.5 days after its SkyCut was force quit](../bugfixes/2026-12-05-ffmpeg-outlives-skycut.md).
ffmpeg is a child process: when SkyCut goes away it is handed to launchd and nothing stops it. A healthy export writes on into
its workspace until it ends; a stuck filter graph spins forever (`-progress pipe:1` never writes, so the closed pipe never stops
it). Two parts, and neither ever asks the person anything:

1. **A normal Quit stops every ffmpeg job** (`FFmpegQuitStop`). Every ffmpeg job is admitted before it starts and let go once it
   has exited: every `FFmpegProcess` run (the editor export, Compress / Burn In, the Burn In preview, the copy of a Sky Studio
   generation, the upscale's sound) and the still conversion's own launch (`StillImageClipFactory`). Each job holds the files
   that are its own while they are unfinished: the export's workspace (from its plan until it removes it), a Compress / Burn In
   claim (from the claim until it is handed over or discarded), the private partial file of a conversion, a copy or a mux, the
   preview's folder. At `applicationWillTerminate`, after the quit flow and before an update installs, `stopAll` refuses any new
   ffmpeg, sends each run its own cancel (SIGTERM), sends SIGKILL to what still runs after 0.5 s, and removes the held files off
   the main thread, all within one 2 s deadline. A held file is removed only as what it is: a private file only while it is a
   regular file at its path, a claim only while it is the file the job created (`ExclusivePlacement.discard`), a folder only
   when it is a real folder named `SrtFlow-…` straight in the temporary directory. Quitting during an export stays silent; Restart
   and Update still waits for exports first (`AppUpdateBusy`).
   - Two short ffmpeg reads are not admitted: the engine probe's `-version` / `-filters` (it owns its children, above) and
     `MediaProbe`'s `ffmpeg -i` (it exits once it has read the file's header). They write nothing; one stuck on a drive that
     never answers is ended by the next launch's sweep. A quit while a job is still planning (the audio mixdown, overlays,
     animated clips rendered by AVFoundation inside SkyCut) has no ffmpeg to stop; its workspace stays in the temporary folder.
   - Every file under `Sources/SrtFlow` that starts a process is in a known list (`checks/file-io-off-main-wiring.sh`): a new
     one that runs ffmpeg is admitted and holds its own files before it goes on that list.
2. **At launch, ffmpeg that a SkyCut which is gone left running is ended** (`OrphanedFFmpegSweep`, choice in
   `OrphanedFFmpeg`, process reads in `ProcessTable`). Once per launch, off the main thread: a process whose executable is the
   `Contents/Helpers/ffmpeg` of a SkyCut app bundle, whose parent is launchd (pid 1) and whose user is this user gets SIGTERM,
   and SIGKILL 3 s later if it is still there. One log line per process (subsystem `com.srtflow.SrtFlow`, category
   `orphaned-ffmpeg`).
   - **Which bundles.** The release and the beta (`AppDataFolder.releaseIdentities`) end the orphans of every SkyCut bundle:
     their own, and any bundle whose Info.plist names a `com.srtflow.…` identity (the release, the beta, a test identity). Any
     other identity (check, render, smoke, E2E apps, SrtFlowDev) ends only the orphans of its own bundle path: test apps launch
     on this Mac and on CI and run the real sweep against the real process table, so they never end an orphan of the user's
     SkyCut or of another run; a leftover of an earlier launch of their very own bundle is the run's own, the way
     `stop_test_app` stops what runs from its bundle's path. A process that is not an app bundle sweeps nothing.
   - **Never**: an ffmpeg whose parent is alive (a running SkyCut, Beta or test app), an ffmpeg outside an app bundle's Helpers
     (Homebrew's, the repository's `vendor/ffmpeg`), any other program, another user's process, the sweeping app itself;
     never by name or process group.
   - **Unsure, so left running and logged, never guessed**: an orphaned ffmpeg whose executable can't be read (its app deleted or
     replaced by an update), a bundle whose Info.plist can't be read, and a bundle in a folder macOS may ask permission for. The
     sweep reads Info.plists only in `/Applications`, `~/Applications` and the temporary folders (`/private/var/folders`,
     `/private/tmp`): an orphan of a copy that ran from Downloads, Desktop, Documents, the Trash or another volume is ended only by
     a launch of that same copy.
   - **A pid can be reused.** Right before the SIGTERM, and again before the SIGKILL, the process is read again and signalled only
     while it is still the one chosen: the same pid and start time, the same executable, the same user, its parent still launchd.
     The window between that read and the signal is one system call (macOS hands out pids in order).
   - **Checks never list or signal the Mac's processes.** The choice is a pure function over the records it is given; the checks
     give it records of processes they started themselves (`ProcessTable.record` of their own pids). Only the launch sweep lists
     every process (`ProcessTable.records()`, pinned by the wiring guard).

`scripts/check-export-profile.sh` checks both on real processes (`QuitStopChecks`: TERM, KILL for one that ignores TERM, the held
files and the decoys that must stay, nothing starting once quitting, a real export stopped mid-encode; `EncodeQueueChecks`: a
Compress quit; `OrphanSelectionChecks`: the choice; `OrphanSweepChecks`: orphans the check makes with a stand-in ffmpeg in its
own bundle and in made-up bundles, as a test identity and with the release's scope, and a reused pid that gets no signal).

## 回归

| 检查 | 守什么 |
| --- | --- |
| `scripts/check-waveform.sh` 第 7 节 | 同时读 `min(40, max(16, 2 × 核数))` 个文件，总览和原始采样块各一轮，必须全部读完；看门狗跑在普通线程上，30 秒没读完就判红（死锁时 await 永远不回来，没有看门狗的话守卫只会挂住，不会变红） |
| `checks/blocking-media-reads.sh` | `copyNextSampleBuffer` 写在 async 函数里就红（白名单只有 `AudioWindowReader`，理由见上）；`AudioWindowReader.extract` 在 `SubtitleGen/` 以外被调就红；`QueuedAudioWindow` 的读取要交给 `MediaReadQueue`。已知盲区：同步函数里再包一层 `Task { }`，这条看不出来 |
| `scripts/check-export-profile.sh` | 生产 `FFmpegProcess` 的立即退出、双管道 / 最后进度、错误和取消；独立线程的 30 秒看门狗在旧等待实现上实际变红 |
| `scripts/check-engine-probe.sh` | 短探测的截止时间 / 双输出上限 / 退出码，父进程唯一回收、信号与描述符隔离、注册前后退出窗口、候选去重与单次定位任务 |
| `scripts/check-export-profile.sh` (`QuitStopChecks`, `OrphanSelectionChecks`, `OrphanSweepChecks`, `EncodeQueueChecks`) | "ffmpeg never outlives SkyCut": SIGTERM then SIGKILL for a run that ignores it, an `FFmpegProcess` run ending cancelled, nothing admitted once quitting; only the jobs' own held files removed (a sibling, a `SrtFlow-…` folder outside the temporary directory, a link, a folder held as a file, a replaced claim, a released hold stay); a real export and a real Compress stopped mid-encode with their own files gone; the sweep's choice on made-up records; real orphans the check starts (own bundle: TERM, KILL; another SkyCut bundle only with the release's scope; another app's, a loose ffmpeg and a live child never), and a reused pid that gets no signal |
| `checks/file-io-off-main-wiring.sh` ("SkyCut's ffmpeg never outlives it") | the quit stop at `applicationWillTerminate` and the sweep at launch; every ffmpeg job admitted and its own files held; every file that starts a process in the known list; only the launch sweep lists every process; one signal site, after the read; parent launchd; a test identity only its own bundle |
| `scripts/check-mcp.sh` 的 `ListenRangeChecks` / `ListenReadTally` / `ListenReadEndChecks` / `ListenReaderLifecycleChecks` | 显式文件范围在 `analysis` 上有界读取：**被测的那一次文件 listen 里**恰好起一个 reader、它自己的 `timeRange` 就是请求的那一窗、原生一共交出的帧数不超过这一窗，一次都没向 `WaveformStore` 要整文件波形、没起节拍的读取（账是 `MediaReadAudit`，绑在这次调用上）；队列中超时/取消直接结束（先等 `queued` 探针证明排上了队；回来时队列还挂着、一次没开读），已开读时等本次 copy 返回再由读取体单点取消与释放（先等 `started`，读取体停住，等 `stopRequested` 再往下读）；原生探针固定线程交错，失败不发布半份统计 |

**自检里的期限只拦卡死**（2026-11-13，[案例](../bugfixes/2026-11-13-listen-range-checks-timed-out-under-load.md)）：读取类自检传给生产入口的截止时间、整组的看门狗、
等闸门的时间只为卡死时有个头，和真工具一样宽（listen 是 40 秒）；要证明的事 —— 读了几帧、排没排进别的队列、开没开读、回来的是结果还是超时 —— 数出来，
不拿「几秒内回来」去推：机器满载时几十毫秒的读取能拖过 2 秒，那几次红的都是自检的期限，不是生产路径。测「超时 / 取消怎么结束」的，用探针把 reader 停在
开读那一刻，等停的原因有了再往下读，不赌读得比截止时间快或慢。真要比快慢，只和同一次运行里同一种活比（[定格](freeze-frame.md)）。

**数，要数在被测的那一次调用上；测哪个阶段，先证明走到了那个阶段**（2026-11-13，同一份[案例](../bugfixes/2026-11-13-listen-range-checks-timed-out-under-load.md)的「后续」：
改成数以后，审查查出三处「说守住了、其实没守住」，负例放进去检查照样绿）：

1. **数接在被测的那一次调用上。** 另起一次同样的读取去数，数的是另一次调用 —— 入口里先多读一遍、再正常读窗，另起的那一次照样只读一窗。
   账绑在被测调用的 task 上（`MediaReadAudit`，task-local）：这一次调用里起了几个 reader、各自的 `timeRange`、原生一共交出多少帧，都记在同一本账上。
   往下传的观察参数不够：只看得见交到它手上的那次读取。
2. **登记点要是同步的：在「要」的那一刻记。** 不数「之后才异步排上去的活」：`WaveformStore.peaks(for:)` 先回一条流，之后才找音轨、往 overview 上排活，
   数队列长度会漏掉还没排上的那一件。不许靠多 sleep 一会儿、轮询快一点去补这个窗口。
3. **要测某个阶段，先用探针证明走到了那个阶段，再触发停。** 探针是生产代码报的（`AIListenAudioWindow.Event`：`queued` 已交给队列、`started` 已开读、
   `stopRequested` 停的原因登记了、`finished` 收尾完）。起了 Task 之后 sleep 20 ms、给一个 0.05 秒的截止时间，都是在猜走到哪了：机器一忙，停就打在读元数据那一段，
   要测的排队分支一行没跑、检查照样绿。没走到的那一轮不算测到：放长重来，有总限度，最后必须真的走到。「墙上时钟过了截止时间」也不等于「停的信号到了」，等 `stopRequested`。
   探针报的得是那一刻的真事：`queued` 在交给队列之后、`stopRequested` 在恢复调用方之后才报，位置由 `checks/MCP/listen-wiring.sh` 钉着（挪早了，自检等到的就不是它要测的阶段）。
4. **「一次都没有」的断言旁边要有正例。** 登记点被挪走、删掉之后，「一次都没要整文件波形」永远是绿的；同一组里得有一处该要的调用确实被记到（没给区间的短文件 listen）。
5. **反向验证时负例要在「条件不利」的那一档也红。** 负例放进去是红的，还要看它是被数拦下的还是被期限拦下的：这台机器整小时读不进 40 秒，「多读一遍整份文件」红在超时上，
   换成多读 10 分钟就绿了 —— 红在期限上的不算守住。

**自检的观察点在生产代码里怎么加**：行为不变；平时没有观察者（参数是 nil、task-local 没人绑）时只是一次可选链；不加在实时音频的路径上；
新的读法要进这本账，就在它「要」的那一刻加一笔（`MediaReadAudit.Entry`），读取体在 `MediaReadQueue` 的线程上跑时由 async 那一头取出账交给它。
`MediaReadAudit` 够不着 `Task.detached` 里另起的读取和没经过登记点的读法，这两样仍然靠审查。

**人工回归**（自动化够不着的真实工程，发版前实机验证）：

- [ ] 打开一份素材数多于 CPU 核数的工程（比如 `AI_Video_SouthPole` 那份，43 个素材）：
      几秒之内，所有视频块都出缩略图，所有音频块都出波形。
- [ ] 放大到按帧显示，在叠着好几条音频轨的位置来回滚动：波形逐渐变清楚，界面不卡，
      不留空块。
- [ ] 对真实长文件的显式 `listen` 区间，在读取中取消并触发截止时间：无崩溃、无半份统计，
      收尾后同队列还能读取。若底层 copy 长时间不返回，不得声称硬超时已完成；记录素材、
      系统版本和原生等待栈，确认 UI 仍保持真实的等待状态。
- [ ] 在自己的后台 MCP 验收工程中确认引擎可用；可中断的受阻引擎应在有限探测后返回不可用，
      官方请求在实际提交前失败，不产生 `/jobs` 或收费回执。真实 OS/TCC 原因须另以证据确认，
      不能从一次超时推断为授权问题。
- [ ] ffmpeg never outlives SkyCut, with the release build: start a long export of a real project, then Force Quit SkyCut
      (Activity Monitor, or ⌥⌘⎋). Relaunch the same SkyCut: within a few seconds no `…/SkyCut.app/Contents/Helpers/ffmpeg`
      is left in Activity Monitor, and Console (subsystem `com.srtflow.SrtFlow`, category `orphaned-ffmpeg`) has one line for
      it. With SkyCut Beta exporting at the same time, its ffmpeg keeps running (its parent is alive).
- [ ] Quit SkyCut (⌘Q) during a long export: SkyCut quits at once without asking, no SkyCut ffmpeg is left, and no
      `SrtFlow-Edit-…` folder of that export stays in the temporary folder (`getconf DARWIN_USER_TEMP_DIR`).
