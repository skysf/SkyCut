# 写代码的规范：模块化与单文件体积

> 2026-09-24 用户定的规范，原话：「代码要模块化，方便后期维护，一个代码文件里面不要太多行」。
> 适用于仓库里的全部代码：`Sources/` 下的 App 与核心库，`checks/`、`scripts/` 下的检查和
> 工具（Swift / shell / Python），测试也算。行数上限由 `checks/source-file-size.sh` 钉住；
> 其余几条守卫够不着，写的人和审的人按第五节的清单过一遍。
> Shell scripts: section 6 (since 2026-11-27). Lightweight first (AGENTS.md 工程原则 1), with the product decisions it
> already made: section 7 (moved here from AGENTS.md on 2026-12-17).

## 一、为什么

- **文件越大越没人敢动。** 时间线视图拆分前是一个 2101 行的文件，拆成一族文件
  （`VideoEditTimeline*.swift`，分工写在 `VideoEditTimelineView.swift` 顶部）之后才重新
  改得动。
- **改之前要先读完。** 每个代理、每次会话都得先把文件读进来：几百行能一次读完、看清全貌；
  两千行的文件只能读片段，改一处漏一处。
- **自检是按文件编的。** 每个检查脚本自己列一份 swiftc 源文件清单。一个文件混着模型和视图，
  只想测模型的检查也会被视图的依赖拖下水（[源文件清单守卫只盯着枢纽文件](../bugfixes/2026-09-21-source-list-guard-only-watched-the-hub.md)
  第三条教训）。模块切得干净，自检才编得动、测得准。

## 二、单文件行数（守卫钉着）

| 规矩 | 口径 |
| --- | --- |
| 目标 | **≤ 400 行**。超过就该想想哪一块职责能单独拿出去 |
| 上限 | **600 行**，超过就红 |
| 算哪些 | `.swift` / `.sh` / `.py`，含测试、检查脚本和还没提交的新文件 |
| 怎么数 | `wc -l`，空行和注释都算 |
| 老文件 | 2026-09-24 就已经超过 600 行的 26 个，登记在 `checks/source-file-size-baseline.txt`，**行数只许降不许涨** |

**超了就拆，不许删注释、把几行挤成一行来凑数。** 这个仓库的注释是约束的一部分（「为什么
只能这样做」），删掉它换来的行数是假的。

老文件的三条：

1. **往里加代码，就在同一次改动里从它身上拆出至少等量的行。** 新代码本来就该进新文件；
   非改老文件不可时，把它身上职责独立的一块顺手搬出去抵账。
2. **变短了就跑 `checks/source-file-size.sh --update` 把基线改小**，降到 600 以内那一行会被
   自动删掉。不改小的话天花板还在老位置，文件能悄悄长回去 —— 所以守卫对「变短了但基线没改」
   也判红（同 [预览性能 ratchet](preview-perf-ratchet.md) 的「进步必须登记」）。
3. **`--update` 只会改小或删行**：不会替新的超标文件登记，也不会替长了的文件抬线。老文件改名
   时手改基线里那一行的路径，审查时看得见。

顺手拆可以，**不要借题做一次性大重构**：拆出来的那块要职责独立、有自己的名字，一次改动
只搬它。

## 三、怎么拆：模块化的六条

1. **一个文件只管一件事。** 文件名说出这件事；文件开头一段注释写清它管什么、不管什么、
   和谁配合（参考 `VideoEditTimelineView.swift` 顶部的分工表）。新类型、新功能默认开新文件。
2. **优先抽出有名字的顶层类型，别给大对象继续加方法。** 纯值 `struct`、当命名空间用的
   `enum`、小的 `final class`：接口窄、依赖少。
   - `VideoEditProject`、`TimelineState`、`EditClip` 已经很大。新功能的规则写成独立类型
     （现成的例子：`AudioGain`、`FadeWindow`、`VolumeCurveLayout`、`CompositionAudioTracks`），
     大对象身上只留一两行转交。
   - **别开「只有 extension」的文件**：自检清单守卫认不出这种文件（没有类型名可匹配），
     漏编了要到 CI 才红（`checks/check-script-source-lists.sh` 开头）。要拆就连同一个顶层
     类型一起拆。视图拆块时，把那一块写成它自己的 `struct …: View`，body 第一行照样计数
     （写完跑 `checks/preview-perf-wiring.sh --fix`，见 [预览性能 ratchet](preview-perf-ratchet.md)）。
3. **纯计算和副作用分开。** 几何、时间换算、增益表、落点这类规则写成纯函数 / 纯值，自检能
   直接编、直接测；视图只做展示和回调（`onLive` / `onCommit`）；AVFoundation、ffmpeg、文件
   读写集中在少数几个适配层里。
4. **同一条规则只有一处实现。** 两条管线、两个入口用同一条规则时，都调同一个函数，不许各写
   一份（dB 换算只有 `AudioGain`，渐变夹紧只有 `FadeWindow.clamped`）。仓库里不少 bug
   案例都是「同一件事算了两份，后来分叉了」（比如
   [转场预览有、成片没有](../bugfixes/2026-09-20-transition-preview-export-divergence.md)）。
5. **复用优先，抽象克制。** 同一模式出现第二次才抽成共享组件；没有真实的第二个用例，不提前
   造泛型和框架（AGENTS.md 工程原则 2）。按仓库现有粒度抽，参考：`ResizableFrameBox`、
   `LenientCodableEnum`、`liveApply` / `perform`。
6. **函数也别太长。** 一个函数超过约 60 行，就按步骤拆成几个有名字的小函数；SwiftUI 的
   `body` 太长就拆子视图。

## 四、守卫

`checks/source-file-size.sh`（`scripts/check-all.sh` 里的扫描守卫）：

| 情况 | 结果 |
| --- | --- |
| 没登记的文件超过 600 行（含新文件） | 红：按职责拆 |
| 基线里的老文件长了 | 红：新代码进新文件，或同一次改动里拆出等量的行 |
| 老文件变短了、基线没改小 / 降到 600 以内还挂着 / 文件已经不在了 | 红：跑 `--update`（改名就手改路径） |
| 一个文件都没扫到 | 红：扫空 = 假绿 |

原来钉在 `checks/timeline-drag-wiring.sh` 第 0 节的「时间线这一族单文件 ≤ 800 行」并进了这条
守卫（全仓一个上限，不留两份账）；那一节现在只管「这一族的文件都在」。

**反向验证（2026-09-24）**：

1. 新建一个 601 行的未提交文件 → 红，点名这个文件；此时跑 `--update` → 拒绝，基线原样不动。
2. 给基线里的 `checks/timeline-drag-wiring.sh` 追加一行 → 红（「多了 1 行」）。
3. 删掉它一行、不改基线 → 红；跑 `--update` 后基线变成新行数、转绿。
4. 往基线里加一个只有 425 行的文件和一个不存在的文件 → 两条都红。

全部恢复后转绿。

## 五、审查清单（守卫够不着的）

- [ ] 新文件开头写了它管什么、不管什么？
- [ ] 新规则是独立的类型 / 纯函数，还是又堆进了大对象？
- [ ] 有没有同一条规则写了第二份？
- [ ] 超过 60 行的函数能不能按步骤拆？
- [ ] 往老的超标文件里加了东西的话，同一次改动里拆掉了等量的行吗？
- [ ] A new `NSViewRepresentable`: does its `dismantleNSView`, and whatever it calls, leave `@Published` and `@Observable` state
      alone? It runs inside SwiftUI's teardown ([timeline drag gestures §5c](timeline-drag-gestures.md)).
- [ ] 往「记一笔（`fail`）、最后一道总闸（`if FAILED … exit 1`）」的扫描守卫里加一节：加在总闸**前面**了吗？弄坏一处跑一遍，退出码真的不是 0 吗？
      （[案例](../bugfixes/2026-11-10-sky-studio-wiring-checks-after-exit.md)：总闸夹在中间时，后面三节的 ✗ 打出来、脚本照样绿。）

## 六、Shell scripts (2026-11-27)

The traps this repository's shell scripts fell into, each with its guard, are collected in
[build version and shell traps](../bugfixes/2026-08-06-build-version-and-shell-traps.md) (traps 1–9). Read it before
changing a shell script (AGENTS.md「验证纪律」). These rules hold for every script. `checks/shell-syntax.sh` pins the first
two everywhere; the next two are review items (`scripts/check-app-update.sh` pins them for the update feed writer); the
fifth is pinned by `checks/native-local-checks.sh`:

1. **Every shell script parses under `/bin/bash -n`**: macOS's bash 3.2, the shell `scripts/check-all.sh` and CI run
   scripts with. That includes the scripts no check runs: release tools, smokes, asset pipelines. The guard takes every
   `.sh` file and every file with a bash or sh shebang from `git ls-files`, so a new script is covered on the day it is
   added. bash 3.2 parses what is inside `$( … )` only when it runs, so `-n` can't see a syntax error in there; run each
   branch once with `/bin/bash` (not `./script`, which finds PATH's bash 5: trap 5).
2. **No apostrophe in the word of `${name:-…}`, `${name:=…}`, `${name:?…}` or `${name:+…}`**, with or without the colon,
   even inside double quotes: bash reads it as the start of a single-quoted string. Reword the message ("the URL of the
   test feed", not "the test feed's URL"). With one such apostrophe the script doesn't parse; with two, it parses and
   silently takes everything between them as one string, so rule 1 alone can't catch it and the guard looks for the
   apostrophe itself. One inside a nested `"…"` in the word, escaped (`\'`) or paired (`'…'`) in the same expansion is
   fine. Case: [the update feed writer never parsed](../bugfixes/2026-11-27-feed-writer-apostrophe-never-parsed.md).
3. **Ask whether a volume is mounted by device, not by path**: the mount point's `stat -f %d` against its parent's, or
   resolve the folder with `pwd -P` before comparing paths. TMPDIR is under `/var`, a link to `/private/var`, and `mount`
   prints resolved paths, so a match on the path as written never finds the mount. A cleanup built that way never detached
   (the same case, follow-up; `scripts/update-feed/mount.sh`, run by `scripts/check-app-update.sh`).
4. **A script that `cd`s before it uses its arguments makes them absolute first** (from `$PWD`), so relative paths mean the
   caller's folder.
5. **SwiftPM only through `scripts/swiftpm.sh`** (2026-12-10): source it after the `cd` to the repository root, then
   `swiftpm build|run|test …`, the `--show-bin-path` query included; where nothing can source it (a workflow step), write
   `--build-system native` out. Xcode 27's SwiftPM builds with swiftbuild into another `.build` layout that the checks can't
   use, and a build and its bin path must name the same folder. Build what you take from the bin path in the same run,
   before asking for it, and one `--target` or `--product` per call (SwiftPM keeps only the last one of a call and still
   succeeds). Why, and what to do when a toolchain drops `native`: the
   [build doc](../build/build-and-packaging.md) "SwiftPM's build system"; case:
   [Xcode 27.2's SwiftPM switched to swiftbuild](../bugfixes/2026-12-10-swiftpm-default-build-system.md).

## 七、Lightweight first (AGENTS.md 工程原则 1)

AGENTS.md keeps this principle in one line; the full rule and the product decisions already made under it are here
(moved as written on 2026-12-17):

**轻量化优先。** 优先复用 macOS 原生能力（AVFoundation、AppKit、SwiftUI），不随意引入第三方依赖。需要自写合成器、
自建文件管理等重量级方案时，先征得用户同意。既有产品决策：界面上的文件管理交给 Finder（AI 只在用户开口时帮忙整理点名
文件夹里的文件；请求批准模式下删除先问，全部权限直接执行并通知，均进废纸篓，见 [MCP 方案](../plans/2026-09-27-mcp.md)
第 23、24 条）；混合模式不为此自建 Metal 合成器。

## 八、The timeline's values are copied all the time (2026-12-19)

`TimelineState` is a value: every edit, scroll, snapshot and receipt copies and compares its clips, many times each. What one clip
costs to copy is therefore paid by everything, in every project. Case:
[code shots made every round slower](../bugfixes/2026-12-19-code-shots-slowed-every-round.md).

1. **A field few clips have goes behind one reference**: `@Boxed var webMotion: WebMotionClipRecord?` (`Boxed`, SrtFlowCore). It reads,
   writes, compares and hashes as the plain optional; the project file doesn't see it. The same on texts, shapes, filters and a
   line's `CueMeta`. `scripts/check-edit-receipt.sh` (`ShotCostChecks`) keeps a clip at 800 bytes or less: box the new field rather than
   raise the number.
2. **A question about a field or two of every clip doesn't copy the clips**: `ClipScan` (EditLane.swift) looks at them where they lie.
   `for clip in state.allClips`, `allClips.first { … }` and a dictionary of all clips by id copy every one; fine for something a person
   does once, not for what runs on every change or once per item. `TimelineState.clip(with:)` and `location(of:)` use it.
3. **What every change runs asks its cheapest question first, and once.** A feature few projects use (ties, code shots) costs the others
   one look, whose answer is handed on (`TimelineMomentFollow.keepUp` to the linkage), never asked again in each function.
