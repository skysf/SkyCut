# 联动：压在主轨块上的东西跟着它的画面走

> 2026-10-02 起。用户要「和剪映一样：打开之后，只要和主轨上的块在一个范围内的，任何东西都链接在一起，删除一起删、移动一起移」，
> 细节由我按用户体验拍（[方案](../plans/2026-10-02-timeline-linkage.md) 记着每条怎么定的、为什么）。本文是长期约束：
> 规矩、落在哪、守卫、人工回归。代码：`Sources/SrtFlow/VideoEditTimelineLinkage.swift`（规则）、
> `VideoEditTimelineCueFollow.swift`（字幕句两头各自换算，规矩 12）、`VideoEditTimelineCaptionSource.swift`（规矩 11）、
> `VideoEditTimelineLinkageLanding.swift`（撞上了往哪让）、`VideoEditProject.perform` / `liveApply`（钩子）、
> `VideoEditProject+Selection.swift`（拖动计划要的名单）。
> Since 2026-12-19 also rule 14, what is tied to a code shot's moment: `TimelineMomentFollow.swift` (ties on the timeline, the
> bookkeeping, rule 14's moves), `MomentTies` / `MomentTie` in SrtFlowCore (the rules on plain values, the stored tie) and
> `TimelineSettlement.swift` (`settle` / `settleLive`: the order). The whole contract: [code shots](code-shots.md) section 3.
> 相关：[拖动手势](timeline-drag-gestures.md)、[剪辑页上记住的开关](editor-remembered-toggles.md)、[AI 接口（MCP）](ai-control-mcp.md)。

## 一、一句话

**「联动」开关（工具栏那个链子，`EditorToggles.linkage`，默认开）开着时：时间线上任何不在主轨上的东西，跟着它底下压着的主轨
画面走 —— 画面挪到哪它挪到哪，画面被删了它也删。** 显式的链接组（视频 + 分离出来的音频、录屏画面 + 麦克风，`linkGroup`）照旧，
而且更强（拉开了也跟）。单向：主轨带别的，别的不带主轨。

**When the AI pushes or pulls V1 from a point on** (`delete_items` / `edit_clip` ripple, `add_clips` insert, `cut_to_beat`:
`AITimelineEdits.shiftMain`), a link group comes along only when none of its V1 pictures stays behind (`RippleLinkPartners`,
2026-11-17). A V1 clip before the ripple point never moves, and a sound shared with it stays with it — a group can hold two V1 pictures
(a split made with the switch off keeps picture–sound–picture as one chain; a freeze tail saved before that day, which opening the
project now takes out of the group: `LinkGroupRepair`), and dragging the
whole group put the earlier picture on top of its neighbour ([case](../bugfixes/2026-11-17-freeze-tail-ripple-drags-its-clip.md)).
A clip the ripple (or cut_to_beat's partner fitting) pushes before 0:00 loses its head the way rule 13 does (`moveForLinkage`),
never clamped at 0, which made a J cut's sound late by its lead-in ([case](../bugfixes/2026-11-17-ai-ripple-clamps-j-cut-lead-at-zero.md)).

## 二、规矩（`TimelineLinkage`）

| # | 规矩 | 代码 |
| --- | --- | --- |
| 1 | **跟着画面走，不跟块的 id。** 每样东西看自己底下压着主轨的哪些画面（哪个素材的第几秒）；一次改动之后那些画面挪到哪，它就挪到哪。分割、`cut_speech`、定格插入切出来的新 id 照样认（同一个素材、接着的源时间）；**同 id 的段永远优先**（粘贴 / 复制出来的同素材新段不算画面挪过去了；重链接换了路径也不算）。**同 id 的段换了素材**（upscale 换源、`edit_clip` 换文件：只换读哪个文件、从它的第几秒读，时间线上的位置和长度不动）按「这段现在摆的地方，画面就是改之前这段的画面」记账 —— 新文件的 0 秒不是原片的 0 秒，按新入点对账会把压在上面的东西挪一个余料的长度（2026-10-15，[案例](../bugfixes/2026-10-15-linkage-follows-source-shift-after-swap.md)） | `Ledger`：改之前每段主轨的「时间线 ↔ 源时间」账，改之后按同 id、再按新出来的同素材段找画面去了哪；同 id 换了素材的经 `Piece.rebased(onto:)` 按改之前的素材和入点记（规矩 11 的 `CaptionSourceFollow` 同样） |
| 2 | **完全落在一段主轨块里的**：删它就删、挪它就挪。挪多少按它底下**最早还在**的那一截画面算，和那截画面的相对位置不变（字幕句另见 12） | `Ledger.outcome`：`inside` |
| 3 | **跨两段的**（配乐铺整片、一行文字跨过接缝）：底下的画面**全部**挪同一个量才跟，否则不动；画面**全没了**才删（字幕句另见 12） | `Ledger.outcome`：非 `inside` 时所有幸存画面的位移一致才 `.move` |
| 4 | **真删才连带删。** ⌫、AI 的 `delete_items` / `cut_speech` 传 `deletesContent: true`；裁切、变速、定格、拖动、AI 的 edit_clip 让画面没了的，东西**留在原地不动**（裁切是边拖边看的探索动作，留在原地一眼能看见、按 ⌫ 就删）—— **字幕句除外**（规矩 12，2026-10-15 用户拍板：说的话被裁掉的字幕跟着没了；拖把手时每拍从快照重放，拖回来它就回来） | `perform(deletesContent:)`；`liveApply` 永远 false |
| 5 | **这次操作自己碰过的东西不再碰**（值和改之前不一样就算碰过）：拖动的成员已经按实际落点平过了、链接组的伙伴已经一起裁了，别再按联动挪一次 | `follow` 只看 `before == after` 的那些 |
| 6 | **撞上了让开**，让的永远是这次挪过的那个：上层轨的段往上抬一轨、音频轨的段另找一条，都放不下新开一条（同拖文件 / 粘贴的梯子；隐藏的轨不上梯子）；文字往上找空行、滤镜往上找空层；字幕句和形状允许重叠 | `TimelineLinkageLanding.settle` |
| 7 | **一处收口。** 规则只在 `TimelineLinkage.follow`，钩在 `perform` / `liveApply` 收尾（磁吸合拢之后、补色之前）：删、拖、裁、变速、加转场、定格、粘贴插进主轨、拖文件插进主轨、AI 的 ripple、磁吸拨开合拢，全都自动对；不存任何状态、不抬工程格式。**Amended 2026-12-19 (code shots):** both hooks now go through `TimelineSettlement` (`settle` for `perform`, `settleLive` for `liveApply`), in one order: the magnet, then the ties' bookkeeping (`TimelineMomentFollow.keepUp`, outside the switch: a split re-points ties and narration lines, a remap drops a tie), then `TimelineLinkage.follow`. Rule 14 runs only inside `follow` (and `followMoments`, rule 14 alone for sync_voiceover's plan). Rules 1–13 still store nothing; rule 14's ties are stored on the items (format 43) | 守卫 `checks/timeline-drag-wiring/linkage.sh`（since 2026-12-19 also `settle`'s and `settleLive`'s order and rule 14's one caller） |
| 8 | **拖动中**：被拖的主轨块压着的东西是这一轮拖动的成员（`TimelineLinkage.attachments`：底下压着的主轨块全在要动的名单里才算），实时跟着画、**没有障碍**（不许反过来挡住主轨块）、不当吸附参考点；磁吸下按宿主实际落到哪再平一次（`ClipDragPlan.Member.host` → `realignCompanions`）。别的主轨块合拢是松手时的事，它们压着的东西也松手时跟。A subtitle sitting on the sound off V1 it was made from (rule 11) is a member exactly when that sound is, with the sound's host (UI-3, 2026-11-18) | `VideoEditProject.linkedAttachments` / `ClipDragPlan.adding(attachments:)` |
| 9 | **哪些算「任何东西」**：上层视频轨、音频轨（含分离出来的音频）、文字、形状（含盖一块）、滤镜段、字幕句（原文 / 译文两条轨各按自己的时间判）。标尺标记不算（它钉在时间线的绝对时刻）；段上的标记、转场、关键帧本来就长在段上 | `follow` 里五类各扫一遍 |
| 10 | **开关关着**：以上一样都不发生，只有显式的链接组（老行为）。**Amended 2026-12-19:** nothing follows a moment either (rule 14), but the ties' bookkeeping still runs (a split still re-points them, a hand move off the moment still unties). Turning the switch on again moves nothing back: an item left off its moment stays off, reported by the edit receipt, until it is tied again | `perform` / `liveApply` / `linkedAttachments` 都先看 `linkageEnabled`；`TimelineSettlement` runs `keepUp` before that test |
| 11 | **生成的字幕句跟着它的那段声音走**（2026-10-14）：原文字幕记着是从哪一段生成的（`CueMeta.provenance.clipID`，转写和配音都记），那段**不在主轨上**（配音、音频轨上的采访、上层轨）时，段挪了 / 裁了头 / 变了速，字幕按它在素材里的那一刻跟着挪（裁头时那一刻没动就不挪）；段被真删字幕一起删（规矩 4）。来源在主轨上的照旧只跟画面（规矩 1），两条不叠；这次碰过的不碰（规矩 5）。这是联动里唯一按 id 认的一条：字幕本来就是那段声音说出来的（[案例](../bugfixes/2026-10-14-voiceover-subtitles-stay-behind.md)）。**Which subtitles are rule 11's is one map, `CaptionSourceFollow.voices`** (2026-11-18): originals whose source clip is off V1, plus translations sitting on the clip all their originals came from (they show the same words). The ones sitting on their clip are left alone by rule 12 and a V1 drag (rule 8): until then rule 12 ran first on every subtitle above V1, so a new source range on a screen recording shortened or deleted its narration's subtitles ([case](../bugfixes/2026-11-18-narration-subtitles-follow-screen-recording-trim.md)). One away from the clip it names keeps following the picture. The pieces an edit cut from that clip count after the same-id clip, by explicit lineage (`TimelineLineage`, `EditClip.cutFrom` set by the split): a split keeps every subtitle where it is, a head cut keeps the lines on the rest though the original id is gone, and another playback of the same recording never takes them ([B138](../bugfixes/2026-12-17-split-moves-fades-and-drops-subtitles.md)). **Since 2026-12-19 a split re-points the lines**: an original line made from a clip that was split names the piece its words are in (`TimelineMomentFollow.keepUp`, whatever the switch), so a split narration's right-half lines keep their owner through later edits; until then they kept naming the left half. The lines of a narration tied to a code shot's moment are the narration's: rule 14 moves the narration, then this rule moves them | `CaptionSourceFollow`，`follow` 收尾时调（主轨画面没变也调）；re-pointing in `TimelineMomentFollow.repointLines` |
| 12 | **字幕句不整句平移，两头各自跟着画面换算**（2026-10-15）：一句字幕（原文、译文两条轨，made from V1's own sound or with no recorded source; rule 11's subtitles follow their sound the same way. **Over a silent picture** — every V1 clip under it known to have no sound of its own, such as a screen recording without audio or a still — a subtitle cannot be that picture's speech and follows the picture like the rest instead, rules 2–4: moved whole, left in place when a trim takes its picture away, deleted only by a real delete (Master's decision on UI-3, 2026-11-19; a clip not probed yet counts as having sound, `LinkageCueFollow.overSilentPicture`)）底下的画面只是被剪掉 / 裁掉了一部分、或者变了速（剩下的几截前后顺序不变、中间没插进别的）时，开头和结尾**分别**换算 —— 中间剪掉一截就缩短，开头 / 结尾被剪就收到剩下的那截，变速跟着伸缩，逐词高亮的词时间一起换算。**说话的那几秒剩不到一半就删**：真删删，裁切 / 变速 / 滑动让它不在画面里了也删（2026-10-15 用户拍板，[案例](../bugfixes/2026-10-15-linkage-deletes-subtitles-whose-speech-was-trimmed.md)：以前照规矩 4 留在原地，和前移过来的下一句叠在画面上）；只有底下的段整个没了、又不是真删（少见）才留在原地、报给 AI。「说话的那几秒」有逐词时间按词、译文按它翻自的那句原文、都没有才按显示时间（显示时间里有说完多停的半秒，删停顿剪掉的正是它）。**A translation goes by all the originals it was translated from**: a merged translation (`mergeCues`) says every one of their lines, so its speech is all of them together (each one's words, or its display time when it has none; only when none has word timing, the translation's own display time) and trimming the head or the tail of the same speech gives the same answer. Never only the first original: that deleted a merged translation whose later, longer line was kept ([case](../bugfixes/2026-11-19-merged-translation-follows-first-source-only.md)).换了位置、中间插进了别的，照规矩 2 / 3 整句挪。账也细了一步：同 id 的段没盖住的那部分，再找这次新出来的同素材段（跨过 cut_speech 剪掉那截的字幕，后半在新 id 的碎片上）（[案例](../bugfixes/2026-10-15-linkage-moves-subtitles-as-a-block.md)） | `LinkageCueFollow`（`VideoEditTimelineCueFollow.swift`），`followMain` 和 `CaptionSourceFollow` 都用它；写进轨道走 `SubtitleTrackEditing.setTimings` |
| 13 | **一段画面自己分出去的声音跟着那段画面走**（2026-11-16）：音频轨上一段声音是某段画面自己分出去的（同一个链接组、同一个文件、「源 ↔ 时间线」换算对得上 —— 分离音频、`add_clips sound=separate`、`set_transition` 的 sound 分出来的都是），按**那段画面**的换算挪了多少挪，不看它底下压着哪几段（J / L 切的声音伸在隔壁镜头底下，按规矩 3 会在磁吸重排后留在原地、错开一整段）；画面被真删就删、不是真删就留着；画面变速、换文件、或换算对不上（被单独挪过）照规矩 2、3。挪到时间线开头之前的段裁掉伸出去的那截头（入点跟着挪），不整段夹在 0（[案例](../bugfixes/2026-11-16-separated-sound-left-behind-on-magnet-repack.md)）。The AI's V1 ripple trims the same way, and the AI is told which clips lost how much (2026-11-17) | `LinkagePartnerSound`，`followMain` 里先问它；`EditClip.moveForLinkage`; `LinkageHeadTrims` → `Report.trimmedHeads` |
| 14 | **A tied item follows its moment** (2026-12-19, code shots; [code shots](code-shots.md) section 3). The AI ties an item to a moment a code shot's page names (`add_clips` `follow`, `set_motion` `ties`): a clip off V1 in no link group, a text or shape outside a preset group, a filter, a typed or imported original line (never a V1 clip, a linked clip, a code shot, a line made from a sound or a translation). Such an item is its moment's, and so is a translation whose originals are all tied: rules 1–13 and a V1 drag leave them alone. Each tied item this change didn't touch (rule 5) moves by its moment's shift (the moment's timeline time after the change minus before: a re-render that moves the moment, moving, trimming, speeding up or rippling the shot), keeping its offset; a split moves nothing (the new piece shows the moment where its origin did). A move that would put the item (or a tied line's translation) before 0:00, or a tied voice over another heard voice on any track once every move is made, isn't made: the item stays, whole, and the AI is told why; the voices are checked again until no more of them stays. A heard voice is one by its saved role; without a role, the source of original lines or narration SkyCut made (its own voice-over folders). One landing pass (rule 6) for V1's moves and the moments'. A tied line moves whole with the translations made from it and from other tied lines that move by the same shift (a translation with a tied line among those it was made from is never deleted or shortened while that line stays); a tied narration's lines then follow it by rule 11. The ties' bookkeeping runs on every change, outside the switch (rule 7): a split re-points a tie to the piece that shows its moment, and a tie goes when its item is moved off its moment by hand, its media is swapped, its anchor leaves it, or its shot or moment is gone (an ordinary file that replaced the shot included) | `TimelineMomentFollow.move`, called only from `TimelineLinkage.follow` / `followMoments`; the plan on plain values `MomentTies.plan` (SrtFlowCore); ownership `TimelineMomentFollow.owned`; bookkeeping `TimelineMomentFollow.keepUp` in `TimelineSettlement` |

### 几个具体场景（也是自检的用例）

| 场景 | 结果 |
| --- | --- |
| 磁吸开，删主轨第 2 段，它上面有两句字幕、一段音效 | 两句字幕和音效一起删；第 3 段起的主轨块前移，它们上面的字幕 / 文字 / 音效跟着前移同样多 |
| 一句字幕跨过第 1、2 段的接缝，删第 1 段 | 说的话大半在第 2 段上：收到第 2 段上那一截（跟着前移，从 0 起）；大半在第 1 段上：跟着删（规矩 12） |
| 配乐从 0 铺到尾，删中间一段 / 把第 1 段拖到最后 | 配乐不动、不删 |
| 配乐从 0 铺到尾，删第 1 段 | 后面全部前移同样多 → 配乐跟着（夹在 0），不删 |
| 磁吸开，拖第 3 段到第 1 段前面 | 第 3 段上的字幕实时跟着去前面；第 1、2 段后移，它们上面的东西松手时跟着后移 |
| `cut_speech` 剪掉一段里的三处停顿 | 停顿上的东西删掉，停顿之后的字幕 / 文字跟着画面前移；一句字幕的尾巴压在停顿上的，跟着剪短（不和下一句叠） |
| `cut_speech` 只留几句（30 秒版） | 剪掉的句子删掉（字幕的尾巴蹭进保留段几帧也删：说的话一个字都没留）；保留的句子收到各自那截上，开头不早于那截 |
| 磁吸开，裁掉第 1 段的头 2 秒 | 第 1 段里的字幕跟着画面前移 2 秒；跨在裁切点上的那句收到段的开头；被裁掉那 2 秒上的字幕（和说的话大半被裁掉的）跟着没了，AI 的结果里报 `deleted_subtitles`；文字 / 音效照旧留在原地 |
| AI 对全片一段 `edit_clip source_in=1.0 ripple=true`（用户在 L30 上撞到的） | 第一句说的话剩不到一半：删；下一句前移 1 秒，不和它叠。source_in=0.5 时第一句还剩大半：收短到 [0,1.277)、其余前移 0.5 |
| 变速 2 倍 | 段里的东西各自跟着自己那一帧到一半处（时长不变；字幕的时长也减半） |
| 定格插入 | 定格点之后的字幕 / 文字跟着后移一个定格时长（联动关着时照旧「定格只动它所在的那一条轨」） |
| 分割一段、改转场类型、改音量 | 画面没挪，什么都不动 |
| 主轨块拖去上层轨 | 它还在（同 id），压在它上面的东西按它的新位置跟；它原来的邻居合拢，邻居上的东西跟着 |
| upscale 换源（点「替换」）、`edit_clip` 换文件 | 什么都不动、不删：压在这段上的字幕（开头、结尾、词的时间）、文字、音效、形状、滤镜、B-roll 原地；换文件的同时挪了段，它们跟着段挪、相对位置不变；配音段换了声音文件，它的字幕不动 |
| 磁吸开，B 的声音先进半秒（J 切，伸在 A 底下），把 A 拖到最后 / 裁短 A 的尾巴 / 删掉 A（A 是第一个镜头） | B 的声音跟着 B 挪、和画面对得上；删掉第一个镜头时伸到 0 之前的那半秒头裁掉（规矩 13） |
| Magnet off, B's sound leads by half a second; the AI ripple-deletes A, the first clip (`delete_items ripple=true`), or shortens it with `edit_clip ripple=true` | B's sound loses the half second that would be before 0:00 and stays in sync with B; the reply lists it in `linkage.trimmed_heads` |
| A screen recording on V1, narration on A1 across the next cut with its subtitles (and their translations); give the recording a new source range or end it earlier (`edit_clip source_in` / `source_out`, or the trim handles) | The narration does not move (it spans two shots that moved differently), so its subtitles stay on its words: not moved, shortened or deleted. Typed subtitles above a silent recording follow it like text: left in place when the new range drops their picture, moved whole on a ripple (above a recording with sound, rule 12 cuts or deletes them). When both shots ripple by the same amount the narration moves and its subtitles move with it |
| Rule 14 (2026-12-19, group 1n): a code shot on V2 with a moment `land`; a whoosh and a title tied to it, an untied effect nearby; the shot re-rendered so that `land` comes 0.5 s later | The whoosh and the title move 0.5 s later, keeping their offsets; the untied effect stays; the report lists the two in `followed` |
| The same shot moved 1 s later, sped up twice, or 0.5 s trimmed off its head | The tied items follow the moment's new time (+1 s, −0.5 s, −0.5 s) |
| The shot split exactly at `land`; or split before it | The tie names the right piece (half-open), or the piece that shows the moment; nothing moves and nothing is reported. Moving that piece later moves the whoosh with it |
| Linkage off, the shot moved or split | Nothing follows and the tie stays; a split still re-points it. Turned on again, nothing moves until the moment moves |
| `land` moves so far back that the tied whoosh would start before 0:00; a tied narration would land over another heard voice (another narration, one SkyCut made without a role or lines, or a presenter speaking on V1); a tied line whose translation starts earlier would push that before 0:00 | Each stays where it is, whole (nothing trimmed), the line with its translation: `not_followed` with `before_start` / `voice_over_voice` |
| The tied whoosh moved off its moment by hand; its volume changed; moved together with its shot; its shot deleted, or replaced by an ordinary file | Untied; still tied; still tied and moved once; untied |
| Magnet on, a V1 ripple deletes 2 s under the shot; or a ripple under a tied whoosh whose shot is elsewhere | The shot moves with V1 (rule 2), the tied whoosh with its moment (rule 14), an untied title with V1; the whoosh over the other ripple stays (its moment didn't move) |
| A V1 drag of the clips under a tied item | The drag doesn't carry it (rule 8) |
| A code shot on V1; the magnet closes a 4 s gap before it | The shot moves 4 s earlier, its tied whoosh with its moment |
| A tied picture dragged onto V1; a new clip arriving in a link group | Untied: V1 clips and linked clips can't follow a moment |
| A typed line tied to `land`, with its translation; two lines tied to it with one translation made from both; a narration split, its subtitles made from it | The lines and their translations move whole with the moment; the narration's right-half lines now name the right piece (rule 11 keeps their owner) |
| A tied clip split at its anchor; split after it | The right piece takes the one tie; the left piece keeps it |
| 2,000 items, 500 of them tied, 200 shots, every moment moved; 120 drag steps over 400 generated lines with nothing cut or tied | Planned and landed within 1 s (the median of three); the steps within 0.75 s (the checks' bounds, in an unoptimised build) |

## 三、给 AI 的那一面

**Completion order (2026-11-18):** `perform` settles the main magnet, follows linkage, then runs `CanvasReframe.keepShapes`,
before assigning track colors. Linkage compares whole values to detect objects the user already edited (rule 5); canvas
reframing is internal geometry maintenance and must not mark untouched attachments as edited. Following first changes timing
without changing the framing fields used by `CanvasReframe` / `OverlayReframe`, so both contracts hold. In auto canvas, deleting
the first landscape clip and rippling a portrait clip must move its text, shapes and framed V2, delete the removed host's title,
and return the matching linkage counts in one undo step ([case](../bugfixes/2026-11-18-auto-canvas-suppresses-linkage.md)).
`scripts/check-parameter-limits.sh` runs this through the real `perform`, with magnet and linkage on/off plus undo/redo;
`checks/MCP/canvas-wiring.sh` pins the production order.

- `get_timeline` 的结果带 `linkage: true/false`；`delete_items` / `cut_speech` / `edit_clip` / `cut_to_beat` 的结果里带
  `linkage: {moved, deleted, note}`（什么都没动就不带，`AILinkageReport`）；字幕收短了的列在 `shortened_subtitles`（字里可能还留着剪掉的词，
  叫 AI 用 get_subtitles 看）、说的话被删掉 / 裁掉跟着没了的报几句（`deleted_subtitles`：只报一个 deleted，AI 会以为删了段）、
  底下的段整个没了又不是真删所以留在原地的列在 `left_subtitles`（少见；叫 AI 用 delete_items 删）—— 只有留在原地的也报。
- Translations kept whole because a line they translate is tied to a code shot's moment (rule 14) are listed in `kept_translations`, also
  when nothing else is reported, and never in `left_subtitles`, whose note tells the AI to delete what no longer belongs.
- Clips moved before 0:00 with their picture (by rule 13 or the AI's V1 ripple) lost their head to stay in sync: `trimmed_heads`
  lists each with the seconds it lost (`LinkageHeadTrims`, computed in `follow` whenever V1 moved), so the AI knows a J cut's
  lead-in got shorter. Only when linkage is on (cut_to_beat and cut_speech move partners with the switch off too, unreported).
- Rule 14 (2026-12-19): `followed` lists the tied items that moved with their moment and `not_followed` the ones whose moment
  moved but which stayed, each with `why` (`before_start`, `voice_over_voice`, `moment_unknown`), read from the final placement
  (`AILinkageReport`). `moved` counts rule 14's moves too; the note that items followed V1 appears only when rules 1–13 moved
  something. sync_voiceover reports the same under its own `linkage`. Ties are made with add_clips `follow` and set_motion `ties`
  ([AI interface (MCP)](ai-control-mcp.md) item 72); get_timeline marks a tied clip with `follows`.
- 工具说明：`delete_items`、`freeze_frame`（`MCPTimelineTools.swift`）、`cut_speech`（`MCPSmartEditTools.swift`）写明开关开着时别的轨跟着动；
  `cut_speech` 的 `next_step` 按开关分两种说法（关着才提醒重新生成字幕）。
- AI 的工具按用户的开关走，和手动一个口径；`cut_speech` 剪掉的那几块永远是真删（`deletesContent: true`），它本来就不管开关带着链接的声音剪。

## 四、已知不足

- 跨段的东西只按「全部画面挪同一个量」判：一句字幕跨过接缝、前一段被拖去别处时，它留在原地（没有正确答案）。画面自己分出去的声音除外（规矩 13）。
- 裁切 / 变速让画面没了的文字、形状、音效留在原地（规矩 4），一眼看得见但要自己删（字幕句 2026-10-15 起跟着没了，规矩 12；over a silent picture they stay like text since 2026-11-19）。
- 变速只挪起点、不缩时长：段里 2 秒的文字、音效在 2 倍速下还是 2 秒（字幕句 2026-10-15 起两头换算、时长跟着变，规矩 12）。
- 字幕剪掉一截之后字没变：收短的那句里可能还留着被剪掉的词（AI 的结果里列出来）；没有逐词时间、也没有来源的字幕（导入的、手打的）
  只能按显示时间判剩多少，删停顿时短句可能被误删。
- 拖动中只有被拖那块压着的东西实时跟；邻居合拢带动的要松手才跟（和主轨块自己的表现一致）。
- 「联动设置」按类型勾选（剪映有）不做；要的时候再加。
- 规矩 11 按来源段的 id 认：配音段被分割之后，右半段那几句字幕记的还是左半段，挪右半段它们不跟（挪左半段才跟）。Removed 2026-12-19: a split now re-points those lines to the right piece (rule 11).
- Rule 14 (2026-12-19): speech-duck keys on music (`duck_others_db`, [volume curve](audio-volume-curve.md)) don't move when rule 14 moves a tied narration; the receipt shows the moved narration, and the AI sets the duck again. A tied item rule 14 couldn't move (before 0:00, voice over voice) stays off its moment until somebody moves it; the edit receipt reports it. A shot rendered before moments has unknown moments, its `hit` included, so nothing tied to it follows until it is rendered again. A translation made from several tied lines stays where it is when the change that moves their moment itself touches one of them (a touched line doesn't follow, rule 5).

## 五、守卫

- `scripts/check-timeline-snap.sh` 第 1f 组（`checks/TimelineSnap/Linkage.swift`）：上面那张表逐条 —— 删中间 / 删第一段 / 磁吸关着删、
  真删与否、主轨没挪什么都不碰、换位、操作自己动过的不再碰、主轨块拖去上层轨、分割不动、cut_speech 的切删（新 id 认得出、剪掉那一截上的删）、
  裁头（画面前移、被裁掉那一截上的字幕没了）、变速、定格、粘贴的同素材新段不算、撞上让开（段换轨、文字换行、滤镜换层、没撞不碰）、
  拖动计划的名单与成员（没有障碍、带宿主、不重复）。**反向验证**做过：拿掉「同 id 优先」、「跨段要一致」、「真删才删」、撞上让开，各红。
- 同一脚本第 1j 组（`checks/TimelineSnap/LinkagePartner.swift`，规矩 13）：重排、裁隔壁、删第一个镜头（裁头）、上层轨画面的 L 切声音都和自己的画面对得上；换算对不上的声音照老规矩（对照）。反向验证（2026-11-16）：撤掉规矩 13 和裁头，8 项红。
- `scripts/check-mcp.sh` → `checks/MCP/RippleHeadTrimChecks.swift`: the AI's ripple-delete and edit_clip ripple of the first clip and
  cut_to_beat trim a J cut's sound at 0:00 and keep it in sync; a lead that stays after 0:00 moves whole; the report and the reply's
  `trimmed_heads`. Reverse verification (2026-11-17): with the clamps put back 10 checks fail, without the report hook 3.
- 同一脚本第 1i 组（`checks/TimelineSnap/LinkageSwap.swift`）：同 id 换了素材什么都不挪 —— upscale 换源（偏移 4 秒）、换成另一个文件、换文件同时挪段
  （压在上面的东西正好跟着段挪）、配音段换声音文件（字幕不动、不报）。反向验证：拿掉 `Piece.rebased`，11 条红。
- 同一脚本第 1h 组（`checks/TimelineSnap/LinkageCues.swift`，规矩 12）：只留两句的 30 秒版（剪掉的删、保留的收到各自那截上、互不重叠）、
  删停顿（尾巴剪短不叠、译文按原文判、口头禅剪掉后词的时间跟着换）、改入点（跨裁切点的收到段开头、大半被裁的跟着没了并报几句、用户 L30 上
  source_in=1.0 / 0.5 的样子、段整个没了又不是真删的才留在原地并报出来）、变速时长跟着变、中间插进静帧照老规矩；第 1g 组加了配音字幕两头换算、
  裁掉大半的删。`scripts/check-mcp.sh` 的 `LinkageReportChecks`：结果里列出收短 / 留在原地的字幕、报跟着没了的几句。
  反向验证（2026-10-15）：让裁切不删（`gone` 只看 `deletesContent`），第 1h / 1g 组红。
- Group 1k of the same script (`checks/TimelineSnap/LinkageVoiceCues.swift`, rules 8 and 11 against 12): narration subtitles and
  a translation over a screen recording stay on the narration when the recording gets a new source range or ends earlier, move
  with it when both shots ripple or the narration is moved, go when it is deleted for real; typed subtitles keep following the
  picture; a V1 drag carries the narration's subtitles only together with the narration; a split narration's right-half subtitle
  survives deleting the left half; typed subtitles over a silent recording stay when a trim takes their picture away and move whole
  with it (over one with sound, or not probed, rule 12 still cuts or deletes them; 3 checks fail before 2026-11-19's change).
  Reverse verification (2026-11-18): without the wiring 10 checks fail; skipping every voiced
  subtitle in rule 12, sitting on its sound or not, fails the split case.
- Group 1l of the same script (`checks/TimelineSnap/LinkageMergedTranslation.swift`, rule 12 for merged translations): the
  review's case (lines over [1,2] and [3,7] on a narration, the translations merged by the production `mergeCues`, the first
  2.5 s trimmed: the merged translation stays from 2.5 s, the first original goes, the second stays), and two 2 s lines on a
  narration and on V1 trimmed at the head or the tail — 2.2 of 4 s left keeps it, 1.6 deletes it, whichever line was cut.
  Reverse verification (2026-11-19): reading only the first original → 5 red (the review's case; on both paths the head
  trim keeping 2.2 s deletes it and the tail trim keeping 1.6 s keeps it).
- `checks/timeline-drag-wiring/linkage.sh`（`checks/timeline-drag-wiring.sh` 第 12 节）：`perform` / `liveApply` 收尾调 `follow`、位置在 packMain
  之后、画面账只有一份、真删的三个入口传 `deletesContent: true` 且只有它们传、三个拖动计划带上压着的东西、`realignCompanions` 按宿主平、
  `get_timeline` 报开关、工具说明写了联动；第 12e 节：整份换回（AI 的「撤销这一轮」，`restoreTimeline`）不过磁吸、不过联动
  （[案例](../bugfixes/2026-10-02-undo-round-repacks-v1.md)）。
- 默认值：`checks/timeline-drag-wiring/toggles.sh` 第 11a 节、`scripts/check-timeline-zoom.sh` 第 4 节（`TogglesChecks.swift`）。
- Group 1n of `scripts/check-timeline-snap.sh` (`checks/TimelineSnap/LinkageMoments.swift`, rule 14, 2026-12-19): the rule 14 rows of the scenario table, on plain states in settle's order (the magnet, the bookkeeping outside the switch, linkage). Reverse verification: without rule 14, 11 checks red; without ownership, the drag exclusion, re-pointing ties and lines, the remap drop or the split rule, 8 red; each of the review's fixes (a presenter on V1 as a heard voice, a shot on V1 leading, a split before the moment reporting nothing, ties that can't stay, the drag path's cost) red without it. `checks/timeline-drag-wiring/linkage.sh` pins `settle`'s and `settleLive`'s order (the magnet, `keepUp`, then `follow`), that `TimelineMomentFollow.move` runs only in `TimelineLinkage`, and that rules 1–13 and the V1 drag skip owned items: red with the bookkeeping moved inside the switch. Through the real App: `scripts/check-motion-placement.sh` group `shots`; through sync_voiceover: `scripts/check-voiceover-sync.sh` ([code shots](code-shots.md) section 9).

## 六、人工回归（改这些代码后过一遍）

- 开关开着、磁吸开着：拖一段带字幕和音效的主轨块到别的位置 —— 字幕和音效实时跟着块走，松手后邻居合拢、邻居上的字幕跟着归位；⌘Z 一步全回。
- 删一段主轨：它上面的字幕 / 文字 / 音效没了，后面的全部前移、字幕仍贴着说的话；配乐不动。
- 裁一段主轨的头：拖把手时段里的字幕实时前移；被裁掉那一截上的字幕跟着没了（拖回来它就回来）；那一截上的文字 / 音效留在原地。
- `cut_speech` 剪停顿之后字幕仍贴着说的话（`get_job` / 结果里有 `linkage`），一句的尾巴被剪掉时不和下一句同时出现在画面上。
- `cut_speech keep` 只留几句：被剪掉的句子的字幕一行都不剩；保留的句子的字幕从它那截画面的第一帧起，不在前一截上提前出来。
- 改一段主轨的入点（AI 的 edit_clip ripple 或手拖把手）：跨在裁切点上的那句从段的开头起；被裁掉那截上的字幕没了、不和前移过来的下一句叠，AI 的结果里有 `deleted_subtitles`。
- 磁吸开着：一段的声音先进半秒（AI `set_transition sound=lead`），把前一个镜头拖到最后、或删掉它：这段的声音贴着自己的画面走，不留在原地。
- 开关关着：以上一样都不跟（只有分离出来的音频跟视频）。
- 磁吸关着、开关开着：删一段留着缝，只删它上面的东西，后面不动。
- 开关开着：给一段压着字幕和文字的主轨块做 upscale、点「替换」（或让 AI `edit_clip file=` 换成另一个文件）—— 字幕和文字原地不动；⌘Z 一步撤回。
- Narration with subtitles (`add_voiceover subtitles=true`) over a screen recording and the next shot: drag the recording's left
  handle, and let the AI give it a new `source_in` / `source_out` — the narration's subtitles stay on its words; dragging the
  recording block alone leaves them with the narration; ⌘Z returns everything in one step. A typed subtitle over a recording
  without audio stays when the new range drops its picture.
- Rule 14: a whoosh tied to a code shot's moment, the shot re-rendered so the moment moves, then the shot dragged and its V1
  rippled: the whoosh stays on the moment each time; ⌘Z takes each step back whole. With the switch off it stays where it was.
  The rest of code shots' manual list: [code shots](code-shots.md) section 10.
