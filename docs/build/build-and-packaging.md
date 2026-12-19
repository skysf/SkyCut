# 构建与打包

## 架构坑（重要）

这台机器的终端会话可能跑在 **Rosetta** 下，此时裸 `swift build` 默认编译
**x86_64**，产物落在 `.build/x86_64-apple-macosx/`，而
`.build/arm64-apple-macosx/debug/` 里躺着的还是上一次的旧二进制。

后果（真实发生过）：编译输出的警告行号都对得上新代码，但拷去测试的 arm64
二进制是旧的——"修复"在真机上毫无变化，浪费一整轮验证。

**规则：**

1. 一律显式 `swift build --arch arm64`（Release 同理：`-c release --arch arm64`）。Since 2026-12-10 also with
   `--build-system native` (scripts get it from `scripts/swiftpm.sh`): a bare build on Xcode 27 leaves the same kind of
   stale products behind, see "SwiftPM's build system" below.
2. 测试/交付前用本次新增的字符串验明产物：
   `strings <二进制> | grep <新增字符串>`，配合 `lipo -archs` 确认 arm64。
   **挑长度 ≥16 字节的标记串**：Swift 的小字符串优化会把 ≤15 字节的字面量内联进
   代码、不落数据段，`strings` 在 Release 里根本查不到（`timeline-zoom` 这种 13
   字节的就查不到，`SRTFLOW_SMOKE_VIDEO` 能查到）——否则会误判成"新代码没进包"。

## 常用命令

```bash
swift build --build-system native --arch arm64   # 调试构建（native: "SwiftPM's build system" below）
scripts/check-local.sh core                      # 核心自检 SrtFlowCoreChecks（184 项断言，CLT 无 XCTest）
scripts/check-local.sh timeline-snap             # 推之前：全部扫描守卫 + 点名的检查（原生 arm64）
./scripts/build-app.sh                           # Release + 组装 .app + 签名 + DMG
```

## 本地怎么跑检查（2026-11-04 起）

**本地只跑扫描守卫和这次改动直接相关的几项，完整的一遍交给 CI**（2026-11-04 用户定）：`scripts/check-local.sh <名字…>`
先跑 `scripts/check-guards.sh`，再一项一项跑点名的检查（名字先找 `scripts/check-<名字>.sh`，再找 `checks/<名字>.sh`；
也可以写路径；`core` 是 `swiftpm run --arch arm64 SrtFlowCoreChecks`）。CI 在每个 PR 上 5 台 runner 全跑 `scripts/check-all.sh`，绿了才合，
所以每一项照样会在合并之前跑到；本地全跑一遍要满载十几到三十分钟，笔记本烫，还和 CI 重复。想在本地全跑也可以。
搬代码 / 改名之后尤其要跑：守卫按文件名找接线，挑着跑几条漏掉的那条只会在 CI 上红
（[PR #132 首跑](../bugfixes/2026-10-01-pr132-first-ci-run-guard-in-moved-insert.md)，同一个坑第三次）；
`check-local.sh` 每次都先跑全部扫描守卫就是为这个（moved here from AGENTS.md「验证纪律」on 2026-12-17）。

**一律用原生 arm64、`/bin/bash` 跑**。在用户的 M1 上量的（2026-11-04）：

| 跑法 | 守卫 hover-pointer-style | 全部扫描守卫 |
| --- | ---: | ---: |
| Rosetta 下（x86_64） | 33.3 秒 | 6–7 分钟 |
| 原生 arm64 + `/bin/bash` | 6.1 秒 | 89 秒 |
| 原生 + 后台优先级（`taskpolicy -b`，只用能效核） | 18.0 秒 | — |
| 原生，换成 Apple 芯片版 Homebrew 之后（2026-11-05，`check-local.sh` 只跑扫描守卫） | — | 62 秒 |

Rosetta 下的进程起子进程也优先挑 x86_64 那一半，检查里几千个 grep / awk / perl、编译器都跟着走翻译，又慢又烫。2026-11-04 这台机器上
的根子是 PATH 最前面的 `/usr/local/bin/bash`：`/usr/local` 里的 Intel 版 Homebrew 装的、只有 x86_64。它从两条路钻进检查：

- **`#!/usr/bin/env bash` 和 `bash x.sh` 直接找到它**：在原生的终端里也照样走翻译。
- **Claude Code 给命令起的 shell 也被它带进 Rosetta**：cmux 的 `claude` 外壳脚本是 `#!/usr/bin/env bash`，翻译的 bash 再 exec 只有
  arm64 的 `claude` —— `claude` 本身跑原生，可「优先 x86_64」跟着传了下来（进程标志 `P_AFFINITY`），它再起的通用二进制（`/bin/zsh`、
  `python3`……）全走翻译（`sysctl -n sysctl.proc_translated` 是 1）。同样的进程链实测：Intel 的 bash 起出来是 1，原生的 bash 起出来是 0。

2026-11-05 换成了 Apple 芯片版 Homebrew（`/opt/homebrew`，PATH 里排在 `/usr/local/bin` 前面），Intel 版删了：新开的终端、新起的
Claude Code 里 PATH 上的 bash 是原生的 5.x，命令 shell 也是原生的。换之前就开着的会话照旧带着 Rosetta，重开才好；别的机器、
勾了「使用 Rosetta 打开」的终端也照样可能在 Rosetta 下起检查 —— 所以下面这套照旧留着。

所以三个入口（`check-local.sh`、`check-guards.sh`、`check-all.sh`）在 `cd` 之前 source `scripts/native-arch.sh`：在 Rosetta 下就
`exec arch -arm64 /bin/bash "$0" "$@"` 重跑自己（CI 的 runner 本来就是原生、Intel 的 Mac 没有这个 sysctl，都什么也不做）；
起检查一律写 `/bin/bash`，和 CI、check-all 的 `run_check` 同一个 3.2（以前 check-guards 用 PATH 上的 bash，本机跑的是 5.x，
和 CI 不是一个解析器，[陷阱 5、6](../bugfixes/2026-08-06-build-version-and-shell-traps.md) 那一类「本机绿、CI 红」它也挡不住）。`checks/native-local-checks.sh` 钉着；装了 Rosetta 的机器上
它还真起一个 x86_64 的探针，看 source 之后是不是换成了原生。单独跑某一个检查时也照样写 `scripts/check-local.sh <名字>`，
别直接 `scripts/check-x.sh`（那样走的是 PATH 上的 bash）。

## SwiftPM's build system (since 2026-12-10)

Every SwiftPM command the repository runs uses the native build system: `swift <build|run|test|package>
--build-system native …`, `--show-bin-path` included. Scripts get it from `scripts/swiftpm.sh`: after their `cd` to the
repository root they run `. scripts/swiftpm.sh`, then `swiftpm build …`, `swiftpm run …`. The workflow's "Build app"
step writes the flag out. The user's choice on 2026-12-10 (task B116): pin native everywhere, CI included, rather than
teach the scripts swiftbuild's layout. The case: [Xcode 27.2's SwiftPM switched to swiftbuild](../bugfixes/2026-12-10-swiftpm-default-build-system.md).

- **Why.** Xcode 27.2 (Swift 6.4.2, on the developer Mac since 2026-12-08) builds with SwiftPM's new default build
  system, swiftbuild. Its products go to `.build/out/Products/<Debug|Release>`, with one `<Target>.swiftmodule` and one
  `<Target>.o` per library target and no `Modules/` folder or `<Target>.build/` folders. The checks compile against
  `$BUILD_DIR/Modules` and link `$BUILD_DIR/<Target>.build/*.o` or `SrtFlow.product/Objects.LinkFileList`, the native
  layout (`.build/arm64-apple-macosx/<debug|release>`), so every compiled check failed with "no such module". CI's
  macos-26 runners (Xcode 26.6, Swift 6.3.3) still build native by default.
- **A build and its bin path go together.** `--show-bin-path` names the folder of the build system it is given. A
  bare `swift build` on Xcode 27 builds a second tree under `.build/out/` and leaves the products in
  `.build/arm64-apple-macosx/debug` as they were: a smoke or check that then reads the native folder tests the code of
  the last native build (the Rosetta trap above, in a new form). By hand: `swift build --build-system native --arch
  arm64`; `scripts/check-local.sh core` for SrtFlowCoreChecks. So a script builds what it takes from the bin path in
  the same run, before asking for it (the smoke launchers too, since the first review), and builds one `--target` or
  `--product` per call: SwiftPM keeps only the last one of a call and still succeeds.
- **No environment variable picks the build system** (`SWIFTPM_BUILD_SYSTEM`, `SWIFT_BUILD_SYSTEM` and
  `SWIFTPM_DEFAULT_BUILD_SYSTEM` changed nothing, 2026-12-09). Before this fix a `swift` wrapper first in PATH was the
  workaround. Don't keep one: it would hide from local runs a call that misses the flag.
- **The warning.** Swift 6.4.2's `swift build` and `swift package` print «warning: '--build-system native' has been
  deprecated and will be removed in a future release…» on stderr, once per call (`swift run` printed none, 2026-12-10).
  It changes no result: stdout, where a bin path is read, stays clean; checks print
  the build output they capture (`2>&1`) only when the build fails; and the one check that reads build output,
  `scripts/check-ci-build-cache.sh`, counts lines with `Compiling` or `Emitting module`, which the warning has neither of.
- **CI's compiler is the older one, so a green local build doesn't prove that CI can build.** Seen on #611 (2026-12-13): `let unused = await run {
  unused(in: folder) }` builds with Swift 6.4.2; 6.3.3 takes the `unused` in the closure for the constant being declared («generic parameter 'T'
  could not be inferred»), and every check that needs the App goes red. Give such a constant a name of its own.
- **The guard**: `checks/native-local-checks.sh` section 5 (details in the [check catalog](../testing/check-catalog.md)).
  Every SwiftPM call in `scripts/`, `checks/` and `.github/workflows/` goes through `swiftpm` or carries
  `--build-system native`, and `swiftpm` itself is run against a fake `swift` under `/bin/bash` 3.2.
- **When a toolchain drops `native`** (the warning says it will): every SwiftPM call fails with SwiftPM's own error, first
  on the developer Mac, on CI the day the runner image gets that Xcode. Then supporting swiftbuild's layout (B116's
  option B) becomes a task of its own, not a flag to delete:
  - one helper finds the module folder and the object files of whichever layout the toolchain made, and every script uses it
    instead of `$BUILD_DIR/Modules`, `$BUILD_DIR/<Target>.build/*.o` and `SrtFlow.product/Objects.LinkFileList`;
  - `scripts/build-app.sh`'s product, resource bundle and helper paths, and what `scripts/signing/sign-app.sh` signs, proven
    on a release build the way the native one was (the case's verification);
  - the native paths written out in `scripts/check-ci-build-cache.sh`;
  - `scripts/swiftpm.sh`, the workflow's "Build app" step and the guard's rule change together.

  The CI cache key carries the toolchain's fingerprint, so a new toolchain starts a new cache anyway. Until then, don't
  take the flag out of one place: the guard keeps every script, the release build and CI on one build system.

## 打包流程（scripts/build-app.sh）

The notary profile is checked first (`scripts/signing/notarize.sh --check`: one notarytool cannot use stops the build
before the compile) → Release 构建 → the release build's checks: no debug-only test hook in the binary
(`scripts/debug-hook-probe.sh`) and no pointer that outlives its call in the compile's diagnostics
(`scripts/check-temporary-pointers.sh`, since 2026-12-10, [text overlays](../architecture/text-overlays.md)) → 手写 Info.plist 组装 `dist/SkyCut.app`（SwiftPM 的可执行产品 `SrtFlow` 拷成 `Contents/MacOS/SkyCut`，产品名与代码名见 [产品名与代码名](../architecture/product-name.md)） → 拷入 SwiftPM 资源包、
vendor/ffmpeg 和 AI 客户端启动的 MCP 小程序 `skycut-mcp`（都在 `Contents/Helpers/`，
见 [AI 接口（MCP）](../architecture/ai-control-mcp.md)）, and the web-motion renderer `skycut-web-motion` (also in
`Contents/Helpers/`, [web-motion renderer](../architecture/web-motion-renderer.md)) → 生成图标 → 签名（只经 `scripts/signing/sign-app.sh`：
**先签嵌套二进制再签外层**，顺序反了外层签名立即失效，`scripts/check-mcp.sh` 钉着 skycut-mcp 这一条，`checks/web-motion-wiring.sh` 钉着 skycut-web-motion；
the Developer ID with the hardened runtime, see the signing section below) → the app notarized and its ticket stapled
(`notarize.sh`) → `scripts/build-dmg.sh` 生成 Retina 引导背景、复制 Finder 布局模板，
再由 `hdiutil` 生成 DMG（HFS+、卷名仍是 `SkyCut`）→ the DMG signed (`sign-dmg.sh`), notarized and stapled (`notarize.sh`).

产物：`dist/SkyCut.app`（0.18.66 约 68 MB）、`dist/SkyCut-<版本>-arm64.dmg`（2026-10-18 改名之前叫 `SrtFlow.app`、`SrtFlow-<版本>-arm64.dmg`）。

版本号：**正式发版必须显式传** `VERSION=x.y.z ./scripts/build-app.sh`。不传时
脚本兜底取最近的 git tag，并在 HEAD 领先该 tag 时警告「这是开发版产物」——
以前这里是写死的默认值，发到 0.4.1 了还停在 0.3.0，打出过贴错版本号的包，
见 [bugfixes/2026-08-06-build-version-and-shell-traps.md](../bugfixes/2026-08-06-build-version-and-shell-traps.md)。

## App icon

- One source, `packaging/icon-source-1024.png`: 1024 px sRGB with no alpha, the rounded square at (94, 87), 834 px
  wide, corner 200. `scripts/make-icon.swift` crops that square onto the 824 px grid with a transparent edge, and
  `build-app.sh` joins its sizes into `SkyCut.icns` with `iconutil`.
- Forest green since 2026-11-26 (the user's pick of four mockups): the blue icon recoloured with the same geometry,
  its third clip amber, its card warm white.
- These follow the source by themselves: the app's `SkyCut.icns`, SkyCut Beta (a re-signed copy of the app) and the
  DMG's drag hint (its copies are made from the source at build time).
- The website's favicons and Apple touch icon are committed files: run `npm run build:favicons` in `website/`, commit
  them, and they go live with the next website deploy. The touch icon is the source's card, full-bleed and opaque,
  without the transparent edge: iOS shows transparent pixels black and rounds the corners itself
  ([SkyCut 官网](../architecture/skycut-website.md)). Recordings of real windows (the install guide's video and its
  poster) keep the icon they were recorded with.
- A new source keeps this geometry (`make-icon.swift`'s crop is measured from it). Then look at the icon at 16 and 32
  px and at the DMG window (below).

## DMG 安装窗口（2026-11-06 起）

根目录只显示 `SkyCut.app` 和指向 `/Applications` 的 `Applications` 软链。首次打开说明直接在
Finder 背景中展示，不再放「首次打开必读 - Read Me First.txt」。Step 1 teaches dragging SkyCut to Applications. Since
2026-11-26 builds are notarized and open directly ([签名与系统权限](../architecture/code-signing-and-permissions.md)), so
the old step 2, «Blocked on first open? System Settings › Privacy & Security › Open Anyway», is gone in every language
(user, 2026-11-25: 「装机的那个页面……提示可以简化了」). Since 2026-11-20 (the user's call) step 1 is in six languages,
English first: English, 简体中文, 繁體中文, Español, 日本語, Русский. Step 2 gives one guide link for everyone,
`www.skycut.app/docs`: the website sends `/docs` to the docs page in the visitor's language
([SkyCut 官网](../architecture/skycut-website.md)), and the videos go on those pages.
终端 `xattr` 兜底由 App 需要时自己显示，不放在安装图上。

- 图稿唯一来源：`scripts/dmg/make-background.swift`，只用系统 AppKit / Core Text / Core Graphics 和系统字体。
  Its one input is SkyCut's icon for the drag hint: `build-dmg.sh` makes it with the app icon's own generator,
  `scripts/make-icon.swift` (from `packaging/icon-source-1024.png`), so the hint follows a new icon. A missing,
  unreadable or cut-off source stops `build-dmg.sh` (since 2026-11-26): `make-icon.swift` would quietly draw its
  code-drawn fallback instead, and ImageIO draws a cut-off PNG's missing rows black.
  配色是暖白 `#f3f0e8`、森林绿 `#123f32`、深色正文；所有像素使用自己的不透明底色，不跟随系统深浅色变色。
  每次打包现生成 760×510（72 dpi）和 1520×1020（144 dpi）的 PNG，再用
  `tiffutil -cathidpicheck` 合成 `/.background/background.tiff` 的两种分辨率。
- The copy (2026-11-20; step 2 removed 2026-11-26): every line is 14 pt regular, English in the dark ink `#19221d`, the
  other five languages in one muted ink `#505b4a`; there is no header. The Applications folder's name is the system's own
  string in each language, read from its localization tables on macOS 26.5.2. Traditional Chinese follows Taiwan
  (`zh_TW`); Spanish follows Spain (`es`, like SkyCut's `es.lproj`; Latin America's `es_419` name is the same).
  - Every text run carries its language (`kCTLanguageAttributeName`). Untagged, Core Text draws Traditional Chinese and
    Japanese with Simplified Chinese faces and punctuation (PingFang SC instead of PingFang TC and Hiragino).
  - A line that would cross x 724 or come within 24 pt of the canvas bottom stops the build. Grow the canvas, the window
    frame and both checks together, keep the hidden `.background` folder's position below the window (`check-layout.py`
    asserts its icon's top is), and keep the window fitting the 13-inch MacBook Air (below).
- The icon band (2026-11-26, the user's pick): nothing behind the icons, a still drag hint between them. Finder shows a
  selected icon on a 144 pt grey square, its label in a pill of the accent colour, and the light circles that sat behind
  both icons until then showed through it (user: 「这样叠在一起很难看」). A Finder background is a still image (a GIF
  shows its first frame, nothing runs), so the hint is a still: SkyCut's icon three times like strobe frames, its 44 pt
  rounded square fading in (12 / 25 / 45 %) towards Applications, a black pointer with a white edge on the last copy,
  then the arrowhead on a short shaft, all within x 284–458. The pointer is a fixed outline, traced once from macOS 26's
  arrow cursor, so the build needs no cursor image or window server.
  - Both icons' selection areas (x 128–272 and 488–632, y 92–258) stay plain paper: `check-background.swift` asserts it.
    It probes the hint's own ink by colour (the arrow's shaft, the pointer's black), and the icon copies only for showing
    ink at all: the last, most opaque copy must differ from the paper by more than 2 levels in at least 5 % of its inner
    square, clear of the pointer (a blank icon gives under 1 %, today's over 99 %). So a blank icon (transparent, or
    cut off early) is red, and a new app icon needs no check edit.
- 布局源：`packaging/dmg/DS_Store`，打包时拷成卷根的 `.DS_Store`。窗口框固定
  `{{120, 120}, {760, 598}}`（为标题栏及用户开启的路径 / 状态栏留出空间，图稿 760×510），图标 128 point，App / Applications
  中心为 `(200, 164)` / `(560, 164)`, the drag hint between them；隐藏工具栏和侧栏。The hidden `.background` folder sits at `(380, 800)`, below
  the window: a Finder that shows hidden files would otherwise put its icon on the first free spot, over the steps
  ([case](../bugfixes/2026-11-26-dmg-hidden-background-icon-over-steps.md)), and Finder hides it by default either way.
  模板同时声明关闭状态栏 / 路径栏；Finder 可能沿用用户的这两项全局偏好，窗口高度仍能容下完整引导。
  背景 alias 使用卷内 `.background/background.tiff`，不携带开发机路径、卷 UUID 或 inode。
  `scripts/build-dmg.sh` **不控制 Finder、不调用 Apple Events**，正常打包不会申请「控制访达」权限。
  - Where the window lands (seen 2026-11-20, macOS 26.5.2): Finder counts the frame's y from the bottom of the screen
    and moves a window that would reach under the menu bar down to just below it (on a 1440×900 pt screen it opened
    31 pt from the top, at 776 pt tall). On a 13-inch MacBook Air's default 1470×956 pt screen the 598 pt window spans
    120–718 pt from the bottom, leaving 238 pt for the menu bar and 120 pt for a bottom Dock. The title bar is 32 pt and the
    path and status bars take 56 pt together, so with the user's bars on, the content area is exactly the 510 pt canvas.
- 模板可重复生成：只在主动改窗口布局时，临时安装 `ds-store==1.3.3`、`mac-alias==2.2.3`
  到 `/private/tmp/skycut-dmg-template-tools`，再执行
  `PYTHONPATH=/private/tmp/skycut-dmg-template-tools python3 scripts/dmg/make-layout.py`。
  这两个一次性工具不进正式依赖，打包和 CI 都不 import 它们。提交新模板前必须真挂载验收，
  图标坐标改动时同步图稿和 `scripts/dmg/check-layout.py` 的布局合同。
- 扫描守卫：`checks/dmg-packaging.sh` 钉正常打包接线、命名和不带旧 txt / Finder 自动化，
  用标准库解析模板的实际叶记录检查窗口、背景 alias 和图标位置。
- 产物检查：`scripts/check-dmg.sh` 不带参数时用小型 App 夹具真走生产组装器并挂载只读 DMG，
  检查背景、布局、软链、无 txt，并解码 TIFF 验两种像素尺寸 / DPI 和完整图稿 (with the hint's own ink, the icon copies'
  ink, and plain paper under both icons' selection areas)。带 DMG 路径时验完整包。Without a path it also runs a copy of
  the builder with no icon source, an unreadable one and a cut-off one: each must stop it with the message.
  两条都在 `scripts/check-all.sh`，本地运行 `arch -arm64 /bin/bash scripts/check-local.sh dmg`。

**路径栏 / 状态栏的已知限制（2026-11-06 实测与验收决定）**：macOS 26.5.2 上，模板的
`bwsp.ShowPathbar` / `bwsp.ShowStatusBar` 都已经是 `false`；用户原有偏好为开时，重开只读 DMG
仍会显示两栏。在一次性可写映像中由 Finder 亲自隐藏、保存再压成只读映像，以及补上
`fwi0` / `fwvh` / `fwsw` / `vstl` 兼容字段，都复现同样结果。用户验收决定保留当前布局并记录限制。
这里只保证模板声明关闭，不能把这两项字段的扫描通过报告成「实机已隐藏」。打包过程不改用户的
`com.apple.finder` 全局偏好；人工排查若临时切换了偏好，结束必须恢复原值。该次排查已恢复为开。

Finder 的真实渲染属于人工回归，每次改图稿 / 模板后以及发版前要检查：

1. 用开发版本号（例如 `VERSION=0.18.60-dmgtest arch -arm64 /bin/bash scripts/build-app.sh`）
   打测试包，再运行 `arch -arm64 /bin/bash scripts/check-dmg.sh dist/SkyCut-0.18.60-dmgtest-arm64.dmg`。
2. 挂载到独立临时目录，保留用户已打开的安装盘和 Finder 窗口；在 Finder 新窗口中打开测试卷。
   确认背景自动显示、the drag hint between the two icons、第 1 步六种语言和第 2 步的教程链接完整，Retina 屏上字体清楚、图标标签能读。
   Select SkyCut (click it, or reveal it with `open -R <mount>/SkyCut.app`): Finder's grey square and label pill sit on
   plain paper, with nothing of the art under them.
   深浅色下背景本身底色不变；不要为了验收打断用户工作、切换全系统外观。
   路径栏 / 状态栏必须按用户原有偏好重开检查；只在当前窗口手动隐藏后的截图不能证明模板生效。
   Look once with hidden files shown (Finder's ⇧⌘.): no item of the volume over the steps. With hidden files off, the status
   bar says 2 items.
   If another volume named SkyCut is mounted (the user's installer disk, say), the test window shows that volume's
   background: the template's alias names only the volume, a fixed date and a relative path (seen 2026-11-20; a user
   with an older SkyCut disk still mounted sees the same). Leave the user's disk mounted and check a scratch copy of the
   test image with its own volume name instead: the alias regenerated for that name with the template tools, the same
   app, background and window records.
3. 截图只存 `/private/tmp` 并在交接写路径，不入库；关闭本次开的窗口，卸载本次测试卷。
4. 删除测试 DMG 和同版 `dist/SkyCut.app`，避免未发布版本留在 `dist/`；不安装、不上传、不发版。

## Signing and notarization: the Developer ID (since 2026-11-26)

macOS keys its permissions (screen recording, microphone, Downloads, Automation, the keychain) to the signature: an
ad-hoc build is another app every time. Release and Beta builds are therefore signed with the Developer ID
`Developer ID Application: TIANYU LU (26TVX3S9FR)` (from 2026-10-03 to 11-26: the self-signed «SrtFlow Signing»), whose
designated requirement names the team, so new builds and a renewed certificate keep every permission; the hardened
runtime is on and Apple notarizes them, so a download opens directly. The rules, the entitlements and their proof:
[签名与系统权限](../architecture/code-signing-and-permissions.md).

- **The identity** is in the login keychain; `packaging/signing-identity.sha1` pins its SHA-1 and `sign-app.sh` signs with
  nothing else (an expired pin or another certificate of the team: it refuses). Renew before 2027-12-25 and update the
  pin; the team keeps every permission.
- **The notary profile** `notary-26TVX3S9FR` (one for all of the user's apps) is in the login keychain too. The user creates
  it once, in Terminal: `xcrun notarytool store-credentials notary-26TVX3S9FR --apple-id <Apple ID> --team-id 26TVX3S9FR`
  (it asks for an app-specific password from appleid.apple.com). Scripts never ask for, read or print the password; a
  build without a usable profile stops before the compile and prints this command.
- `build-app.sh` notarizes twice: the app (zipped), stapled before the DMG is made, then the signed DMG, stapled too.
- A Mac with no Developer ID of the team, or a shell whose `security` cannot reach the keychain, stops the build before
  the compile. Someone building SkyCut for themselves from source runs `SKYCUT_ALLOW_ADHOC=1 scripts/build-app.sh`: ad-hoc,
  not notarized, with ⚠️ warnings, and **such a build never goes to a user or a release**.
- A build that fails after it began writing `dist/` deletes the app and DMG it wrote (`build-beta-app.sh` its Beta).

## Installing from the DMG: SkyCut offers to move itself (since 2026-11-26)

The user, 2026-11-26: 「…再加上「直接打开时主动帮忙」」. Someone who double-clicks SkyCut in the install window instead of
dragging it is asked once to move it into Applications. Written in SkyCut, no third-party code.

- **When it asks**, one pure rule (`MoveToApplicationsOffer.decide`): only when the launch runs from a read-only volume
  backed by a disk image (`InstallerDisk`: DiskArbitration's device model «Disk Image») or from an App Translocation path
  (`/private/var/folders/…/AppTranslocation/…`, a quarantined download). Never from `/Applications` or `~/Applications`;
  never for a bundle other than `com.srtflow.SrtFlow` and `com.srtflow.SrtFlow.beta`, or one in `dist/`, `.build`, `/tmp` or a
  temporary folder; never when the AI helper started it (`skycut-mcp` launches with `open -g --env SRTFLOW_AI_LAUNCH=1`:
  nobody may be there to answer, and the AI's call would wait behind the question); never with another `SRTFLOW_*`
  variable or `CI` in the environment (checks, smokes, E2E).
- **Connect AI** in Settings, and its two setup copies (the prompt, the JSON), refuse while SkyCut runs from the disk
  (`runsFromInstallerDisk`, the same rule whoever started it): a client's config would name the helper on the disk, gone
  once the disk is ejected. «Move SkyCut to the Applications folder first…».
- **Before asking**, first in `applicationDidFinishLaunching`, before the AI channel or anything else starts
  (`MoveToApplicationsLaunch`; every decision is `MoveToApplicationsFlow`'s, pure and checked): when the app of that name
  in Applications is open (`RunningBundleProbe`: a process whose executable is in its `Contents/MacOS/`, any session,
  letter case ignored), SkyCut says so instead of asking, and this copy quits (one button, Quit), so «quit it, then open
  the copy on the installer disk again» holds. The question never promises the Trash for an open app. A helper running
  from `Contents/Helpers/` doesn't count: an AI client keeps its `skycut-mcp` running while SkyCut is closed, and moving
  the bundle to the Trash under it is harmless (a rename; it keeps running and opens the new copy at the same path next).
- **The question**: «Move SkyCut to the Applications folder?» and its reason, «It's running from the installer disk, so it
  won't open once the disk is ejected.»; Move to Applications (Return) and Not Now (Escape), plus a line when a stopped app
  of that name there goes to the Trash. Not Now continues from the disk, and the next launch from the disk asks again:
  nothing is remembered. Words in every UI language (`MoveToApplicationsAlerts`).
- **The move** (`AppBundleMover`): the running bundle, the translocated view if that is where it runs, is copied under its own
  name (SkyCut Beta keeps its name) into a staging folder on the Applications folder's volume. The copy's download
  quarantine is cleared: copies from a quarantined image carry `com.apple.quarantine` (0281, measured), and macOS could
  translocate the moved app, which would then ask again. The copy's signature is checked strictly against the original's
  designated requirement (`AppBundleSignature`; for the Developer ID, the team, so permissions recorded by team and
  identifier stay valid). Then:
  - the probe is asked again right before the Trash (an AI client may have started the app meanwhile); the app open
    there: nothing is moved, SkyCut says so, and this copy quits;
  - an app of that name that is not running goes to the Trash (recoverable) and the copy is renamed into place; if the
    rename fails, the old app is put back, and if that fails too, the alert says it is in the Trash;
  - a folder this user can't write: SkyCut says so and offers Show Applications Folder. It never asks for administrator rights;
  - any other failure leaves the destination as it was and names the step, with macOS's reason.
- **After the move**, macOS opens the moved copy as a new instance and this one quits, before anything else started. When
  SkyCut ran from the top of a disk image, a small shell that outlives it ejects the image once this process has exited
  (`hdiutil detach` without `-force`: an image still in use stays mounted; it gives up after 60 s). A translocated download
  is not ejected. If the copy does not open, an alert says so and that this copy keeps running from the disk.
- A move faster than 0.4 s shows no progress panel (a warm image copied and checked a 65 MB bundle in about 0.1 s on the
  M1, 2026-11-26). A slower one shows «Moving SkyCut to the Applications folder…».
- Checks: `scripts/check-move-to-applications.sh`. Images: `scripts/render-move-to-applications.sh <folder>` (graphical session).
- **Manual regression**, before a release that changes this (no check reaches Gatekeeper, a real download or the real
  `/Applications`):
  1. Download the notarized DMG (quarantined) and double-click SkyCut in the install window: the question appears once,
     in the in-app language, before any other SkyCut window. Escape answers Not Now.
  2. Not Now: SkyCut runs from the disk. Quit, open it from the disk again: it asks again.
  3. Move to Applications with an older SkyCut in `/Applications` not running: the old one is in the Trash, the new one
     opens from `/Applications` (About shows its version), the disk is ejected, and the next launch from `/Applications`
     asks nothing and needs no permission again.
  4. With SkyCut open from `/Applications`, open the disk's copy: no question; «SkyCut is open from the Applications
     folder», Quit, this copy quits, nothing changed.
  5. Running from the disk, Settings › Connect AI: refused with «Move SkyCut to the Applications folder first…».
  6. With Claude or Codex open (its `skycut-mcp` running from `/Applications/SkyCut.app`) and SkyCut closed, open the disk's
     copy: the question appears (not «SkyCut is open»), and Move replaces the app while the helper keeps running.

## 测试版（SkyCut Beta）

没合并的功能要给用户在自己机器上实测时：`VERSION=x.y.z scripts/build-app.sh && scripts/build-beta-app.sh`，得到 `dist/SkyCut Beta.app`（re-signed with the same Developer ID and notarized on its own）。换了名字和 bundle id（`com.srtflow.SrtFlow.beta`：bundle id 沿用旧名），设置、AI 的通道都和正式版分开；每种文档类型都只做「备选」，双击工程文件仍由正式版打开。`build-app.sh` 会顺手打一个同版本号的 DMG、覆盖 `dist/SkyCut.app` —— 只出测试版时记得把它们删掉 / 换回去，别让 `dist/` 里留着贴了未发布版本号的包。

## Installed copies on the developer Mac

The user, 2026-11-19: 「本机就保留一个正式版，一个beta 就够了，不要那么多版本都安装在本机」 (one official copy and one beta are
enough; don't install so many versions on this Mac). So the Mac keeps exactly two installed copies, `/Applications/SkyCut.app`
(official) and `/Applications/SkyCut Beta.app` (beta), and no other SkyCut bundle outlives the run that built it.

- **Unregister, then delete.** A SkyCut bundle that goes away is unregistered first, so it leaves no dead registration:
  `/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u <path>`,
  then deleted outright: no backup copy, nothing left in the Trash.
- **A local install** happens only when the user asks for one, and the beta is replaced only when the user asks for a beta.
  - Build with `VERSION=x.y.z scripts/build-app.sh` (official), then `scripts/build-beta-app.sh` for the beta, signed with
    the Developer ID and notarized: a build that fell back to ad-hoc is never installed (signing section above).
  - Only while the copy being replaced isn't running. Never quit the user's SkyCut or SkyCut Beta: wait, and ask.
  - Move the old bundle aside, put the new one at the same path and verify it (version, `codesign --verify --deep --strict`,
    the team and notarization: acceptance checklist below); if it fails, put the old one back and stop. Then unregister
    and delete the old bundle and the build's `dist/*.app`. `dist/` keeps only the newest DMG; after a beta-only build
    its DMG goes too (previous section).
- **Test, smoke and probe bundles** (`SrtFlowDev.app`, harness and check bundles, `.skystudiosmoke` and measurement apps,
  repro apps) are built under a temporary or scratch folder, never installed into `/Applications`, and unregistered and
  deleted when the run ends. Install the cleanup trap before staging the bundle. Use `scripts/test-app-cleanup.sh`
  for the unregister and removal, including on errors. Keep any needed logs or project fixtures outside the bundle.
  For a multi-command smoke session, a failed start cleans up immediately and `stop` ends a successful session and
  removes its bundle. The measurement harness can stage a new bundle from its prepared template on the next start.
  `checks/test-app-cleanup.sh` scans this wiring and exercises cleanup in both exit paths.
- **No preferences in the login home.** A check never leaves a domain in `~/Library/Preferences`: removing a domain
  (`removePersistentDomain`, `defaults delete`) leaves its plist, and cfprefsd rewrites a plist deleted within about 10 s
  of the domain's last change. A Swift check's own suite is a `ScratchDefaults` (`checks/Shared/ScratchDefaults.swift`):
  named by a path in a temporary folder, so cfprefsd stores it there. A staged check or render app is
  `com.srtflow.SrtFlow.<name>check.run<pid>` or `<name>render.run<pid>` (a new id per run, rule 2 below), and
  `remove_test_app` deletes that domain 15 s after the app exits (`scripts/test-defaults-cleanup.sh`); `check-all.sh` and
  `check-local.sh` collect them and wait once. On CI, `check-all.sh` fails if new SkyCut-looking preferences are left.
  `checks/test-defaults-cleanup.sh` scans this and exercises the removal.
- **No test app uses the user's SkyCut data.** Only the release and the beta keep their stores in
  `~/Library/Application Support/SrtFlow` and `~/Library/Caches/SrtFlow` (`AppDataFolder`, [product name](../architecture/product-name.md)
  §3 item 7). Every other identity keeps the same stores under `Application Support/<bundle id>/` and `Caches/<bundle id>/`:
  saved styles, Sky Studio copies, versions, the music and voice-model downloads, all caches, its journal and receipts. A
  process without a bundle id keeps its data in a scratch folder in its temporary directory. A smoke step that needs the
  voice model or the music cache gets an APFS clone (`cp -c`) of that folder, never a link into the user's; no smoke needs
  one yet. Never open, write or clean the user's folders from a test; a read-only listing (`stat`) is the most a
  verification takes.
- **The two rules of test tooling** (`scripts/test-app-cleanup.sh`, the one place; the case:
  [test apps used the user's data](../bugfixes/2026-12-03-test-apps-used-the-users-data.md)):
  1. *A run deletes, overwrites or stops only its own things.* It writes only in a folder it made (a fresh `mktemp -d`, a
     folder claimed with an exclusive `mkdir` by `test_claim_folder`, a session folder made and marked by
     `test_session_folder`), and refuses any existing folder (and, before anything is made, a path with a `.` or `..`
     part): renders, benchmarks and the copy, measurement and MCP-client
     tools claim their output folders, and the smoke drivers and the in-process smoke (its steps' projects too) take only folders these scripts made. A test identity's data goes only through
     `remove_test_app_folders` (Application Support, Caches, HTTPStorages, saved state; ASCII reverse-DNS `com.srtflow.…`
     ids, never the release's or the beta's in any letter case), a check app's preferences only through
     `delete_test_defaults_now` (which checks every domain itself), and always for the id the run assigned (`remove_test_app <bundle> <id>`,
     `test_app_cleanup_on_exit <bundle> <root> <id>`): no plist decides. It stops only processes it started, by a recorded
     pid checked against the command line or by its executable's path as plain text (`stop_test_app`); a measurement
     runner stops its session only after its own start. The smoke
     launchers and the fixture maker refuse an invalid identity before they touch anything, and the Sky Studio drivers'
     helper drops every inherited `SRTFLOW_MCP_*` and starts only once the session's app names the session's smoke identity
     (`smoke_session.mcp_env()`): it talks only to the session's app.
  2. *Two runs never share an identity.* A launcher whose id no other process needs takes a new one per run
     (`test_app_run_id`, `<base>.run<pid>`; a killed run's leftovers go at the next run once its script is gone). The
     smokes and the in-process smoke, whose ids other processes need, hold theirs (`test_identity_hold`, in
     `getconf DARWIN_USER_TEMP_DIR`): a second run is refused, touching nothing, and a run deletes the identity's data only
     while it holds it and no other app with it runs. The E2E apps run with a fixture home: only the fixture root goes.

  `checks/test-app-cleanup.sh` (with `checks/test-app-cleanup/deletions.py`) and `checks/test-defaults-cleanup.sh` scan
  both rules and exercise the helpers on a fake home; `checks/MCP/SmokeClientChecks.py` runs the smoke launchers and the
  fixture maker with every machine-level command faked; `checks/copy-project-guard.sh` runs the copy tool.
- **Never reset the LaunchServices database** (`lsregister -kill`, `-delete`, `-seed` and the like): it holds every app
  on the Mac, not only SkyCut.

Why: on 2026-11-19 macOS still knew 17 extra SkyCut-type bundles (build outputs, smoke and probe apps) and 100 dead
registrations. They show up in Spotlight and "Open With", and a project file can open in a test build. Later that day,
24 `MotionPlacementCheck.app` fixtures kept by failed check runs (2026-11-17 to 11-19) were still on disk and registered.
`~/Library/Preferences` held 2,353 plists from checks ([case](../bugfixes/2026-11-19-check-defaults-leftovers.md)).
On 2026-12-02 a measurement app listed the user's saved styles; the voice recovery check, run locally, deleted the user's
Sky Studio style copies on every run ([case](../bugfixes/2026-12-03-test-apps-used-the-users-data.md)).
The release records below that moved old bundles to the Trash or kept a backup predate this rule.

## 产物验收清单

- `lipo -archs dist/SkyCut.app/Contents/MacOS/SkyCut` → `arm64`
- The build log says «✓ no pointer outlives its call: … of the release build read» (`scripts/check-temporary-pointers.sh`)
- `dist/SkyCut.app/Contents/Helpers/skycut-mcp` 在、能跑：往它的 stdin 喂一行 `initialize`，
  stdout 回一行带 `"serverInfo":{"name":"skycut"` 的 JSON
- `dist/SkyCut.app/Contents/Helpers/skycut-web-motion` is there, arm64 and signed like the app; fed `{}` on stdin it prints
  one result line saying the request could not be read and exits with code 2
- `strings ... | grep <新增字符串>` → 命中
- The build log says «Signature verified (developer-id, hardened runtime)» and, for the app and the DMG, «notarized, ticket
  stapled, Gatekeeper accepts it»; a «⚠️ No Developer ID on this Mac» anywhere means ad-hoc: don't ship it
- `codesign -dvvv` on the app and each helper → `TeamIdentifier=26TVX3S9FR`, `flags=0x10000(runtime)`, a `Timestamp=`;
  `codesign -d -r- dist/SkyCut.app` names `certificate leaf[subject.OU] = "26TVX3S9FR"`, not `cdhash H"…"`
- `spctl --assess --type execute -vv dist/SkyCut.app` and `spctl --assess --type open --context context:primary-signature
  -vv dist/SkyCut-<版本>-arm64.dmg` → `source=Notarized Developer ID`; `xcrun stapler validate` passes on both
- `scripts/check-local.sh core` (`swiftpm run --arch arm64 SrtFlowCoreChecks`) → "All 184 checks passed."
  （断言数会随功能增长，以当次输出为准）
- DMG：`/bin/bash scripts/check-dmg.sh dist/SkyCut-<版本>-arm64.dmg` 通过；按上节真开 Finder 验背景、图标位置和 Retina。
- 涉及 UI 改动时按 `docs/testing/gui-smoke-testing.md` 做真实窗口验证

## 公开下载发布

官网按钮和软件包分开管理。`skycut.app` 使用固定入口 `https://skylu.ai/download/skycut`，
由个人站仓库 `skysf/skystudio` 的 `_redirects` 将有 / 无尾斜杠两个入口 302 到
`https://downloads.skylu.ai/skycut/SkyCut-<版本>-<内容标识>-arm64.dmg`。因此单独更新软件包不需要
重建 Vercel 官网，也不要在官网里写死版本 URL。

「已通过 CI 的 main」= 这个提交上 main 那一轮（push）的 `check-all` 绿了就算（用户 2026-11-13 定）。那一轮是短轮时
（树已经在 PR 那一轮原样验过，见「CI」一节「合并之后 main 上那一轮」），每组的摘要里写着是哪一轮 PR 的 CI 验的这棵树；
不另要求发版前再完整跑一轮。
Since 2026-11-17 a new merge cancels the older main runs (「CI」), so an older commit's run is usually cancelled: release
the newest, or re-run that commit's run (a re-run cancels nothing) and wait for green. A docs-only main merge's own green
`check-all` is sufficient too: its run either ran the full checks or, since 2026-12-10, was short because its exact tree
was scanned and a green full run checked the same code (its summary names both runs). For commits using the earlier
scan-only main workflow, a docs-only release commit also needs its newest code ancestor's green main run; re-run it if
cancelled.

流程：从已通过 CI 的干净 main 显式指定 `VERSION` 打包（since 2026-11-26 signed with the Developer ID and notarized: verify
the team and Gatekeeper's «Notarized Developer ID» per the acceptance checklist）；核对包内版本、
arm64、MCP 初始化与 ffmpeg 可运行，挂载 DMG 核对实际携带的 App。再复用 `scripts/r2.py`
上传新版本对象（凭证位置见该文件开头），从公开地址完整读回，比对大小与 SHA-256 后，
才在个人站隔离分支修改两条重定向，检查、PR 合并并等待 Cloudflare Pages 发布。
最后从固定入口实际下载核对新包。版本文件给 immutable 缓存，不能用新内容覆盖旧版本名。
上传前不要用公开正式 URL 探测“文件还不存在”：当前 CDN 会把 404 缓存 4 小时，HEAD
也会踩中；需要探测时用存储 API。发布对象带 DMG 内容哈希前缀，先上传、再访问公开 URL。
遇到已缓存的 404 时使用未被探测过的内容寻址版本对象，不扩大令牌权限或清空整个站点缓存。

**Tool vocabulary for Sky Studio** (since 2026-11-19, MCP-62): from the same commit and with the same VERSION as the package,
`VERSION=x.y.z scripts/export-tool-vocabulary.sh skycut-x.y.z.json` writes the file Sky Studio's content gate checks
published editing styles and craft cards against. Hand it to ops for the content root's `vocab/` folder, so new content is
checked against the build users have. Rules: [AI interface (MCP)](../architecture/ai-control-mcp.md) section 4 item 32.

发布守卫 `python3 scripts/check-release-download.py <本地已验证的.dmg> --url <候选直链>`
核对实际 HTTP 200、下载域名、大小和全文件 SHA-256；切换入口后不带 `--url` 再跑一次，
会经正式入口验证 302 后拿到的完整内容。任一不符非零退出，不把 206 局部下载算完整验证。
它不进每个 PR 的 check-all：CI 没有本地签名包，且未发布的候选不能要求线上已存在。
CDN 缓存属于外部状态，每次发布都要执行这条真实网络检查；反向验证见
[新下载地址的 404 缓存](../bugfixes/2026-11-05-release-download-cached-404.md)。

**The update feed** (since 2026-11-27, [App updates](../architecture/app-updates.md)): SkyCut finds a new release through
`https://skylu.ai/updates/skycut.json`, so every release publishes it, in this order:

1. Notes: 3–5 short lines per language in a JSON file, `{"zh-Hans": [...], "en": [...], "es": [...]}`; the user approves
   the Chinese, the AI writes English and Spanish.
2. After the DMG is uploaded and read back in full (above), smoke it on macOS 15 (below, since 2026-12-10). It must be
   green before step 4: a red or missing smoke means the feed doesn't change.
3. `scripts/write-update-feed.sh <verified.dmg> <its immutable URL on downloads.skylu.ai> notes.json skycut.json`. It reads
   the version, build and minimum macOS from the DMG's app, wants Gatekeeper's «Notarized Developer ID» for both, and
   writes only a feed SkyCut's own parser reads back field for field. Never the `/download/skycut` redirect.
4. The personal-site PR that moves the two `/download/skycut` redirects also adds `skycut.json` at `/updates/skycut.json`,
   with a no-cache `_headers` rule for `/updates/*`: the feed and the download entry go live together. The site's deploy
   workflow publishes `updates/` and its `scripts/check-site.mjs` checks that the feed names the redirect's DMG (since
   skystudio PR #25), so a later release only changes the two redirects and `updates/skycut.json`.
5. Once Cloudflare Pages has deployed it: `python3 scripts/check-release-download.py <verified.dmg> --feed` (the live feed,
   read as SkyCut reads it, names this DMG, which downloads whole with its size and SHA-256).

**Smoke on the oldest supported macOS** (since 2026-12-10, `.github/workflows/release-smoke.yml` +
`scripts/release-smoke/run.sh`). SkyCut's `LSMinimumSystemVersion` and the feed's `minimum_macos` are 15.0, but releases are
built on this Mac with its newest Xcode (27.2 from 0.18.81 on, 27.3 since 0.18.86) and nobody here has a macOS 15 Mac. A
GitHub-hosted `macos-15` runner (arm64, free for this public repository) takes the uploaded DMG instead. SDK 27.2 added a
weak `/usr/lib/swift/libswiftCompression.dylib` to the main binary (its `Vision` interface imports `Compression`; nothing in
`Sources/` does): weak, so the App starts without it, but only a launch proves the whole binary loads.

- What it checks, failing on any miss: the feed and the DMG fetched like the update client (no redirect followed, HTTP 200
  only, the feed at most 64 KB); the download's SHA-256 (and the feed's size); the DMG's stapled ticket and Gatekeeper's
  «Notarized Developer ID»; the App copied out with `ditto` to a scratch folder (no move-to-Applications question) passing
  `codesign --verify --deep --strict`, its stapled ticket and Gatekeeper; the version equal to the input; SkyCut,
  `skycut-mcp`, `skycut-web-motion` and ffmpeg arm64; the runner's macOS major equal to the App's `LSMinimumSystemVersion`
  major (a newer runner would prove nothing about the oldest macOS, an older one can't run it); ffmpeg and
  `skycut-web-motion` (`{}` → one line, exit 2) start; the App launched with `open -g` still alive after 45 s with an
  on-screen window of its own; `skycut-mcp`'s `initialize` (`skycut`, the version) and `tools/list` (more than 0 tools).
- Nothing of the package runs until it is verified: a failed ticket or Gatekeeper check on the DMG stops the run before it
  is mounted, and one on the App (or a failed `codesign`) before the first library load, helper or launch.
- Crash reports: once code of the bundle has run, every way the run ends (a pass, a failed check, a launch that never
  got a pid) waits up to 30 s for late reports and fails on any crash, hang or spin report of SkyCut or its helpers; they
  go into the artifact.
- Information only: the main binary's strong and weak libraries and whether each loads on that macOS; a screenshot.
- Run it once the DMG is on R2 (ops; the workflow takes only `https://downloads.skylu.ai/skycut/…` and 64 hex digits).
  Watch the run you dispatched, by its id: never the newest run of the list, which can be this workflow's run for an
  older DMG (a pull request's, or another dispatch). Its title names the version and the whole SHA-256 (the first 12
  digits are the ones in the DMG's name):

  ```
  START="$(date -u -v-1M +%Y-%m-%dT%H:%M:%SZ)"   # a minute early, in case this Mac's clock runs ahead of GitHub's
  gh workflow run release-smoke.yml --ref main -f dmg_url=https://downloads.skylu.ai/skycut/SkyCut-<version>-<hash>-arm64.dmg -f sha256=<SHA-256> -f version=<version>
  RUN="$(gh run list --workflow release-smoke.yml --event workflow_dispatch --json databaseId,createdAt,displayTitle --jq "[.[] | select(.createdAt >= \"${START}\" and .displayTitle == \"release-smoke <version> sha256 <SHA-256>\")][0].databaseId")"
  echo "${RUN}"   # empty or null: the run isn't listed yet, wait a few seconds and run the list again (never another id)
  gh run watch "${RUN}" --exit-status
  gh run view "${RUN}" --log | grep -E "\(SHA-256 <SHA-256>\), version <version>|✓ release smoke: SkyCut <version> launched"
  ```

- Reading it: exit 0 of `gh run watch` (the job «SkyCut on macOS 15» green) and both lines from the last command (the
  DMG with this SHA-256 and version, and «✓ release smoke: SkyCut <version> launched…») are the go for the feed (steps 3
  and 4). The job's summary lists the runner's macOS, the minimum, both Gatekeeper verdicts, the window count and the
  MCP tool count; the log has the library table. Red: the first ✗ line names the check; the artifact `release-smoke`
  holds the screenshot and any crash reports.
- It shares the five free macOS runners with CI: while a checks run holds all five, the smoke stays queued (PR #595's
  waited 11.5 min for a shard to finish). A job cancelled with no steps never got a runner (GitHub's capacity):
  `gh run rerun "${RUN}"`.
- A pull request that changes the workflow or `scripts/release-smoke/` runs it on the DMG the live feed names, so the
  smoke itself is proven on macOS 15 before it merges. `scripts/release-smoke/run.sh --feed --no-launch` (or with `--url`
  / `--sha256` / `--version`) checks everything before the launch on any Mac; without `--no-launch` it refuses to run
  outside a GitHub-hosted runner, because the release App would use that Mac's SkyCut data, preferences and keychain.

Pulling a bad release: publish a valid feed again, the one of the previous (older) version. Only that pulls it: never
remove the feed or break it, because a check that can't reach or read the feed lets a copy already staged install at the
next quit (offline Macs still update). What a valid older feed does and doesn't do:

- it stops new downloads of the bad release;
- a copy already staged on a Mac is removed at that Mac's next check, but installs at a quit that comes first (within a run
  that can be up to a day; after a relaunch it can't: a staged copy waits for that launch's first check, which removes it);
- a Mac that already installed the bad release keeps it: only a fixed, higher version cures it (SkyCut never downgrades).

Details: [App updates](../architecture/app-updates.md) §1. 0.18.68 has no updater: its users download the next release from
the website, and the updater works from that release on.

2026-11-05，用户明确授权替换旧下载包，发布 **0.18.57**：

- 构建源码：已通过 CI 的 main `6aa24d2de7479504edeb044e9748c2cefb105be2`。
- 产物：`SkyCut-0.18.57-arm64.dmg`，33,105,257 字节；原来的本地测试包保留，不将
  `0.18.56-local.*.officialfilm` 当成正式版本上传。
- SHA-256：`32b9118d79e509d6e02b937c50b7baa85c439a60feb1a60d00a0f807471bfd68`。
- 公开对象：`skycut/SkyCut-0.18.57-32b9118d79e5-arm64.dmg`，上传后完整下载回读一致。
- 本地包和 DMG 内 App 的深度签名校验通过，均钉在仓库原签名证书
  `76d275650223bc09efe7708900458dbdb0ab90ef`；未重建证书，未退回 ad-hoc。
- `hdiutil verify` 通过，挂载包与本地 App 主程序字节一致；包内 MCP 初始化报告
  `skycut` / `0.18.57`，ffmpeg 可运行，架构为 arm64。

2026-11-05，用户授权本机安装并更新下载入口，随森林主题发布 **0.18.58**：

- 构建源码：完整 CI 通过的 main `f9d5d63f71c3017af6a64bd19e148daca5e93488`，包含
  [主题 PR #315](https://github.com/skysf/SkyCut/pull/315)。
- 产物：`SkyCut-0.18.58-arm64.dmg`，33,122,665 字节；SHA-256：
  `a0e7ea78f9e5236c389db6bf455da05fc98c49aea4d4a26dc09d4a87aa3df141`。
- 公开对象：`skycut/SkyCut-0.18.58-a0e7ea78f9e5-arm64.dmg`，使用 immutable 缓存。
  先上传再从公开直链完整回读，大小、全文件 SHA-256 与本地 DMG 一致。
- `hdiutil verify`、本地 App 与挂载包内 App 的深度签名均通过；原固定证书不变。
  两份主程序字节一致，均含主题偏好标记；MCP 初始化报告 `skycut` / `0.18.58`，
  ffmpeg 可运行，架构为 arm64，包内授权声明为当前 AGPL-3.0。
- 本机 `/Applications/SkyCut.app` 已替换为同一构建并重新打开原工程；工程文件字节
  不变、录屏权限仍为 granted，原 App 保留在本机临时备份目录。原生窗口确认森林色
  和新图标，`get_settings` 报告当前与默认主题均为 `forest`。
- 个人站的两条固定下载入口由
  [skystudio PR #13](https://github.com/skysf/skystudio/pull/13) 更新，网站页面与 Vercel
  官网构建未改变。每次发布仍须执行上述固定入口的完整下载守卫。

2026-11-06，用户拍板发版，发布 **0.18.59**（发版与验收事实由 Claude 提供）：

- 构建源码：已通过 CI 的 main `81b6ca887c00663f7e7d9de5dfb4f4b1a76e2a37`，包含
  #319、#321–#323 的客户端改动；用 `VERSION=0.18.59 arch -arm64 /bin/bash scripts/build-app.sh` 打包。
- 产物：`SkyCut-0.18.59-arm64.dmg`，33,154,366 字节；SHA-256：
  `6b510389d6681154c76f1a8874a03e56383a0d348964a04d63f2d5e471d58b30`。
- App 为 arm64，Info.plist 版本为 `0.18.59`。签名仍钉在原固定证书
  `76d275650223bc09efe7708900458dbdb0ab90ef`，没有退回 ad-hoc；本地 App 与挂载 DMG 内
  App 的深度签名校验均通过。`hdiutil verify` 通过，挂载包内主程序与本地构建字节一致。
- MCP 初始化报告 `skycut` / `0.18.59`；ffmpeg 能运行，ffmpeg 与 `skycut-mcp` 均为 arm64，
  包内授权声明为当前 AGPL-3.0。新增字符串 `machine_limit_reached`、
  `Open Sky Studio to update your payment method`、`Open Sky Studio to renew SkyCut Pro` 均在包内。
- 公开对象：`skycut/SkyCut-0.18.59-6b510389d668-arm64.dmg`，使用 immutable 缓存。
  先上传，再用 `scripts/check-release-download.py --url` 从公开直链完整读回，大小与 SHA-256 一致。
- 个人站 [skystudio PR #14](https://github.com/skysf/skystudio/pull/14)（合并提交 `6cd9103`）
  将 `/download/skycut` 两条重定向改到新对象，Cloudflare Pages 部署成功。之后不带 `--url`
  再跑 `scripts/check-release-download.py`，经固定入口 302 拿到的完整内容与本地 DMG 一致。
- 发版时 SkyCut 正在运行，本机 `/Applications/SkyCut.app` 没有替换，仍为 `0.18.58`。
  没有打 git tag，也没有创建 GitHub release，与 0.18.57 / 0.18.58 的做法一致。

2026-11-06，随 DMG 安装引导背景发布 **0.18.60**（发版与验收事实由 Claude 提供）：

- 构建源码：已通过 CI 的 main `83e02b0`（[PR #327](https://github.com/skysf/SkyCut/pull/327)：DMG 用双语 Retina
  安装引导背景和固定 Finder 布局取代旧 txt）；App 本身只有版本号变化。
- 产物：`SkyCut-0.18.60-arm64.dmg`，33,404,452 字节；SHA-256：
  `5a2cfd505e53f659d5f86730bf9956bf3cb6e1315ecddaa20b704988727edf53`。签名仍钉在原固定证书。
- 公开对象：`skycut/SkyCut-0.18.60-5a2cfd505e53-arm64.dmg`，immutable 缓存，先上传、从公开直链完整读回一致；
  个人站 [skystudio PR #15](https://github.com/skysf/skystudio/pull/15)（合并提交 `c4ce149`）切换两条入口，
  之后经固定入口完整下载核对一致。
- 当天录「如何在 Mac 上安装 SkyCut」教程时，本机正式版从 0.18.58 经这个 DMG 装成 0.18.60。

2026-11-06，用户拍板发版，发布 **0.18.61**（发版与验收事实由 Claude 提供）：

- 构建源码：已通过 CI 的 main `b69414c8a5474b477cb20dee3d6b8412e42cfdbb`，包含
  [#328](https://github.com/skysf/SkyCut/pull/328)（录屏账本按 bundle id 分开，正式版和测试版不再互相接管录制）与
  [#330](https://github.com/skysf/SkyCut/pull/330)（录屏结束在界面和 MCP 都说清结果）；
  用 `VERSION=0.18.61 arch -arm64 /bin/bash scripts/build-app.sh` 打包。
- 产物：`SkyCut-0.18.61-arm64.dmg`，33,437,051 字节；SHA-256：
  `caa5f05092b77c07579c56b481188369633071ed8279371cb2b22abc2e142ee1`。
- App、ffmpeg、`skycut-mcp` 均为 arm64，Info.plist 版本为 `0.18.61`；签名钉在原固定证书
  `76d275650223bc09efe7708900458dbdb0ab90ef`，本地 App 与挂载 DMG 内 App 的深度签名校验均通过。
  `hdiutil verify` 通过，挂载包内主程序和 `skycut-mcp` 与本地构建字节一致；`scripts/check-dmg.sh` 通过。
- MCP 初始化报告 `skycut` / `0.18.61`；ffmpeg 8.1 能运行；新增字符串 `Open recorded project` 在包内。
- 公开对象：`skycut/SkyCut-0.18.61-caa5f05092b7-arm64.dmg`，immutable 缓存。先上传，再用
  `scripts/check-release-download.py --url` 从公开直链完整读回，大小与 SHA-256 一致。
- 个人站 [skystudio PR #16](https://github.com/skysf/skystudio/pull/16)（合并提交 `d887716`）把两条入口改到新对象，
  Cloudflare Pages 部署成功；不带 `--url` 再跑一次，经固定入口 302 拿到的完整内容与本地 DMG 一致。
- 本机 `/Applications/SkyCut.app` 和 `/Applications/SkyCut Beta.app`（同一构建经 `build-beta-app.sh`）都换成 0.18.61，
  旧的两份进了废纸篓；两边 `get_status` 都报 `0.18.61`、Pro、录屏授权 granted。
- 实机回归：测试版录屏时打开正式版，录制照常进行到停止（105 秒，修复前约 30 秒就失败）；测试版账本只在
  `Application Support/com.srtflow.SrtFlow.beta/`，共用的 `SrtFlow/` 下没有账本。按时长停止的录制，`get_job`
  报存到哪个文件、入轨到哪个工程哪个 clip、谁停的；之后再调 `record_screen action=stop` 返回 `already_stopped`
  和同一份结果，不再说什么都没录到。
- 没有打 git tag，也没有创建 GitHub release，做法同前。

2026-11-07，随全部图片模型和角色系统发布 **0.18.62**。用户授权「完成剩下的」，发版与验收事实由 Claude 提供。

构建：
- 源码：已通过 CI 的 main `5edfed3e6c3c0999718ccb2bd989f3bcfd4352da`，包含两个 PR：
  - [#334](https://github.com/skysf/SkyCut/pull/334)：图片换角度、放大，以及生成图片按实际字节定扩展名；
  - [#336](https://github.com/skysf/SkyCut/pull/336)：角色的 `list_characters` / `get_character` / `manage_characters`。
- 打包命令：`VERSION=0.18.62 arch -arm64 /bin/bash scripts/build-app.sh`。
- MCP 清单 58 个工具，总长度在用户 2026-11-07 抬到的 110,000 字以内。

产物：
- `SkyCut-0.18.62-arm64.dmg`，33,695,016 字节；SHA-256：`70a81b192e80912c8a00fe4f7c2d68f25943a255e64df3d5ff68aee35c41519e`。

校验：
- 包：
  - `hdiutil verify` 通过；
  - Info.plist 版本 `0.18.62`；
  - App 主程序、ffmpeg、`skycut-mcp` 均为 arm64。
- 签名：
  - 钉在原固定证书 `76d275650223bc09efe7708900458dbdb0ab90ef`；
  - 挂载 DMG 里的 App 深度签名校验通过。
- 字节一致：DMG 里的三份二进制与本机安装的 `/Applications/SkyCut.app` 逐字节相同。
- 运行：
  - MCP 能初始化；
  - ffmpeg 8.1 能运行；
  - `scripts/check-dmg.sh` 通过。

发布：
- 公开对象：`skycut/SkyCut-0.18.62-70a81b192e80-arm64.dmg`，immutable 缓存。
- 先上传，再用 `scripts/check-release-download.py --url` 从公开直链完整读回，大小与 SHA-256 一致。
- 个人站 [skystudio PR #17](https://github.com/skysf/skystudio/pull/17)（合并提交 `645c73e`）把两条入口改到新对象，约 30 秒后 Cloudflare Pages 生效。
- 不带 `--url` 再跑一次，经固定入口 302 拿到的完整内容与本地 DMG 一致；带尾斜杠的入口 302 到同一个对象。

安装：
- 本机 `/Applications/SkyCut.app` 和 `/Applications/SkyCut Beta.app` 都是 0.18.62。测试版用 `build-beta-app.sh` 打包，同一把证书。

真积分验收：
- 见[全部图片模型与角色系统的真积分验收](../reports/2026-11-07-image-models-and-characters-smoke.md)。
- 新图片模型、换角度和角色全部成功，共 208 积分。
- 图片放大坏在 Sky Studio 的服务商（Google 下线了 Imagen 放大），已退款。当天 Sky Studio PR #243 换成 fal SeedVR2 并受控发布，补测 x2 / x3 通过。

升级时的钥匙串：
- 装上新版后第一次读 Sky Studio Key 会弹钥匙串框要登录密码，原因是没有 Team ID，钥匙串分区名单按构建的代码哈希记。
- 这次 AI 调用一直等在框后面，详见同一份报告。
- 要点「始终允许」，否则每次启动都会再问。

没有打 git tag，也没有创建 GitHub release，做法同前。

2026-11-08，修完 0.18.62 验收里发现的问题，发布 **0.18.63**。用户 2026-11-07 说「把你发现的问题都优化了，按照你的建议来」，并决定暂不买 Apple 开发者账号。发版与验收事实由 Claude 提供。

构建：
- 源码：已通过 CI 的 main `29d811cf42abca07ea340efca967a9486e7b783a`，包含两个 PR：
  - [#340](https://github.com/skysf/SkyCut/pull/340)：角色精简列表、换角度 / 放大的成品按源图起名、结束的任务不报阶段、角色正常完成的说法、图片宽高从文件读；
  - [#341](https://github.com/skysf/SkyCut/pull/341)：新构建启动不弹钥匙串框、AI 调用不等框、每个构建提示一次。
- 打包命令：`VERSION=0.18.63 arch -arm64 /bin/bash scripts/build-app.sh`。

产物：
- `SkyCut-0.18.63-arm64.dmg`，33,703,436 字节；SHA-256：`d70e816f5e47319d827be05da5f3fc52a24b151863df89b346044e624f4b917b`；App 的 CDHash `6d5415ca…`。

校验：
- 包：
  - `hdiutil verify` 通过；
  - Info.plist 版本 `0.18.63`；
  - 主程序、ffmpeg、`skycut-mcp` 均为 arm64，挂载包里的三份与 `dist/SkyCut.app` 逐字节相同。
- 签名：
  - 钉在原固定证书 `76d2…90ef`，深度签名校验通过；
  - `TeamIdentifier=not set`，和以前一样。
- 运行：
  - MCP 初始化报告 `skycut` / `0.18.63`；
  - ffmpeg 8.1 能运行；
  - 新提示条的文案在包内；
  - `scripts/check-dmg.sh` 通过。

发布：
- 公开对象：`skycut/SkyCut-0.18.63-d70e816f5e47-arm64.dmg`，immutable 缓存。
- 先上传，再用 `--url` 完整读回一致。
- 个人站 [skystudio PR #18](https://github.com/skysf/skystudio/pull/18)（合并提交 `cb05b01`）切换两条入口；不带 `--url` 经固定入口完整下载一致，带尾斜杠的入口 302 到同一个对象。

安装：
- 本机正式版和测试版都换成 0.18.63，测试版的 identifier 是 `com.srtflow.SrtFlow.beta`，同一把证书；旧的两份进了废纸篓。

升级时的钥匙串（实测）：
- 启动没有系统框，`get_status` 报 `keychain_permission: "required"`，AI 的付费工具立刻回恢复步骤。
- 用户点提示条的「允许…」、输登录密码、选「始终允许」之后，分区名单加上了这一构建。
- 重开同一构建不再问。
- 详见 [钥匙串的 bugfix](../bugfixes/2026-11-07-keychain-prompt-blocks-ai-calls.md)「实机验证」。

真积分验证 #340（28 积分）：角色列表 28 条 10,786 字（原来 79,969 字），换角度成品叫 `<源图名> angle.png`，图片宽高从文件读，结束的任务不报阶段。

没有打 git tag，也没有创建 GitHub release，做法同前。

2026-11-10，发布声音功能的中间版 **0.18.64**。Sky Studio 的声音服务当晚上线后，装着的 0.18.63 用不了 Sky Studio 的克隆和云端旁白。用户选了「中间版」并批准发版：声音 PR 6（声音库的 MCP 工具）和 PR 3–5 的审查修正一合进 main 就打包，先把 AI 旁白和用自己的声音克隆恢复；声音库界面（PR 8）、全部权限的长期授权（PR 7）、右键换声音（PR 9）下一版再发。发版与验收事实由 Claude 提供。

构建：
- 源码：main `d50b1db31aad8aa34b4baadf64de97a788910bf6`，等这个提交 push 那一轮 CI（5 组 + `check-all`）全绿才打包。0.18.63 之后合进来的客户端改动：
  - 声音：#345、#349、#353（声音目录合同，对齐 Sky Studio）；#346、#350（克隆的参考录音）；#355（PR 3：先整段报价再回任务号，预设声音按名字）；#364（PR 4：按池领槽，几批同时交）；#361（PR 5：旁白的字幕时间）；#362（PR 6：`list_voices` / `manage_voices`，用声音库的声音读稿）；#365（PR 3–5 的审查修正：付过钱的旁白不再卡住）；
  - 说明书 `skycut_guide`：#344、#348、#351、#354、#358；
  - #352：视频模型目录跟 Sky Studio（Omni 1.2，撤下 Veo 3.1 Pro）。
- 在单独的 worktree 里打包：`VERSION=0.18.64 arch -arm64 /bin/bash scripts/build-app.sh`，冷编 Release 约 10 分钟。
- worktree 里没有 `vendor/ffmpeg`：先用 `FFMPEG_LOCAL=<主 checkout>/vendor/ffmpeg scripts/vendor-ffmpeg.sh` 拷进来并校验，和以前各版是同一个 ffmpeg 8.1。

产物：
- `SkyCut-0.18.64-arm64.dmg`，34,202,304 字节；SHA-256：`42a6bdac2af15ffa182b7a06b45efb19eceb98bc1bd7512f4b1474a3f317c771`；App 的 CDHash `13fd8329…`。

校验：
- 包：
  - `hdiutil verify` 通过；
  - Info.plist 版本 `0.18.64`；
  - 主程序、ffmpeg、`skycut-mcp` 均为 arm64；挂载包里的整个 App 与 `dist/SkyCut.app` 逐字节相同（`diff -r`）。
- 签名：
  - App 和两个 Helpers 都钉在原固定证书 `76d2…90ef`，本地和挂载包内的深度签名校验都通过；
  - `TeamIdentifier=not set`，和以前一样。
- 运行：
  - 挂载包里的 `skycut-mcp` 初始化报告 `skycut` / `0.18.64`。socket 指到不存在的路径，碰不到正在运行的 0.18.63；
  - 清单 61 个工具，`skycut_guide` 排第一，`list_voices`、`manage_voices` 都在；
  - ffmpeg 8.1 能运行；
  - `voice_library_unavailable`、`estimated_split_line_indices` 等新字符串在包内；
  - `scripts/check-dmg.sh` 通过。

发布：
- 公开对象：`skycut/SkyCut-0.18.64-42a6bdac2af1-arm64.dmg`，immutable 缓存。
- 先上传，再用 `--url` 从公开直链完整读回一致。
- 个人站 [skystudio PR #19](https://github.com/skysf/skystudio/pull/19)（合并提交 `38ad76c`）切换两条入口，Cloudflare Pages 部署成功。
- 不带 `--url` 经固定入口完整下载一致；带尾斜杠的入口 302 到同一个对象。

安装：
- 发版时正式版在运行，`/Applications/SkyCut.app` 没有替换，仍是 0.18.63。
- 测试版换成 0.18.64：
  - `build-beta-app.sh` 从同一构建打包，同一把证书；
  - 去掉签名后，三份二进制与正式版逐字节相同；
  - 旧的进了废纸篓；只装好，没有启动。

升级时的钥匙串：
- 新构建第一次读 Sky Studio Key 时，要用户点提示条的「允许…」、输登录密码、选「始终允许」。和 0.18.63 一样，见[钥匙串的 bugfix](../bugfixes/2026-11-07-keychain-prompt-blocks-ai-calls.md)。
- 写这份记录时，这一步还没做。

没有打 git tag，也没有创建 GitHub release，做法同前。

2026-11-11，声音功能的 SkyCut 这一半全部合完，发布 **0.18.65**。用户睡前授权完成全部任务（含发版），2026-11-11 早上说「release skycut 0.18.65」。发版与验收事实由 Claude 提供。

构建：
- 源码：main `dfe6f7c42c72943dc69f14b3bcc069d47dfaad24`，这个提交 push 那一轮 CI（5 组 + `check-all`）全绿。0.18.64 之后合进来的客户端改动：
  - 声音：#367（PR 8：设置里的声音库、声音选择器、新建 / 设计声音）；#370（PR 7：全部权限下记长期授权，声音那几件事不再问）；#374（PR 9：`change_voice` 和片段右键「换成我的声音…」）；#372（`manage_voices` 的 `language` 可选，不给就本机识别）；#375（声音库审查的修正：收费单只下一次、账只记一次）；#379（设计声音的报价写出用的模型）；#371（AI 干活时不被 App Nap 降速，停下的旁白逐批说清）；
  - 说明书 `skycut_guide`：#359、#360（两批工具换成短名片 + 说明书主题）；#376（全清单收回 100,000）；
  - #373（花积分之前，用户原话没点名规格就照常先问）；#377（连接 Codex 时写进它的参数定义字节上限）；#380（进程内冒烟驱动的 `voice` 一步，声音库和变声的几个对话框挂上驱动的钩子）。
- 在单独的 worktree 里打包：`VERSION=0.18.65 arch -arm64 /bin/bash scripts/build-app.sh`，冷编 Release 288 秒。
- worktree 里没有 `vendor/ffmpeg`：先用 `FFMPEG_LOCAL=<主 checkout>/vendor/ffmpeg scripts/vendor-ffmpeg.sh` 拷进来并校验，SHA-256 与主 checkout 那份相同，还是同一个 ffmpeg 8.1。

产物：
- `SkyCut-0.18.65-arm64.dmg`，34,739,523 字节；SHA-256：`4e959bb1007c90511b9b23d801d0590e1dfe2bd13bdc50496431f2dd98ed35da`；App 的 CDHash `6a307aac…`。

校验：
- 包：
  - `hdiutil verify` 通过；
  - Info.plist 版本 `0.18.65`，麦克风的用途说明是 #367 改的那一版（录屏的解说、新建声音时录样音）；
  - 主程序、ffmpeg、`skycut-mcp` 均为 arm64；挂载包里的整个 App 与 `dist/SkyCut.app` 逐字节相同（`diff -r`）。
- 签名：
  - App 和两个 Helpers 都钉在原固定证书 `76d2…90ef`，本地和挂载包内的深度签名校验都通过，打包日志里没有退回 ad-hoc 的警告；
  - `TeamIdentifier=not set`，和以前一样。
- 运行：
  - 挂载包里的 `skycut-mcp` 初始化报告 `skycut` / `0.18.65`。socket 指到不存在的路径、不许拉起 App，碰不到正在运行的正式版；
  - 清单 62 个工具，`skycut_guide` 排第一，`change_voice`、`list_voices`、`manage_voices` 都在；全清单按 `CatalogBudget` 的量法（带外壳的 UTF-16）是 98,443，在 100,000 以内；
  - ffmpeg 8.1 能运行；
  - `voice_convert_source`、`voices/consent-grant`、`language_undetected`、`overrides_not_applied`、`unknown_line_indices` 和 App Nap 那句活动说明都在包内；
  - `scripts/check-dmg.sh` 通过。DMG 的图稿和 Finder 模板自 0.18.60 起没改。

发布：
- 公开对象：`skycut/SkyCut-0.18.65-4e959bb1007c-arm64.dmg`，immutable 缓存。
- 先上传，再用 `--url` 从公开直链完整读回一致。
- 个人站 [skystudio PR #20](https://github.com/skysf/skystudio/pull/20)（合并提交 `5d91143`）切换两条入口，Cloudflare Pages 部署成功。
- 不带 `--url` 经固定入口完整下载一致；带尾斜杠的入口 302 到同一个对象。

安装：
- 发版时正式版在运行（0.18.64，2026-11-10 晚上换上的），先没有替换。用户退出之后，同一天从这个 DMG 换成 0.18.65，和 DMG 里的 App 逐字节相同（`diff -r`），旧的进了废纸篓。
- 换的时候两个 Codex 会话的 `skycut-mcp` 还是旧包里的，照常跑着、没有停：它们下一次调用时从 App 拿新清单（`MCPCatalogSync`）。
- 测试版换成 0.18.65：
  - `build-beta-app.sh` 从同一构建打包，同一把证书；
  - 去掉签名后，三份二进制与正式版逐字节相同；
  - 旧的进了废纸篓；只装好，没有启动。

升级时的钥匙串：
- 新构建第一次读 Sky Studio Key 时，要用户点提示条的「允许…」、输登录密码、选「始终允许」。和 0.18.63 一样，见[钥匙串的 bugfix](../bugfixes/2026-11-07-keychain-prompt-blocks-ai-calls.md)。
- 写这份记录时，这一步还没做。

没有打 git tag，也没有创建 GitHub release，做法同前。

2026-11-11，修完 0.18.65 之后发现的问题，发布 **0.18.66**。用户上午说「0.18.66 no rush, go on the public and my Mac when all bug and issues are fixed」，之后又说「修完直接合，然后发 0.18.66」。发版与验收事实由 Claude 提供。

构建：
- 源码：main `d74aacf402a743a763e2511865b54539827bf69f`，这个提交 push 那一轮 CI（5 组 + `check-all`）全绿。0.18.65 之后合进来的客户端改动：
  - #386（钥匙串只是慢时，AI 收到「过几秒同样的调用再来一次」，不再被叫去让用户点「允许…」）；#387（SkyCut 重启之后接着跟在建的声音库那一单，不再问一遍价、多记一笔）；#383（`set_settings` 的回答里两处长期授权说的是同一件事）；
  - 界面：#388（系统深色 + 森林色时提示是浅底深字）；#389（森林色的提示外面不再套一圈直角方框）；#390（系统深色时森林色切经典色，开着的窗口整个跟着变）；
  - #391（预览的音频引擎停着 2 分钟没人用就停图，Mac 能空闲睡眠、App Nap 生效；用户回到 SkyCut 就在后台先起好）；
  - 其余合进来的只有文档和报告：#382、#385（0.18.65 的发布记录）、#384（声音真实冒烟的 AI 工具那一半）。
- 在单独的 worktree 里打包：`VERSION=0.18.66 arch -arm64 /bin/bash scripts/build-app.sh`，Release 编译 244 秒（整个脚本 260 秒）。
- `vendor/ffmpeg` 还是 0.18.65 时从主 checkout 拷进来的那份，SHA-256 与主 checkout 相同，同一个 ffmpeg 8.1。

产物：
- `SkyCut-0.18.66-arm64.dmg`，34,481,396 字节；SHA-256：`ed755d81d1b766baebf0a2a29903a3042785c7939be0d6fed0c647e14cf5890b`；App 的 CDHash `05d6fc08…`。

校验：
- 包：
  - `hdiutil verify` 通过；
  - Info.plist 版本 `0.18.66`；
  - 主程序、ffmpeg、`skycut-mcp` 均为 arm64；挂载包里的整个 App 与 `dist/SkyCut.app` 逐字节相同（`diff -r`）。
- 签名：
  - App 和两个 Helpers 都钉在原固定证书 `76d2…90ef`，本地和挂载包内的深度签名校验都通过，打包日志里没有退回 ad-hoc 的警告；
  - `TeamIdentifier=not set`，和以前一样。
- 运行：
  - 挂载包里的 `skycut-mcp` 初始化报告 `skycut` / `0.18.66`。socket 指到不存在的路径、不许拉起 App，碰不到正在运行的正式版；
  - 清单 62 个工具，`skycut_guide` 排第一；全清单 98,443（带外壳的 UTF-16），和 0.18.65 一样：这一批没有改工具清单；
  - ffmpeg 8.1 能运行；
  - `scripts/check-dmg.sh` 通过。
- 这一批的改动都在包里（和 0.18.65 的主程序比，新包有、旧包没有）：
  - #386：给 AI 的「The macOS keychain has not answered SkyCut yet…」；#387：在建单的 UserDefaults 键 `SrtFlow.skystudio.voiceLibraryOrders.v1`；
  - #388：提示面板设外观用到的 `setAppearance:`、`appearanceNamed:`（0.18.65 的主程序里一处都没有）；#390：`SystemColorScheme`、KVO 的 `effectiveAppearance`；
  - #391：`srtflow.audio-engine.idle-log`、`srtflow.audio-engine.start`、`running-but-stopped` 和停图 / 起图的日志；
  - #389、#383 不带新字符串，查构建产物：发出去的主程序和 Release 构建产物 `strip -xS` 之后 38 个 section 逐字节相同（只差 `__LINKEDIT` 和签名的大小）。产物的符号里有 #389 的 `TooltipContent.bubble`，提示宿主的类型在 `AppThemeModifier` 外面再套 `_ClipEffect<RoundedRectangle>`（裁切在主题外面）；反汇编 `set_settings` 的 async 片段，`modeChanged` 返回之后才 `snapshot("all")`（#383 的顺序）。
- 没做的：只能用真鼠标过的人工清单（系统深色 + 森林色时鼠标停在按钮上看提示、来回切主题看开着的窗口）这次发版没有实机过：发版时用户在主屏录课，不能动屏幕。

发布：
- 公开对象：`skycut/SkyCut-0.18.66-ed755d81d1b7-arm64.dmg`，immutable 缓存。
- 先上传，再用 `--url` 从公开直链完整读回一致。这次上传很慢（经本机的代理，34 MB 约 13 分钟），没有出错。
- 个人站 [skystudio PR #21](https://github.com/skysf/skystudio/pull/21)（合并提交 `f1c4c04`）切换两条入口，Cloudflare Pages 部署成功。
- 不带 `--url` 经固定入口完整下载一致；带尾斜杠的入口 302 到同一个对象。

安装：
- 发版时本机没换：用户在用正式版 0.18.65 录课（Codex 在操作它，`/Applications/SkyCut.app` 的主程序和三个 `skycut-mcp` 都在跑）。
- 同一构建的测试版已经打好（`build-beta-app.sh`，同一把证书，去掉签名后三份二进制与正式版逐字节相同）。
- 录完课用户同意换之后，等用户自己退出正式版（23:10:51）再换（23:11:15）：没有替用户退出、没有 kill。正式版和测试版都是 0.18.66（build 1），
  两个都过 `codesign --verify --deep --strict`，App、`skycut-mcp`、ffmpeg 都是钉着的那把证书，正式版的 CDHash 就是上面的 `05d6fc08…`；
  旧包在废纸篓（`SkyCut-0.18.65.app`、`SkyCut Beta-0.18.65.app`）。换完两个都没启动，新构建第一次读 Key 的钥匙串授权留给用户。
  换的时候 Codex 的两个 `skycut-mcp` 还在跑旧的那份，下一次调用时在后台拉起的是 `/Applications` 里的 0.18.66。

升级时的钥匙串：
- 换上之后，新构建第一次读 Sky Studio Key 时，要用户点提示条的「允许…」、输登录密码、选「始终允许」。和 0.18.63 一样，见[钥匙串的 bugfix](../bugfixes/2026-11-07-keychain-prompt-blocks-ai-calls.md)。

没有打 git tag，也没有创建 GitHub release，做法同前。

2026-11-20, nine days and 143 merges after 0.18.66, publish **0.18.67**. The user's OK that evening: 「发布 0.18.67 (Recommended)」
(the public link still served 0.18.66 from 11-11). Release and verification facts by Claude.

Build:
- Source: main `ea1beed540cf6b8674957c392345291ed845133a` (#546). That commit's own main run (all five shards and
  `check-all`, full checks) was green. Client changes since 0.18.66, PRs #392–#546, in short:
  - sound: joins across a cut with `set_transition` `sound` (#435, #439); ducking under speech with `set_track`
    `duck_others_db` (#475, #486); a clip's voice-band cut, `edit_clip` `voice_band_db` and its inspector slider (#479,
    #491, #537); `listen` per layer, voice masking and source-sound words (#431, #433, #456, #458); music accents and
    `hit_at` (#477); saved sound roles (#515, #524); true peaks (#448);
  - the web-motion renderer, helper `skycut-web-motion`, and stored motion clips (#443, #460, #465, #470, #472, #489,
    #494); motion presets (#434); canvas shape changes keep clips, texts and shapes (#445, #451, #463, #466);
  - saved project versions around AI rounds (#440); `inspect_video` delivery checks and stray frames (#438, #459, #481,
    #540); Sky Studio's editing styles and craft cards (#519, #538);
  - files: project writes, export folders and every open / save window off the main thread, and nothing replaced or
    deleted without confirmation (#478, #482, #484, #485, #488, #490, #495–#497, #500, #504, #507, #508, #512, #516);
  - playback: picture and sound start together after a pause, a hover, an edit and the idle stop (#499, #521, #531,
    #539);
  - the DMG install window in six languages with one guide link (#545).
- Packaged in its own worktree: `VERSION=0.18.67 arch -arm64 /bin/bash scripts/build-app.sh`. The Release compile took
  403 s, the whole script about 7.5 minutes; free disk went from 7.8 GiB to 6.8 GiB.
- `vendor/ffmpeg` came from the main checkout through `FFMPEG_LOCAL=… scripts/vendor-ffmpeg.sh`. Its SHA-256 matches the
  main checkout's: the same ffmpeg 8.1.

Product:
- `SkyCut-0.18.67-arm64.dmg`, 42,359,249 bytes; SHA-256
  `2fac9551c5ec3e59f2cc66ad78d007693c6b2fbdd6f0097f4cfad786bc4acdc9`; the App's CDHash `ce7941d5…`.

Checks:
- Package:
  - `hdiutil verify` passes;
  - Info.plist version `0.18.67` (build 1);
  - the main binary, ffmpeg, `skycut-mcp` and `skycut-web-motion` are all arm64;
  - the App in the mounted DMG is byte for byte the same as `dist/SkyCut.app` (`diff -r`).
- Signing:
  - the App and its three helpers are signed with the pinned certificate `76d2…90ef`;
  - the deep, strict signature check passes locally and in the mounted DMG; the build log has no ad-hoc warning;
  - `TeamIdentifier=not set`, as before.
- Running:
  - the mounted `skycut-mcp` initializes as `skycut` / `0.18.67`. Its socket pointed at a missing path and it was not
    allowed to launch the App, so it never reached the SkyCut that was running;
  - the catalog has 64 tools, `skycut_guide` first;
  - ffmpeg 8.1 runs;
  - names from this batch are in the new main binary and absent from 0.18.66's: `duck_others_db`, `voice_band_db`,
    `craft_cards`, `sound_role`, `set_motion`, `ProjectVersionStore`.
- DMG: `scripts/check-dmg.sh <dmg>` passes. The background TIFF, read out of the mounted DMG, shows all six languages
  and `www.skycut.app/docs`.
- Not done: the manual checklists that need a real mouse were not run for this release.

Publish:
- Public object: `skycut/SkyCut-0.18.67-2fac9551c5ec-arm64.dmg`, immutable cache.
- Uploaded first (10 s), then read back in full from the public direct link with `--url`: the same size and SHA-256.
- Personal site [skystudio PR #22](https://github.com/skysf/skystudio/pull/22) (merge commit `3283885`) switched both
  entries; Cloudflare Pages deployed it about 30 s after the merge.
- Without `--url`, the full download through the stable entry matches; the trailing-slash entry 302s to the same object.

Tool vocabulary for Sky Studio:
- `VERSION=0.18.67 scripts/export-tool-vocabulary.sh skycut-0.18.67.json` from the same commit: 64 tools, 69 guide
  topics, 788 known names, sources not dirty.
- The file is in the content root's `vocab/` folder; that folder was new, and it holds only this file.

Install:
- `/Applications/SkyCut.app` was not replaced: it was running (a local build, `0.18.66-local.20261120.81bb330e`, started
  23:09), and SkyCut is never quit for the user. The Beta stays 0.18.66; this release did not ask for it.
- `mdfind` for `com.srtflow.SrtFlow` listed nothing. Spotlight on this Mac was dropping apps that day; the packaging
  is not the cause.

升级时的钥匙串：
- When 0.18.67 replaces the installed copy, its first read of the Sky Studio Key needs the user to click the banner's
  「允许…」, enter the login password and choose 「始终允许」, as for 0.18.63 (see the
  [keychain bugfix](../bugfixes/2026-11-07-keychain-prompt-blocks-ai-calls.md)).

No git tag and no GitHub release, as before.

2026-11-26, publish **0.18.68**, the first public build signed with the Developer ID and notarized by Apple. The user's
OK that day, after installing the notarized build by hand: 「都没有问题了。 更新下 网页的下载链接，还有网页也要是新的icon，」.
Release and verification facts by Claude.

Build:
- Source: main `d3a6c9712ecd93c805e40029e8b2fc7197430285` (#562). Its main run 45794684793 was green (all five shards and
  `check-all`); it was the short run, the tree verified by the merge slot's run 45791520022 on `merge-slot/pr-562`.
  Client changes since 0.18.67, PRs #547–#562, in short:
  - signing: the Developer ID of team 26TVX3S9FR, the hardened runtime and notarization (#556);
  - installing: the DMG window without the Open Anyway step, no halos and a still drag hint (#558, #560); SkyCut offers
    to move itself into Applications when it runs from the installer disk (#559); the forest-green app icon (#561);
    zh-Hans names Finder 访达 like Apple (#562);
  - Sky Studio: change a voice directly and `separation_failed` (#548); interrupted uploads retried (#549); reference
    images fitted to the model's published limits, one total shared among them (#550, #551); a paid result's interrupted
    download resumed, never paid twice (#554); which limit stopped a paid request (#555); asking once at the 5th
    identical paid request in a row (#557).
- `VERSION=0.18.68 arch -arm64 /bin/bash scripts/build-app.sh` in the main checkout: R13 had built this commit there that
  afternoon, so the Release compile had nothing to do (0.6 s) and the script's time went to the two notarizations.

Product:
- `SkyCut-0.18.68-arm64.dmg`, 42,431,367 bytes; SHA-256
  `b37d9f1070772869e9b9c6e0e359cc9c994e149e976d080cd5cc40e6db70f3f8`; the App's CDHash `0367be21…`.
- Notarization: the App, submission `3310946b-05f5-49d0-9d69-949daddcc1c1`; the DMG, submission
  `575c292f-7b58-49aa-8866-d8524d34e015`; both Accepted and stapled.

Checks:
- Package:
  - `hdiutil verify` passes;
  - Info.plist version `0.18.68` (build 1);
  - the main binary, ffmpeg, `skycut-mcp` and `skycut-web-motion` are all arm64;
  - the App in the mounted DMG is byte for byte the same as `dist/SkyCut.app` (`diff -r`).
- Signing:
  - the App and its three helpers: `Developer ID Application: TIANYU LU (26TVX3S9FR)` → Developer ID Certification
    Authority → Apple Root CA, `TeamIdentifier=26TVX3S9FR`, `flags=0x10000(runtime)`, a secure timestamp; the designated
    requirement names `certificate leaf[subject.OU] = "26TVX3S9FR"`;
  - the deep, strict signature check passes locally and in the mounted DMG; the build log says «Signature verified
    (developer-id, hardened runtime)» and has no ad-hoc warning;
  - `spctl` gives `source=Notarized Developer ID` for the App, the DMG and the mounted App; `xcrun stapler validate`
    passes on the App and the DMG.
- Running:
  - the mounted `skycut-mcp` initializes as `skycut` / `0.18.68` (socket pointed at a missing path, not allowed to launch
    the App); the catalog has 64 tools, `skycut_guide` first;
  - ffmpeg 8.1 runs;
  - names from this batch are in the main binary: `separation_failed`, `fit_images`, `max_total_image_bytes`,
    `RepeatGuard`, `MoveToApplications`; the zh-Hans strings say 在访达中显示.
- DMG: `scripts/check-dmg.sh <dmg>` passes. The background TIFF read out of the mounted DMG shows the green ghost copies
  of the icon and the black pointer; the App's `SkyCut.icns` is the forest icon. No Finder window was opened.
- Not done: the manual checklists that need a real mouse were not run for this release (the user installed and used
  the same commit's notarized build that day).

Publish:
- Public object: `skycut/SkyCut-0.18.68-b37d9f107077-arm64.dmg`, immutable cache.
- Uploaded first (9.5 s), then read back in full from the public direct link with `--url`: the same size and SHA-256.
- Personal site [skystudio PR #23](https://github.com/skysf/skystudio/pull/23) (merge commit `ac6b57f`) switched both
  entries and replaced the founder page's SkyCut icon with the forest one (256 px, the app's own `make-icon` crop; the
  two pages that show it stamp `?v=20261126-forest` against the 7-day image cache). Cloudflare Pages deployed it.
- Without `--url`, the full download through the stable entry matches; the trailing-slash entry 302s to the same object.
- The SkyCut website went out the same day with the new favicons (Vercel deployment `dpl_J93vHnKtGzW8tTkpRiQN7M6PNQTd`;
  [SkyCut 官网](../architecture/skycut-website.md) 「运行与部署」).

Tool vocabulary for Sky Studio:
- `VERSION=0.18.68 scripts/export-tool-vocabulary.sh skycut-0.18.68.json` from the same commit: 64 tools, 69 guide
  topics, 792 known names, sources not dirty; in the content root's `vocab/` folder beside `skycut-0.18.67.json`.

Install:
- Not replaced by this release: the user had installed the same commit's notarized build by hand earlier that day
  (`0.18.67-local.20261126.d3a6c971`). That local DMG was deleted once the release DMG passed. The Beta was not asked for.

Permissions after upgrading:
- This is the first public build under the Developer ID. Anyone coming from 0.18.67 or older (self-signed) grants
  SkyCut's permissions once more (screen recording, microphone, Downloads, Automation), and the first read of the Sky
  Studio Key asks again: click the banner's 「允许…」, enter the login password and choose 「始终允许」. Builds after this
  one are expected to keep every grant, since the signature names the team
  ([签名与系统权限](../architecture/code-signing-and-permissions.md)).

No git tag and no GitHub release, as before.

2026-11-27, publish **0.18.70**, the first SkyCut that updates itself ([App updates](../architecture/app-updates.md)).
The user's OK for the in-app updater (MCP-85), covering the test installs and this release: 「装测试包、发版 ，你直接操作，授权」;
the Chinese release notes approved that morning: 「4 条中文更新说明 没有问题」. 0.18.69 was only the two-build test's A: built,
installed for the test, never published. Release and verification facts by Claude.

Build:
- Source: main `17440ca4e3c0e7378ebc33584f2e91a21a114dec` (#566); its main run 45915740544 was green (`check-all`). Client
  changes since 0.18.68: the in-app updater (#565) and its fixes before the first release (#566); #563 (merge slot
  batches) and #564 (docs) don't touch the app.
- In the main checkout, A then B from the same commit: `VERSION=0.18.69 arch -arm64 /bin/bash scripts/build-app.sh` (Release
  compile 298 s), then `VERSION=0.18.70 …` (0.6 s). B's DMG was built once: the file tested is the file published.

Product:
- `SkyCut-0.18.70-arm64.dmg`, 42,684,517 bytes; SHA-256
  `b4ec4c2b8828a421bfe48feebac44e2e3ef2fbcf4f12901fc09b0ffafe056f57`; the App's CDHash `61741fe3…`.
- Notarization: the App, submission `18a65ef0-dd53-4487-a3da-8c8d273a58ee`; the DMG, submission
  `588f1894-952c-4f86-89d5-4748aede8f9f`; both Accepted and stapled. (A: `263c77cd-e713-4912-b4cf-d45e1aca82ba`,
  `45e91a2d-9676-432b-bac0-4967a67cfb6f`.)

Checks, on A and B alike:
- Package: `hdiutil verify` passes; Info.plist version `0.18.70` (build 1), minimum macOS 15.0; the main binary, ffmpeg,
  `skycut-mcp` and `skycut-web-motion` are arm64; the App in the mounted DMG is byte for byte `dist/SkyCut.app`.
- Signing: the App and its three helpers chain to `Developer ID Application: TIANYU LU (26TVX3S9FR)`, Developer ID
  Certification Authority and Apple Root CA, with `TeamIdentifier=26TVX3S9FR`, the runtime flag and a secure timestamp;
  the designated requirement names the team; deep, strict verify passes locally and mounted; `spctl` gives
  `source=Notarized Developer ID` for the App, the DMG and the mounted App; `stapler validate` passes on both; no ad-hoc
  warning in the build log.
- Running: the mounted `skycut-mcp` initializes as `skycut` / `0.18.70`, 64 tools, `skycut_guide` first; ffmpeg 8.1 runs;
  `skycut-web-motion` fed `{}` exits 2; the main binary has `SrtFlow.update.feedURL`,
  `https://skylu.ai/updates/skycut.json` and `SrtFlow.update.automatic.v1`. `scripts/check-dmg.sh <dmg>` passes.

The two-build test ([App updates](../architecture/app-updates.md) §10, 09:29–09:51 on the user's Mac, a loopback feed):
- Passed where a script could observe it: download, verification and staging, four atomic swaps at quit with
  `/Applications/SkyCut.app` never missing (sampled every ~2 ms), an AI helper reaching B, the kept DMG, the retry hold, the
  rolled-back and the unreachable feed, no permission prompt while staging; step 6 confirmed by the user.
- Not run, checked at the next real update: steps 7, 9, 11, the Dock click, the Update pill's popover, the menu's check.
  Found: `scripts/write-update-feed.sh` could not run (two apostrophes in `${…:?…}`), fixed in #568 before the real feed.

Publish:
- Public object: `skycut/SkyCut-0.18.70-b4ec4c2b8828-arm64.dmg`, immutable cache. Uploaded first (15.2 s), then read back
  in full from the public direct link with `--url`: the same size and SHA-256.
- The feed: `scripts/write-update-feed.sh` at main `b57854fb` (#568) from the verified DMG and the approved notes (four
  lines each in zh-Hans, en and es); version 0.18.70, build 1, macOS 15.0, the immutable object.
- Personal site [skystudio PR #25](https://github.com/skysf/skystudio/pull/25) (merge commit `bba8f9a`): both entries to the
  new object, `updates/skycut.json`, `/updates/*` no-cache, `updates/` in the deploy bundle (the workflow only copies the
  folders it lists) and a `check-site.mjs` check that the feed names the redirect's DMG. Cloudflare Pages deployed it.
- Live: `check-release-download.py` through both entries (a full download, the same size and SHA-256) and with `--feed`
  (the live feed byte for byte the written one); `https://skylu.ai/updates/skycut.json` answers 200, `application/json`,
  `cache-control: no-cache`.
- The SkyCut website went out the same day with #567 (the privacy page and the docs say SkyCut updates itself): Vercel
  deployment `dpl_3uSTsguRJGTgS58p7DFPodWbks5V` ([SkyCut 官网](../architecture/skycut-website.md) 「运行与部署」).

Tool vocabulary for Sky Studio:
- `VERSION=0.18.70 scripts/export-tool-vocabulary.sh skycut-0.18.70.json` from `17440ca4`: 64 tools, 69 guide topics, 792
  known names, sources not dirty; in the content root's `vocab/` folder beside `skycut-0.18.68.json`.

Install:
- The user's `/Applications/SkyCut.app` is this build, put there by the updater's own swap at the end of the test (A had
  replaced the user's `0.18.67-local.20261126.d3a6c971`). The three replaced copies of A were unregistered and removed
  from the Trash afterwards. The Beta was not asked for.

Updating and permissions:
- From this build on, a release reaches users through the feed. 0.18.68 and older have no updater: their users download
  0.18.70 once by hand from the website. Sky Studio's `min_version` is unchanged (no forced update).
- The same team signs 0.18.68 and 0.18.70, so the grants carry over. Seen on the user's Mac: the screen-recording record
  still pins the self-signed certificate of 0.18.67 and older (`certificate leaf = H"76d2756…"`), so screen recording shows
  as not granted until it is granted again; that comes from the switch to the Developer ID, not from the update.

No git tag and no GitHub release, as before.

2026-11-27, publish **0.18.71**, the first release an installed SkyCut fetched by itself. **Superseded the same night**: in
0.18.70 and 0.18.71, choosing SkyCut › Check for Updates… crashes SkyCut, so 0.18.72 followed a few hours later. The user's
OK: 「发，刚好看下，这次软件是不是能看到这个更新」; the Chinese notes approved: 「说明没有问题」. Release and verification facts
by Claude.

Build:
- Source: main `dc7cf44205359bedd3f7bdac34b2d32dbb40ee65`; its main run 45981762219 was green (`check-all`). Client changes
  since 0.18.70: #570 (get_status reports the update state; the Forest theme's on / off chips, current line and
  selections) and #571 (closing a window whose root is the timeline no longer aborts). #567–#569 are docs and the feed
  writer's fix.
- In the main checkout: `VERSION=0.18.71 arch -arm64 /bin/bash scripts/build-app.sh` (Release compile 334 s), built once.

Product:
- `SkyCut-0.18.71-arm64.dmg`, 42,662,799 bytes; SHA-256
  `6cb72e26ec58f0ab3acd5f0f2b5f51cac37bb4527762223c281e14e5a9d61dc2`; the App's CDHash `1c835b7f…`.
- Notarization: the App, submission `534c8b23-cf77-46a7-ac76-dbc51884d4f8`; the DMG, submission
  `8ad5cf3b-9233-4c42-aac2-86c549a899cd`; both Accepted and stapled.

Checks: as for 0.18.70 (the package, the signing chain and team, deep strict verify locally and mounted, `spctl`
«Notarized Developer ID» and `stapler validate` for the App and the DMG, the mounted `skycut-mcp` initializing as `skycut` /
`0.18.71` with 64 tools, ffmpeg 8.1, `skycut-web-motion`, `scripts/check-dmg.sh`), all passed; #570's new get_status strings
are in the binary.

Publish:
- Public object: `skycut/SkyCut-0.18.71-6cb72e26ec58-arm64.dmg`. Claude Code's permission system refused the upload from
  the release session, so the user ran the same upload script (it checks the size and SHA-256 first): 200 in 8.7 s. Then
  read back in full with `--url`: the same size and SHA-256.
- The feed: `scripts/write-update-feed.sh` at `dc7cf442`, five notes each in zh-Hans, en and es.
- Personal site [skystudio PR #26](https://github.com/skysf/skystudio/pull/26) (merge `4294152`): both entries and
  `updates/skycut.json`; `/updates/*` stayed no-cache. Live: both entries and `--feed` passed, the live feed byte for byte
  the written one, `cache-control: no-cache`.
- Tool vocabulary: `skycut-0.18.71.json` from `dc7cf442`, 64 tools, 69 guide topics, 797 known names (#570 added 5), not
  dirty.

The first self-update on a real Mac (the user's, 0.18.70 → 0.18.71, seen in SkyCut's log, the Updates folder and the
Trash; nothing touched):
- After two crashes at Check for Updates… (19:32 and 19:33, both 0.18.70, `EXC_BREAKPOINT` / `EXC_BAD_ACCESS` in Swift's
  executor check under an AppKit event observer: the bug #572 fixed), SkyCut was opened at 19:35:12. It fetched the feed 64 s
  later, downloaded the 42.7 MB DMG in 129.5 s, verified it (Gatekeeper) and staged it, with nothing shown but the pill.
- At the quit at 21:45:53.8 it logged `install at quit: installed(from: 0.18.70, to: 0.18.71)`; the replaced 0.18.70 went to
  the Trash (`SkyCut.app 21-45-53-793.app`), and `/Applications/SkyCut.app` holds the published build (CDHash `1c835b7f…`).
  `open` started 0.18.71 0.13 s after the old process exited, with no AI helper active, which matches Restart and Update's
  relaunch. 0.18.71's first launch consumed `installed.json`, and the Updates folder was left empty.
- [App updates](../architecture/app-updates.md) §10 left over from 0.18.70: this run covered the real check, download,
  verification, staging and swap from the public feed, and most likely Restart and Update's relaunch. The menu's
  Check for Updates… crashed (fixed in 0.18.72). Still for a person: Restart and Update while an export runs and with an
  unsaved project, the Settings switch, a quit with Wi-Fi off, and the pill's popovers.

2026-11-28, publish **0.18.72**, the fix for the crash at SkyCut › Check for Updates…. The user's OK, covering 0.18.72 and
0.18.73: 「全部都完成了，允许你直接发布，记得把 skycut.app 里面的下载连接也一起更新了，这样下载的是最新版。绿了你就合并，有bug就直接修复」.
The notes were written by Master and released under that OK. Release and verification facts by Claude.

Build:
- Source: main `b331b2687722acbf804e6ebd571e9811d14c1bf0` (#572); its main run 46044822561 was green (`check-all`). #572: the
  owner of `AppUserPresence`'s tracking area exported the wrong selectors, and the swallowed exception corrupted the
  executor tracking during a modal alert run from a Task. The same fix ends the crash (and lost edits) at the
  untitled-project save question and the Replace question. The Close It strip next to open / save windows now appears
  only when the person asks for another file window while one is open.
- In the main checkout: `VERSION=0.18.72 …` (Release compile 507 s), built once.

Product:
- `SkyCut-0.18.72-arm64.dmg`, 42,662,007 bytes; SHA-256
  `78f4de1843942d30d1bab770418fb33f74ce1ed4ccb40506c17175f333813ec1`; the App's CDHash `00b6e788…`.
- Notarization: the App `335c7b4e-e161-4911-a5de-228367ba6045`, the DMG `276bac78-1bba-42ae-8300-77c6ad49ab9a`; both
  Accepted and stapled.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.72`); #572's new strings are in the binary and its three string
tables.

Publish:
- Public object: `skycut/SkyCut-0.18.72-78f4de184394-arm64.dmg`, uploaded from the release session (200 in 9.6 s), read
  back in full with `--url`.
- The feed: `scripts/write-update-feed.sh` at `b331b268`, three notes each.
- Personal site [skystudio PR #27](https://github.com/skysf/skystudio/pull/27) (merge `df42715`). Live: both entries and
  `--feed` passed, `cache-control: no-cache`; skycut.app's download buttons (en / zh / es / de) go through
  `https://skylu.ai/download/skycut`, which redirected to this DMG.
- Tool vocabulary: `skycut-0.18.72.json` from `b331b268`, same counts as 0.18.71, not dirty.
- It never reached the user's Mac: the running 0.18.71 had made its first check before 0.18.72 was out, and checks once a
  day.

2026-11-28, publish **0.18.73**, the untitled-project fix, under the same OK as 0.18.72. Release and verification facts by
Claude.

Build:
- Source: main `aa1e78088756edfdec7fd3d9ae5e44b64e94e944` (#573); its main run 46067269722 was green (`check-all`). #573: an
  untitled project holding only ruler markers, notes, review reasons, a translation track or a pinned Sky Studio style
  version closed (and Quit / New / Open replaced it) without the save question. Untitled projects have no autosave, so
  those were lost; `isEmpty` now counts them.
- In the main checkout: `VERSION=0.18.73 …` (Release compile 267 s), built once.

Product:
- `SkyCut-0.18.73-arm64.dmg`, 42,663,158 bytes; SHA-256
  `7002e72b10e73deea2e4935b00f17303e3aa829deaf37539fba44f1dabffc016`; the App's CDHash `88d6fb28…`.
- Notarization: the App `9bc01646-c976-4487-8d14-35c8d1b72a97`, the DMG `eba2f617-72d8-4183-a31b-9a9729a87853`; both
  Accepted and stapled.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.73`). #573 changes logic only, so there was no string to look for.

Publish:
- Public object: `skycut/SkyCut-0.18.73-7002e72b10e7-arm64.dmg`, uploaded from the release session (200 in 135.8 s on a
  slow uplink), read back in full with `--url`.
- Personal site [skystudio PR #28](https://github.com/skysf/skystudio/pull/28) (merge `aa61144`): both entries and the feed,
  first with 0.18.73's one note. Live: both entries, `--feed`, no-cache, and skycut.app's buttons all land on this DMG.
- **Cumulative notes**: most copies updating to 0.18.73 skip 0.18.72, so the feed was rewritten from the same DMG with four
  notes per language (0.18.73's first, then 0.18.72's three) in
  [skystudio PR #29](https://github.com/skysf/skystudio/pull/29) (merge `9e8c726`; only `updates/skycut.json`). Live:
  `--feed` passed with the four notes, the live feed byte for byte the written one, `cache-control: no-cache`. When one
  release follows another before most copies have updated, the next feed carries the skipped release's notes too.
- Tool vocabulary: `skycut-0.18.73.json` from `aa1e7808`, same counts, not dirty.

No git tag and no GitHub release for 0.18.71–0.18.73, as before. Sky Studio's `min_version`, the Beta and the website are
unchanged.

2026-11-28, publish **0.18.74**, the Check for Updates window and the subtitle-edit fixes. The user's OK: the standing one of
0.18.72 and, for this round, 「…我想尽快做完了， 把更新那个 bug的版本尽快推到下载链接」; the notes were written by Master.
Released by a Codex session (gpt-6.2-astra) the user handed the remaining work to (「尽快收尾，额度马上不够了，让codex完成全部剩下的」);
release and verification facts from its report.

Build:
- Source: main `d6bb03f9bb1eb8299fd61d074143c08ddf9402f0` (#575); its main run 46130392047 was green (`check-all`). #575:
  SkyCut › Check for Updates… opens a small non-modal window at once (checking, download progress, verifying, the result);
  subtitle edits on the Burn In page are never dropped without asking (a row's ✕, Clear Finished, another subtitle, Quit,
  Restart and Update); reopening the open subtitle keeps its edits; Export As writes only the subtitle it was pressed for.
- In the main checkout: `VERSION=0.18.74 nice -n 5 arch -arm64 /bin/bash scripts/build-app.sh` (Release compile 1,051 s),
  built once.

Product:
- `SkyCut-0.18.74-arm64.dmg`, 42,281,237 bytes; SHA-256
  `ccc63c37ba971974ad7807bd2546db6ac7a5ce5af2b400877e532bb282a85c49`; the App's CDHash `994865b5…`.
- Notarization: the App `777103c7-7937-4e4d-944d-e85c5846192b`, the DMG `95f64062-5381-4e18-9cfd-79a3d35bc3ae`; both
  Accepted and stapled.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.74`, 64 tools); the new window's and the subtitle guard's code and the
window's strings in all three languages are in the package. A quiet in-process smoke of a test copy (its own bundle id, a
loopback feed, never the user's SkyCut): the real menu item opened the Software Update panel, which checked and then said
the copy was up to date in the same panel, with one request to the feed and no keyboard focus taken.

Publish:
- Public object: `skycut/SkyCut-0.18.74-ccc63c37ba97-arm64.dmg` (200), read back in full with `--url`.
- The feed: `scripts/write-update-feed.sh` from the verified DMG, three notes each in zh-Hans, en and es (the update window,
  the Burn In save question, reopening a subtitle and Export As).
- Personal site [skystudio PR #30](https://github.com/skysf/skystudio/pull/30) (merge `965eef7`); Cloudflare Pages deployed
  it. Live: both entries and `--feed` passed, the live feed byte for byte the written one, `cache-control: no-cache`; all 12
  download buttons on skycut.app's four homepages go through the stable entry.
- Tool vocabulary: `skycut-0.18.74.json` from `d6bb03f9`, 64 tools, 69 guide topics, 797 known names, not dirty.
- The record waited for the next release's docs PR (fewer CI runs).

2026-11-29, publish **0.18.75**, the export stall with many blur or mosaic covers. Released by the same Codex session the
user started; its report calls the new fix note newly approved. Release and verification facts from its report.

Build:
- Source: main `fb4420cbab7877ee48fcd9df8d6d1efbcf8098c4` (#576, #577); its main run 46200097782 was green (`check-all`).
  #576: exporting a trimmed clip under many blur covers (the course's L07 recording: 20 covers, up to 18 at once) stalled
  before the first frame with hardware and software encoding alike. FFmpeg 8.1 runs equally ready filters in declaration
  order, so each cover's crop branch is now declared before its split: the old graph wrote 0 bytes in 105 s, the new one
  finishes in about 10 s. #577 adds the check (a graded clip under 10 blur and 10 mosaic covers) and the real-project smoke.

Product:
- `SkyCut-0.18.75-arm64.dmg`, 42,272,245 bytes; SHA-256
  `bc0dddc380e3d8bfe7afd790da978568d0f7485dcdf861a7e92be02e1b44ec98`.
- Notarization: the App `168670eb-c8fc-4d33-8d01-9d1c1a7c0742`, the DMG `42fe3d86-015b-4f8a-82d8-df4811974950`; both
  Accepted, stapled and validated.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.75`); the Release build's core checks passed all 1,175 assertions,
including the mounted exFAT fixture; Finder showed the drag hint, the six installation instructions and the guide URL in
the selected app's window. A staged app built from the release tree exported the original 20-blur recording and a graded
10-blur / 10-mosaic copy at 1080p and 24 fps: both decoded to 232 frames, and all 232 original frame hashes and
presentation timestamps matched the hardware reference.

Publish:
- Public object: `skycut/SkyCut-0.18.75-bc0dddc380e3-arm64.dmg` (200), read back in full before the redirect and the feed
  changed.
- The feed: four notes per language, the export fix first, then 0.18.74's three (cumulative, as 0.18.73 did).
- Personal site [skystudio PR #31](https://github.com/skysf/skystudio/pull/31) (merge `fd4b4e8`); Pages run 46201650994.
  Live: both entries and the feed each downloaded the same bytes, the live feed byte for byte the written one; all 12
  buttons use the stable entry.
- Tool vocabulary: `skycut-0.18.75.json` from `fb4420cb`, same counts as 0.18.74, not dirty.
- #578 recorded 0.18.74 and 0.18.75 in a short form, which these two entries replace.

2026-11-29, publish **0.18.76**, Connect AI with eight clients. Released by the same Codex session; the user approved the new
Chinese Connect AI note. Release and verification facts from its report.

Build:
- Source: main `6b3685e9c18e186de4176b1a44658aba8670f9fc` (#579); its main run 46267826178 was green (`check-all`). #579:
  Settings › Connect AI shows eight clients in two columns, adding Antigravity, WorkBuddy and Doubao; any other app gets a
  chat instruction to copy or the MCP configuration; an ⓘ beside Permission mode compares the two modes; clients' own
  options and linked configuration files are kept.

Product:
- `SkyCut-0.18.76-arm64.dmg`, 42,904,222 bytes; SHA-256
  `1b60fce870ca8cb71b499bb3d6cc3f029c162be48bed1b99ce33f0d88cedf80c`; the App's CDHash `a37d2360…`.
- Notarization: the App `f33fac3f-0f4f-485d-a84e-4bc3f13d1680`, the DMG `5ddc351e-4164-4f60-9bf4-ce66149f2a51`; both
  Accepted and validated.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.76`, 64 tools); the five product icons and three languages are in
the package; the Release build's core checks passed all 1,175 assertions; Finder showed the selected app, the Applications
link, the drag hint, the six-language instructions and the guide URL.

Publish:
- Public object: `skycut/SkyCut-0.18.76-1b60fce870ca-arm64.dmg` (200), read back in full before the switch, then once more
  through each stable entry and the feed.
- The feed: five notes per language, the Connect AI note first, then 0.18.75's four.
- Personal site [skystudio PR #32](https://github.com/skysf/skystudio/pull/32) (merge `cb84d6d`); Pages run 46270813334.
  Live: the feed byte for byte the parser-verified one, `cache-control: no-cache`; all 12 buttons use the stable entry.
- Tool vocabulary: `skycut-0.18.76.json` from `6b3685e9`: 64 tools, 69 guide topics, 797 known names.

2026-12-04, publish **0.18.77**, the rest of the shared editing rules and test apps keeping their own data. The user's OK, to
Master's 「同意先发下一版、只带 #580 和 #581、不等这三件吗？」: 「1: 可以」; the two new Chinese notes approved: 「可以」. Release
and verification facts by Claude.

Build:
- Source: main `f8fca3025a38489da20b296616eb1a71816994ee` (#580, #581); its main run 47161439339 was green (`check-all`).
  #580 (MCP-41): the rest of the shared editing rules in the AI's guide (off-screen sound, music placed back from its
  landing point, quiet is not empty, more taste items and AI traces, a −17 LUFS target; export still only reports
  loudness); the paid steps moved from the shared rules into the `paid` topic and each paid tool, and a price question
  ends with the quote. #581 (B84): only the release and the Beta use the user's data folders
  (`AppDataFolder.releaseIdentities`); check, smoke, render and measurement apps use their own. For the release nothing
  moves: the same folders as 0.18.76.
- In the main checkout: `VERSION=0.18.77 nice -n 10 arch -arm64 /bin/bash scripts/build-app.sh` (Release compile 499 s),
  built once.

Product:
- `SkyCut-0.18.77-arm64.dmg`, 42,900,184 bytes; SHA-256
  `2c4483edd15f009031213c6e6c2bf17b4fc764d571369c284dcc744abb532eed`; the App's CDHash `dbce78e8…`.
- Notarization: the App `184e6d79-0264-4084-9d1f-7e63e4c9240e`, the DMG `b666eac8-7801-4170-a76e-069269ac2fe7`; both
  Accepted and stapled.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.77`, 64 tools). The App's bundle id `com.srtflow.SrtFlow` is one of
`AppDataFolder.releaseIdentities`, so an updated copy keeps its folders. The Release build's core checks passed all 5,169
assertions (#581 added the folder checks) and left the user's preferences unchanged. #580's paid-topic line, its
−17 LUFS rule in the bundled shared rules and #581's strings are in the package.

Publish:
- Public object: `skycut/SkyCut-0.18.77-2c4483edd15f-arm64.dmg`, uploaded from the release session (200 in 7.1 s), read back
  in full with `--url`.
- The feed: five notes per language, the two new ones (sound in AI edits; a price question ends with the quote), then
  0.18.76's, 0.18.75's and the first of 0.18.74's.
- Personal site [skystudio PR #33](https://github.com/skysf/skystudio/pull/33) (merge `cb032a2`): Claude Code's permission
  system refused the merge from the release session, so the user merged it. Pages run 47252976178. Live: both entries and
  `--feed` passed, the live feed byte for byte the written one, `cache-control: no-cache`; all 12 buttons use the stable
  entry, which lands on this DMG.
- Tool vocabulary: `skycut-0.18.77.json` from `f8fca302`: 64 tools, 69 guide topics, 921 known names (none removed; the 124
  new ones are the guide's topic and section names, which #580 counts as real names, for example `paid_confirmation`), not
  dirty.

No git tag and no GitHub release for 0.18.74–0.18.77, as before. Sky Studio's `min_version`, the Beta and the website are
unchanged.

2026-12-05, publish **0.18.78**, the Doubao Work connect guidance. The user's OK, given for after the live read through
Doubao Work.app's own connector, which passed: 「等这次 smoke 测试结束了，都没有问题了，就可以发，说明也没有问题」; the last words
approve the new Chinese note. Release and verification facts by Claude.

Build:
- Source: main `fee50d938bf007536604fb50ac37a0a0d632b65b` (#583); its main run 47468117559 was green (`check-all`). #583
  (MCP-94): Settings › Connect AI shows one 「豆包工作」 / "Doubao Work" tile for Doubao Desktop and Doubao Work (seven tiles,
  the eighth cell empty). Its sheet has three steps with Doubao's own labels, "Copy program path" (quoted when the path has
  a space) and "Copy message for Doubao" (a read-only text). "Verified this session" now comes only from a helper whose
  parent is Doubao's `McpHelperWorker` (`MCPBridge.Request.host`), never from a client's name
  ([case](../bugfixes/2026-12-05-doubao-verified-without-its-connector.md)). The tool count is unchanged.
- In the main checkout: `VERSION=0.18.78 nice -n 10 arch -arm64 /bin/bash scripts/build-app.sh` (Release compile 291 s),
  built once.

Product:
- `SkyCut-0.18.78-arm64.dmg`, 42,920,860 bytes; SHA-256
  `87a961fd19ad4c808f5c4571132a386073c56d3fe5ef0ed394d516eb1f990b6c`; the App's CDHash `95aead2c…`.
- Notarization: the App `479c42e8-c9bd-4ec7-9c2b-b8ab608b5449`, the DMG `692b2d5c-6212-463b-b4e8-6da001949d2f`; both
  Accepted and stapled.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.78`, 64 tools). The App's bundle id `com.srtflow.SrtFlow` is one of
`AppDataFolder.releaseIdentities`. The Release build's core checks passed all 5,169 assertions and left the user's
preferences unchanged. #583's `McpHelperWorker` check is in `skycut-mcp`, Doubao's bundle ids are in the App, and the
sheet's new strings are in all three string tables.

Publish:
- Public object: `skycut/SkyCut-0.18.78-87a961fd19ad-arm64.dmg`, uploaded from the release session (200 in 11.4 s), read back
  in full with `--url`.
- The feed: five notes per language, the new Doubao Work one first, then 0.18.77's two, 0.18.75's and the first of
  0.18.74's. 0.18.76's Connect AI note ("eight clients") was dropped: the new one supersedes it.
- Personal site [skystudio PR #34](https://github.com/skysf/skystudio/pull/34) (merge `fa7a165`), merged from the release
  session. Pages run 47470970042. Live: both entries and `--feed` passed, the live feed byte for byte the written one,
  `cache-control: no-cache`; all 12 buttons use the stable entry, which lands on this DMG.
- Tool vocabulary: `skycut-0.18.78.json` from `fee50d93`: 64 tools, 69 guide topics, 921 known names, every section the same
  as 0.18.77's, not dirty.

No git tag and no GitHub release for 0.18.78, as before. Sky Studio's `min_version`, the Beta and the website are unchanged.

2026-12-05, publish **0.18.79**: ffmpeg never outlives SkyCut, the AI's own motion first, and web motion on mixed displays.
The user's OK, for once the three PRs were merged and a final gate of E2E plus a real smoke had passed: 「更新说明我听你的，全完成就后就发」;
the notes were left to the coordinator. The gate passed on `8d3578bb`: both E2E checks, Quit and Force Quit with running
ffmpeg, and real Claude Code and Codex sessions writing their own motion pages on a Retina + 1x Mac. Release and
verification facts by Claude.

Build:
- Source: main `8d3578bb0afbc754abc102eeebcebd5d2fb9cb27` (#585, #586, #587); its main run 47496767689 was green
  (`check-all`).
  - #585 (B104): a normal Quit stops every ffmpeg SkyCut started (TERM, then KILL after 0.5 s, within 2 s) and removes only
    each job's own unfinished files; at launch, ffmpeg left by a force-quit or crashed SkyCut is ended in the background
    ([case](../bugfixes/2026-12-05-ffmpeg-outlives-skycut.md)).
  - #586 (MOT1): the AI writes its own set_motion page first for signature moments, and ordinary text uses set_text with its
    own animation; presets and templates are the fallback. AI-written pages never ask in either permission mode, so
    set_motion's `confirm_token` is retired (accepted and ignored). clip_id keeps what the call leaves out.
  - #587 (WM1): every web-motion page view is pinned to backing scale 1, so pages render on a Mac with a Retina panel plus a
    1x display; the renderer version goes from 1 to 2, and stored clips keep their movies
    ([case](../bugfixes/2026-12-05-web-motion-mixed-display-scales.md)).
  - The tool count is unchanged.
- In the main checkout: `VERSION=0.18.79 nice -n 10 arch -arm64 /bin/bash scripts/build-app.sh` (Release compile 230 s),
  built once.

Product:
- `SkyCut-0.18.79-arm64.dmg`, 42,946,182 bytes; SHA-256
  `a4f9eda624bf05ac0866b71bd75d20b3ef64ab55e4a003768f64e8ca43251c69`; the App's CDHash `695c0094…`.
- Notarization: the App `696016fa-fafb-45a3-9149-7a26d106081f`, the DMG `35e3b4b2-6c58-489a-a2ae-54497dd03098`; both
  Accepted and stapled.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.79`, 64 tools). The App's bundle id `com.srtflow.SrtFlow` is one of
`AppDataFolder.releaseIdentities`. The Release build's core checks passed all 5,169 assertions and left the user's
preferences unchanged.
- #586: set_motion's schema in the packaged `skycut-mcp` has no `confirm_token`, its card puts the AI's own page first
  and says it never asks, and the bundled shared rules call a title card a signature moment.
- #585: the launch sweep and the Quit stop are in the App.
- #587: the backing-scale pin is in `skycut-web-motion`.

Found on the way: the first test feed was refused because the Spanish first note was 345 characters, over the parser's 300
(`AppUpdateFeed.maxNoteCharacters`). The coordinator shortened it (Spanish 297, English 276), and the same DMG passed
without a rebuild.

Publish:
- Public object: `skycut/SkyCut-0.18.79-a4f9eda624bf-arm64.dmg`, uploaded from the release session (200 in 9.6 s), read back
  in full with `--url`.
- The feed has five notes per language:
  - three new ones (the AI's own motion first, web motion on mixed displays, encodes stopped at quit);
  - 0.18.78's Doubao Work note;
  - 0.18.77's sound note.
- Personal site [skystudio PR #35](https://github.com/skysf/skystudio/pull/35) (merge `8bad9b1`), merged from the release
  session. Pages run 47501629876. Live: both entries and `--feed` passed, the live feed byte for byte the written one,
  `cache-control: no-cache`; all 12 buttons use the stable entry, which lands on this DMG.
- Tool vocabulary: `skycut-0.18.79.json` from `8d3578bb`: 64 tools, 69 guide topics, 921 known names, not dirty. Only
  set_motion changed against 0.18.78 (its texts and its guide topic; `confirm_token` gone, nothing added).

No git tag and no GitHub release for 0.18.79, as before. Sky Studio's `min_version`, the Beta and the website are unchanged.

2026-12-05, publish **0.18.80**: Qwen Angles on Sky Studio's new camera stops. The user approved the release on 2026-12-05
and the three new Chinese notes: 「可以」. Built, uploaded and verified that evening, then held until Sky Studio's matching server
change was live: the feed and the download entry moved only then. Release and verification facts by Claude.

Build:
- Source: main `ed5f4e6386ebdc1e43fdfe186564293ee4b34e4e` (#591); its main run 47521022414 was green (`check-all`). #591: SkyCut
  offers and sends only the camera stops Sky Studio's catalog publishes for qwen-angles on fal's 2511 multiple-angles endpoint:
  tilt −30 / 0 / 30 / 60 and zoom −1 / 0 / 1 as the shot distance (wide shot, medium shot, close-up). A refused stop names each
  stop's meaning, the approval summary names the distance, and the guide says Sky Studio makes one provider call per move,
  including ±135° ([case](../bugfixes/2026-12-05-camera-angle-stops-new-qwen-endpoint.md)). The tool count is unchanged.
- In a fresh worktree detached at that commit, so the main checkout stayed free for other windows (`vendor/ffmpeg` cloned from
  the main checkout: the same ffmpeg 8.1 binary, SHA-256 `9a08d61f…`):
  `VERSION=0.18.80 nice -n 10 arch -arm64 /bin/bash scripts/build-app.sh` (Release compile 283 s), built once.

Product:
- `SkyCut-0.18.80-arm64.dmg`, 42,949,206 bytes; SHA-256
  `d832ee0501d9565061dc0aa3a4080f08007765204db5f8ba688bf0aeff136e15`; the App's CDHash `eb2e4234…`.
- Notarization: the App `1fe82ea3-2b52-45aa-b079-1f238fae7cb4`, the DMG `529fd6c3-01c8-479f-9f28-69509d8e2edc`; both
  Accepted and stapled.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.80`, 64 tools). The App's bundle id `com.srtflow.SrtFlow` is one of
`AppDataFolder.releaseIdentities`. The Release build's core checks passed all 5,169 assertions and left the user's
preferences unchanged. #591: generate_media's schema in the packaged `skycut-mcp` has tilt [-30, 0, 30, 60] and zoom
[-1, 0, 1] with "zoom is shot distance"; the refusal's distance words are in the App and the guide's headshot line in
`skycut-mcp`.

Publish:
- Public object: `skycut/SkyCut-0.18.80-d832ee0501d9-arm64.dmg`, uploaded from the release-prep session (200 in 10.6 s), read
  back in full with `--url`, and referenced by nothing until the switch.
- The feed: three notes per language, all new (the camera-angle model, the tilt stops, the distance stops); none carried over
  from 0.18.79, because the user approved exactly these three Chinese lines.
- The hold: Sky Studio PR #275 (main `9b387dc7`, the move to the 2511 endpoint and its camera stops) went out with its
  production release run 47537770060 at 15:45 UTC; its smokes passed (one Qwen Angles generation on the production website, and
  a rotate-only move from SkyCut 0.18.79 over MCP).
- Personal site [skystudio PR #36](https://github.com/skysf/skystudio/pull/36) (merge `fb84424`), opened as a draft by the
  release-prep session and merged by the coordinator at 15:58 UTC, after Sky Studio's release. Pages run 47539247292. Live: both
  entries and `--feed` passed, the live feed byte for byte the written one, `cache-control: no-cache`; all 12 buttons use the
  stable entry, which lands on this DMG (the coordinator's checks, repeated by the release-prep session at 16:02 UTC).
- Tool vocabulary: `skycut-0.18.80.json` from `ed5f4e63`: 64 tools, 69 guide topics, 921 known names, not dirty. Only
  generate_media changed against 0.18.79: camera_angle's description and its tilt and zoom stops, and its parameter section
  now splits into `fields` and `fields_2` (MCPGuideFields: the longer description no longer fits one section).

No git tag and no GitHub release for 0.18.80, as before. Sky Studio's `min_version`, the Beta and the website are unchanged.

2026-12-10, publish **0.18.81**: the AI reads every marker, and the first release built with Xcode 27.2. The user's OK, given for
once B118 was merged: 「先修 B118，然后发版」; the notes are the coordinator's. Release and verification facts by Claude.

Build:
- Source: main `af78765eab026397f0abdf4b1a3a83c2c13c246a` (#593, #594, #595); its main run 48481329542 was green (`check-all`,
  the verified-tree short run of #595's green PR run 48477553433).
  - #593 (MARK1): get_timeline returns one top-level `markers` list: every marker the user can see, on the ruler and on
    clips, texts, shapes and filters, earliest first (`time`, `note`, `color`, `on`, `selected`). Per-clip markers are no
    longer inside each clip's entry; edit_clip's reply still lists the edited clip's markers. get_timeline's and
    edit_clip's cards, edit_clip's `markers` parameter and the guide changed
    ([case](../bugfixes/2026-12-09-get-timeline-skipped-ruler-and-item-markers.md),
    [plan](../plans/2026-12-09-markers-for-ai.md)).
  - #594 (B116): every SwiftPM call goes through `scripts/swiftpm.sh` with the native build system; the App doesn't change
    ([case](../bugfixes/2026-12-10-swiftpm-default-build-system.md)).
  - #595 (B118): the text layout's paragraph-style pointers outlive the CoreText call (no behaviour change);
    `scripts/check-temporary-pointers.sh` refuses a build whose diagnostics hold a temporary-pointer warning, in check-all
    and in `build-app.sh`; the release smoke on macOS 15 (above)
    ([case](../bugfixes/2026-12-10-text-layout-dangling-paragraph-pointers.md)).
  - The tool count is unchanged.
- Toolchain: Xcode 27.2 (27B52), Swift 6.4.2, SDK 27.2, the first release built with them (0.18.80: SDK 26.5).
- In a fresh worktree detached at that commit, so the main checkout stayed free for other windows (`vendor/ffmpeg` cloned from
  the main checkout: the same ffmpeg 8.1 binary, SHA-256 `9a08d61f…`):
  `VERSION=0.18.81 nice -n 10 arch -arm64 /bin/bash scripts/build-app.sh` (Release compile 354 s, cold), built once. Its log
  has «✓ no pointer outlives its call: 8 diagnostics files of the current release build read (control passed)» and no
  temporary-pointer warning.

Product:
- `SkyCut-0.18.81-arm64.dmg`, 42,618,278 bytes; SHA-256
  `5487fdefdc44c9aa3da89c59b3c538952c60280c77a26d8f99afeeec6ec01487`; the App's CDHash `57621b3a…`.
- Notarization: the App `24eebcde-1d23-444d-a808-404c0fbad562`, the DMG `0e0dca5e-b659-40e0-9f3b-3849b8e7a8c2`; both
  Accepted and stapled.
- Libraries (`otool -l`): the main binary links 60 libraries, 13 of them weak: 0.18.79's set plus a weak
  `/usr/lib/swift/libswiftCompression.dylib`, nothing else; `minos` 15.0, `sdk` 27.2. `skycut-mcp` (12, 5 weak) and
  `skycut-web-motion` (31, 14 weak) link the same sets as in 0.18.79.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.81`, 64 tools). The App's bundle id `com.srtflow.SrtFlow` is one of
`AppDataFolder.releaseIdentities`. The Release build's core checks passed all 5,169 assertions. The user's own SkyCut was
running and wrote its preferences meanwhile; nothing in the build or the checks writes them.
- #593: in the packaged `skycut-mcp`, get_timeline's card names the user's markers and says to act on a note only when the
  user asks; edit_clip's `markers` parameter reads "Replaces all the clip's markers, trimmed-out ones too; [] removes all.
  Only if asked; resend the user's to keep them."

The macOS 15 smoke, the first release it gated: run 48483816345 (`workflow_dispatch` on main `af78765e`, found by its title
with the version and the whole SHA-256), green after about 8 minutes in the queue for a runner. The runner was macOS 15.8.3
(24H241), the App's minimum 15.0.
- The DMG and the App: stapled tickets valid, Gatekeeper «Notarized Developer ID», `codesign --verify --deep --strict` valid.
- Libraries: 60 (13 weak), 0 not loadable on 15.8.3; `libswiftCompression` loads there.
- ffmpeg and `skycut-web-motion` start. The App was alive after 45 s with one on-screen window of its own.
- `skycut-mcp` answered `skycut` / `0.18.81` with 64 tools. No crash, hang or spin report.

Publish:
- Public object: `skycut/SkyCut-0.18.81-5487fdefdc44-arm64.dmg`, uploaded from the release session (200 in 16.1 s), read back
  in full with `--url`; the feed was written only after the smoke passed.
- The feed has four notes per language: one new (the AI sees every marker; a note is context it acts on only when asked) and
  0.18.80's three camera-angle notes, carried over word for word.
- Personal site [skystudio PR #37](https://github.com/skysf/skystudio/pull/37) (merge `e1ec8bb`), merged from the release
  session. Pages run 48485481300. Live: both entries and `--feed` passed, the live feed byte for byte the written one,
  `cache-control: no-cache`; all 12 buttons use the stable entry, which lands on this DMG.
- Tool vocabulary: `skycut-0.18.81.json` from `af78765e`: 64 tools, 69 guide topics, 921 known names, not dirty. Against
  0.18.80:
  - edit_clip's `markers` description changed, and edit_clips' per-clip one with it (one schema);
  - get_timeline's guide topic gained a `markers` section;
  - no parameter added or removed.

No git tag and no GitHub release for 0.18.81, as before. Sky Studio's `min_version`, the Beta and the website are unchanged.

2026-12-10, publish **0.18.82**: lines Sky Studio reads in one request are cut where the audio pauses. The user's OK, given
before the fix was merged: 「合并发」; the Chinese notes: 「可以没有问题」. Release and verification facts by Claude.

Build:
- Source: main `95dcd401b978f0a8aa796b0eefdfcaaccbf65ab2` (#598); its main run 48543832177 was green (`check-all`, the
  verified-tree short run of #598's green PR run 48539487942).
  - #598: add_voiceover cuts a Sky Studio read where the audio pauses (`SkyStudioVoiceSeam`), no longer between the
    recognizer's word times; a seam with no pause is cut at its quietest spot and named for the user to listen
    (`unclear_seam_line_indices`, voice.note, next_step); lines read by Sky Studio land back to back (this Mac's voices
    keep 0.3 s); add_voiceover's `lines[].start` description and the guide's voice topics changed
    ([case](../bugfixes/2026-12-10-voiceover-batch-cut-inside-words.md)).
  - Since 0.18.81 main also gained #596 (CI) and #597 (docs); neither reaches the App. The tool count is unchanged.
- Toolchain: Xcode 27.2 (27B52), Swift 6.4.2, SDK 27.2, as for 0.18.81.
- In a fresh worktree detached at that commit, so the main checkout stayed free for other windows (`vendor/ffmpeg` cloned from
  the main checkout: the same ffmpeg 8.1 binary, SHA-256 `9a08d61f…`):
  `VERSION=0.18.82 nice -n 10 arch -arm64 /bin/bash scripts/build-app.sh` (Release compile 226 s), built once. Its log has
  «✓ no pointer outlives its call: 8 diagnostics files of the current release build read (control passed)».

Product:
- `SkyCut-0.18.82-arm64.dmg`, 42,648,970 bytes; SHA-256
  `fc6a657b5b87fa7c2d397921645a4055803aa5b771b3917d15647f93f1bff4eb`; the App's CDHash `5146ed4a…`.
- Notarization: the App `8042aca3-253a-4313-8372-4b1cb9861d20`, the DMG `458824c4-7a99-425b-bafb-1026c30481ca`; both
  Accepted and stapled.
- Libraries (`otool -l`): the main binary links 60 libraries, 13 of them weak, the same set as the installed 0.18.81;
  `minos` 15.0, `sdk` 27.2. `skycut-mcp` (12, 5 weak) and `skycut-web-motion` (31, 14 weak) as in 0.18.81.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.82`, 64 tools). The Release build's core checks passed all 5,171
assertions.
- #598: the packaged App and `skycut-mcp` hold `unclear_seam_line_indices` and the new voice.note sentence;
  add_voiceover's `lines[].start` reads "Timeline seconds, 0 or more; default right after the previous line (local voices:
  0.3 s after; the first: playhead)."

The macOS 15 smoke: run 48545644199 (`workflow_dispatch` on main `95dcd401`, found by its title with the version and the
whole SHA-256), green after about 5 minutes in the queue for a runner. The runner was macOS 15.8.2 (24H232), the App's
minimum 15.0.
- The DMG and the App: stapled tickets valid, Gatekeeper «Notarized Developer ID», `codesign --verify --deep --strict` valid.
- Libraries: 60 (13 weak), 0 not loadable on 15.8.2.
- ffmpeg and `skycut-web-motion` start. The App was alive after 45 s with one on-screen window of its own.
- `skycut-mcp` answered `skycut` / `0.18.82` with 64 tools. No crash, hang or spin report.

Publish:
- Public object: `skycut/SkyCut-0.18.82-fc6a657b5b87-arm64.dmg`, uploaded from the release session (200 in 13.0 s), read
  back in full with `--url`; the feed was written only after the smoke passed.
- The feed has three notes per language: two new (lines no longer cut inside a word, the voice's own pause kept; lines
  that run together named for the user to listen) and 0.18.81's marker note, carried over word for word. 0.18.80's three
  camera-angle notes are no longer carried (at most five lines).
- Personal site [skystudio PR #38](https://github.com/skysf/skystudio/pull/38) (merge `124826c`), merged from the release
  session. Pages run 48552252404. Live: both entries (302 to this DMG) and `--feed` passed, the live feed byte for byte the
  written one, `cache-control: no-cache`.
- Tool vocabulary: `skycut-0.18.82.json` from `95dcd401`: 64 tools, 69 guide topics, 922 known names, not dirty; put next to
  the earlier ones in the content root's `vocab/` folder. Against 0.18.81:
  - the result field `unclear_seam_line_indices` added;
  - add_voiceover's `lines[].start` description changed;
  - no parameter added or removed.

No git tag and no GitHub release for 0.18.82, as before. Sky Studio's `min_version`, the Beta and the website are unchanged.

2026-12-12, publish **0.18.83**: AI editing is free on every plan and needs no account, and Sky Studio connects in one
click. The user's OK, given with the Chinese notes: 「可以，测完就发」. Release and verification
facts by Claude.

Build:
- Source: main `59039e0cc542a1f0fde27d3209cb7c2629a4c021` (#604); its main run 48937870477 was green (`check-all`).
  - #601: `set_view focus=true` brings one project's window to the front, only when the user asks, and checks that it got
    there; get_status reports `editing_target` and `frontmost`.
  - #603: no AI gate on any plan. The account check never makes an AI call wait (`account_checking` with `retry_after`), and
    an export decides its watermark when encoding starts. SkyCut Pro is no watermark, plus Sky Studio's editing styles and
    craft cards.
  - #604: «Connect Sky Studio…» opens the browser, the user types SkyCut's code there and allows it; Disconnect revokes a key
    made that way. The bundle id is unchanged, so saved keys carry over.
  - Since 0.18.82 main also gained #599 and #600 (docs). The tool count is unchanged.
- Toolchain: Xcode 27.2 (27B52), Swift 6.4.2, SDK 27.2, as for 0.18.82.
- In a fresh worktree detached at that commit (`vendor/ffmpeg` cloned from the main checkout: the same ffmpeg 8.1 binary,
  SHA-256 `9a08d61f…`): `VERSION=0.18.83 nice -n 10 arch -arm64 /bin/bash scripts/build-app.sh` (Release compile 256 s), built
  once. Its log has «✓ no pointer outlives its call: 8 diagnostics files of the current release build read (control passed)».

Product:
- `SkyCut-0.18.83-arm64.dmg`, 42,843,452 bytes; SHA-256
  `3cf6f8549beca4828f378cf761f80a608ef619e42dce2ec3ea42d4c1ef5eeb55`; the App's CDHash `d669617e…`.
- Notarization: the App `24930d90-66f2-408e-ba8c-cefad1660687`, the DMG `5052f138-b058-40cf-b614-29bbbb49f2fd`; both
  Accepted and stapled.
- Libraries (`otool -l`): the main binary links 61 libraries, 13 of them weak: 0.18.82's set plus a strong
  `SystemConfiguration.framework` (#604: `SCDynamicStoreCopyComputerName`, this Mac's name for the Allow page); `minos` 15.0,
  `sdk` 27.2. `skycut-mcp` (12, 5 weak) and `skycut-web-motion` (31, 14 weak) as in 0.18.82.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.83`, 64 tools). The Release build's core checks passed all 5,171
assertions.
- #601: the packaged `skycut-mcp`'s set_view card and its new boolean `focus` read as in the source.
- The packaged tool list keeps the limits: longest card 449 of 450 characters, longest parameter description 117 of 120, only
  edit_clip and generate_media over 4,500 bytes. Its size is 98,411 UTF-16 units (0.18.82: 98,081).

The macOS 15 smoke: run 48950045555 (`workflow_dispatch` on main `59039e0c`, found by its title with the version and the
whole SHA-256), green after about 6 minutes in the queue for a runner. The runner was macOS 15.8.3 (24H241), the App's
minimum 15.0.
- The DMG and the App: stapled tickets valid, Gatekeeper «Notarized Developer ID», `codesign --verify --deep --strict` valid.
- Libraries: 61 (13 weak), 0 not loadable on 15.8.3, `SystemConfiguration` included.
- ffmpeg and `skycut-web-motion` start. The App was alive after 45 s with one on-screen window of its own.
- `skycut-mcp` answered `skycut` / `0.18.83` with 64 tools. No crash, hang or spin report.

Publish:
- Public object: `skycut/SkyCut-0.18.83-3cf6f8549bec-arm64.dmg`, uploaded from the release session (200 in 18.7 s), read
  back in full with `--url`; the feed was written only after the smoke passed.
- The feed has four notes per language, all new: AI editing free with no account, one-click Connect, what SkyCut Pro adds,
  what Disconnect does to a key. 0.18.82's notes are no longer carried.
- Personal site [skystudio PR #39](https://github.com/skysf/skystudio/pull/39) (merge `379edb7`), merged from the release
  session. Pages run 48950901843. Live: both entries (302 to this DMG) and `--feed` passed, the live feed byte for byte the
  written one, `cache-control: no-cache`.
- Tool vocabulary: `skycut-0.18.83.json` from `59039e0c`: 64 tools, 69 guide topics, 935 known names, not dirty; put next to
  the earlier ones in the content root's `vocab/` folder. Against 0.18.82:
  - set_view's parameter `focus` added;
  - guide sections added: get_status `front`, set_view `focus`;
  - 13 result fields added for them (`editing_target`, `frontmost_app`, `another_app_in_front`…);
  - nothing removed.
- After the live checks, Sky Studio's SkyCut setting for a new account's trial went from 7 days to 0 (read back; no other
  setting changed). Trials already running keep their end date.

No git tag and no GitHub release for 0.18.83, as before. Sky Studio's `min_version` and the Beta are unchanged; the website's
update for this release is its own PR.

2026-12-13, publish **0.18.84**: a marker's time and whole note under the pointer, the time that follows the pointer over the
timeline, and clip names and numbers to copy for the AI. The user's OK: 「发」, then 「可以」 to the five Chinese notes. Release and
verification facts by Claude.

Build:
- Source: main `501553d0fb24a4daef99b7fa7631a07b0b2caf7f` (#608); its main run 49011530971 was green (`check-all`).
  - #608: notes and times of markers in the shared tooltip panel; the paused transport follows the pointer; the inspector
    header copies a clip's name, library ID and clip ID; library sounds show their title on the timeline and in
    get_timeline (`title`); a marker's note and a subtitle line being typed are kept when their popover closes while
    SkyCut isn't the active app.
  - Since 0.18.83 main also gained #602 and #606 (website), #605 and #607 (docs). The tool count is unchanged.
- Toolchain: Xcode 27.2 (27B52), Swift 6.4.2, SDK 27.2, as for 0.18.83.
- In a fresh worktree detached at that commit (`vendor/ffmpeg` cloned from the main checkout: the same ffmpeg 8.1 binary,
  SHA-256 `9a08d61f…`): `VERSION=0.18.84 nice -n 10 arch -arm64 /bin/bash scripts/build-app.sh` (Release compile 234 s), built
  once. Its log has «✓ no pointer outlives its call: … of the current release build read (control passed)».

Product:
- `SkyCut-0.18.84-arm64.dmg`, 42,894,216 bytes; SHA-256
  `02ea66c0f099dc70bb67cf8b8dd705605309037468fab963126ac4898494f231`; the App's CDHash `396decc9…`.
- Notarization: the App `845cd55e-ab66-48fc-a737-4c7ba9aa8f73`, the DMG `b0abd21d-dd99-4baf-b857-38de756b5a18`; both
  Accepted and stapled.
- Libraries (`otool -l`): the same sets as 0.18.83 for the main binary (61, 13 weak), `skycut-mcp` (12, 5 weak) and
  `skycut-web-motion` (31, 14 weak); `minos` 15.0, `sdk` 27.2.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.84`, 64 tools). The Release build's core checks passed all 5,171
assertions.
- #608: the inspector header's strings are in the packaged tables (en, zh-Hans, es), the guide's sentence on pasted names and
  numbers in the App and in `skycut-mcp`.
- The packaged `tools/list` is the same as 0.18.83's, entry for entry (98,411 UTF-16 units).

The macOS 15 smoke: run 49049251899 (`workflow_dispatch` on main `501553d0`, found by its title with the version and the
whole SHA-256), green without a wait for a runner. The runner was macOS 15.8.3, the App's minimum 15.0.
- The DMG and the App: stapled tickets valid, Gatekeeper «Notarized Developer ID», `codesign --verify --deep --strict` valid.
- Libraries: 61 (13 weak), 0 not loadable on 15.8.3.
- ffmpeg and `skycut-web-motion` start. The App was alive after 45 s with one on-screen window of its own.
- `skycut-mcp` answered `skycut` / `0.18.84` with 64 tools. No crash, hang or spin report.

Publish:
- Public object: `skycut/SkyCut-0.18.84-02ea66c0f099-arm64.dmg`, uploaded from the release session (200 in 9.5 s), read
  back in full with `--url`; the feed was written only after the smoke passed and the user had approved the notes.
- The feed has five notes per language, all new. 0.18.83's notes are no longer carried.
- Personal site [skystudio PR #40](https://github.com/skysf/skystudio/pull/40) (merge `007bc4c`), merged from the release
  session. Pages run 49049496256. Live: both entries (302 to this DMG) and `--feed` passed, the live feed byte for byte the
  written one, `cache-control: no-cache`; the download buttons on skycut.app's eight language pages lead to it.
- Tool vocabulary: `skycut-0.18.84.json` from `501553d0`: 64 tools, 69 guide topics, 935 known names; put next to the
  earlier ones in the content root's `vocab/` folder. Against 0.18.83 only the version and the commit differ.

No git tag and no GitHub release for 0.18.84, as before. Sky Studio's `min_version`, the Beta and the website are unchanged.

2026-12-13, publish **0.18.85**: smaller motion files, «Clean Up Motion Files…», and faster exports. The user's OK:
「可以，改成 medium」 to «switch the default encoder to medium, merge, then publish 0.18.85», then 「可以」 to the five Chinese
notes. Release and verification facts by Claude.

Build:
- Source: main `bb95de154653a72832a3eaf4db7e9e375f91406b` (#613); its main run 49124510178 was green (`check-all`).
  - #610: opaque web motions are written as HEVC (see-through ones stay ProRes 4444), `set_motion` takes `format`,
    exports decode them in hardware.
  - #611: cleaning up a film's motion files, rendering them again, unused ones gone after a close, the AI's side
    (`manage_files action=clean_motion`, `set_motion restore=true`).
  - #613: films are exported with x264 `medium` by default, settings remembered under the old default included.
  - #612 touches only checks. The tool count is unchanged.
- Toolchain: Xcode 27.2 (27B52), Swift 6.4.2, SDK 27.2, as for 0.18.84.
- In a fresh worktree detached at that commit (`vendor/ffmpeg` cloned from the main checkout: the same ffmpeg 8.1
  binary, SHA-256 `9a08d61f…`):
  `VERSION=0.18.85 nice -n 10 arch -arm64 /bin/bash scripts/build-app.sh` (Release compile 238 s), built once. Its log
  has «✓ no pointer outlives its call: … of the current release build read (control passed)».

Product:
- `SkyCut-0.18.85-arm64.dmg`, 43,169,271 bytes; SHA-256
  `c1147f01dbee286c9ae8a963bf62a6cd5ea5d937a961964d6d888cf9e7cc53ef`; the App's CDHash `862fe6d7…`.
- Notarization: the App `4b0c5d7e-52c6-4fa3-8245-4726cab6bbce`, the DMG `3fb614c8-a518-4304-81d1-25b9d8338616`; both
  Accepted and stapled.
- Libraries (`otool -l`) against 0.18.84: the main binary gained CoreServices (62, 13 weak), `skycut-web-motion`
  gained VideoToolbox and `libswift_errno` (33, 14 weak), `skycut-mcp` is the same (12, 5 weak); `minos` 15.0, `sdk`
  27.2.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.85`, 64 tools; 60 points). The Release build's core checks passed
all 5,171 assertions.
- New: the packaged, signed `skycut-web-motion` rendered two synthetic pages from the mounted DMG, an opaque one as
  HEVC Main 10 and a see-through one as ProRes 4444 with alpha, 12 frames each.
- The clean-up's strings are in the packaged tables (en, zh-Hans, es), `clean_motion` and `prores4444` in the App and
  its helpers.
- The packaged `tools/list` differs from 0.18.84's only in `manage_files` and `set_motion` (99,133 UTF-16 units).

The macOS 15 smoke: run 49125637466 (`workflow_dispatch` on main `bb95de15`, found by its title with the version and
the whole SHA-256), green. The runner was macOS 15.8.3, the App's minimum 15.0.
- Libraries: 62 (13 weak), 0 not loadable on 15.8.3. ffmpeg and `skycut-web-motion` start.
- The App was alive after 45 s with one on-screen window of its own. `skycut-mcp` answered with 64 tools. No crash,
  hang or spin report.

Publish:
- Public object: `skycut/SkyCut-0.18.85-c1147f01dbee-arm64.dmg`, uploaded from the session that made the change (200
  in 11.8 s), read back in full with `--url`; the feed was written only after the smoke passed and the user had
  approved the notes.
- The feed has five notes per language, all new. 0.18.84's notes are no longer carried.
- Personal site [skystudio PR #41](https://github.com/skysf/skystudio/pull/41) (merge `c281118`), merged from the same
  session. Pages run 49125958769. Live: both entries (302 to this DMG) and `--feed` passed, the live feed byte for
  byte the written one, `cache-control: no-cache`; the download buttons on skycut.app's eight language pages lead to
  it.
- Tool vocabulary: `skycut-0.18.85.json` from `bb95de15`: 64 tools, 69 guide topics, 944 known names; put next to the
  earlier ones in the content root's `vocab/` folder. Against 0.18.84 it gains the clean-up and the movie formats.

No git tag and no GitHub release for 0.18.85, as before. Sky Studio's `min_version`, the Beta and the website are
unchanged.

2026-12-19, publish **0.18.86**: the edit receipt and its fixes, code shots, and the Neural Engine's status. The user's OK:
「可以这样，先发这一版，我先用，等你修复好了，再发修复好的」 (this version first, the one with the slowdown below fixed after it),
then 「可以」 to the five Chinese notes. Release and verification facts by Claude.

Build:
- Source: main `9ebda9747f78adf826e8c45ce20d6c5d64e15a59` (#621); its main run 50465586997 was green (`check-all`), on the
  tree PR #621's green run 50458277814 had tested. The main runs of the two merges before it were red without a failed check:
  GitHub gave four shards (50347740840) and three (50353221212) no runner.
  - #618, #619: the edit receipt (`get_timeline changes=true`: what a round changed and where to look), its ready fixes
    (`edit_clips apply_fixes`, «Fix these» in the AI banner's popover), the time each round took.
  - #621: code shots (a web motion's moments, what follows them, drawing part of a shot, WebGPU / WebGL2 / 2D); the Neural
    Engine's status and restart request, and AI calls that no longer wait on it without end; no scroll bars in web motions.
  - #615, #616, #617 and #620 touch only docs and rules. The tool count is unchanged.
- Toolchain: **Xcode 27.3 (27C47), Swift 6.4.4, SDK 27.3**, the first release built with them (0.18.85: Xcode 27.2, Swift
  6.4.2, SDK 27.2).
- In a fresh worktree detached at that commit (`vendor/ffmpeg` copied from the main checkout: the same ffmpeg 8.1 binary,
  SHA-256 `9a08d61f…`):
  `VERSION=0.18.86 nice -n 10 arch -arm64 /bin/bash scripts/build-app.sh` (Release compile 278 s), built once. Its log
  has «✓ no pointer outlives its call: … of the current release build read (control passed)».

Product:
- `SkyCut-0.18.86-arm64.dmg`, 45,608,325 bytes; SHA-256
  `0699d3dbab7eeabe0715cc597c993c0bc008874aec7f05d1a4b91242ad1d369c`; the App's CDHash `ae28236b…`. 2.4 MB more than
  0.18.85: the App's binary grew from 23.5 to 27.1 MB, `skycut-web-motion` from 0.5 to 2.4 MB (it links `SrtFlowShared` now).
- Notarization: the App `e1a7c4f1-4dfa-49f6-8e3d-760684b22d01`, the DMG `643a7021-0206-4bd3-911d-9d90afb2c725`; both
  Accepted and stapled.
- Libraries (`otool -l`) against 0.18.85: the main binary (62, 13 weak) and `skycut-mcp` (12, 5 weak) are the same.
  `skycut-web-motion` (34, 13 weak) now links two Swift libraries strongly: `libswiftDarwin` (new) and
  `libswiftCoreFoundation` (weak before). A strong library that is missing keeps a program from starting; on macOS 15 both
  load and the helper starts (the smoke below). `minos` 15.0, `sdk` 27.3.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.86`, 64 tools; 64 points). The Release build's core checks passed
all 5,521 assertions, and the new `SrtFlowSharedChecks` all 797.
- New: the packaged, signed `skycut-web-motion` from the mounted DMG calibrated this Mac (the secure origin proven, WebGPU
  and WebGL2 both drawing). It drew a page that names `webgpu webgl2 2d` with WebGPU, told by the colour of a decoded frame,
  and with `webgl2` and `2d` when asked for those. A page's moments came back on their frames (0.21 s → frame 6, 0.25 s, at
  24 fps). With macOS's "Show scroll bars: Always", a page taller than its frame drew the same 12 frames as with
  its bars switched off; 0.18.85's helper drew all 12 differently.
- The new strings are in the packaged tables (en, zh-Hans, es); no table names WebGPU or WebGL.
- The packaged `tools/list` differs from 0.18.85's only in `add_clips` (`follow`), `edit_clips` (`apply_fixes`,
  `confirm_token`), `get_timeline` (`changes`, `since`), `set_motion` (`range`, `ties`) and `set_settings`
  (`restart_neural_engine`): 99,958 UTF-16 units.
- Not done by hand: the Neural Engine's administrator dialog (Restart…), and playing across a part render's seams by eye, in
  the preview and in an exported film ([code shots](../architecture/code-shots.md) section 10).
- **Known slowdown, the fix to follow in the next release.** A round of ten calls that render nothing takes about 0.14 s
  longer with #621 (at `ba7af42e`) than on main just before it (`d55ff319`): 1.76 → 1.91 s warm, 2.34 → 2.48 s cold. The ten:
  three sound effects placed, two texts, the texts tied to moments, a motion found in the cache, the timeline and the edit
  receipt read, the save (debug builds, a film of 196 clips with code shots). A little more than half of it is the receipt
  read. 0.18.85 itself wasn't timed with this round: it has no receipt.

The macOS 15 smoke: run 50466666733 (`workflow_dispatch` on main `9ebda974`, found by its title with the version and
the whole SHA-256), green, without a wait for a runner. The runner was macOS 15.8.3 (24H241), the App's minimum 15.0.
- Libraries: 62 (13 weak), 0 not loadable on 15.8.3, `libswiftDarwin` and `libswiftCoreFoundation` among them. ffmpeg and
  `skycut-web-motion` start.
- The App was alive after 45 s with one on-screen window of its own. `skycut-mcp` answered with 64 tools. No crash,
  hang or spin report.

Publish:
- Public object: `skycut/SkyCut-0.18.86-0699d3dbab7e-arm64.dmg`, uploaded by the release session (200 in 9.3 s), read back
  in full with `--url`; the feed was written only after the smoke passed and the user had approved the notes.
- The feed has five notes per language, all new. 0.18.85's notes are no longer carried.
- Personal site [skystudio PR #43](https://github.com/skysf/skystudio/pull/43) (merge `47efadc`), merged from the same
  session. Pages run 50467149984. Live: both entries (302 to this DMG) and `--feed` passed, the live feed byte for
  byte the written one, `cache-control: no-cache`; the download buttons on skycut.app's eight language pages lead to
  it.
- Tool vocabulary: `skycut-0.18.86.json` from `9ebda974`: 64 tools, 69 guide topics, 1,019 known names (0.18.85: 944); put
  next to the earlier ones in the content root's `vocab/` folder. Against 0.18.85 it gains the parameters above, guide
  sections of edit_clips (`fixes`), get_status and set_settings (`neural_engine`), get_timeline (`changes`) and set_motion
  (`methods`, `moments`, `part_render`, `ties`), and 75 names; no name is gone, and `clips` is no longer required in
  edit_clips.

No git tag and no GitHub release for 0.18.86, as before. Sky Studio's `min_version`, the Beta and the website are
unchanged.

2026-12-19, publish **0.18.87**: edits, the edit receipt and scrolling no longer pay for code shots, and the Neural Engine's
Restart… asks as SkyCut. The user's OK came with 0.18.86's (this version second, with the fix); on the notes: 「说明我不看了，
你决定」. Release and verification facts by Claude.

Build:
- Source: main `8016c72679db34bb79a8eaac3e964a4b847424e0` (#623); its main run 50492821379 was green (`check-all`), on the
  tree PR #623's green run 50488213270 had tested.
  - #623, the slowdown named under 0.18.86: a receipt names each page once, a change asks once whether anything is tied, a
    clip is lighter than before #621, moments' ticks are only drawn
    ([case](../bugfixes/2026-12-19-code-shots-slowed-every-round.md)).
  - #623, the Neural Engine: Restart… runs its script in SkyCut's own process instead of a child `osascript`, whose name
    macOS's dialog showed ([case](../bugfixes/2026-12-19-neural-engine-dialog-names-osascript.md)); the two rows in Settings
    say whose work they show, and the service's row answers in about five seconds.
  - #622 is 0.18.86's record. The tool count is unchanged.
- Toolchain: Xcode 27.3 (27C47), Swift 6.4.4, SDK 27.3, as for 0.18.86.
- In a fresh worktree detached at that commit (`vendor/ffmpeg` copied from the main checkout: the same ffmpeg 8.1 binary,
  SHA-256 `9a08d61f…`):
  `VERSION=0.18.87 nice -n 10 arch -arm64 /bin/bash scripts/build-app.sh` (Release compile 278 s), built once. Its log
  has «✓ no pointer outlives its call: … of the current release build read (control passed)».

Product:
- `SkyCut-0.18.87-arm64.dmg`, 45,466,804 bytes; SHA-256
  `7b02df144607b91cf663b5565b4119ef7a17d6e04dc91e37446079983e45f978`; the App's CDHash `7caf3556…`.
- Notarization: the App `2bb9dd5a-6d3c-4287-b8c1-5cf846277ad9`, the DMG `a55391e6-f6d1-438f-a187-1d8044091097`; both
  Accepted and stapled.
- Libraries (`otool -l`): the same sets as 0.18.86 for the main binary (62, 13 weak), `skycut-mcp` (12, 5 weak) and
  `skycut-web-motion` (34, 13 weak); `minos` 15.0, `sdk` 27.3. The same files, entitlements and designated requirement.

Checks: as for 0.18.71, all passed (`skycut` / `0.18.87`, 64 tools; 66 points). The Release build's core checks passed
all 5,521 assertions, `SrtFlowSharedChecks` all 797.
- #623: the new strings are in the packaged tables (en, zh-Hans, es), «Waiting for the password…» in none. The App holds the
  in-process script and links `NSAppleScript`; the child's code is gone from it (0.18.86 has the opposite of each).
  `osascript` stays only for reading Finder's selection. The guide's new neural_engine section is in the App and in
  `skycut-mcp`.
- The packaged `tools/list` is the same as 0.18.86's, entry for entry (99,958 UTF-16 units).
- The packaged, signed `skycut-web-motion` drew 0.18.86's probe pages again: both kinds of movie, the page that names
  `webgpu webgl2 2d` with WebGPU, the moments on their frames, no scroll bar.
- The speed, measured on #623's branch (`a5e0e7f2`; only small fixes followed) against main just before #621 (`d55ff319`),
  matched runs of debug builds on a film of 196 clips with code shots: a round of ten plain edits takes 1.68 s warm instead
  of 1.82 s and 2.30 s cold instead of 2.48 s, so less than before code shots. The other matched runs follow in
  `docs/reports/2026-12-19-code-shots-step0.md`.
- Not done by hand: the dialog's name and icon on this notarized build, quitting SkyCut with the dialog up
  ([Neural Engine](../architecture/neural-engine.md) section 3), and a moment's tick named under a real pointer.

The macOS 15 smoke: run 50493767191 (`workflow_dispatch` on main `8016c726`, found by its title with the version and
the whole SHA-256), green, without a wait for a runner. The runner was macOS 15.8.3 (24H241), the App's minimum 15.0.
- Libraries: 62 (13 weak), 0 not loadable on 15.8.3. ffmpeg and `skycut-web-motion` start.
- The App was alive after 45 s with one on-screen window of its own. `skycut-mcp` answered with 64 tools. No crash,
  hang or spin report.

Publish:
- Public object: `skycut/SkyCut-0.18.87-7b02df144607-arm64.dmg`, uploaded by the release session (200 in 19.7 s), read
  back in full with `--url`; the feed was written only after the smoke passed.
- The feed has five notes per language: two new (faster, the Neural Engine in Settings), and 0.18.86's main points in
  three, because a Mac still on 0.18.85 goes straight to this version.
- Personal site [skystudio PR #44](https://github.com/skysf/skystudio/pull/44) (merge `95c03c1`), merged from the same
  session. Pages run 50494104237. Live: both entries (302 to this DMG) and `--feed` passed, the live feed byte for
  byte the written one, `cache-control: no-cache`; the download buttons on skycut.app's eight language pages lead to
  it.
- Tool vocabulary: `skycut-0.18.87.json` from `8016c726`: 64 tools, 69 guide topics, 1,020 known names; put next to the
  earlier ones in the content root's `vocab/` folder. Against 0.18.86 it gains one name, `in_progress` (the restart's
  state).

No git tag and no GitHub release for 0.18.87, as before. Sky Studio's `min_version`, the Beta and the website are
unchanged.

## CI（.github/workflows/checks.yml）

CI 跑的就是 `scripts/check-all.sh`，只是拆成几组、分到几台 runner 上并行跑。
**仓库是公开的，GitHub 托管的 macOS runner 免费**，免费档同时最多 5 台 macOS，所以拆成 5 组。

- **分组写在 check-all.sh 里**：`shard N` 一行，下面的 `run_check` 都归第 N 组。CI 用 matrix
  跑 `scripts/check-all.sh --shard N --of 5`；本地不带参数，照旧一口气全跑。
- **组数两边必须一致**：check-all.sh 读自己文件里的 `shard N` 声明，和 CI 传进来的 `--of`
  （`strategy.job-total`）对不上就直接红；分到的那组一项都没跑也红。不然多声明的那一组在
  CI 上永远不跑，而且是绿的。
- **`checks/` 顶层的每一条扫描守卫都要在 check-all.sh 里**（某一行 `run_check` 点名它）。`scripts/check-guards.sh`
  按通配符跑 `checks/*.sh`，推之前本地看到的是全绿，可 CI 只跑 check-all.sh 列着的：2026-11-04 查出四条守卫从加上
  那天起 CI 一次都没跑过（[案例](../bugfixes/2026-11-04-scan-guards-never-ran-in-ci.md)）。`checks/check-all-shards.sh` 钉着。
  要故意不进 CI 的检查（要图形会话、要真钥匙串）写成 `scripts/check-*.sh`，文件头写明为什么，别放 `checks/` 顶层。
- **汇总 job 叫 `check-all`**（ubuntu，几秒）：ruleset `protect-main` 要求的必需检查就是
  这个名字，所以改 CI 不用动 ruleset。它 `needs` 全部分组，而且必须带
  `if: ${{ !cancelled() }}`：不写的话，分组一红它就被跳过，**被跳过的必需检查会被 GitHub
  当成通过**，红的 PR 也能合进去。不用 `always()`，是免得被取消的那一轮再报一个假的失败。
- **Full-App checks run in shards 1–3, and every shard restores one full-App build cache** (since 2026-11-20,
  [measurements](../reports/2026-11-20-ci-rebalance.md)).
  - Shard 1 builds the complete App in its own step, "Build app": compile errors show in full there. check-all.sh also
    lists the plain build as a check ("build（完整 App 编得过）"). On main the step's result is saved as the cache that
    every shard of the next run restores (the cache item below).
  - A check that links the App's object files (`@"${BUILD_DIR}/SrtFlow.product/Objects.LinkFileList"`: video-inspection,
    motion-placement, voice-recovery and others) builds `--product SrtFlow` itself. In shards 2 and 3 the first such check
    compiles what changed since main's cache, one to four minutes. Shards 4 and 5 hold none: there a single one would add
    that build for one check. The other scripts build only the libraries they need (`swiftpm build --target SrtFlowCore`).
  - Shard 1 is the graphical shard. The playback start benchmark runs before its checks and the preview perf ratchet
    after them, both on the App that "Build app" just built (in another shard the benchmark would compile inside its
    six-minute limit). It holds the lightest share of check-all, about 13 minutes in all, so re-running a timing flake
    costs that rather than the longest shard.
  - Until 2026-11-20 every full-App check had to sit in shard 1. Shard 1 grew from 8–10 minutes (through 11-17) to
    27–28 (11-19) while shards 2–5 took 8–11, and a flaky benchmark re-ran all of it.
  - `checks/check-all-shards.sh` pins the full-App shards, that every command runs exactly once and no check script
    drops out of CI, and that the graphical steps run after the App build in its shard.
- **自检二进制用 `-wmo` 编**（整模块一次编完）。同一份 40 个文件，默认的逐文件编译要
  12.5 秒，`-wmo` 只要 4.9 秒（本机 arm64、模块缓存已热）：逐文件模式下每个文件都要把
  其余文件重新解析一遍。CI 上拆分前，各项检查里编译占了约 300 秒、运行约 160 秒。
  `-enable-batch-mode` 实测编不过，别换成它。
- **同一个 PR 又推了新提交，旧的一轮直接取消**（`concurrency`），不白占 runner。
  **A new merge cancels the older main runs too** (since 2026-11-17, user's call): pushes to main share one group
  (`github.ref`), so a merge cancels the main runs that are still queued or running. On 2026-11-16 GitHub ran only about
  three macOS jobs at a time: main runs waited up to three hours, four of them queued at once, each needing five runner
  slots, while only the newest one matters.
  - Why that's safe: the newest main tree contains every earlier merge. Its run either checks it, or skips the checks
    because its pull request's green run checked exactly that tree (「合并之后 main 上那一轮」 below); the cancelled
    merges get checked as part of it.
  - A docs-only main merge skips the checks only with two proofs (since 2026-12-10; from 2026-11-17 until then it
    always ran them in full): its own run scanned exactly its tree, and a green run in which every shard ran its
    checks tested the same code («Docs-only main merges» under 「合并之后 main 上那一轮」 below). A scan-only PR
    marker alone cannot verify the code a merge inherits: the rule before 2026-11-17 could cancel the only run
    checking a code merge's actual tree and replace it with scans. Replaying 141 main runs from 2026-11-04 to 11-17
    found two cases (#359 and #395, followed by docs-only merges):
    [docs-only cancellation gap](../bugfixes/2026-11-17-docs-only-main-cancels-unverified-code.md).
    `ci-docs-only.sh` still returns false for every main run; docs-only PRs keep the scan-only fast path; code merges
    keep exact-tree reuse.
  - A re-run (`run_attempt` > 1) keeps a per-commit group. In the shared group, re-running an older main run cancels the
    newest one: tried on a throwaway branch on 2026-11-17 (ubuntu only), the re-run cancelled the newer run ("Canceling
    since a higher priority waiting request for … exists"); with the per-commit group both finished. So re-running a
    cancelled main run, or 「关掉开关再重跑」 below, cancels nothing, and the next merge doesn't cancel it.
  - A superseded run ends cancelled; the summary job `check-all` is skipped (`!cancelled()`), not red. It saves no
    `.build` cache, so the next pull request restores the newest one saved and compiles the difference.
  - `checks/ci-verified-tree.sh` pins the block word for word (PR runs by number, pushes by `github.ref`, re-runs by
    commit, `cancel-in-progress: true`, no job-level block).
- **Docs-only PRs take a fast path** (since 2026-11-04): each shard first runs `scripts/ci-docs-only.sh`. When true,
  compilation and self-checks are skipped; shard 1 runs `scripts/check-guards.sh` (including docs-index-drift), the
  others finish, and `check-all` still reports the result. Since 2026-11-17 main pushes always return false here,
  including docs-only merges, to cover cancelled ancestors; since 2026-11-20 so does the merge slot's dispatch on
  main. A docs-only merge's main run is short only through `ci-verified-tree.sh`, which then also needs its code
  verified (below). The slot's test runs on `merge-slot/pr-<N>` check out GitHub's test merge (first parent main) and
  classify like a pull request. Standard-input mode (`-`) only classifies the supplied paths, regardless of event, so
  `ci-verified-tree.sh` can reuse the same whitelist; `--code-id [commit]` names a commit's code with it (below).
  - **白名单是严格的**：`docs/` 下的文件，根目录的 `AGENTS.md`、`README.md`、`SrtFlow-Requirements.md`。查过
    （2026-11-04），自检里读这几样内容的只有扫描守卫 docs-index-drift，编译、跑二进制的一样都不读。白名单外的任何一个
    文件、一个文件都没改、git 算不出来、路径被 git 加了引号，都按「不是」照常全跑；改名按「删旧的 + 加新的」算
    （`--no-renames`），把代码挪进 `docs/` 不算只改文档。往白名单里加东西之前，先查有没有检查读它。
  - **不能用 `on:` 里的 `paths` / `paths-ignore`**：那样整个 workflow 被跳过，必需的检查 `check-all` 永远等不到结论，
    PR 合不进去。所以是每一步各自看判断的结论，每一步都写成 `docs_only != 'true'`：判断那一步出了岔子（没输出、
    输出不是 true）就照常全跑。
  - `checks/ci-docs-only.sh` 钉着：判断本身（含在临时仓库里真提交的改名、合并提交、根提交）、每一步重活的条件、
    快速通道只在第 1 组、触发条件里没有 paths、汇总 job 照旧。
  - Its cases set every GitHub variable the classifier reads (`GITHUB_EVENT_NAME`, `GITHUB_REF`) themselves, and never
    inherit them from the run executing the check. The check runs its cases again as main's push and the merge slot's
    dispatch on main see them. Until 2026-11-20 a case inherited `GITHUB_REF=refs/heads/main`, and main's run after a
    docs-only merge went red ([case](../bugfixes/2026-11-20-ci-docs-only-check-red-on-main.md)).
- **合并之后 main 上那一轮：树已经验过就不再跑检查**（2026-11-13 起，用户定；量了什么、几种做法比下来怎样见
  [合并后 main 上那一轮的实测](../reports/2026-11-13-main-ci-verified-tree.md)）。
  - **Docs-only main merges** (since 2026-12-10, the user's 「只改文档的合并 这个能否优化下」; from 2026-11-17 until then
    they always ran in full, because a green scan-only PR marker does not prove that code inherited from a cancelled
    main run was tested). `ci-verified-tree.sh` prints true for one only with two proofs:
    1. Its exact tree was scanned green: the `verified-tree-<tree>` marker under the rules below, from the pull
       request's own run or the slot's test run. A docs-only fast lane counts: it runs every scan guard on the tree.
    2. Its code was checked in full: a marker `verified-code-<code id>`. The code id hashes the tree's listing without
       the docs whitelist (`scripts/ci-docs-only.sh --code-id`, the classifier's one whitelist), so two trees share it
       exactly when they differ in docs alone. The summary job leaves it after a green run (`scripts/ci-verified-code.sh`)
       only when GitHub's job records of that attempt show every shard's 「Run checks」 step succeeded: pull requests,
       the slot's test of one pull request, full main runs. Never a docs-only fast lane, a short main run or a batch's
       test run. Kept and trusted for 7 days (a tree marker: 1 day), with the tree marker's other checks: this
       repository's `checks.yml`, the last attempt completed and green, not a fork.
    - Proof by content, not history: any qualifying full run that tested exactly this code proves it, so nothing walks
      ancestors or reads main's runs. A red or cancelled run leaves no marker. So a code merge whose tree landed
      untested, such as a workflows PR merged by hand after main moved or a batch (its test run proves no code), counts
      only once a qualifying full run of that code passed: main's own full run of it, or the full main run of a
      docs-only merge after it. Until then the docs-only merges after it run in full, as before.
    - The summary job's API step and both marker uploads give up after a minute and continue on error: `check-all`
      takes about 15 s and has 5 minutes, so a slow API or artifact service costs at most a marker. A slot test counts
      only on `merge-slot/pr-<digits>`, nothing after the number. Every git call that lists paths for the
      classification or the code id pins `core.quotePath=true`, so a person's own setting can't make them disagree on a
      non-ASCII doc (`checks/ci-docs-only.sh` runs its cases under both settings).
    - The summary line names both runs: `docs-only merge: tree <T> was scanned by run <R1> (…), and its code <K> was
      verified by run <R2> (…): checks skipped`. Without the second proof: `… but its code <K> has no full run: <reason>
      -> run everything`.
    - Replayed on 2026-12-10 against GitHub's records of the 14 docs-only merges from 11-20 to 12-05: all 14 would have
      been short. Each one's nearest code merge had its exact tree checked by a green full run 0.4–10.2 hours before.
      Their full main runs took 1,053 billed job minutes; short runs would have taken about 98. Five of those 14 full
      runs were red on checks that had just passed on the same code (flaky checks, cancelled shards).
    - `checks/ci-verified-tree.sh` pins it in real histories: the 2026-11-17 gap, the common case, chains, docs scanned
      on another tree, a hand-merged workflows PR or a batch whose main run was cancelled or red, and code merges
      unchanged. It also checks each fact of the code marker's run and the writer's verdict on job records. Removing the
      code proof turns the 2026-11-17 case red.
  - Since 2026-11-20 the merge slot (below) dispatches this run on main, and `ci-verified-tree.sh` treats that
    dispatch like a push. A marker also counts when the slot's test run left it: a `workflow_dispatch` on
    `merge-slot/pr-<N>` whose head commit has exactly the merge's two parents, so the same tree by construction.
    `checks/ci-verified-tree.sh` pins both (36 cases then; 103 since 2026-12-10, with the docs-only merges and the
    code marker's writer).
  - 为什么：改代码的 PR 合进来，main 上要再跑一轮完整的，占满 5 台约 7.5 分钟。合出来的树和这个 PR 最后一次绿的那一轮测的树
    （GitHub 替它合的 `refs/pull/N/merge`）一模一样时，这一轮没有新东西可验：2026-08-16 到 11-13 能查到的 358 次合并里 308 次是这样，
    几件事并行的 11-04 到 11-13 是 104 次里 77 次。树不一样（ruleset 没开「合并前必须跟上 main」，PR 可以没跟上就合）照旧完整跑。
  - 记号：PR 那一轮全绿，汇总 job `check-all` 最后上传一个叫 `verified-tree-<这一轮检出的树>` 的 artifact（只留 1 天；两步都
    `continue-on-error`：留不下只是 main 上多跑一轮，不许让必需的检查变红）。main 上的那一轮不留。The code marker of the
    docs-only rule above comes after it, in two more such steps, and full main runs leave that one too.
  - 判断：每组在「只改了文档？」之后跑 `scripts/ci-verified-tree.sh`。它拿合并提交的树去找同名的 artifact，但认的是 GitHub 对上传它的
    那一轮的记录：本仓库 `.github/workflows/checks.yml`、`pull_request`、completed + success（重跑过的看最后一次）、头提交 = 合并提交的
    第二个父提交、不是 fork、建出来不到 24 小时（用户定）；合并提交要正好两个父提交（`gh pr merge --merge`，squash / rebase 合的不认）。
    查不到、接口出错、`gh` 不在、记号过期，一律打印 false、照常全跑。原因写进每组的摘要（`ci-verified-tree: …` 那一行）。
  - 短轮做什么：第 1 组取 `.build` 缓存、编 App、存缓存（约 1 分钟，下一个 PR 照样取到新的缓存）；其余四组十几秒就结束；
    跑检查、性能 ratchet、快速通道的扫描守卫都不跑。汇总 job 照样跑官网检查、照样给结论。
  - 写法：每一步都写成 `steps.verified.outputs.verified != 'true'`（和快速通道同一个写法：判断出岔子就照常全跑）；备缓存的几步是
    「没验过，或者第 1 组」；编 App 那一步不看它。顶层 `permissions` 给 `contents: read`、`actions: read`（读 artifact 和运行记录要它）。
    `checks/ci-verified-tree.sh` 钉着：判断本身的用例（临时仓库里真的合并提交 + 假的 `gh`，每个用例只改一个事实）、
    workflow 每一步的条件、记号只在 PR 的那一轮最后留; the code marker's steps after the gate (the writer without an
    `if`, with a token; the upload only with a code id, kept 7 days).
  - 丢掉的是同一棵树的第二遍。到 11-13，main 上红过的 24 轮里 0 次是「PR 没跟上 main、合出来才坏」：12 次是检查自己不稳定（其中
    11 次是同一棵树的第二遍，以后要等下一个 PR 撞上），12 次是没分到 runner。PR 绿了之后到合并之间 runner 的镜像换了，也要等下一个 PR 才测到，
    所以记号只认 24 小时（历史上从那一轮建出来到合并最长 8.8 小时）。
  - **关掉**：`gh variable set CI_VERIFIED_TREE --body off`（仓库变量），下一轮起全部照常全跑，不用改代码；
    `gh variable delete CI_VERIFIED_TREE` 恢复。要把某个 main 提交完整跑一遍：关掉开关再重跑那一轮（重跑检出的还是原来那个提交，变量读的是
    重跑那一刻的值：2026-11-13 在只跑 ubuntu 的测试分支上实测），或者等记号过期（1 天）再重跑。
  - **上线之后看这几个数**：
    - main 上短轮占多少（摘要里 `was verified by run`）：应该和「树一模一样」的比例差不多（并行的日子一半多，顺着做的日子接近全部）。
      一直是 0 是查记号坏了：没漏验，只是没省。
    - **对账**（漏验只会出在这里）：挑短轮，摘要里写着 `verified by run R`；`gh run view R --log | grep -m1 'HEAD is now at'` 读出
      `Merge <头> into <当时的 main>`，`git merge-tree --write-tree <当时的 main> <头>` 的第一行要等于 `git rev-parse <main 的提交>^{tree}`。
      有一次不等，马上关掉开关。When R is the slot's test run (`workflow_dispatch` on `merge-slot/pr-<N>`), its logs have
      no such line: read its commit, `gh api 'repos/{owner}/{repo}/commits/<R's head sha>'`; its tree must equal the
      main commit's tree, and its parents, in order, the main commit's two parents.
      A short docs-only merge names two runs. Check its scan run R1 the same way. For the code run R2, the
      `verified-code-…` artifact's file holds the code id, R2's commit and tree, and the run and attempt that left it:
      `scripts/ci-docs-only.sh --code-id` of that commit must equal the main commit's, and
      `gh api 'repos/{owner}/{repo}/actions/runs/R2/attempts/<attempt>/jobs'` must show every shard's 「Run checks」 step
      succeeded. Read that attempt, not the latest: a later attempt of the same run can be a short one.
    - PR 第 1 组「Build app」的中位数（11-04 到 11-13 是 40 秒）不该涨：涨了是第 1 组的缓存没存上。
    - PR 第 2–5 组「Run checks」的中位数（同期 307 秒）涨 30 秒以内：短轮不刷新这几组的缓存（用户定），涨得多再给短轮加一步刷新。
      Moot since 2026-11-20: every shard restores the one cache that shard 1 saves in short runs too.
    - PR 第一次红、原样重跑就绿的次数：明显变多，说明有不稳定的检查没人发现，单独去修。
- **Uploads are diagnostics, never gates** (since 2026-11-20, [case](../bugfixes/2026-11-20-ci-artifact-upload-fails-green-shard.md)):
  every `actions/upload-artifact` step has `continue-on-error: true`, so an artifact service timeout shows on that step
  and leaves the run's result to its checks. The measuring steps stay gates. `checks/check-all-shards.sh` pins it.
- **GitHub's own failures are re-run automatically, at most twice; a check's never** (since 2026-11-20,
  `.github/workflows/rerun-infra.yml` + `scripts/ci-infra-rerun.py`). On 11-19 GitHub gave up on queued macOS jobs
  after 48–76 minutes ("The job was not acquired by Runner of type hosted even after multiple attempts": the job ends
  cancelled, with no runner and no steps; runs 44557659527 and 44561816873), people re-ran them by hand, and the
  merge slot sent such PRs back.
  - When a checks run ends red, rerun-infra re-runs its failed jobs (check-all with them) only if every job that failed
    or was cancelled carries one of GitHub's own messages for a job that never got a runner or lost it ("was not
    acquired by Runner", "lost communication with the server", "runner has received a shutdown signal") and none
    that a step failed, a timeout, a newer push or a person cancelled; and if it started no step but the setup steps
    before the first check (`SETUP_STEPS` in the script: checkout, toolchain, the docs-only and verified-tree
    classifiers, file times, the two caches, fetching ffmpeg), at most one of them unfinished: the last, cut off.
    check-all may fail at "All shards passed" alone, since it only reports the shards.
  - Never re-run: a check that failed or timed out, a setup step that failed by itself, a runner lost during a check
    (the check may have starved it), a run a newer push or a person cancelled, a fork's run, a run whose branch has
    moved on or that isn't its branch's newest run (re-running a superseded PR run would cancel the newer one: same
    concurrency group). A run ends at attempt 3; after that it stays red for a person.
  - Replayed over every red or cancelled attempt from 11-19 00:00 to 20:48 UTC (89 attempts, 365 failed jobs): exactly
    the two not-acquired attempts qualify; every superseded, cancelled, timed-out and failed one doesn't.
  - The merge slot uses the same verdict and re-runs the runs it waits on itself ("Merge slot" below). When both try,
    GitHub takes the first re-run and the other finds it in progress.
  - `workflow_run` runs main's copy of rerun-infra with a write token for every checks run, pull requests from forks
    included, so the job skips forks' runs, checks out main and passes only the run's id and attempt to the script.
  - `checks/MergeSlot/InfraRerunCases.py` (run by `MergeSlotChecks.py`) tests the verdict on jobs built from this
    workflow's own step names and GitHub's own messages, and pins `SETUP_STEPS` to checks.yml (each a step of its job
    whose commands run no check) and rerun-infra's wiring. Rename a setup step in both files together.
- **Step failure rates** (a signal, never a gate): `scripts/ci-step-failure-rates.py [--days N | --since … --until …]
  [--exclude-branch B]` counts, per step of the shard jobs, how often it failed in pull request and main runs. It is
  read-only and needs any collaborator's `gh` login. The coordinator runs it daily. When the playback start benchmark fails
  in more than 5% of pull-request executions on branches that don't touch playback, recalibrate it
  ([playback start](../architecture/playback-start.md)). On the CI analysis' snapshot of 11-19 (to 15:10 UTC) it gives
  that analysis' count: the benchmark failed in 20 of 30 executions on other pull requests' branches
  ([measurements](../reports/2026-11-20-ci-rebalance.md)).
- **第 1 组多一步「预览性能 ratchet」**（`scripts/check-preview-perf.sh`，不在 check-all.sh 里：
  要图形会话）。它起第 1 组已经编好的 App，按固定场景数「做了多少件活」，和
  `checks/PreviewPerf/baseline.json` 比，只许降不许涨；结果和 App 日志作为附件 `preview-perf`
  上传，逐项对比写在汇总页。为了比「这个 PR 之前」的基线，checkout 带 `fetch-depth: 2`
  （PR 合并提交的第一个父提交）。规则见 [预览性能 ratchet](../architecture/preview-perf-ratchet.md)。
- **`.build` 缓存要真省下编译**（2026-11-04 起，[案例](../bugfixes/2026-11-04-ci-build-cache-never-saved-a-compile.md)）。
  以前的缓存从来没省下过一次编译：SwiftPM 判断要不要重编看的是修改时间「和上次记下的一不一样」，checkout 出来的时间每次都是
  新的，恢复回来的 `.build` 全当过期；五组又共用一个只看 `Package.swift` 的 key，谁先跑完谁存、命中了就再也不存。现在：
  - 编译之前先跑 `scripts/ci-stable-mtimes.py`：入库文件的修改时间按内容（git 的 blob id）算。内容没变的文件每次 checkout
    都是同一个时间；变了的换一个时间、照样重编 —— 哪怕新时间比上次编译还早，因为 SwiftPM 比的是「一不一样」不是「新不新」
    （`scripts/check-ci-build-cache.sh` 在小包上每次真验一遍，哪天 SwiftPM 改了它就红，不会拿旧的目标文件测新代码）。
  - Restored with `actions/cache/restore`, saved with `actions/cache/save`. Since 2026-11-20 there is **one cache for
    all shards**: the complete App build (every product) of shard 1's "Build app" step, key
    `swiftpm-<os>-<checkout>-<toolchain fingerprint>-app-<commit>`. restore-keys drop the commit, so a run restores the
    newest App build for the same checkout and toolchain. A second restore key, the old shard-1 cache (`…-shard1-`),
    covers the switch and stops matching once those entries expire. Before, each shard kept its own cache, keyed with
    its shard number, and only shard 1's held the App.
  - Saved on main only, by shard 1, right after "Build app" succeeds. A PR restores main's newest one: GitHub scopes
    caches by branch, so a PR's cache serves that PR alone, and the run after a merge prepares the next PR's cache.
    - Not at the end of the job, as before 2026-11-20: since 11-17 a newer merge cancels older main runs, and on busy
      days few lasted long enough to save. On 11-19, 5 of 12 sampled PR runs restored a cache 23–42 source files behind.
    - Only shard 1 saves, so the shared cache is always a complete App build. The 2026-11-04 bug was a shard that had
      built only the core library winning a shared key.
    - The verified main short runs (「合并之后 main 上那一轮」 above) restore, build and save in shard 1 as before, and that
      now refreshes the cache for every shard.
    - A cache entry is per commit and can't change; GitHub drops entries unused for seven days.
  - `checks/ci-build-cache-key.sh` pins all of this.
- **`.build` 缓存的 key 和 restore-keys 都带检出目录（`github.workspace`）**：`.build` 里的模块缓存记着编它时的绝对路径，
  换了目录恢复回来就编不过。2026-10-18 仓库改名 SkyCut、检出目录从 `…/SrtFlow/SrtFlow` 变成 `…/SkyCut/SkyCut`，旧缓存被恢复、
  五组齐红（[案例](../bugfixes/2026-10-18-ci-build-cache-breaks-after-repo-rename.md)）。`checks/ci-build-cache-key.sh` 钉着。

**How to group** (since 2026-11-20): pack by each check's time in the CI logs (`✓ 名字（N s）`), slowest first, each
into the emptiest shard it may go to. Full-App checks go to shards 1–3, everything else to shards 2–5. Count shard 1's
App build and its graphical steps (about six minutes together) and keep it the lightest, and count one App build
(about one to two minutes) in shards 2 and 3. Scan guards are seconds and compile nothing: they run first in a shard.
Add a new check to the emptiest shard it may go to, then look at the shard times on CI. Docs never say which shard a
check is in: only check-all.sh does, and a shard number written elsewhere goes stale at the next rebalance.
Since 2026-12-19 motion placement (nine groups of real renders) fills one full-App shard almost alone, so a check that
doesn't need the App goes elsewhere. One shard took 16 to 29 minutes in a week, by how fast a runner it got: every shard
has 45 minutes before GitHub stops it, a limit for a hang, never one a slow runner may reach.

**实测**：

- 拆分前一轮约 10 分钟（check-all 508 秒 + 冷编 81 秒 + 其余步骤 17 秒；最慢的几项是
  export-frame-rate 84 秒、audio-fade 54 秒、clip-animation 40 秒）。
- 拆成 5 组、加上 `-wmo` 之后（2026-09-24，PR #65 首跑）**整轮 2 分 18 秒**。5 台几乎同时
  开跑（间隔不到 10 秒），各组 1 分 24 秒到 2 分 4 秒。第 1 组冷编完整 App 用了 52 秒。
  另外 4 组各有一笔固定开销：第一项检查要先编核心库（13–20 秒），编译器的模块缓存也是冷的。
  export-frame-rate 从 84 秒降到 44 秒。
- 第一次分组第 4、5 组偏重（纯检查耗时 81、86 秒，第 2、3 组 57、61 秒），把 media-import、
  text-render 挪去第 2、3 组，按上面的数字估算四组约为 69 / 74 / 68 / 74 秒。
- 挪完之后的第二轮**整轮 2 分 55 秒**，各组 1 分 11 秒到 2 分 42 秒。同样的检查换一台 runner
  能差 1.5–2 倍：player-clock 21 → 42 秒、export-frame-rate 44 → 63 秒，screen-recording-writer
  反而 27 → 18 秒。runner 都是 3 核（`hw.ncpu` = 3）、同一个镜像，差别在宿主机当时的忙闲。
  **所以分组只求大致均衡，别拿一轮的数字精调**。一轮大约 2–3 分钟，拆分前是 10 分钟。
- 2026-11-04（PR #302）**整轮又涨到 10 分 55 秒**，全卡在第 1 组：10 分 46 秒 = 冷编 App 2 分 43 秒 + 检查 4 分 39 秒
  + 性能 ratchet 3 分钟；另外四组 3 分 25 秒到 5 分 35 秒。第 1 组的检查里，6 项链接完整 App 的（约 130 秒）只能
  留在这里；另外约 141 秒是扫描守卫和纯值检查（光 check-script-source-lists 就 55 秒），按旧规矩放进来的。
  把这 141 秒挪进第 4、5 组之后，第 1 组估计约 8 分 25 秒，其余几组 5 分钟上下。
- 挪完的实测（PR #304 首跑）：**第 1 组 8 分 45 秒**（10 分 46 秒 → 省下 2 分钟），其余四组 4 分 8 秒到 5 分 2 秒。
  现在整轮就是第 1 组：冷编 App 和 3 分钟的性能 ratchet 占了它一大半，再往下降要靠 `.build` 缓存真省下编译。
- `.build` 缓存修好之后（PR #307，合并后 main 那一轮原样重跑）：五组都恢复了自己那份、重编 0 个文件，第 1 组编 App
  **2 分 12 秒 → 15 秒**，第 1 组 5 分 52 秒，**整轮约 6 分钟**（PR #302 是 10 分 55 秒）。这是「什么都没改」的下限，真 PR 只多编改了的那些。
  一个 PR 从本地到能合的整笔账见 [2026-11-04 一个 PR 要多久](../reports/2026-11-04-ci-speedup.md)。

**几个 PR 同时跑（2026-11-13 量的）**：CI 一次能并行几轮，排任务时按这里算。

- **macOS runner 同时最多 5 台**：GitHub 文档写 Free / Pro / Team 都是 5（Enterprise 50）。11-04 到 11-13 的 1,432 个 macOS job
  （去掉重跑时 GitHub 复制过来的那些）同一时刻最多正好 5 台在跑；有 job 在跑的时间里，一半是 5 台全满。
- **完整的一轮就要 5 台**，所以改代码的 PR 实际是一轮一轮排着跑的。按这一轮建出来时别的轮占着、排着多少个 macOS job 分，从建出来到最后一组跑完
  （中位数，括号里是 p90；汇总的 `check-all` 再加十几秒）：没有别的 7.5 分钟（10.7，110 轮）；约 1 轮 11.3 分钟（16.6，57 轮）；约 2 轮 17.6 分钟（22.7，29 轮）；
  3 轮以上 25.1 分钟（48.3，21 轮）。两个同时开着，后一个多等约 4 分钟；三个，最后一个约 18 分钟出结果。
- **合进 main 也跑一轮完整的**（给下一个 PR 备 `.build` 缓存、验真正合出来的那份）：同一时期跑完的 217 轮完整 CI 里 85 轮是 main 上的。
  合一个改代码的 PR 一共占两轮，合并之后约 7 分钟里新建的轮都得等它让出 runner。（后续：2026-11-13 起，树已经在 PR 那一轮原样验过时，
  这一轮只占第 1 组约 1 分钟，见上面「合并之后 main 上那一轮」。Since 2026-11-17 a new merge also cancels the older main runs
  still queued or running, see the `concurrency` item above.）
- **只改文档的快速通道也占名额**：一样起 5 个 macOS job，第 1 组跑扫描守卫约 2.4 分钟，其余四组各十几秒；没别的在跑时 2.5 分钟出结果，
  排在完整的轮后面时中位 5.7 分钟。占得少、可以多开，但不是不占。
- 变 DIRTY 就要再合 main、再跑一轮：哪些文件最常撞、为什么不用 `merge=union`（GitHub 不认），见[文档索引怎么写](../architecture/doc-indexes.md)第五节。

## Merge slot (.github/workflows/merge-slot.yml, since 2026-11-20)

The user's call on 2026-11-20 ("改成排队合并"): pull requests are merged one at a time, each only after a green
`checks.yml` run on the exact tree that lands. GitHub's merge queue isn't available to a personal-account repository.
Since 2026-11-26 ready pull requests are tested together, up to four in one run, and a green batch lands whole, in
label order, or not at all ("Batches" below). Since 2026-12-19 a shard CI gives no answer for runs on this Mac instead,
and the PR merges on that result ("When CI gives no answer: the local fallback" below).

- **Why.** Merge-when-green let two PRs land minutes apart, neither tested on top of the other: on 11-18 #476 and #481
  left main uncompilable for about 1.5 hours. Staying current cost even more. In the week to 11-19, authors merged main
  into their branches 85 times; 57 of those merges had no conflict, and each cancelled the run in progress.
- **Author procedure** (AGENTS.md 「合并与分支」 points here; the user's calls of 2026-09-29, 2026-11-20 and 2026-12-17):
  - **One PR per block.** A PR is one block that can go live alone (merging is going live), built from several small
    commits (user, 2026-12-17: fewer PRs, fewer CI runs; it replaced 2026-09-29's "one PR does one thing and stays
    small"). Commit each step once its local checks pass, push when the block is done, and send a check's fixes in one
    push: every push is a full CI run.
  - **From the newest main.** Start each task from the newest main, never on an old branch. Before opening the PR,
    `git fetch origin`, merge the newest `origin/main` once, resolve every conflict and verify again: nothing merged in
    parallel (the user's other windows too) may be lost.
  - **Label it** (`gh pr edit N --add-label merge-slot`) when the PR is ready to merge: as you open it if no review is
    pending, otherwise once the review (Codex, or the coordinator's read under
    [Code review rounds](../testing/code-review.md)) clears it. The slot merges it with `--merge` after a green run and
    deletes the branch. Never squash, never merge red; don't merge it yourself unless the task names who labels or
    merges; PRs that change `.github/workflows/` take the by-hand path (below).
  - **After labeling**, don't push or merge main (a push restarts its checks) unless the slot sends the PR back; it
    removes the label and comments why. Red: fix, push, label again. Known flake (the perf ratchet, the playback
    benchmark, `check-audio-fade` group 7b; see their docs): re-run the failed jobs of the run it names
    (`gh run rerun <run> --failed`), label again once green. Conflict: merge `origin/main`, keep both sides (two edits
    of one line become one line), push, label again.
  - **Done when the PR is MERGED.** `scripts/merge-slot-wait.sh N [max minutes]` waits: exit 0 merged, 1 sent back (it
    prints the slot's comment), 2 closed, 3 still queued at the time limit (run it again). While it waits it also
    starts the slot when nothing else does ("Starting it" below). The local worktree and branch go as the task says; if
    it says nothing, keep them; never delete a worktree you're in.
- **Starting it** (since 2026-12-05, [case](../bugfixes/2026-12-05-merge-slot-label-runs-blocked.md)). A run of
  `merge-slot.yml` starts in four ways. Each run reads the whole queue, and the job's concurrency keeps one running.
  - **The label.** The trigger is `pull_request` with `types: [labeled]`; the job's `if` skips other labels. It was
    `pull_request_target` until B97, which GitHub blocks on public repositories by default since 2026-12-02: every
    label run from #580 to #588 ended in `startup_failure` with no job, and each merge needed a dispatch by hand. The
    slot needs neither that event nor an Actions policy allowing it (the user chose `pull_request` on 2026-12-05): it
    needs no opt-out and works the same if the repository goes private. `MergeSlotChecks.py` fails on the old event's
    name anywhere in `merge-slot.yml`, comments included.
  - **The wait script.** From its second poll (the first gives GitHub time to list the label run), while the PR is open
    and labeled and no run of `merge-slot.yml` is active, `scripts/merge-slot-wait.sh` dispatches the workflow on main,
    at most once per call, and prints a line saying so. Active means any status but `completed` among the newest 50
    runs, a run whose job waits for the concurrency group included (an active run older than those isn't seen; the
    extra run then just waits for the concurrency group). A failed `gh` call never dispatches and never changes the
    exit code; after a failed dispatch the next call tries again. It covers three gaps:
    - GitHub starts no `pull_request` run for a PR with a merge conflict (it needs the merge commit). The dispatched
      run then treats the PR as the label run did before: the conflict comment once its head's `check-all` is green.
    - The cron fires far less often than written.
    - A label run takes `merge-slot.yml` from the PR's merge commit, which GitHub refreshes for new commits, not when
      main moves ([stale test merge](../bugfixes/2026-11-20-merge-slot-waits-for-stale-test-merge.md)). A PR last
      pushed before a change to the file may run an older copy, or start no label run when that copy has no
      `pull_request` trigger (expected for PRs last pushed before this change merged; not seen yet).
  - **The cron** (`17,47 * * * *`), a safety net for a run that hit its deadline. GitHub fired it every 5 to 27 hours
    between 11-28 and 12-05 instead of twice an hour.
  - **By hand:** `gh workflow run merge-slot.yml --ref main`.
- **What the slot does** (`scripts/merge-slot.py`), oldest label first:
  1. It waits until `check-all` on the PR's head is green; red sends the PR back, unless GitHub's infrastructure failed
     the run before any check started: then the slot re-runs it, at most twice ("GitHub's own failures" in "CI"
     above), and waits; after two re-runs it sends the PR back with the by-hand re-run.
  2. It builds the test merge X itself: `merge-slot/pr-<N>` is pointed at the current main and the head is merged into
     it with the Merges API, so X's parents are (main, head). A 409 (conflict) sends the PR back. X is built once per
     main and head. It never uses GitHub's own test merge (`merge_commit_sha`): GitHub recomputes that for new commits
     on the PR, not when main moves ([case](../bugfixes/2026-11-20-merge-slot-waits-for-stale-test-merge.md)).
  3. If a green run already tested X's tree, it merges at once. The proof is a `verified-tree-<tree>` marker: from the
     PR's own run when main hasn't moved since, or from an earlier slot test.
  4. Otherwise it dispatches `checks.yml` on `merge-slot/pr-<N>`, which holds X (or, when other labeled PRs are
     ready too, one batch run for all of them: "Batches" below). That is the same workflow file on the same tree as a
     pull_request run on main + head, docs-only fast path included. Nothing else is tested or merges while it runs
     ("One at a time" below). A red or cancelled run sends the PR back with its link;
     the branch stays, so re-running the run's failed jobs can still prove the tree. A run GitHub's infrastructure
     failed is re-run in place first, as in 1., and holds the slot meanwhile.
  5. It merges with `--merge`, the head pinned, only while main is still X's first parent. Then it dispatches
     `checks.yml` on main and deletes the PR's branch and `merge-slot/pr-<N>`.
- **Batches** (since 2026-11-26, the user's 「先做A和B好了」; `scripts/merge-slot-batch.py`). Where the slot would dispatch
  the oldest ready PR's own test (step 4) and other labeled PRs are ready too, it tests up to four of them in one run;
  a green batch lands whole, in label order, or not at all. Measured that afternoon: the account runs at most five
  macOS jobs at once and every checks run takes all five, so runs queued 11–17 minutes before running 15–18 (14 full
  runs since 12:00); and every merge made the next labeled PR's finished test stale (#562's 39-minute test was thrown
  away when #559 merged).
  - **Forming.** The oldest ready PR plus up to three more ready ones after it, in label order: open, labeled, its own
    `check-all` green, no workflow files. A PR whose check is red or still running doesn't join; the slot gets to it as
    before. `merge-slot/pr-batch` is pointed at the first PR's test merge X and each next head is merged into it with
    the Merges API. A PR that conflicts with the ones before it stays out and waits for the next pass; it is sent back
    with the usual comment only when it also conflicts with main alone. When nobody joins, the PR gets its own test.
  - **The batch commit.** One commit made with the Git Data API: its tree is that chain (main + PR 1 + PR 2 + …), its
    parents are main and the members' heads in label order. So `checks.yml` sees main as `HEAD^1`, as for a single
    test merge: the docs-only classifier and the preview perf ratchet compare the whole batch with main. Its message
    lists each member's head and the tree main must have right after merging it. It is dispatched once, on
    `merge-slot/pr-batch`; that run holds the slot like a single test, and nothing else is tested or merges meanwhile.
  - **Green: all or nothing** (decided 2026-11-26 after the first review). Before the first merge the slot reads main
    and every member again: main must still be the batch's base, and each member open, not merged, not a draft, a
    branch of this repository into main, labeled, at the head the run tested and with its `check-all` still green
    (GitHub would refuse its merge). If anything differs, nothing merges:
    the batch is dropped (logged, no comment) and its members wait for the next test. Otherwise they merge in label
    order with `--merge`, the head pinned, each read again just before and only while main is the batch's previous
    merge (main itself for the first). Main's parents and tree after each must be the chain's; after the last, main's tree is the
    tested tree. Each gets a comment naming the run and the other members, and its branches are deleted. The trees
    between the batch's merges, seconds apart, weren't tested on their own: a batch is tested as a whole, like any
    merge queue's batches. Main can't be moved to the tested commit in one step instead: the ruleset `protect-main`
    requires a pull request for every change to main and has no bypass, so the slot merges each PR with
    `PUT /pulls/N/merge`.
  - **While the run goes.** Any member pushed, unlabeled, closed, merged some other way, made a draft or retargeted,
    or main moved by someone else's merge: the result can't land any more, so the slot cancels the run, drops the batch
    and tests nothing else until GitHub has stopped the run. The members still labeled are tested again.
  - **Refused merges wait.** GitHub may refuse a merge (405, for example "Base branch was modified" right after
    another merge; 409 when the head changed). The member is tried again a poll (90 seconds) later while the batch
    keeps the slot, and `checks.yml` isn't dispatched meanwhile. Only refusals at least a poll apart count; the third
    sends the member back with the usual comment. Before the first merge that drops the whole batch, so nothing lands.
  - **The rare path, the only way main rests on part of a batch.** After the first merge: a member changes in the
    seconds before its own merge, main moves through someone else's merge, main's tree after a merge isn't the chain's
    (a hand merge in the second before it), or GitHub refuses a member the third time. The slot stops there. Main then
    rests on the merged part, a tree no run tested on its own: `checks.yml` runs on main in full ("Main's run after a
    batch" below), and each member that didn't merge gets a comment saying why the batch stopped and that main's run
    checks what landed. The ones still labeled wait for the next test. A refusal wait (up to three polls) or a job that
    stops between two merges widens the window; a main move in the second between the slot's last read and a merge
    still lands an untested tree, the same window as for a single PR.
  - **Main's run, once per batch.** `checks.yml` is dispatched on main when the batch ends with at least one merge:
    all merged, or stopped on the rare path. Never during a refusal wait, and not again when a job resumes a batch
    whose run on main is already listed (it dispatched it and stopped before deleting the branch).
  - **Red.** A red batch sends nobody back. A run GitHub's infrastructure failed is re-run in place first, as for a
    single test. Otherwise (a check failed, the run was cancelled or ran out its three hours) the slot falls back to
    one test at a time from the oldest: each member still at the head the batch tested goes through steps 1–5 alone,
    and only one whose own test fails gets the usual comment. No new batch forms until each member is done. That costs
    one extra run in the red case: n + 1 runs for n PRs instead of n.
  - **Why four.** A red batch costs one run per member on top, about half an hour each with queueing, so four take
    about 2.5 hours to clear. Slot tests rarely fail (from 11-19 to 11-26: 12 slot tests, 10 green, one red, one
    cancelled; `gh run list`); for
    a red rate p of 5–15% the expected runs per PR, 1/k + 1 − (1 − p)^k, are lowest at k = 3–5 and within about 2% of
    that at k = 4. And since 11-19 at most four PRs carried the label at once (two for 36% of the time any did, three
    for 13%).
  - **Main's run after a batch runs in full.** `scripts/ci-verified-tree.sh` takes a slot run's marker only when its
    commit has exactly the merge's two parents, and a batch commit has more (`checks/ci-verified-tree.sh` pins that).
    Teaching it the batch's chain would make that run short; until then a batch costs its test plus one full run on
    main. A batch's test run leaves no code marker either (since 2026-12-10, 「CI」), so a docs-only merge after a batch
    is short only once a qualifying full run of that code has passed: main's full run after the batch, or the full
    main run of a docs-only merge after it.
  - **Its state is all on GitHub**: the branch, its commit, the runs on it, the members and their merge commits. So
    the workflow's next job carries on mid-run, mid-merge, mid-fallback, or with a batch built but never dispatched. A
    member counts as merged by the batch only when its merge commit has the chain's parents and tree; the last one gets
    its branch deletion and comment again if its comment isn't there (a job that stopped right after its merge).
  - **Finishing off.** A job that finds nothing labeled any more still runs the batch's step once before it stops: a
    batch whose job stopped after its last merge gets main's run, its comments and its branches deleted, and a red
    batch's branch goes once its members are done. `sweep` leaves `merge-slot/pr-batch` to the batch.
    `scripts/merge-slot-wait.sh N` means the same for a member: 0 merged, 1 sent back with the slot's comment,
    3 still waiting.
- **PRs that change `.github/workflows/` can't use the slot.** GitHub doesn't let the workflow token create or update
  workflow files, so the slot can neither build their test merge nor merge them. It reads each PR's files and sends
  such a PR back at once with the by-hand path: merge origin/main into the branch, push, and once `check-all` is green
  run `gh pr merge N --merge` at once; merge main again first if main moved in between
  ([case](../bugfixes/2026-11-20-merge-slot-cannot-write-workflow-files.md)). These are rare (CI changes). The window
  between their green run and the hand merge is the one place two merges can still race.
- **The workflow token.** The slot merges with `GITHUB_TOKEN`, and a merge made with it starts no push run. So the slot
  dispatches `checks.yml` on main itself. `scripts/ci-docs-only.sh` and `scripts/ci-verified-tree.sh` treat that run
  like a push: never docs-only, and the usual verified short run when a marker proves the tree. The cache is saved on
  `github.ref == 'refs/heads/main'`. `checks.yml` takes dispatches on main and on `merge-slot/pr-*` only (the slot's
  tests, the batch's `merge-slot/pr-batch` included). On any other ref every shard is skipped, so `check-all` fails: a
  skipped required check would count as passed.
- **One at a time.** The job has `concurrency: merge-slot` with `cancel-in-progress: false`, so a run that finds the
  slot busy waits. Every run reads the whole queue from GitHub (labels, runs, markers), so nothing is lost when a newer
  waiting run replaces an older one. The script stops after 320 minutes; a new label, a waiting author's
  `merge-slot-wait.sh`, the cron or a dispatch by hand starts it again ("Starting it" above).
  - **One test at a time.** A PR holds the slot while a `merge-slot/pr-<N>` run of it is queued or in progress, for
    ten minutes after that run ends (a green test merges next, a red one sends the PR back), and for ten minutes after
    the job dispatched it (GitHub lists a dispatched run a little later). Only the holder moves, even when a PR with an
    older label turns green meanwhile. Of several holders, the earliest test holds. A batch's run
    holds it the same way, and so does any run on `merge-slot/pr-batch` that no batch needs any more, until GitHub has
    stopped it. A PR whose own test holds the slot is never batched: when main moves under it, it is tested again
    alone.
  - `holder()` reads the runs from GitHub every pass, so the workflow's next job keeps the same holder. Until 2026-11-20
    each pass started again from the oldest label, and on 11-19 #531's test was dispatched while #532's ran
    ([case](../bugfixes/2026-11-20-merge-slot-tested-two-prs-at-once.md)).
- **Safety.** It merges only what a green run tested: a single PR onto the exact main its tree was tested on, or a
  batch whole (main rests on part of one only on the rare path above), with the head pinned and main read just before
  merging. A manual merge in the second between those two calls could still
  land an untested tree, so nobody merges by hand. The job checks out main and runs main's script, never the pull
  request's code. Since 2026-12-05 a label run takes `merge-slot.yml` from the PR's merge commit, so a PR that edits
  the file runs its own copy. A branch of this repository gets the write token the file declares: no new power, since
  such a branch already runs `checks.yml` on `pull_request` and could add any workflow. A fork's PR gets a read-only
  token and no secrets, so it can merge nothing: if its label run runs at all, it fails at the slot's first write,
  and the next run with the write token sends the PR back. The ruleset still requires `check-all` on the head.
- **Cost.** One ubuntu job while the queue isn't empty, polling every 90 seconds. That is about seven API calls a
  pass (the batch's branch is read too), under the token's 1,000 an hour. A PR whose own run tested the current main
  gets no second run; otherwise it gets one slot test, which costs what a pull_request run does, shared with up to
  three more ready PRs in a batch. A red batch costs one run more, and main's run after a batch runs in full (above).
  The wait script adds one `gh run list` call (the newest 50 runs, about 0.6 MB) per poll, from its second poll until
  it dispatches, on the author's token.
- `checks/MergeSlot/MergeSlotChecks.py` runs the slot against an in-memory GitHub (`FakeGitHub.py`) and pins both
  workflows. The fake copies GitHub's quirk that broke the first version: the test merge isn't recomputed when main
  moves, and its token can't write workflow files. Reverse verification on 2026-11-20: 24 mutations of the script each
  turned it red. Among them: merging without proof, skipping the last main check, reusing a test merge for another main
  or head, rebuilding it every pass, not detecting a workflow PR, an unpinned head, FIFO by number, not holding the
  slot during a test, and squash. It also runs `InfraRerunCases.py` (the automatic re-runs in "CI" above). Since
  2026-11-20 its slot tests can last 12 polls and be listed late, like GitHub's, so overlapping tests show.
  Since 2026-11-26 it runs `BatchCases.py` and `BatchLandingCases.py` (the [check catalog](../testing/check-catalog.md)
  lists the cases): the fake also creates commits, cancels runs two polls late, answers 204 when a branch already
  contains the head, lets PRs conflict with each other, fails every run of a commit that contains a breaking head, and
  on cue refuses merges, pushes a head in the second before a merge or fails a branch deletion. Every scenario checks
  that no two tests overlap, that each landed tree was tested or belongs to a batch that landed from it to its end,
  and that `checks.yml` ran on main once after each landing and never between a batch's merges or before any merge;
  part of a batch may land only in the scenarios that inject the rare path, where each member left out was told why.
  Reverse verification on 2026-11-26 (all or nothing): 46 mutations of the batch code and the serve loop each turned
  it red. Among them: no pre-flight; a closed, unlabeled, pushed, draft or retargeted member, or one whose `check-all`
  went red, passing; only the first member's change cancelling a run; a refusal tried again at once, counted however
  close or not counted; `checks.yml` on main during a refusal wait, missing after part of a batch, or again in the
  next job; no comment on the rare path; an unpinned head; a resumed job taking a hand merge for the batch's own; an
  empty queue skipping the finish-off; and the first round's batching, fallback, cancel and holding mutations re-made
  on the new code.
  Since 2026-12-05 it runs `WaitScriptCases.py`: `scripts/merge-slot-wait.sh` under `/bin/bash` against a fake `gh`
  (`FakeGh.py`, whose `--jq` goes through the real `jq`), with only the fake and the system folders on `PATH`. It pins
  the wait script's start ("Starting it" above) and the exit codes; the workflow pins add `pull_request` with
  `types: [labeled]` only and the old event's name nowhere in `merge-slot.yml`. Red with main's workflow and wait
  script (11 failures), and with each of 16 mutations: the old trigger back (with or without the `if`), its name in a
  comment, `types` widened, the dispatch or the whole start removed, a dispatch at the first poll, without the
  active-run check, with only `in_progress` counting as active, without the once-per-call flag, with a failed run list
  read as none active, without the open-and-labeled check, with a failed `pr view` keeping the last state, a failed
  dispatch exiting 1 or retried in the same call, and a dispatch on another ref.

### When CI gives no answer: the local fallback

The user's calls on 2026-12-19, after PR #619's shards waited on GitHub's runners and ended "cancelled with no steps":
「等不到，本机的性能可以代替，用本机跑也行」; 「合并规矩是「CI 全绿才由合并队列合并」 这个可以改，本机跑的结果，可以代替CI，也可以合并」;
on this procedure, 「可以，不过排队超过10分钟就算了，20分钟太久了」; and on the Mac, 「本机跑要考虑当前性能，不要把电脑跑死机或是过烫」.
So a shard CI gives no answer for runs on this Mac, within its load limits, and the PR merges on the local result. It
never replaces a red: a shard CI ran and failed is fixed, or re-run when it is a known flake, as above.

- **When.** On the PR's newest checks run (`gh pr checks N`; `gh run view <run> --json jobs --jq '.jobs[] | [.name,
  .status, .conclusion, (.steps | length)] | @tsv'`), a shard job:
  - ended `cancelled` with no steps: GitHub never gave it a runner ("was not acquired by Runner"; rerun-infra may have
    re-run it already, "GitHub's own failures" under "CI" above), or
  - is still `queued` more than 10 minutes after its attempt started (`gh api "repos/{owner}/{repo}/actions/runs/<run>"
    --jq .run_started_at`).

  Not for a shard that ran and failed or timed out, nor for a run a newer push or a person cancelled (the newer run is
  the one to watch). A shard CI runs keeps CI's result, red included, also when it arrives during the local run. PRs
  that change `.github/workflows/` keep their own rule (by hand once CI's `check-all` is green, above): a local run
  can't test a change to CI itself.
- **The head.** Take the label off first (`gh pr edit N --remove-label merge-slot`), so the slot neither merges nor
  re-runs the PR meanwhile; label it again if CI answers green before the local run ends. The head must contain the
  newest main (`git fetch origin && git merge-base --is-ancestor origin/main <sha>`): then `--merge` lands exactly the
  head's tree, the one that ran. If it doesn't, merge `origin/main` into the branch and push first (author procedure);
  the new run's 10 minutes start then. Run in a worktree checked out detached at the head with `git status --porcelain`
  empty (a new one: `git worktree add --detach <folder> <sha>`; never `git clean`) and with an ffmpeg (a worktree has
  no `vendor/ffmpeg`: `export SRTFLOW_FFMPEG=<main checkout>/vendor/ffmpeg`).
- **The Mac's load.** The Mac's general rules are in its global rules, outside this repository (one heavy task at a
  time, builds and tests under `nice`, stop when memory runs short). For this fallback:
  - One shard at a time, never beside another build or heavy run, another session's included. Tell the user before
    starting while they are at the Mac: a shard takes well over two minutes. Shard 1 also puts windows on the screen
    (below).
  - Before each shard, all of these hold or the shard doesn't start: at least 40 % of memory free (`memory_pressure`),
    a 1-minute load average under 4, at least 10 GiB free on the worktree's volume, no thermal warning or CPU speed
    limit in `pmset -g therm`, and no other build running. In `/bin/bash`, from the worktree:

    ```bash
    room() {
      free="$(memory_pressure -Q | awk -F': ' '/free percentage/ { print $2 + 0 }')"
      load="$(sysctl -n vm.loadavg | awk '{ print $2 }')"
      disk="$(df -g . | awk 'NR == 2 { print $4 }')"
      heat="$(pmset -g therm | grep -v -E '^(Note: No .* has been recorded)?$')"
      builds="$(pgrep -lx 'swift-build|swift-frontend|swift-driver|xcodebuild|clang')"
      echo "free ${free}%, load ${load}, ${disk} GiB free, heat: ${heat:-none}, builds: ${builds:-none}"
      [ "${free}" -ge 40 ] && [ "${disk}" -ge 10 ] && [ -z "${heat}" ] && [ -z "${builds}" ] \
        && awk -v load="${load}" 'BEGIN { exit !(load < 4) }'
    }
    room && echo "room: go" || echo "room: wait"
    ```

  - What `pmset -g therm` reports on Apple silicon: on this M1 (macOS 26.7.3, 2026-12-19) only three notes, "No
    thermal warning level has been recorded", "No performance warning level has been recorded" and "No CPU power
    status has been recorded"; the `CPU_Speed_Limit` lines of Intel Macs don't appear. Whether it prints a level when
    an Apple chip throttles is not confirmed, so any other line counts as a warning. That afternoon, with the user
    working, the 1-minute load read 4.9 to 10.8 (memory 44–60 % free, 14 GiB free): the check said wait.
  - During the run, read `pmset -g therm` every minute, for example in a second terminal:
    `while sleep 60; do pmset -g therm | grep -v -E '^(Note: No .* has been recorded)?$' && echo "heat: stop the shard"; done`.
  - If the check says wait, or a warning shows during the run, wait or stop the shard (Ctrl-C: check-all.sh's traps
    clean up) and leave the shard to CI: the PR simply waits. Never push the Mac through it.
- **The run.** First the build, with four jobs, as CI's "Build app" step: `nice -n 10 swift build --build-system native
  --arch arm64 -j 4`. check-all.sh takes no job count; after this its own SwiftPM builds (the same debug arm64
  configuration) find what they need built, and what remains is mostly the checks' own `swiftc` builds of their
  test programs (to confirm on the first real use: the shard's build steps take seconds). Then each missing shard
  with CI's own entry under `/bin/bash`, CI's parser (`scripts/native-arch.sh` keeps it on arm64):

  ```bash
  time nice -n 10 /bin/bash scripts/check-all.sh --shard N --of 5
  ```

  It exits 0, and its last lines read "第 N 组（共 5 组）：通过 P 项，失败 0 项" and "All checks passed".
  - **Shard 1** puts windows on the screen: its `e2e-gui` check, and CI's two graphical steps around check-all.sh,
    which need a graphical session: the playback start gate before it (`nice -n 10 /bin/bash
    scripts/check-playback-start.sh`, a real editor window on the fastest display) and the preview perf ratchet after
    it (`nice -n 10 /bin/bash scripts/check-preview-perf.sh`, the real App). So shard 1 runs here only while the user
    is away from the Mac or agrees. The ratchet's baseline holds counts from GitHub's runner, and its script calls a
    local run reference only (here `HEAD^1` is not the PR's base, so "the baseline only goes down" isn't what it
    checks): the evidence lists it as run for reference, and main's full run after the merge measures it (below).
  - **A docs-only PR** (`git diff --name-only --no-renames origin/main <sha> | scripts/ci-docs-only.sh -` prints
    `true`): CI's shard 1 runs only `scripts/check-guards.sh` and the other shards run nothing, so that is the local
    run (`nice -n 10 /bin/bash scripts/check-guards.sh`, about a minute).
  - **The summary job's website step.** `check-all` also tests and builds the website. If its step "Test and build the
    website" ran on CI, that result stands; if not, run it here: `(cd website && nice -n 10 /bin/bash -c 'npm ci &&
    npm test && npm run build && npm run check:seo')` (Node 24, as on CI).
  - What a local run can't match: this Mac's Xcode isn't the runner's (27.x here, 26.x on `macos-26`: "SwiftPM's build
    system" above), and check-all.sh compares the login home's preferences only on CI. Main's full run after the merge
    covers both.
- **Evidence.** One PR comment before the merge (`gh pr comment N --body-file <file>`): the head SHA; the CI run and
  attempt; for each shard whether CI or this Mac ran it; for each local shard its result line, its time (`time`'s
  `real`) and the room line before it; where the website step ran; what ran for reference only. For example:

  ```text
  Local fallback (CI gave no answer), head <sha>
  CI: run <link>, attempt <n>. Shards 1, 3, 5 green on CI; 2 and 4 queued over 10 minutes, no runner.
  This Mac: <model>, macOS <version>, Xcode <version>; one shard at a time, nice -n 10, build -j 4.
  - shard 2: 第 2 组（共 5 组）：通过 13 项，失败 0 项 · 23m 05s · room: free 52%, load 3.1, 40 GiB free, heat: none
  - shard 4: …
  Website step: green on CI (job <link>)
  For reference only: none
  ```

- **Then, in this order**, once every shard has a result, from CI or from this Mac, and all are green:
  1. Cancel the run if any job is still queued or running: `gh run cancel <run>`. Its summary job `check-all` then
     ends skipped, as for a superseded run ("CI" above).
  2. Read the head's `check-all` check runs: `gh api
     "repos/{owner}/{repo}/commits/<sha>/check-runs?check_name=check-all" --jq '.check_runs[] | [.conclusion,
     .completed_at] | @tsv'`. If the newest is red (the summary job ran and failed because a shard never got a
     runner), a status doesn't help (below): re-run the run's failed jobs (`gh run rerun <run> --failed`) and cancel
     that attempt while its shards wait, so that its `check-all` ends skipped.
  3. Mark the commit: `gh api "repos/{owner}/{repo}/statuses/<sha>" -f state=success -f context=check-all -f
     target_url=<the evidence comment's link> -f description="Shards 2, 4 ran on the developer Mac: CI gave no
     runner"` (at most 140 characters).
  4. Merge: `gh pr view N --json mergeStateStatus` reads `CLEAN`; check main once more (`git fetch origin && git
     merge-base --is-ancestor origin/main <sha>`; if main moved, merge it in and start over); then `gh pr merge N
     --merge --match-head-commit <sha>`. Never squash, never `--admin`. Like a workflow PR's, this hand merge shares
     the one window in which two merges can race ("Safety" above).
  5. Main's push run after the merge finds no green run of that tree (no `verified-tree` marker), so it runs every
     check in full, on CI's toolchain, once runners are back. A red there is fixed on main at once.
- **What lets it through.** Main's ruleset `protect-main` requires a check named `check-all` and has no bypass list
  (`gh api "repos/{owner}/{repo}/rulesets"`, then the ruleset by its id; read 2026-12-19: `required_status_checks`
  holds only `{context: check-all}`, with no `integration_id`; `bypass_actors` is empty). So nobody, the owner
  included, merges until something named `check-all` passes on the head. The rule names no source app, so a commit
  status of that name, set by any account that can write to the repository, counts as that check ("any source" in
  [Available rules for rulesets](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets)).
  On a status and a check run of one name, GitHub's docs say: "If a check and a commit status have the same name, both
  must pass when that name is required"
  ([Troubleshooting required status checks](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/collaborating-on-repositories-with-code-quality-features/troubleshooting-required-status-checks));
  a required check passes as `success`, `skipped` or `neutral`
  ([About protected branches](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches),
  which, like the rulesets page, says only that required checks can be checks or commit statuses). So the status
  doesn't override a red `check-all` check run (step 2), and after step 1 the skipped check run would pass by itself:
  the status is the commit's record that its checks ran on this Mac, and the passing `check-all` if the run left no
  check run of that name. To confirm on the first real use, and to write here: that the merge box lists both, that the
  merge goes through with the run's `check-all` skipped and the status green, and, when step 2 was needed, that GitHub
  judges by the newest attempt's check run.
