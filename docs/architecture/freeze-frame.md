# 定格（Freeze Frame）的长期约束

工具栏的雪花按钮 / ⇧⌘F：把播放头下那一帧抽成 PNG，在播放头处切开原段，
图片作为一段静止画面插进中间，后面的内容顺推。

代码：`Sources/SrtFlow/VideoEditFreezeFrame.swift`（流程与 IO）、
`Sources/SrtFlow/VideoEditTimelineEdits.swift`（纯值变换）。
字段复制的纯值体由普通分割和定格共用 `TimelineClipSplit`。

## 1. 走图片素材的老管线，不写合成器

定格段 = 一个普通的**图片段**：`stillImageURL` 指向抽出来的 PNG，`sourceURL`
指向 `StillImageClipFactory` 生成的静帧循环视频。于是转场、变速、画中画、
关键帧、导出全都天生支持，一处特判都不用加。

**别为定格另起一条渲染路径。** 真要加什么，先想清楚为什么图片段不够用。

The one place where an image clip is not "just a video" (2026-11-17): **in a transition its first or last frame may be held
for free** (`EditClip.showsOnePicture`: every frame is the same picture). Planned as footage, the 60-second clip has 56 s of
tail and nothing before its first frame, and a transition next to a still played entirely after the cut. A seam next to an
image clip is always centred on the cut ([transition handles](transition-handles.md),
[case](../bugfixes/2026-11-17-still-crossfade-half-a-transition-late.md)).

## 2. 提交模型：转码成功后一次性提交（和图片导入相反）

图片导入是「占位块先上轨、后台转完再替换」。定格**刻意不抄这个**，原因有三：

1. 转码失败时图片导入会用**第二次** `perform` 删掉占位块
   （`VideoEditProject.addImages` 的 catch），撤销栈上留下两条记录，
   用户按一次 ⌘Z 只撤回一半；
2. 占位块在预览里是被跳过的，中间会黑掉 1~2 秒；
3. 异步窗口里目标段可能被拖走/裁掉/改速，占位块已经插进去了没法回头。

所以定格是事务式的：**抽帧 → 写 PNG → 转码 → 探测 → CAS → 一次 `perform`**。
全绿才动时间线，于是定格段创建即完整（`needsStillConversion` 全程为 false），
撤销/重做严格一步，不需要任何回滚合同。

配套的两条硬要求，改这块时不能丢：

- **CAS**：入口抓 `FreezeRequest` 快照（clip id / **track** / sourceURL /
  sourceStart / sourceDuration / speed / timelineStart / 切点 / 工程代号），
  提交前逐字段核对。对不上就整单作废 —— 这一帧对应的时间线位置已经不成立了，
  插错地方比不插更糟。
- **CAS 要把准入条件整个重跑一遍**（`isFreezeEligible`），不能只比源范围：
  从主轨挪到画中画会保持同样的起点和源范围却走完全不同的 ripple 语义；
  中途给这一段加转场则会让声画永久错开（见 §4a）；轨被藏起来同理。
- **`committed` 以时间线里真有这一段为准**（`state.clip(with: freeze.id) != nil`），
  不能因为调过 `perform` 就当成功。`perform` 在「无变化」时会直接返回，
  `insertFreeze` 自己也有前置条件；无脑置 true 会既留下孤儿 PNG 又对用户报成功。
- **单飞**：`VideoEditProject.isFreezing` 期间按钮置灰，连按 ⇧⌘F 不产生并发。

## 2a. 准入条件（`isFreezeEligible`，入口和 CAS 各跑一次）

定格使用 `FreezeFrame.contains` 的有限半开范围 `[timelineStart, timelineEnd)`：
段首可取，末端排除。手动目标、MCP 默认目标、入口/CAS 和插入都用同一判据。
普通分割的 `EditClip.contains` 继续在两端留 1 毫秒，不得为定格改宽全局函数。
精确段首直接在完整原段之前插静帧，保留原段 ID、源窗和字段，不造零长度左半，
也不把完整短片当作 FreezeSliver。内部切点复用 `TimelineClipSplit`，只有真正切出的
右半参与尾段删减；ripple 必须排除保留的左半，距起点不足 0.5 毫秒也不能把它误推。
案例：[定格拒绝首个使用帧](../bugfixes/2026-11-04-freeze-rejects-first-used-frame.md)。

不给定格的情形，每条都有硬理由：

| 情形 | 理由 |
|---|---|
| 纯音频段 / 图片段 / 还在转静帧的占位段 | 没有「这一帧」 |
| 多选且播放头穿过不止一段 | 不猜是哪一段 |
| 所在轨被藏起来 | 隐藏轨在预览和导出里都当不存在 |
| 播放头落在主轨叠化区里 | 那一帧画面是两段合成的，从单个源素材抽帧必然对不上 |

## 3. PNG 的归属

- 存在**工程文件所在文件夹**；工程还没存过就落 **Downloads**。
- **不能放缓存目录**：那里的东西随时会被系统清掉，而这张 PNG 是工程唯一的
  事实来源（静帧 mp4 只是它的缓存产物）。清没了的话工程再打开会要求用户
  重链接一张他从来没见过的图。
- 失败/取消/CAS 拒绝产生的 PNG **必须删掉**（还没人引用）；
  **成功提交的必须留着** —— 重做要靠它。

## 4. 波纹范围（产品拍板，别自作主张扩大）

**定格只动它所在的那一条轨**（2026-08-23 拍板）。

| 轨 | 行为 |
|---|---|
| 目标所在轨 | 切口右边整体右移，定格段填进空档 |
| 音频轨 | **不动**（跨切口的也不切开） |
| 画中画 | 不动（主轨定格不推画中画） |
| 字幕、形状标注 | 不动 |

**2026-10-02 起「联动」开关（默认开）开着时例外**：切口右边的主轨块后移了，压在它们上面的字幕、文字、音效、上层轨段跟着后移
同样多（`perform` 收尾的 `TimelineLinkage.follow`，[联动](timeline-linkage.md)）；跨切口的东西（配乐）不动、不切。上面这张表是
联动关着时的行为，`insertFreeze` 本身仍然只动它所在的那一条轨。

音频不动的理由：把用户的 BGM 悄悄切成两半、还多出一个看不见的切口，比
「切口之后的音频要自己挪」更具破坏性；主流剪辑器的定格同样只推视频轨；
规则也和字幕/形状不动统一成一句话。代价写在明处：切口之后对好点的解说/
音效会比画面早一个定格时长，要不要顺推由用户自己决定。字幕不动另有一层
理由：那是链接进来的字幕文件，改它等于改那份 SRT。

> 历史：2026-08-23 之前主轨定格是「一次真正的插入编辑」—— 跨切口的音频
> 切开、切口右边的音频顺推一个定格时长，为的是自动保住声画同步。按用户
> 反馈改成现状。

**在最后一帧里定格：切口右边不到一帧的那一截拿掉**（2026-09-29，
[静帧后面剩一截](../bugfixes/2026-09-29-freeze-leaves-sliver-after-still.md)）。想让片子停在最后一帧上，定格点只能落在
最后一帧里，切出来的右半不到一帧：它没有自己的一帧画面，留着只会在静帧后面闪一下、带一声咔。`FreezeSliver` 按这一段的
源帧率（算上变速）判断，`insertFreeze` 拿掉它、后面的内容少挪这一截（不留缝）；后面接着转场、不知道帧率的不动。
够一帧的右半照旧留着 —— 那是还在动的画面和声音，删不删由人定（AI 的结果里带 `tail_id`）。

**The right piece after the hold keeps no link group** (2026-11-17, [case](../bugfixes/2026-11-17-freeze-tail-ripple-drags-its-clip.md)).
The freeze cuts only its target and moves the right piece on by the hold, while that clip's partners (its separated sound, a
recording's mic) stay where they were, so the right piece is no longer their pair. While it kept the group, deleting it (what the
`tail_id` note suggests) also deleted the clip and its sound, and the AI's ripple dragged the clip back onto its neighbour on V1.
The left piece and the partners stay a pair; a freeze at the first frame cuts nothing and keeps the group (linkage then moves the
partners along with the clip). Checks: `checks/FreezeFrame/LinkChecks.swift`, `checks/MCP/FreezeRippleChecks.swift`.
Projects saved before the fix still carry linked tails: opening one takes them out of the group (`LinkGroupRepair`, run by
`VideoEditProjectIO.load`; [case](../bugfixes/2026-11-17-old-freeze-tails-stay-linked.md), [project file](video-edit-project-file.md)).

## 4a. 为什么牵扯转场的主轨段不给定格

禁用最初的理由是声画错位：转场时长有个「不超过两边任一段 45%」的上限
（`TimelineState.transitionOverlap`），定格把目标切短之后那个上限会跟着缩，
于是 `packMain()` 让后面的画面移动的距离**不等于**定格时长，而当年联动的
音频只会老老实实顺推一个定格时长 —— 实测（`checks/FreezeFrame` 钉住）：
A 在 10s 结束、与 B 有 1s 转场，在 A 的 8.5s 定格 → 画面位移 **2.325s**、
音频位移 **2.0s**，错位 **0.325s**。

§4 的改版把音频联动整个去掉之后，这条错位的前提不存在了 —— 定格和 ⌘B
分割一样不再承诺声画同步。

**2026-09-20 放开**（用户拍板，对齐剪映）：只禁**叠化区那一段**，不禁整个片段。
`participatesInMainTransition` 已从 `isFreezeEligible` 里摘掉，函数本身留着
（仍是个有意义的查询）。叠化区内禁定格是另一条独立规则，**必须留着** ——
那一帧画面是两段合成出来的，从单个源素材抽帧必然对不上。

放开之后的代价是可接受的：定格切短目标后转场会被重新限长，后面画面移动的距离
不等于定格时长。但**存的时长不丢** —— 容量只夹生效值
（`VideoEditTransitionHandles.effectiveTransitionDuration`），片段再变长转场就
自己回来了。

## 4a2. 静帧转码命令：解一帧 + `loop` 复制，且只用通用 demuxer 选项

`StillImageClipFactory.conversionArguments()` 是这条命令的唯一出处（自检
`checks/StillClipEncode` 直接拿它去真跑）。两条硬约束，都是踩出来的：

1. **只解一帧，其余 119 帧用 `loop` 滤镜复制**，不许用 `-loop 1` 让 demuxer 重放
   输入。`-loop` 的语义是重放，每个输出帧都要重新解码 + 重新缩放一次 ——
   5MB 图 5s、9.5MB 图 8.8s，而产物一模一样。配套必须有 `-frames:v`
   （不是 `-t`）截断：`loop` 复制完之后会把输入剩下的帧接着往下吐，动图/多页图
   会超过 `stillDuration`。
   (The transparent path, ProRes, goes one step further since 2026-11-17: it encodes the one frame once and repeats it in the
   sample table instead of with `loop` — an intra-only codec stores every repeated frame; see 4a3.)
2. **只能用所有 demuxer 都认的选项**。`-loop` / `-framerate` 是 image2 专属，
   gif（gif demuxer）和 heic（mov demuxer）会在开文件那一步就死；输入帧率用
   `-r`。tile grid 型 heic 目前仍不支持，**不许**用 `-filter_complex "[0:v]"`
   绕 —— `[0:v]` 拿到的是单块瓦片，会把大图悄悄变成 512×512。

改这条命令前读 [案例](../bugfixes/2026-08-08-still-clip-decode-per-frame.md)：
它同时记了「性能断言为什么用边际成本而不是绝对秒数/比值」。

**这两条约束怎么守**（`checks/StillClipEncode/DecodeOnce.swift`，2026-11-11 起）：产物上看不出解了几次、缩了几次，所以自检拿生产参数真跑两样 ——

- **数**：把 `-loglevel` 换成 `verbose`，读 ffmpeg 结尾报的 `1 packets read … 1 frames decoded`，必须是 1 / 1（两条政策各一次）。
- **量**：多出来那 119 帧的边际成本（出满 120 帧 − 只出 1 帧），和**同一次运行里**「同一张图先无损缩到产物尺寸」的边际成本比，
  上限是小图的 2.5 倍、至少多 0.25 秒。缩放写到 `loop` 后面这一类只有它抓得到（解码还是一次）。
  对照要只差被怀疑的那件事：小图别从产物里取帧，编码过的画面再编一遍更便宜，比值就不是 1 了。

对着时间的断言**只许和同一次运行里、同一种活的对照比**：不写死秒数，也不拿另一种活当尺子。原来的上限是「一次解码 + 0.25 秒」，
解码和编码在 CI 的共享 runner 上各有各的快慢，正确的实现被判红过两次（[案例](../bugfixes/2026-11-11-still-clip-encode-timing-flake.md)）。
能数的（解码次数）就数，不拿时间去推。

### 4a3. 带透明的段：透明静帧（预乘的 ProRes 4444 + 一份灰度遮罩）和带透明的视频

这一节是「带透明的段」的唯一一份规矩（2026-10-03 透明静帧，2026-11-16 推广到带透明的视频）；关键帧、优化媒体、预览自由变换那几份文档链到这里。

透明 PNG 的台标、圆环、字幕条以前和别的图一样转成 H.264 yuv420p —— 没有 alpha，透明的地方成了黑方块
（[案例](../bugfixes/2026-10-03-png-transparency-lost.md)）。现在：

- **哪张图算用到了透明**：文件头带 alpha 通道（`hasAlphaChannel`，只读文件头）**并且**缩到长边 1024 之后有像素不是全不透明
  （`usesTransparency`，要解码，在转码那一刻、别的线程上做）。截图、导出的 PNG 常带 alpha 通道却全不透明，照旧 H.264 ——
  透明静帧一张 1080×1080 约 30 MB，不值得给每张图都转。定格帧的 PNG 本来就没有 alpha 通道（RGB），不受影响。
  (Those 30 MB were 120 stored frames; since 2026-11-17 a transparent still is about one frame, see below — H.264 is still
  smaller and cheaper to decode for opaque images.)
- **透明的**：`alphaConversionArguments` —— 先 `format=rgba`、补边透明（`color=black@0`）、`premultiply=inplace=1`，
  ProRes 4444 `yuva444p10le`，帧数帧率同不透明那条。**必须预乘**：预览的默认合成器把源当预乘的用（直通的半透明处会过亮）。
  外加 `matteConversionArguments` —— 同一套几何 `alphaextract` 成灰度 H.264（白 = 不透明），给带关键帧的上层轨段当 matte。
- **One encoded frame, shared by all 120 samples** (2026-11-17, MCP-76,
  [case](../bugfixes/2026-11-17-alpha-media-waits-and-oversized-stills.md)). ProRes is intra-only: "decode once, `loop` 119
  copies" still *stored* the picture 120 times (a 1080p title 107–441 MB and 3.5–5.6 s; a 96-frame PNG sequence 10–12 GB). Now the
  arguments encode one frame lasting the whole still (output rate `1/60`) and `StillFrameSharing.shareSingleFrame` rewrites the
  sample table — 120 samples × 0.5 s, every one pointing at that frame's bytes — before the file lands. Every reader sees the
  same 120 frames at 2 fps as before (identical ffmpeg frames after export-style trims, identical AVFoundation decode); on
  disk it is one frame (1–4 MB at 1080p; 0.4 s with the matte). Rules:
  1. **Repeat in the container, not as one long sample.** A single 60-second sample would break both pipelines: ffmpeg's
     `trim` drops a frame whose pts is before the start (the right half of a split image would export as nothing), and
     AVFoundation reports a 60-second `minFrameDuration` (the transition hold, `CompositionHold`, would insert 60 s).
  2. The rewrite only accepts ffmpeg's single-intra-frame layout (one video track, moov after mdat, stbl = stsd / stts / stsc /
     stsz / stco with one sample, a duration that divides by 120). Anything else throws `Unsupported`, leaves the file as it
     was, and the factory writes every frame (`everyFrame: true`: the old big file, same picture) — never a broken still.
  3. **No name version bump**: the shared file decodes identically to the 120-frame one, so old caches stay valid (just bigger).
     Changing the codec, pixel format, frame rate or geometry still bumps `StillAlphaNaming`. **The old big files are rewritten at
     launch** (2026-11-17, `StillCacheSweep` + `StillMovieLayout`, on `MediaReadQueue.proxy`): each one becomes this layout in
     place — same name, stsd / stts and every other box as they were, the one stored frame. Only what is proven: a regular file
     directly in `~/Library/Caches/SrtFlow/StillClips/` (no subfolders, no links), named `<32 hex>-alpha[-native]-v1.mov`,
     ffmpeg's layout, 120 samples stored separately and byte for byte the same frame. Written to a temporary file, read back,
     swapped in with `rename` only if the original did not change meanwhile: it decodes exactly as before, whoever has the old
     file open keeps reading it, so open projects, undo and running exports are safe. Never deletes, never converts; anything
     unproven stays as it was; a rewritten file is skipped next launch. Logged (subsystem `com.srtflow.SrtFlow`, category
     `still-cache`): files, bytes before and after, freed.
  4. Image placeholders convert **together** (`StillClipBatch`: `addImages`, drops, pastes; the AI's add_clips starts one task
     per image anyway) and the factory runs at most `ConversionSlots.width` conversions at once (2–4 by core count), whoever
     asks: 96 frames at once used to be 96 ProRes encoders on 8 cores.
- **起名只有 `StillAlphaNaming` 一份**：`<指纹>-alpha-v1.mov` / `-alpha-native-v1.mov`，遮罩同名接 `-matte.mp4`；
  带 alpha 通道其实全不透明的叫 `-opaque-v1.mp4` / `-opaque-native-v1.mp4`（编码同老的）。**带 alpha 通道的图不再认老名字**
  （`-v3.mp4` 里混着透明图转成的黑方块）：打开老工程时重转一次。透明静帧要连遮罩一起在才算命中。
- **认透明静帧只问 `EditClip.isAlphaStill`**（按名字），它带关键帧时 matte 用这份遮罩。怎么叠见下面「带透明的段」。
- 改编码参数（codec、像素格式、帧率、几何）要给 `StillAlphaNaming` 的名字 +1 版本。

**带透明的段（静帧和视频一个判断，2026-11-16，[案例](../bugfixes/2026-11-16-alpha-video-premultiplied-or-straight.md)）**。
以前预览一律当预乘、导出只给透明静帧反预乘，带透明的视频（ProRes 4444、HEVC 带透明）存预乘的成片发暗、存直通的预览发白。规矩：

1. **认文件里的标记，只有 `SourceAlpha` 一处**（`MediaProbe.swift`）。AVFoundation 写带透明的 ProRes 4444 / HEVC 时在样本描述里放
   `almo` 盒子（预乘 `0x0102`、直通 `0x0100`）。有 alpha 通道、有盒子 → 按盒子；**没有盒子 → 按预乘**（ffmpeg 写的 ProRes —— 透明静帧
   就是 —— 和 `concat -c copy` 接过的都没有，内容多半是预乘的；这时 CoreMedia 的 `AlphaChannelMode` 照样报「直通」，**不许信它补的值**）。
   探测时写进 `MediaInfo.alpha`；老工程没记的，预览合成和导出图在入口用同一个函数补认（`CompositionSource.resolvingAlpha`，只认要画的段）。
2. **静帧和视频一个判断：`EditClip.sourceAlpha`**（透明静帧按名字认作预乘，别的静帧不透明，视频看 `MediaInfo.alpha`）。
   垫黑底（`needsOpaqueBase`）、「盖满画布且不透明」把它排除、导出怎么叠、预渲染的 matte、优化媒体，都只问它。
3. **预览、AI 的 look、带关键帧段的预渲染（AVFoundation 那一边）一律给预乘的源**：默认合成器只认预乘、没有「按标记预乘」的开关（解码器
   不替你预乘，图层指令只有整层的不透明度），自写合成器产品不许。所以直通的源换成一份预乘的 ProRes 4444 副本（`AlphaSourceCopies`，
   `CompositionSource.track` 里换）：逐帧照抄时间戳和旋转矩阵（段的时间账、几何一个数都不换算），颜色标记照抄解码器给第一帧标的
   （原片没写时那是猜的，写死 709 饱和色偏 10 级），按「路径 + 文件身份 + 版本」缓存在 `~/Library/Caches/SrtFlow/AlphaSources/`，同一份
   只转一次，在 `MediaReadQueue.alpha` 上跑；转不出来退回原片（亮一点，不黑、不丢段）。**成片读原片**。改转法要 +1 `AlphaSourceCopies.version`。
   **The preview never waits for the copy** (2026-11-17, [case](../bugfixes/2026-11-17-alpha-media-waits-and-oversized-stills.md)):
   the build is one task for the whole timeline, so awaiting one long straight clip's copy held every edit's preview for
   seconds. The preview's lookup (`OptimizedMediaLookup.readyAlphaCopiesOnly`, set only by the optimized-media coordinator, in
   both modes) takes the copy only if it is on disk (`AlphaSourceCopies.readyURL`, never converts) and otherwise inserts the
   original at once — semi-transparent edges a little bright for that moment. After the rebuild lands the coordinator asks
   `CompositionSource.missingAlphaCopies`, makes them in the background and swaps them in **only while stopped**, by the
   proxies' swap rule ([optimized media](optimized-media.md) rule 11); the copy has the original's timestamps and geometry, so
   only the picture changes, never the time ledger. A copy that cannot be made is not retried that run. Export prerender and
   the AI's look pass no lookup and **wait** for the copy: what they show must match the export.
4. **导出：在预乘的画面上裁切缩放，叠之前反预乘**（`ExportTransformChain.premultipliedEntry`）：预乘的先 `setparams=alpha_mode=premultiplied`，
   直通的先 `setparams=alpha_mode=straight` 再 `premultiply=inplace=1`；缩放完 `unpremultiply=inplace=1` 交给 overlay（它按直通混合）。
   ffmpeg 8 起 premultiply / unpremultiply 看帧上的 alpha_mode，**不标就原样放过去**；`format=rgba`、裁切、缩放都带着它走。
   主轨的轻量路径收尾 `format=yuv420p` 丢 alpha 之前也走第一步（= 压在黑底上，和预览垫的黑底一样）。
   **别用 `overlay=alpha=premultiplied`**：ffmpeg 9.0.2 在 RGB 下叠连不透明的像素都偏 17 级（试验实测）。
   本仓库的 ffmpeg 8.1 把苹果的 HEVC 带透明解成 `yuva420p`（带 alpha 平面），导出图就是这样拿到透明度的。
5. **带关键帧的段：matte 是源自己的 alpha** —— 透明静帧用它的遮罩，带透明的视频用 `AlphaSourceCopies` 逐帧抽的灰度片（ProRes 422，
   时间戳和几何同源），裁切、翻转、时间、关键帧照抄（[关键帧动画](keyframe-animation.md)「导出」）。纯白的话透明处就是黑方块。
6. **优化媒体不碰带透明的源**：代理是 H.264、没有 alpha（HEVC 带透明是长 GOP，以前会被转）。`needsProxy` 不转，`CompositionSource`
   对带透明的段也不给块（老工程转过的块不换进来）（[优化媒体](optimized-media.md)）。
7. **预览垫黑底**：带透明的段和透明静帧一样垫。2026-11-16 本机（macOS 26）真窗口里拍屏，不垫底也没出暗绿（连已知的「不透明度斜坡、
   不垫底」也是黑的），量不出区别；按同一种源、同一条混合路径的规矩垫，代价只是有带透明的段时多一层黑底。

回归：`scripts/check-video-fade.sh` 的 `AlphaStill.swift`、`AlphaVideo.swift`（预乘 / 直通 / 不写标记 × ProRes 4444 / HEVC，静态、不透明度、
渐变、奇数边裁切 + 缩小、关键帧、入场动画、单独在 V1、老段、2560×1440、硬件编码、优化媒体的块，预览和成片各和参考比；做不出 HEVC 带透明
或用不了硬件编码的机器明说 `SKIP`）；接线：`checks/project-file-wiring.sh`、`checks/optimized-media-wiring.sh`。
Since 2026-11-17 also: `scripts/check-still-clip-encode.sh` → `SharedFrame.swift` (one encoded frame; after sharing 120 frames
at 2 fps for ffmpeg and AVFoundation; identical to writing every frame under export-style trims and in AVFoundation decode; one
frame big; unknown layouts refused and left untouched; six factory conversions at once) and `scripts/check-video-fade.sh` →
`AlphaVideoNoWait.swift` (cold cache: the preview build neither makes nor waits for the copy and draws the original; the
coordinator is told which source; after the copy the preview matches; the exact build still waits). Wiring: the preview-only
flag set only by the coordinator, its prepare-and-swap, the frame sharing with its fallback, conversions together and bounded.
The launch rewrite: `scripts/check-still-clip-encode.sh` → `CacheSweep.swift` (a scratch folder, never the app's cache: old stills
in ffmpeg's three chunk layouts become one frame and decode the same for ffmpeg and AVFoundation; a new still, other names, a
matte, a subfolder, a link to a file outside, differing frames and a cut-off file stay byte for byte; a second sweep does
nothing); wiring in `checks/project-file-wiring.sh` (called at launch, only the still cache folder, on a queue, no deletion).

人工回归（发版前实机）：

- [ ] 网页动效渲的带透明视频（预乘、直通各一份）放 V2 压在真实画面上：预览里光、羽化、闪白和成片一样（不发白、不发灰），透明处露出下面。
- [ ] 同一段放 V1、下面什么都没有：真播放器窗口里透明处是黑的，不是暗绿。
- [ ] A straight-alpha clip placed for the first time (2026-11-17): it shows in the preview at once, glow edges a little bright;
      stopped, within the time the copy takes (a few seconds for 10 s of 1080p) the edges turn right without any click; while
      playing the swap waits for the pause; other edits never wait. Clear `~/Library/Caches/SrtFlow/AlphaSources/` and play: same.
- [ ] Drop a 96-frame transparent PNG sequence (1080p) on V2: the placeholders appear at once, all frames show within seconds,
      `~/Library/Caches/SrtFlow/StillClips/` grows by about one frame per image (under 1 MB each, not 100 MB); export matches.
- [ ] A cache with transparent stills from before 2026-11-17 (100 MB-plus `-alpha-v1.mov` files) and a project using them open
      at launch: the files shrink to about one frame within a minute or so, Console (category `still-cache`) says how much was
      freed, and the project still previews, plays and exports those stills unchanged.

## 4b. 分辨率政策只有一个判据

`StillImageClipFactory.needsNativeResolution(for:)` 是**两条政策之间唯一的判据**，
所有地方（生成、查缓存、重转、落地过滤）都必须用它。它成立的原因是对「源尺寸」
和「产物尺寸」给出同一个答案，于是政策能从工程文件里存着的 `info.displaySize`
唯一反推出来 —— 缓存被系统清掉后要按原政策重转，除此之外没有别的线索。

- 超过上限 → 走原生 → 产物尺寸 = 源尺寸，仍超过上限 ✓
- 不超过上限 → 走照片政策，而 `force_original_aspect_ratio=decrease` 只缩不放，
  产物 = 源，仍不超过上限 ✓

尺寸没过线时两条政策产出完全一样，那就统一走照片政策 —— 免得同一张图在两个
缓存文件之间来回横跳。

**查缓存必须显式带政策**（`cachedStillVideo(for:nativeResolution:)`）。曾经是
「两条都查、原生优先」，同一张 PNG 既被当定格素材又被用户当普通图片拖进来时会
串线：两个缓存都在就都拿原生，只剩照片缓存就把定格段悄悄降成 1080p。
同理，重转任务按 **(图, 政策)** 分组，落地时**只更新同政策的段**
（`regenerateStills`），否则后跑完的那项会把两边都改成自己的产物。

## 5. 抽帧的两条纪律

原生请求只由 `NativeSourceFrameSampler.requestedTime` 量化为最近的 1/600 秒刻度，
半刻度向远离零方向取整；有限负值仍归零，非有限值或 Int64 溢出返回无效时间。
这只决定实际传给 AVFoundation 的请求，返回的 actualTime、零容差退路与源窗判据保持独立；
不能用请求推算实际帧，也不能为补偿浮点误差放宽漂移或半开窗。

- **前后容差都必须是 `.zero`**。给了容差 AVFoundation 可以在窗口内自由取
  （通常就近拿关键帧），定出来的画面和眼睛看到的对不上。零容差失败才退回
  半帧容差，且半帧要用 **source 空间**的（`KeyframeTrack.sourceTolerance`，
  源时间比时间线时间快 `speed` 倍，这个空间陷阱见 `VideoEditAnimation.swift`）。
- **叠化区里禁用定格**（`TimelineState.isInsideMainTransition`）。转场叠化区
  显示的是两段合成出来的画面，从单个源素材抽帧必然对不上。

## 6. 有关键帧动画的段要把动画烘成静态值

定格段只有一帧，直接抄 `animation` 会让它在那 2 秒里继续飘、接缝处跳一下。
`EditClip.makeFreezeClip` 用 `animatedPlacement` / `animatedRotation` /
`animatedOpacity` 取那一刻的值写进静态字段，`animation` 置 nil。

其余静态变换（placement / crop / rotation / flip / opacity / overlay*）一律照抄
—— PNG 是**未裁剪的原始帧**，继承 crop 之后画面才对得上。

**The hold's edges** (2026-12-18, B138 and Codex CXRCPT2 C; `insertFreeze`): each end of the clip keeps what happens at it,
the hold in between has hard edges. The hold takes the entrance and fade-in only as the clip's new head (a freeze at the
first frame; the clip after it then has none), and the exit and fade-out only when nothing of the clip follows (the
remainder was a dropped sliver). Before, the hold copied both from the clip, so the exit played twice and a freeze at the
start faded in twice. `scripts/check-freeze-frame.sh` checks the three cases.

## 7. 纯值变换要留在 `VideoEditTimelineEdits.swift`

`split` / `insertFreeze` / `isInsideMainTransition` / `makeFreezeClip` 都不碰
AVFoundation、ffmpeg、磁盘、UI。这不是洁癖：`scripts/check-freeze-frame.sh`
是**直接挑源文件编**的（SwiftPM 不允许两个 target 共用源文件），一旦把它们挪回
`VideoEditProject.swift`，就会拖进 AppKit/SwiftUI/AVFoundation 整个 App，
自检立刻编不过。

## 7a. 待办：切工程的取消停不掉抽帧/ffmpeg

`invalidateDocumentGeneration()` 会 `cancel()` 掉任务，但**取消传不进去**：

- 抽帧的 catch 会把「取消」也当成零容差失败，接着用半帧容差**再取一次**
  （`VideoEditFreezeFrame.extractFrame`）；
- 静帧转码的 `Process` 没挂 cancellation handler
  （`StillImageClipFactory.run`），会一路跑完。

代数守卫保证了旧任务不会污染新工程，PNG 最终也会被清理，所以**不是数据正确性
问题**。症状是：旧任务跑完之前，新工程的定格按钮和「导入中」转圈还卡着，
缓存里还会多一个没人引用的 mp4。

现在转码不到 1 秒，先不做。真要修：`extractFrame` 的 catch 里先
`try Task.checkCancellation()`，`run` 改成 `withTaskCancellationHandler`
+ `process.terminate()`。

- **牵扯转场的主轨段定格按钮是灰的**（理由见 §4a）。想定格就先把那条转场去掉。
- 升级到带 `-framerate` 修复的版本后，缓存目录里旧的 `-v2.mp4` 会变成孤儿
  （照片政策已升到 `-v3`）。不主动清：那是 `~/Library/Caches`，系统会回收。
- 工程另存到别的文件夹后，老的定格 PNG 不跟着搬；文件还在原处就能正常打开，
  被挪走才触发现有的重链接提示。
- 未保存工程时 PNG 落 Downloads，之后保存工程也不会把它搬过去。
- 定格段最长 60 秒（`StillImageClipFactory.stillDuration`）。
- **HDR 素材的定格帧是 SDR**：整条静帧管线就是 SDR（yuv420p、无 HDR 元数据），
  `dynamicRangePolicy = .forceSDR` 只是把这件事写死成可预期的那一种。

## AI 的定格（freeze_frame）

AI 接口的 `freeze_frame` 和工具栏 / ⇧⌘F **走同一个 `runFreeze`**：准入（`isFreezeEligible`）、零容差抽帧、PNG 放在工程旁边、
转码之后的 CAS 核对、一次性提交，一样都不另写。入口 `VideoEditProject.freezeFrame(clipID:at:duration:commit:)` 只多两样：

- **时长由调用方给**（手动定格固定 `FreezeFrame.defaultDuration`，AI 可以 0.2…60 秒），交给 `makeFreezeClip(duration:)`；
- **提交那一下经 `commit` 走**：手动传默认的「直接提交」，AI 传 `AIUndoGrouping.step` —— 一个工具 = 一步撤销，而包进撤销组的
  那一段不许有 await，只能包最后那次同步的 `perform`（docs/architecture/ai-control-mcp.md 第四节第 1、22 条）。

`runFreeze` 同时把结果交回（`FreezeOutcome`：插进去的定格段 / 失败原因），失败时照旧亮提示。`check-mcp.sh` 钉着 AI 那边的包法。

