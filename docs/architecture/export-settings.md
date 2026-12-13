# 导出设置：分辨率档位、面板上放什么、撞名与记住

压缩、烧录字幕、剪辑导出三个工具共用一套编码设置（`VideoEncodeSettings`）。本文只写
**长期约束**；剪辑导出面板的产品决策和理由见
[导出面板改版方案](../plans/2026-09-24-export-panel.md)。

## 一、分辨率档位封的是短边

`ResolutionLimit` 的 2160p / 1440p / 1080p / 720p / 480p 说的是**短边**
（`maxShortSide`）：「1080p」对横屏是 1920×1080，对竖屏是 1080×1920。

1. **只降不升**：短边不超过上限就原样输出。「选 1080p」的意思是「不超过 1080p」，
   不是「变成 1080p」。
2. **横竖要分清**：以前封的是高度，竖屏 1080×1920 选 1080p 被缩成 608×1080
   （[案例](../bugfixes/2026-09-24-resolution-cap-shrinks-portrait-video.md)）。
   判断横竖要**宽高两个都知道**，缺一个就不缩。
3. **宽高收成偶数**：yuv420p 要求宽高都是偶数。

### 压缩 / 烧录：降帧 → 缩放 → 叠字幕

`FFmpegArgumentBuilder.filterChain`：横屏（含正方形）`scale=-2:N`，竖屏
`scale=N:-2`，`-2` 让另一边按比例走并收成偶数。

字幕在缩放**之后**画：按输出分辨率直接渲染，文字不经重采样，最清晰。版面不受影响
—— ASS 写的是 `PlayResY=1080` 加 `ScaledBorderAndShadow: yes`，libass 把这块虚拟
画布等比缩放到实际分辨率（`BurnInStyle.swift`）。

### 剪辑导出：画完再缩，放在滤镜图最后

画布、文字、形状、字幕全按工程尺寸画完，最后整幅 `scale=W:H,setsar=1`
（`VideoEditExportGraph` 末尾；W×H 由 `ResolutionLimit.cappedSize` 算出确切像素）。

1. **为什么不学压缩工具先缩再烧字幕**：剪辑导出的承诺是「预览看到什么、导出就是
   什么」。最后整幅缩小，成片严格等于全尺寸那一版的缩小版；先缩再烧，字幕就是在
   另一个分辨率下重新排的，得再证明一遍它和预览对得上。换来的清晰度在 720p 上差别
   很小。
2. **`setsar=1` 不能省**：取偶数会让宽高比差一丝（1000×562 → 854×480），scale 会
   改 SAR 去补（实测 1.000108），播放器照着它按非方形像素显示。
3. **画布本身不变，只降不升**：画布的固定比例都是 1080 级（`CanvasRatio.fixedSize`，
   16:9 就是 1920×1080）。想要「16:9 出 4K」是另一件事 —— 画布、文字、形状、变换、
   预渲染都得按新尺寸重建，没做。
4. 能选的档位：「跟随工程」加上 `ResolutionLimit.downscaleOptions` 给出的、短边比
   画布小的那几档。画布按**这次导出的**时间线算（选中导出 + Auto 画布时可能和整条
   时间线不同）。

## 二、面板上只放这条管线真消费的设置

显示一个管线不读的控件，就是给了用户一个不存在的控制承诺。剪辑导出这么错过两次：
分辨率 / 帧率上限（计划 §3.3），和「音频原样复制，不损失音质」
（[案例](../bugfixes/2026-09-24-export-panel-promised-audio-copy.md)）。

所以编码设置按**管线**声明自己消费什么（`EncodeSettingsSections.Pipeline`），不在视图
上一个控件一个控件地加开关：

| 管线 | 用在哪 | 视频 | 音频 | 输出（网页串流 / 元数据） |
| --- | --- | --- | --- | --- |
| `.sourceFile` | 压缩、烧录 | 编码器 + 质量 + 分辨率 / 帧率上限 | 原样复制 或 AAC 码率 | 有 |
| `.timeline` | 剪辑导出 | 编码器 + 质量（尺寸在面板外、帧率跟工程） | 只有 AAC 码率（声音要重新混音） | 有 |
| `.timelineAudioOnly` | 剪辑导出里只有声音（出 .m4a） | 无 | 只有 AAC 码率 | 无（那条管线不读） |

**给编码设置加新字段时**：先去 `FFmpegArgumentBuilder` 和 `VideoEditExportGraph` 各查一遍
读不读它，哪条管线不读，就不在那条管线的面板上显示。剪辑导出面板上别的行也是同一条
规则：只导音频时没有分辨率行，也没有「烧字幕」那一行。

## 三、剪辑导出面板：三行 + 高级

- **一眼看到的**：标题、导出至、分辨率（帧率只读，跟在同一行）；工程有字幕、且不是只导
  音频时，再加一个「烧不烧字幕」开关；有选中内容时顶上是「完整时间线 / 仅选中」。
- **「高级」默认收着**，展开 / 收起记住（`@AppStorage("videoEditExportAdvancedExpanded")`）。
  收着的那一行右边是**摘要**，内容就是高级里那些设置 —— 设置会被记住，改过的值藏在
  里面没人看得见是最坏的情况。摘要和里面显示的是同一批（只导音频时只剩码率）。
- **点「导出」直接开始，不再弹保存面板**：名字和位置已经摆在面板上了。回车 = 导出
  （`.keyboardShortcut(.defaultAction)`，输入框聚焦时也一样）；Esc = 关闭
  （`.onExitCommand`；`.cancelAction` 会被即时提示的守卫拦下，见
  [即时提示](instant-tooltips.md)）。
- 导出途中整张 Form 锁住：参数在开始那一刻就定了，途中改了也不作数。

## 四、文件名与导出位置

- **标题 → 文件名主干**只有一个函数：`ExportFileName.stem`（去首尾空白、`/` `:` 换成 `-`、
  剥掉用户顺手打进来的扩展名、去掉开头的点、什么都不剩就用默认标题）。扩展名不归用户
  填，灰字跟在输入框后面：`.mp4`，只导音频时 `.m4a`。
- **默认标题**：工程文件名；没存过的工程用第一段素材的名字。
- **改过的标题只在当前工程里记住**：按 `documentGeneration` 认，换工程就回到工程名；
  只放内存、不进工程文件（不是画面数据，不值得动格式版本）。和默认一样就不记，工程
  改名时标题才会跟着走。
- **导出位置**：记住的文件夹（全局一个，`UserDefaults` 的 `videoEditExportFolder`；App 没开
  沙盒，存路径就行）→ 起点（`DefaultFolder`：AI 点名的文件夹 → 工程的家 → 「下载」；2026-09-27 起不再是
  `~/Movies`，见 [AI 接口](ai-control-mcp.md) 第四节第 10 条）。记住的文件夹不在了（删了、外接盘
  拔了）就当没记过。导出时用的那个文件夹就是下次的默认。
- **独立字幕文件**写进同一个文件夹，文件名跟标题走：`<标题>.<lang>.srt`，和视频同名，
  播放器能自动挂上。`<lang>` 按每条轨**现在的文字**判（`AITextLanguage.dominant`）、判不出来才用工程记的
  （`SubtitleCompanion.sourceLanguage` / `targetLanguage`）、都没有才省略 —— 只有 `SubtitleFileLanguage` 一处，
  面板和 AI 的 `export_subtitles` 同一份；判出来的只用来起名、不写回工程。手写、导入的轨工程里没记语言，
  只读记录就写成不带标签的 `<标题>.srt`，播放器当成视频的默认字幕
  （[案例](../bugfixes/2026-10-15-subtitle-file-export-missing-language-tag.md)）。面板上语言识别不在 body 里跑：
  句子或记录变了才重判（`onChange`）。

## 五、撞名：先提示、再确认替换（视频和字幕文件同一条）

1. 目标已经有同名文件时，面板上先出一行橙色提示。**刚从这个面板导出去的那一份不算**
   —— 不然一导完就冒出「已存在」。
2. 点「导出」/「导出字幕文件」时，只要目标存在就先弹确认（取消 / 替换）—— 刚导出的
   那一份照样问，和系统保存面板一个行为。
3. 替换是原子的：视频走「workspace 里的临时文件 → `replaceItemAt`」（`VideoEditExporter`），
   字幕走「临时名 → 回读校验 → 原子替换」（`SubtitleExportPlanner.writeValidated`）。
   任何一步失败都不碰旧文件。
4. 字幕文件以前是撞名追加 `-2` / `-3`（计划第 13 节），重导几次就堆出一串、还和视频
   配不上对；2026-09-24 起改成和视频同一条规则。
5. **不经过这个面板、不问的那几处一律加编号，从不覆盖**：批量转换字幕、压缩 / 烧录页的成品、AI 做出来的文件、替没存过的
   工程存的盘 —— `名字.后缀` 占了就 `名字 2.后缀`、`名字 3.后缀`。规则只有 SrtFlowCore 的 `ExportFileName.unoccupied` 一份；
   写的时候再带 `.withoutOverwriting`。同格式转回源文件夹也只会另起名字，不会盖源文件
   （[案例](../bugfixes/2026-09-27-batch-convert-overwrites-existing-files.md)）。
6. **The AI's `export_video` and `export_subtitles` never replace, not even a file that appears after the listing**
   (2026-11-19, [case](../bugfixes/2026-11-19-parallel-ai-exports-pick-the-same-name.md)). `export_video` picks its name
   once the folder's listing is back, against the names other AI exports have reserved at that moment, and reserves it in
   the same main-actor step (`AIExportDestination.output`: no `await` between the pick and the reservation); the
   reservation lasts until the job is withdrawn, fails to start or ends. The video is delivered as `ExportTarget.newFile`:
   `ExclusivePlacement.place` gives it its name in one step that fails when the name is taken (item 9), so a name taken
   since the listing moves the video on to the next number (counting on from its own: `Cut 3`, not `Cut 2 2`) and
   `get_job` reports the real path with a `path_note`. `export_subtitles` writes the whole set under private names first
   and installs it under one number (`SubtitleExportPlanner.writeNewSet` → `ExclusivePlacement.createSet`).
   `ExportTarget.replacing` is only for the export panel after the user said Replace.
7. **The export panel writes the file it checked and asked about** (2026-11-19,
   [case](../bugfixes/2026-11-19-export-panel-checks-one-folder-writes-another.md)). Pressing Export is decided by
   `ExportDestinationState.exportDecision` from the check before writing (§8 item 5), which names the folder it checked;
   the replace question names that folder's file and Replace writes exactly it (`ExportTarget.replacing`). An export
   nobody was asked about is a new file (`ExportTarget.newFile`): a file that appears in the folder during the export is
   never replaced, the video gets the next number (item 6). The subtitle files fix their files the same way when the
   check comes back, and **Replace replaces exactly the files the question named** (2026-11-19,
   [case](../bugfixes/2026-11-19-subtitle-export-replaces-unlisted-file.md)). Every other subtitle file is written as a new
   file (`SubtitleExportPlanner.writeNew`, item 9). A file that appeared after the check, or while the question was open,
   is left as it was and said; the button asks about it next time (`SubtitleFilesWrite`).
8. **Compress / Burn In write only their own file** (2026-11-19,
   [case](../bugfixes/2026-11-19-compress-burn-overwrite-and-delete.md)). An item's name is picked by one rule for the
   page and the AI (`EncodeQueue.target`): not on the drive, not the input, and not planned by any other item still to be
   written (waiting, probing, running; names compared like the volume does); the item holds it until it ends, and
   choosing another output folder names the waiting items again against each other. ffmpeg never writes the name: the
   job (`EncodeJob`) claims a hidden file of its own next to it (`ExclusivePlacement.scratch`), ffmpeg writes only that,
   and the finished file is handed over as `ExportTarget.newFile` (`ExportDelivery`, item 6): a name taken meanwhile moves
   it on to the next number, the row shows the real file and `compress_videos` / `burn_subtitles`' `get_job` add a
   `path_note`. A failed or cancelled job removes only its own file (`ExclusivePlacement.discard`: still the file it
   created), never the name; quitting SkyCut stops ffmpeg and removes it (an ffmpeg left running would finish a hidden
   file; since 2026-12-05 through `FFmpegQuitStop` with every other ffmpeg job, SIGKILL included for one that ignores
   SIGTERM: [blocking media reads](blocking-media-reads.md) "ffmpeg never outlives SkyCut"). All of the job's file work is
   off the main thread (§8 item 4's rule), and since 2026-11-19 the name pick too
   ([case](../bugfixes/2026-11-19-drive-checks-on-main-thread.md)): an item is named at once against the other items and its
   input, and again once its folder's names are back from `ExportDestinationProbe` (`EncodeOutputFolder`, 5 s; an item that
   started or moved on keeps its name, a folder that does not answer keeps the names); the finished file's size is read
   there too. `compress_videos` / `burn_subtitles` / `convert_subtitles` read `folder` only in `AIEncodeFolder`, which
   makes, checks and lists it off the main thread with §8 item 8's 15 s deadline and refuses an unusable folder with the
   panel's sentence before anything is queued or written; the queue names the AI's items against that listing. The files
   the AI names go the same way since 2026-11-19 (`AIEncodeInputs`,
   [case](../bugfixes/2026-11-19-ai-encode-inputs-on-main-thread.md)): which file each path is, whether it is there and a
   video, burn_subtitles' subtitle reads and convert_subtitles' reads and writes (`.withoutOverwriting`) run through the
   probe with the same deadline; a drive that does not answer is refused before anything is queued (a conversion cut off
   by it says its files may still appear). Nothing in these three tools asks a drive on the main thread.
9. **How a new file takes its name** (2026-11-19, [case](../bugfixes/2026-11-19-empty-name-reservation-replaced-or-removed.md)).
   Every write through `ExclusivePlacement` (items 6–8; a Save As or Export As nobody confirmed,
   [system file windows](system-file-windows.md) rule 9) first writes the complete file under a private hidden name next to
   its target, then gives it the name in one step that fails when the name is taken (`ExclusiveInstall`):
   `renamex_np(RENAME_EXCL)`, else a hard link, else (exFAT has neither) a file made with `O_CREAT | O_EXCL` that the bytes
   are copied into — on exFAT that copy takes time and a half-copied file is visible under its name until it ends. **A final
   name is never reserved empty beforehand**: Finder and sync clients take an empty file for a real one, and a rename onto a
   reservation replaces whatever has replaced it. A set of files takes its names together or not at all. Removals and
   take-backs touch only the caller's own file, by device and inode read once the bytes are in (FAT and exFAT number an empty
   file differently). Item 5's small writes with `.withoutOverwriting` make the name with `O_EXCL` and write into it, which
   is never a reservation renamed over either. Checked by `SrtFlowCoreChecks` (`ExclusivePlacementChecks`: real folders,
   each step forced, a real exFAT volume) and pinned by `checks/file-io-off-main-wiring.sh`.

## 六、记住与恢复默认

- 剪辑导出的编码设置**记住上次的**（`UserDefaults` 的 `videoEditExportSettings`，JSON）。
- **A film is exported with x264 `medium` by default, not `slow`** (user, 2026-12-13: 「导出要优化尽可能的快导出」; `ExportSettingsMemory.standard`, the
  only place that says so). Same minute of a film made of web motions: 45.0 → 31.4 s, the file 1 % bigger, the picture within 0.1 dB. Twenty seconds
  each of two films made of footage, encoding alone: 35 to 41 % less time, 1 to 2 % bigger, 0.04 and 0.24 dB at 41 and 46 dB. **Compress and Burn In
  keep `slow`** (`VideoEncodeSettings.default`): they re-encode a finished video once, and making it small is what they are for.
- **A new default has to move the remembered copy too.** Changing anything in the panel stores all of it, so whoever once picked a resolution has
  the default of that day written down. `ExportSettingsMemory.read` turns such a `slow` into `medium` once and marks the stored settings
  (`videoEditExportSettingsDefaults` = 2); quality, resolution and every other preset stay, and a `slow` picked afterwards stays. A `slow` picked by hand
  before that day can't be told apart and moves too (it costs 1 to 2 % of the file's size, and picking it again holds). The next change of a default does
  the same with the next number.
- **「恢复默认设置」只管高级区里的**；分辨率在面板外面、看得见，不动它。已经是默认时
  置灰，点了不弹确认。
- 分辨率也记住。记住的档位这块画布给不了（换到了更小的工程）就显示「跟随工程」——
  导出那边是同一个结果：档位不小于画布短边时 `cappedSize` 本来就不缩。
- 压缩 / 烧录两页的编码设置、烧录的字幕样式、「再挂一条可开关的字幕轨」也记住（`compressSettings`、
  `burnInSettings`、`burnInStyle`、`burnInSoftTrack`）。**在队列创建时读回来**（`EncodeQueueMemory`，和
  `VideoEditExporter` 在 init 里读同一个做法），**不许挪回页面的 `onAppear`**：烧录队列上的样式是全 App 的
  字幕样式，剪辑页预览、剪辑导出、AI 都读它，烧录页没出现过也必须是用户存的那套
  （[案例](../bugfixes/2026-09-27-remembered-subtitle-style-waits-for-burn-in-page.md)，`checks/encode-settings-memory.sh` 钉着）。
  2026-09-28 起工程可以有**自己的**字幕样式（AI 改的就是它，方案第 54 条）：剪辑页和 AI 一律问
  `TimelineState.subtitleStyle(appWide:)`，烧录队列的样式只当「全 App 的」传进去（同一个守卫的第 5 条），
  见 [字幕轨可见性与布局](subtitle-track-visibility-and-layout.md)「工程自己的样式与逐词高亮」。

## 七、MCP 单次编码、快速审阅与实测阶段（2026-11-02）

`export_video` 仍以面板记住的设置为底子。`encoder=software|hardware`、
`quality=small|balanced|high` 只影响这一单；质量映射直接用 `AIEncodeOptions`，不另抄数表。
`preset=final`（默认）保留原设置；`preset=quick_review` 明确选择硬件、短边 720p、小体积质量、
AAC 128 kbps 和 fast start，帧率仍跟工程。显式 encoder/quality/resolution 在预设之后覆盖。
预设不写用户偏好、不改工程画布、帧率和字幕样式。正式默认是软件 CRF 23 / medium（2026-12-13 起，第六节），
用户已经记住的自定义设置不重置。硬编失败照实失败，不静默改用另一种编码器。

开始和完成结果均报 `export_settings`：实际 codec、CRF 或硬件质量、软件 preset、像素格式、
帧率、分辨率上限、AAC 码率、fast start 和元数据选择；交付尺寸另在 `video`，不得把缩略图
尺寸当作成片尺寸。设置报告与交给导出器的是同一份纯值。

`ExportTimings` 用单调钟量互不重叠的实际区间。`get_job` 排队、执行中、完成、失败和取消
均能报告 `timings`，结局在导出器真正结束时冻结，不随下次导出或轮询增长。

| 阶段 | 实际包含的工作 |
| --- | --- |
| queue | AIWorkQueue 中等待共享导出器的时间 |
| preparation | 参数/字体准备、字幕工作目录等 |
| overlay_render | 文字、形状静帧和动画序列的实际绘制/写盘 |
| audio_processing | 正式音频引擎的离线混音、限幅、响度和 f32 写盘 |
| prerender | 确实需要的画面动画 ProRes / fill+matte 预渲染；未运行就是 0 |
| graph_build | 素材输入表、分节和 ffmpeg 滤镜图的组装 |
| video_encode | ffmpeg 整个进程：解码、滤镜合成、视频编码、AAC 编码和封装 (a second run in software counts here too, [web-motion renderer](web-motion-renderer.md) section 8) |
| finalize | 原子交付与临时目录清理 |

`timings.stages` 为累计秒数，执行中的当前段计入已流逝时间；`complete` 表示计时已冻结，
不代表导出成功（成功还须看 job.status）。`total_seconds` 包含排队，`processing_seconds`
扣除排队。一个 ffmpeg 进程中的解码、滤镜和编码不能从它的进度回调拆成准确的独立秒数，
所以结果附 `video_encode_includes`，不能把整段时间声称成“编码器独占的耗时”。
新计时从导出调用的准备工作开始，旧 `elapsed_seconds` 从任务号创建起算，两者起点略有差别。

验证用 `scripts/check-export-profile.sh`：真实 get_job/导出、排队与排队取消、设置保持不变、
交付尺寸、阶段总和与静帧解码计数。真实教程对照见实施报告索引。

发版前人工复核：同一复杂工程正式/快速审阅各导一次，查看全部阶段与实际参数；并发提交
另一工程，等待和取消均计到自己的任务，完成后再查旧任务不串账。

## 八、Export folder window and destination checks (2026-11-18)

Since the [case where choosing the export folder froze SkyCut](../bugfixes/2026-11-18-export-folder-chooser-freezes-app.md)
on a friend's Mac (macOS 26.6.2, external drive). A non-sandboxed app's `NSOpenPanel` is drawn by the out-of-process
`com.apple.appkit.xpc.openAndSavePanelService`, and on Tahoe that service hangs and fails to connect: measured on 26.5,
creating a panel blocks the main thread for up to 60 s when the service hangs, and a `runModal` panel whose service hangs
never returns.

1. **The folder window is never a modal session.** `SystemFileChooser` (`ExportFolderChooser` until 2026-11-19, when every open /
   save window moved onto it: [system file windows](system-file-windows.md)) opens it with `begin`; no `runModal` and no
   `FilePicker` in the export panel's files. It watches the window: not on screen with no answer for 3 s, or an empty answer
   within 1 s, is a failure (AppKit can give up without ever calling back). While it is open the panel offers "Close It",
   which cancels a window that stopped responding. It starts in the destination folder, except when the last check found
   that drive gone or not answering (then the home folder): pointing the system window at a stuck drive is how its service
   gets stuck.
   - Since 2026-11-27 (review CXC2), the folder button and Try Again open nothing while another file window is open
     (Open Project…'s, say): one system window in the whole app. The strip next to that window offers to close it
     ([system file windows](system-file-windows.md) rules 4–5).
   - The inline line stays. The folder button is off while this panel's own window is open, so the line's "Close It" is
     that window's way out, and the strip covers only a request made while it is open.
2. **There is always a way that does not need the system panel**: dropping a folder (or a file: its folder) from Finder
   onto the "Export to" row, and after a failure typing or pasting a path. The Export button is off while a folder is being
   picked (Return in the path field must not start an export).
3. **A force quit with the window open is remembered.** Before AppKit is asked for the window the chooser writes
   `SrtFlow.fileWindowInFlight` (`SrtFlow.export.folderChooserInFlight` until 2026-11-19; shared by every system file window
   since) (cleared when the window answers or SkyCut quits normally). Still there at the next
   attempt = that run ended with the window open (most likely frozen inside AppKit): the typed path comes first, "Try Again"
   asks AppKit anyway. SkyCut cannot cut AppKit's own wait short; this is how it avoids walking into it twice.
4. **The panel never asks the destination drive itself.** Is it there, a folder, a read-only drive, writable, which names are
   taken: only through `ExportDestinationProbe`, off the main thread with a deadline (5 s to look, 15 s with a write test),
   at most three checks left waiting on one drive; past the deadline the answer is "not responding". The body reads the last
   report (`ExportDestinationState`): the replace hint and the subtitle files' "already there" come from the folder's
   listing, never from `fileExists` during a redraw. The remembered folder that is gone falls back to the start folder (§4);
   one that does not answer is kept and said to be not responding.
5. **The destination is checked before anything is written**, with a write test (a hidden `.SrtFlow-write-check-…` file,
   removed at once): pressing Export, writing subtitle files, and taking a chosen / typed / dropped folder. Missing, a file,
   a read-only drive (NTFS), not writable, not responding: said under "Export to" before the encode, not after it.
   The check before writing waits for a folder still being taken (and the panel's first look), drops an answer that came
   back for a folder that is no longer the destination, and returns the folder it checked (`WriteCheck`): the export and
   the subtitle files are written into that folder, whatever the row shows by then (§5 item 7).
6. **The finished video is delivered off the main thread** (`ExportDelivery`, its own queue): onto another drive the move is
   a full copy. The panel says "Saving the video into the export folder…" meanwhile. Subtitle files are written off the main
   thread too.
7. The scan side is pinned by `checks/file-io-off-main-wiring.sh` (in `checks/project-file-wiring.sh` until 2026-11-19), the
   behaviour by `scripts/check-export-profile.sh`
   (`FileChooserChecks`, `DestinationChecks`). Since 2026-11-19 every other open / save window uses the same chooser
   ([system file windows](system-file-windows.md)).
8. **The AI's `export_video` and `export_subtitles` follow 4 and 5 too** (2026-11-19,
   [case](../bugfixes/2026-11-19-ai-export-folder-checked-on-main-thread.md)). Which folder (a relative path tried against two
   folders, the old `SrtFlow` folder), making it, the look-and-write check and the listing for taken names run only inside
   `ExportDestinationProbe.run` (`AIExportDestination`), with the 15 s deadline and the per-drive cap; the subtitle files are
   written in a second `run`. A folder that can't be used is refused before any job starts, with the sentences of 4 in
   English (`ExportDestinationText.message(…, L10n: { $0 })`). Neither file uses `FileManager.default`
   (`checks/file-io-off-main-wiring.sh`).

## 九、Unsaved subtitle edits on the Burn In page (2026-11-28)

Since [unsaved edits were dropped unasked](../bugfixes/2026-11-28-burn-in-subtitle-edits-dropped-unasked.md). A subtitle on
the Burn In page lives in a video's row (`BurnInRequest`) or in the standalone file (`StandaloneSubtitleStore`), together
`BurnInSubtitles`; its edits stay in memory until Save writes them.

1. **Nothing drops unsaved edits without asking.** Choosing a subtitle file for a video whose subtitle has unsaved edits
   (another file, or the same file again: a row's Choose…, the page's drop and its pairing by name), removing a video (✕),
   Clear Finished, and Quit or Restart and Update ask "Save the changes to “X”?" with Save, Don't Save and Cancel, as for a
   project (`BurnInSubtitleEdits`, `SubtitleEditsQuestion`). Save writes the subtitle to its own file first (the editor's
   Save) and then goes on. Don't Save goes on. Cancel changes nothing. A Save that fails asks again with the reason; the last
   failure of a subtitle's file is kept (`SubtitleFileSave.lastFailure`) and shown the next time it is asked about, also
   after a Cancel (review CXM2), until a later Save of it lands, the panel's included (review CXM3). Don't Save covers only
   the subtitle's unsaved edits: an Export As the person already confirmed for it is a separate action and still writes its
   file. With
   nothing unsaved, nothing is asked and the action happens at once, as before. Quit asks after the projects, on
   `ProjectQuit`'s path; Cancel stays, and Restart and Update then no longer restarts. At Quit a Save waits for its drive
   at most Quit's grace (3 s, as a project does); on the page, the editor's 15 s. A time typed into a start / end cell and
   not entered yet counts as an edit: each of these, the standalone file's ✕ and its reopen write it first
   (`PendingTimecode`, `TimecodeField`), as the edit page ends a project's pending typing before it closes (review CXM1).
2. **While a Save is still being written, Don't Save is never offered** (review CXM1): the write would land after it, over
   a reload, or with the edits the person gave up. Once a Save of the file has not landed by its deadline (or another Save
   of it, from the panel, is on its way), the question is "“X” is still being saved" with Keep Waiting (up to the deadline
   again, then asked again) and Cancel (`SubtitleEditsQuestion.askWhileWriting`, `SubtitleFileSave.isWriting`). A file is
   never read into a video while a write to it is on its way: the attach waits for it (past the editor's deadline the row
   says the drive is not responding). When a write lands on a subtitle's own file, its mark follows the drive: saved while
   it holds exactly what was written, in its own format, and no newer Save of it is still being written; unsaved otherwise
   (`BurnInSubtitles.follow`). A subtitle with any Save still being written counts as unsaved for ✕, Clear Finished and
   Quit (review CXM2: two Saves and the text put back must not read as saved when the first lands).
3. **Quit takes over** (review CXM1): page actions still waiting for their questions or saves stand down when Quit starts —
   they ask nothing more and do nothing — and a Save of theirs still being written is asked about by Quit, once (Keep
   Waiting / Cancel). One Cancel stays; the write still lands and marks the subtitle by the drive.
4. **An answer covers only what it was asked about.** The action then touches a subtitle only while it is saved, or exactly
   as it was when Don't Save was answered. Before it runs, the subtitles are looked at again, a time typed meanwhile written
   first: one edited while a Save was being written is asked about again, never dropped (review CXM2).
   Page actions run one after another, each after the questions and saves of the ones before it, so an older one never
   lands after a newer one (a later choice of file for the same video wins).
5. **The question comes from a run-loop turn** (a timer, `RunLoopAlert`), never inside a Swift task
   ([system file windows](system-file-windows.md) rule 10), and only while no other alert's modal loop runs. The timer also
   runs in the modal-panel mode: while Quit waits for its answer (`terminateLater`), AppKit runs the run loop in that mode
   with no modal window (measured on macOS 26.5 with a probe app: a timer in the default mode alone never fired, so Quit
   would have waited forever).
6. **Opening the open standalone file again keeps its unsaved edits** (a double-click in Finder, a drop): it is never read
   again over them (`StandaloneSubtitleStore.open`). Without edits it is read again, since it may have changed elsewhere.
   Another file is refused while it has unsaved edits, and so is its own ✕, as before.
7. **Not covered yet** (each place keeps its own copy of the text): one subtitle file given to two videos, or open alone and
   given to a video, is two copies, and saving one leaves the other's "saved" mark as it was; files are told apart by their
   path (`a.srt` and `A.srt`, aliases, hard links); subtitle files are read on the main thread.

## 回归矩阵

| 检查 | 守什么 |
| --- | --- |
| `SrtFlowCoreChecks`（ffmpeg 参数构建一节） | 压缩 / 烧录：横屏、竖屏、正方形各自压哪一边，只降不升，宽高缺一个不缩 |
| `SrtFlowCoreChecks`（分辨率档位一节） | `cappedSize` 的确切像素（竖屏、奇怪比例取偶数）、`downscaleOptions` 给哪几档 |
| `SrtFlowCoreChecks`（标题 → 文件名主干一节） | `ExportFileName.stem` 的清理规则 |
| `SrtFlowCoreChecks`（字幕导出规划器一节） | 同名旧文件被整份原子替换、失败不碰已有文件 |
| `SrtFlowCoreChecks` (`ExclusivePlacementChecks`) | §5 item 9 on real folders and a real exFAT volume, each install step forced in turn: a name taken before or while the file is written keeps its bytes, an empty file at the name survives a failed write, a set takes back what it took and moves on whole, a series counts on from its number, nothing private left behind |
| `SrtFlowCoreChecks`（`SubtitleConvertChecks`） | 批量转换撞名加编号：旁边手改过的同名文件一个字不动、同格式转回源文件夹不盖源文件 |
| `checks/encode-settings-memory.sh`（第一组） | 压缩 / 烧录记住的设置和字幕样式在队列创建时读回来；键和读法只有 `EncodeQueueMemory` 一处，页面不自己读；剪辑页和 AI 的字幕样式都经 `subtitleStyle(appWide:)` |
| `scripts/check-export-frame-rate.sh`（第三组） | 剪辑导出**真跑一遍**读成片尺寸：16:9 / 9:16 选 720p、跟随工程、档位不小于画布时不缩；奇怪比例下像素是方的（守 `setsar=1`） |
| `scripts/check-export-profile.sh` (`FileChooserChecks`, `DestinationChecks`, `AIExportFolderChecks`, `ExportTargetChecks`, `PanelTargetChecks`, `SubtitlePanelChecks`, `EncodeQueueChecks`, `EncodeOffMainChecks`, `EncodeInputsOffMainChecks`) | §8: a fake folder window that answers / is cancelled / comes back empty at once / never appears / vanishes / stays stuck + Close It, the force-quit record; a fake drive that never answers (deadline, main thread free), read-only, the per-drive cap; real folders (missing, a file, not writable only by the write test); typed paths; a real export whose delivery is held 1.2 s stays off the main thread; item 8: `export_video` / `export_subtitles` make a missing folder, number taken names, refuse a stuck, read-only or locked folder with the panel's sentence before any job, main thread free; §5 item 6: two projects' exports held at a listing barrier get two names and each reads back as its own, a file that appeared after the listing is never replaced; §5 item 7: a folder taken while Export is pressed, its check and the old folder's coming back in the reverse order, ends in the question about the new folder's file, which stays until Replace; Replace writes exactly that file; an export nobody was asked about never replaces; the subtitle files through the button's work (`SubtitlePanelChecks`): a VTT made while the question about the SRT is open, or a file a stale listing missed, is never replaced; §5 item 8: real Compress encodes — two inputs with one file name get two names and read back as their own, a new output folder names them apart, a file that appears at a planned name is kept and the encode moves on (also through `compress_videos` and its `get_job`), a failed, a cancelled and a quit job leave the file at their name alone and nothing of their own; names off the main thread: a taken name is passed once the folder's names are back, a drive that never answers leaves adding immediate and the main thread free, `compress_videos` names past a taken file before answering and refuses a stuck or read-only folder with nothing queued; the AI encode tools' own files (a recording fake drive): `compress_videos` / `burn_subtitles` look at what they are given and `burn_subtitles` / `convert_subtitles` read and write through the probe, never on the main thread, a slow read leaves it free, a drive that never answers is refused at the deadline |
| `checks/file-io-off-main-wiring.sh` | §8 wiring: no `runModal` / `FilePicker` and no `FileManager.default` in the export panel's files, `begin`, the record before AppKit, the exporter delivers through `ExportDelivery`, Export checks the folder first; §5 item 8: the encode's ffmpeg writes the job's claim, delivery through `ExportDelivery`, cleanup only through `discard`, no output path or removal in the queue, the quit hook; names, sizes and the AI encode folder only through the probe (`EncodeOutputFolder`, `AIEncodeFolder`), nothing in the queue asks the drive; no drive call in `AIEncodeTools`, its files only through `AIEncodeInputs` and the probe's file system |
| `scripts/check-export-profile.sh` (`SubtitleEditsChecks`) | §9 through the page's calls on a real queue and files, the production alert's buttons pressed by title: ✕, Clear Finished and another file (or the same one again) ask; Cancel keeps, Don't Save lets go, Save writes first, a failed Save asks again with the reason; nothing is asked without edits; an edit made during a Save is asked about again; a row edited after its Don't Save while another row is saved is asked about again; a later choice for the same video wins; never asked inside a task; item 6: the open standalone file opened again keeps its edits (also after a change on the drive), is read again without them, and refuses another file; item 2: a Save still being written past its deadline is asked Keep Waiting / Cancel only and nothing is read over the edits, the landing marks it by the drive, Keep Waiting goes on once it landed, a file being written is read into a video only after its write landed; a time still being typed, the only edit, is written before ✕ asks; review CXM2: two Saves with the text put back stay unsaved and ✕ asks while the second is written, an unedited subtitle still being written makes ✕ ask, a time typed while ✕'s Save is written is asked about, a failure after Cancel is shown next time |
| `scripts/check-project-saves.sh` (`SubtitleQuitChecks`) | §9 items 1–3 at Quit: a row and the standalone file with unsaved edits keep Quit from quitting at once; Cancel stays (the restart is told), Don't Save goes on with nothing written; a Save whose drive does not answer within Quit's grace is asked Keep Waiting / Cancel only, and its late landing still marks it saved; Save writes first; a page ✕ whose Save is still being written when Quit comes: one question, one Cancel, and the page's action stands down; a time still being typed is written first by `quitsAtOnce` and by `prepareAll` alone, then asked about |
| `checks/file-io-off-main-wiring.sh` (§9 part) | the page drops a row or replaces its subtitle only through `BurnInSubtitleEdits`; Quit settles the subtitles; the alerts' timer (`RunLoopAlert`) in the modal-panel mode, never from a task; Keep Waiting / Cancel while a Save is written; Quit takes over; the cell's draft and the places that write it first |

## 人工回归清单（自动化够不着，发版前实机过）

面板长什么样、控件对不对得上管线，要看真实窗口（[GUI 冒烟流程](../testing/gui-smoke-testing.md)）。

1. 收着的时候只看到：标题、导出至、分辨率（有字幕时加烧录开关）、「高级」和摘要。
2. 展开「高级」：视频 / 音频（**只有 AAC 码率**）/ 输出 / 字幕文件 / 恢复默认设置。
3. 只导音频：扩展名 `.m4a`，没有分辨率行、没有烧录行，「高级」里只剩音频，摘要只有码率。
4. 同名：提示条出现；点导出先问；「取消」不动旧文件；「替换」之后是新内容；刚导出的
   那一份不出提示条，但再点导出照样问。字幕文件同样走一遍。
5. 标题打 `L12/final:v2.mp4` → 文件名 `L12-final-v2.mp4`。
6. 回车导出、Esc 关闭（标题框聚焦时也一样）。
7. 恢复默认设置：改过才亮；点完摘要回到默认，分辨率不变。
8. 选 720p 真导一次：成片 1280×720、SAR 1:1。
9. 中文界面：整个面板和确认框都是中文（sheet 不继承应用内语言的坑，见
   [本地化](localization.md)）。
10. 压缩 / 烧录两个工具的设置页不受影响：分辨率、帧率、音频「原样复制」都还在。
11. 在烧录页把字幕改成黄字 → 退出 → 重开（上次停在剪辑页）→ **不去烧录页**：剪辑页预览里的字幕已经是黄的，
    导出的成片也是；再去烧录页，样式、编码设置、「再挂一条字幕轨」都是上次的。
12. 批量转换：旁边已经有 `a.vtt` 时把 `a.srt` 转成 VTT → 列表里显示 `✓ a 2.vtt`，原来的 `a.vtt` 没变；
    同格式转回原文件夹同理。
13. Folder button (§8): the macOS window opens, the panel shows "Choose a folder in the macOS window…" with Close It; pick a
    folder → it is taken; Cancel → nothing changes; while the window is open the export panel and the timeline still respond
    and ⌘Q quits.
14. Drag a folder, then a video file, from Finder onto the "Export to" row → the folder, then the file's folder, is taken.
15. Freeze the panel service while the window is open: find SkyCut's instance ("Open and Save Panel Service (SkyCut)" in
    Activity Monitor, or the `openAndSavePanelService` process that appeared when the window opened) and `kill -STOP` it in
    Terminal. The export panel stays usable; Close It closes the window and shows the typed path. Then click the folder
    button with the service still stopped: SkyCut may hang up to about a minute inside AppKit (not fixable), then shows the
    typed path; force quit during that wait → reopen SkyCut → the folder button goes straight to the typed path. Kill the
    stopped service afterwards.
16. Export to an NTFS drive (or a locked SD card): pressing Export says the drive is read-only at once, nothing is encoded.
    Unplug the remembered drive → the panel opens on the start folder. A sleeping USB hard drive: the panel opens at once,
    the path may show a spinner, Export says "Checking the folder…" until the drive answers.
17. A long export onto a USB hard drive: at 100 % the status says "Saving the video into the export folder…" and the app
    stays responsive until the file is there.
18. From an AI client (§8 item 8): `export_video` with `path` on an NTFS drive (or a locked SD card) answers at once with
    the read-only sentence and no job; with `path` on a sleeping USB hard drive SkyCut stays responsive and the call either
    starts the export once the drive answers or says "not responding" after about 15 s. `export_subtitles` into the same
    folders behaves the same.
19. Same name in a newly dropped folder (§5 item 7): put a file named like the export's title into a second folder, drag
    that folder onto "Export to" and press Export straight away. The question names that folder's file; Cancel leaves it;
    Replace replaces exactly it, and nothing appears in the first folder.
20. Compress (and Burn In) with an output folder (§5 item 8): queue two videos with the same file name from two folders
    and start. The rows show `…_compressed.mp4` and `…_compressed 2.mp4`; Finder shows no half-written file under either
    name while they run, and both are there at the end, each playing its own video. Cancel a long one halfway: nothing is
    left in the folder, and a file you put at its name beforehand is untouched.
21. Quit SkyCut (⌘Q) while a long Compress runs: no `ffmpeg` process is left in Activity Monitor and no hidden
    `.….partial-….mp4` in the folder (`ls -a`).
22. From an AI client (§5 item 8): `compress_videos`, `burn_subtitles` and `convert_subtitles` naming files on a sleeping USB
    hard drive: SkyCut stays responsive (scroll the timeline while the drive spins up); each call goes on once the drive
    answers or says the drive is not responding after about 15 s, with nothing queued.
23. Unsaved subtitle edits on the Burn In page (§9): edit a line of a video's subtitle and press the row's ✕. The alert
    "Save the changes to “X”?" shows Save (Return), Don't Save and Cancel (Escape), and each does what it says. Clear
    Finished with two finished videos whose subtitles were edited asks twice. Delete every line of a video's subtitle and
    use Choose… (the same file, then another one): asked each time. ⌘Q with an edited subtitle asks after any project, and
    Cancel keeps SkyCut open; Restart and Update with an edited subtitle asks, and Cancel keeps this version running. In
    Chinese and Spanish the alert is translated. With no video on the page, double-click an .srt in Finder, edit a line,
    then double-click the same .srt again: the edit stays. With the subtitle on a USB hard drive that has gone to sleep
    (or `kill -STOP` a slow network share): press ✕, answer Save; after about 15 s the alert says "“X” is still being
    saved" with only Keep Waiting and Cancel; Cancel leaves the video and its edit; when the drive answers, the unsaved dot
    goes away. Do the same, then press ⌘Q while it is being saved: one alert ("still being saved"), one Cancel, and nothing
    more is asked afterwards. Type a new start time into a cell of a saved subtitle and, without Return, press ⌘Q, the
    row's ✕, or Clear Finished: each asks about it.
