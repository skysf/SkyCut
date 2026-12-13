# 开着的工程（`OpenProjects`）：工程不再是单例

> 2026-10-17 起，[AI 多开方案](../plans/2026-10-17-multi-project-ai-editing.md) 第 ① 刀（①a 拆单例、①b 工程窗口）、第 ②a 刀（AI 按 `project`
> 参数找工程、开 / 建 / 关工程窗口）。已生效的长期约束：谁持有工程、谁该找哪一个、工程的身份怎么认、撤销登记到哪、工程窗口里哪些东西只认自己的。
> 第 ③a 刀加了**后台工程**（没有窗口，第五节之二）。AI 那一面的规矩在 [AI 接口（MCP）](ai-control-mcp.md) 第四节第 46 条。
> Since 2026-12-11 also the one call that brings a project's window to the front for the AI, at the user's request, and
> what get_status says is in front (section "Focus").

## 一、谁持有工程

- **`OpenProjects.shared` 持有开着的全部工程**。`VideoEditProject` 没有 `shared`，也只许注册表建（它发短 id；别处自己建一个，
  注册表就不知道它开着）。
- **`primary`**：主窗口剪辑页里的那一个（用户的）。永远有一个，启动时是空的 Untitled；File ▸ 新建 / 打开 / 最近打开、
  双击工程文件（`.skycut` / `.srtflowproj`）换的是**它的内容**（实例不换，同以前）。
- **`others`**：主窗口以外开着的，按开的先后：各自在一个**工程窗口**里（第四节），或者在**后台、没有窗口**（第五节之二）。开法只有
  `open(url, placement:)`：这个文件已经开着就回它（看得见时把它的窗口摆出来）；开到顶（`limit` = 8，主窗口那个、后台的都算）、打不开就回 nil，
  原因在 `failure`（给 AI 的英文）。新建是 `newProject(savingAs:placement:)`（建好就存到那个路径）。`Placement`：`.window(inFront:)`
  （摆到最前面一次 / 放到后面）或 `.background`（AI 的后台模式）。
  关是 `closeProject(_:)`（先过 `prepareToClose`，录屏中一律拒；since 2026-11-19 the save runs off the main thread, and a project
  whose drive does not answer is not closed —— [工程文件](video-edit-project-file.md) §5；`close(_:)` is its blocking twin for the checks）；
  主窗口那个不关，`resetPrimary()` 换成空的 Untitled（AI 的 `close_project`）。
  谁在开：AI 的 `open_project` / `new_project`（主窗口那个是没人剪的空 Untitled 时装进主窗口，否则开工程窗口）、冒烟驱动。
- **`focused`**：键窗口是工程窗口就是它的工程（`keyProjectWindow`，窗口变成 / 不再是键窗口时更新），否则是 `primary`。
  编辑菜单的拷贝 / 剪切 / 粘贴和它们亮不亮、⌘S / 存储为作用在它身上；这几项在「主窗口停在剪辑页」**或**「键窗口是工程窗口」时可用。
- **`all`**：开着的全部。退出时每一个都要过 `prepareToClose()`（落盘、未命名的问存不存；`ProjectQuit`），**有一个不放行就不退出、
  后面的不再问**。
- **同一个文件只开一份**（两份同时自动存盘会互相盖掉）：主窗口要开的文件已经在某个工程窗口里开着，就把那个窗口摆出来、不载入
  （`openProject(at:)` 开头那一句）；`openInWindow` 同理。认法是 `ProjectFileIdentity.same`：规范化、跟着符号链接走之后路径一样。
- 剪辑页 `VideoEditView(project:host:)` 剪哪一个、装在哪由外面给：主窗口给 `(primary, .mainWindow)`，工程窗口给 `(它的工程, .projectWindow)`。
- **App 一激活就重核对素材位置**：注册表挂一个观察者、把每个开着的工程过一遍（以前每个工程在 init 里挂一个、从来不摘）。

## 二、工程的身份

- **短 id**（`shortID`）：`p1`、`p2`……按开的先后发，这一次运行里不重用（关掉的号不再发给别人，免得 AI 拿旧号改到新工程上）。
  一个实例一个，换内容不变。
- **工程代号**（`documentGeneration`）：**全 App 一个计数**（`DocumentGenerations.next()`），建工程、换工程（`invalidateDocumentGeneration`）
  都拿新号，不许各自 +1。理由：代号被当作「这一个工程的这一次打开」跨对象比较 —— AI 会话记着的工程（`AIProjectBinding.token`）、
  路由记的谁换了工程（`switches`）、「撤销这一轮」的快照、导出面板记住的标题、upscale 任务、录屏请求和崩溃恢复的记录、
  转写 / 翻译绑着哪个工程。每个工程各从 0 数的话，两个工程会撞号、被判成同一个。工程自己的「回来的后台任务还是不是这个工程的」
  （`isCurrentGeneration`）照旧。

## 三、撤销登记到哪

- **工程窗口**：window delegate 的 `windowWillReturnUndoManager` 交出**工程自己的**（`ownUndoManager`）。⌘Z、编辑菜单的亮灭和标题、
  工具栏的撤销按钮（读 `@Environment(\.undoManager)`，进了窗口之后就是它）撤的都是这个工程的；窗口关了、以后再挂一个，历史还在。
  **先挂 delegate 再放内容**：窗口头一回被问撤销管理器时才问 delegate、之后就记住那一个；SwiftUI 的内容一放进来就会问 ——
  反过来写的话窗口自己建一个，⌘Z 撤不到工程（2026-10-17 冒烟撞上的：`undo:` 有人接、工程的撤销栈一动不动）。
- **主窗口**：剪辑页出现时把主窗口的撤销管理器交给 `primary`（`if host == .mainWindow { project.undoManager = undoManager }`）。
  **主窗口改不了**：它是 SwiftUI 的 `Window` 场景，窗口类是 SwiftUI 自己的 `AppKitWindow`，**不问 delegate**（探针：给它套一层转发的
  delegate，delegate 照答、`undoManager` 照旧是窗口自己的）。所以从主窗口挪出去的工程带不走 ⌘Z 的历史（方案的退路；「撤销这一轮」
  按快照换回，照样能用）。
- 没有窗口交过来时用工程自己的；**不许退到键窗口的**（以前的 `NSApp.keyWindow?.undoManager`）：几个工程开着时键窗口可能是别的工程的
  窗口，改动会登记进它的撤销栈 —— 撤销的 target 是工程对象，在那个窗口里按 ⌘Z 撤的却是这个工程；那个工程换内容时
  `removeAllActions()` 还会顺手清掉这个工程的历史。

探针（2026-10-17，scratchpad 里一个独立的 SwiftUI App）：AppKit 建的窗口 + `NSHostingView`（`sceneBridgingOptions = [.toolbars, .title]`）+
delegate 交出自己的撤销管理器 —— 窗口的撤销管理器、宿主视图沿响应链找到的、`undo:` 沿响应链撤的、`NSWindow` 判 `undo:` 亮不亮、
SwiftUI 的 `.toolbar` 进了窗口的工具栏、`.sheet` 挂在这个窗口上、关窗，全过；`@Environment(\.undoManager)` 在 `onAppear` 那一刻还是 nil，
进了窗口之后就是工程的。SwiftUI 的 `Window` 场景套转发 delegate 那三项全不过。

## 四、工程窗口（`ProjectWindowController`）

- AppKit 自己建的窗口装同一个剪辑页（为什么不用 SwiftUI 的 `WindowGroup`：上一节）。宿主视图套 `.appLanguage()`（新的根不带应用内语言）、
  标题跟着工程名（`.navigationTitle` 经 `sceneBridgingOptions` 交给窗口）。
- 开的时候层叠排开（第一个放正中），**摆到最前面一次、不激活 App**（`orderFrontRegardless`，键盘留在用户正在打字的地方；方案板 3）。
- 关窗：`windowShouldClose` **先问「AI 还在剪吗」**（`aiIsEditing`：归一个 5 分钟内调用过的会话、这一次打开的）—— 是就只摘窗口、
  工程转到后台接着剪（方案 A.6，第五节之二），不问存不存；不是才过 `prepareToClose`（落盘；未命名又剪了东西的问存不存，点取消就不关；
  nothing to write closes at once, otherwise the window closes itself after the save），
  关了这个工程就关掉、收拾干净（第五节）。
- **几个剪辑页同时在时，这些只认自己的**：
  - **按键**：`handleEvent` 先认 `event.window` 是不是这个剪辑页的窗口（`TimelineScrollGeometry.live(for: project)?.window`）——
    每个剪辑页各挂一个本地按键监听，不分的话按一次空格每个工程都开播。
  - **时间线的滚动几何**：`TimelineScrollGeometry.live(for: project)`（以前全 App 一份 `live`，指着最后挂上来的那条时间线）：
    工具栏缩放、⌘V 找指针、AI 把时间线滚过去都按工程找。
  - **录屏的框**（`ScreenRecordingSheets`）：设置页和残缺的结果弹在开录的那个工程的窗口里（`ScreenRecordingCoordinator.begin(for:)`
    记下 `targetProject`，录完也落进它）；崩溃恢复只在主窗口查、只在主窗口弹。
  - **upscale 的面板和对比窗口**（`UpscalePresenter`）：只在它那一段 / 那个任务所在的工程的窗口里弹；以前每个窗口各弹一个，
    别的窗口还会因为「这一段不在我这儿」把它收掉。
  - **存盘前让输入框辞职**（`endPendingTextEditing`）：只在键窗口是这个工程的剪辑页时（主窗口还要停在剪辑页那一栏，`editorIsKey`）——
    后台工程每次自动存盘都去踢键窗口的话，用户在别处正打的字会被打断。
- **全 App 一份的东西**：工具栏的吸附 / 联动 / 播放跟随（一个窗口里拨了，别的开着的工程跟着拨：`OpenProjects.sync`，
  [剪辑页上记住的开关](editor-remembered-toggles.md)）；预览的「优化媒体 / 原片」（每个工程都换过去、各自重建，[优化媒体](optimized-media.md)）。
- **全 App 一个的**：导出器只有一个（`VideoEditExporter.shared`，一次只导一条）—— **忙不忙大家都看得见，进度、停止、成片和报错只给发起导出的那个工程**
  （`exporter.belongs(to:)`：工具栏的进度条、预览条上的停止、导出面板底栏的 `VideoEditExportStatus`；开始导出的两条路都传 `export(for: project, …)`）。
  别的工程在导时，这个工程窗口的「导出」照样点得开面板，面板底下写「“名字”正在导出… 42%」、导出键是灰的、没有停止键。2026-10-18 以前 B 窗口里显示 A 的进度和成片、
  还能停掉 A 的导出（[案例](../bugfixes/2026-10-18-export-progress-shown-in-every-project-window.md)）。AI 起的导出第 ④a 刀起排队
  （`AIWorkQueue`，[AI 接口](ai-control-mcp.md) 第四节第 7 条），面板上的导出照旧在空着时直接开始；Sky Studio 的任务在每个窗口的工具栏入口与浮层里都能查看（`CloudTasksButton(project:)`）：全局总量与本工程数量明确区分，当前工程展开、其他工程折叠。后台工程的打开入口复用 `focus`，先核对任务记住的工程代号；窗口登记可被小视图观察，后台标记随挂上 / 摘下更新（[任务卡片](sky-studio-jobs.md)第九节）。
  AI 那一轮的横幅第 ② 刀起每个工程一条（`AIRound`）。

## 五、关一个工程（不是换内容）

`ProjectTeardown.close`（落盘已经由调用方做过）：作废后台导入、只取消**它自己的**转写和翻译（`invalidateDocumentGeneration`）、停自动存盘、
停播卸片、**停音频引擎**（每条轨的喂样线程在 `stop` 之前一直留着自己）、作废优化媒体的转码、只作废**它自己的** upscale、清撤销栈。

**主窗口换工程也收引擎**（2026-11-11）：主窗口那个工程对象不换，`closeCurrentDocument` 和「重建出来是空的」都走
`unloadPreview()`（卸片 + `audioEngineHost.stop()`）—— 之前只卸片，换成空的 Untitled 之后上一个工程的音频引擎还开着、
占着声卡（[案例](../bugfixes/2026-11-11-preview-audio-engine-never-idles.md)）。引擎平时什么时候开着见
[音频引擎](audio-engine.md)第二节第 11 条。

**换 / 关一个工程只停它自己的活**（几个工程开着时别把别人的停了）：转写按 `boundGeneration`（`cancelIfBound(toGeneration:)`）、
翻译按 `ownerGeneration`（`cancel(ifOwnedBy:)`）、upscale 按任务的 `projectGeneration`（`cancelAll(projectGeneration:)`）认 ——
都是换之前那个代号。以前是 `cancelIfBoundToProject()` / `cancel()` / `cancelAll()`：哪个工程换内容都会停掉别的工程的生成、翻译、upscale。

## 五之二、后台工程（没有窗口，2026-10-17 第 ③a 刀）

方案板 8：AI 的后台模式开 / 建的工程**一个窗口都不开**，也不建预览那一套 —— 播放器的条目、预览合成、实时音频引擎、优化媒体的转码；
缩略图、波形条没有时间线，本来就不会去读。AI 的「看」「听」、导出、字幕本来就不靠播放器（各自建合成、读波形那一份），后台照常。

- **认法**：`isHeadless`（主窗口以外、没挂窗口）；`showsEditor`（主窗口那个永远算，后台的不算）。
- **不建预览**：`VideoEditProject.scheduleRebuild` 开头先问 `showsEditor`，防抖之后再问一次（摘窗口之前排上的那次重建不许把条目挂回去）。
  It only looks for its web-motion movies there, as a rebuild does first: an undo can name one that is gone (2026-12-13).
  开 / 建工程的那几秒它还没窗口，重建被跳过；挂上窗口（`place` / `showWindow`）之后马上重建一次。
- **挂上 / 摘下**：`showWindow(for:inFront:)` 给后台工程挂一个工程窗口并重建（AI 的 `set_view visible`、主窗口「AI 在剪的工程」里点打开）；
  `moveToBackground` 摘掉窗口（AI 的 `set_view background`）→ 控制器 `closeKeepingProject` → `windowClosed(keepsProject: true)` →
  `ProjectTeardown.stopPreview`：只停播放器、引擎、优化媒体，文档、撤销历史（工程自己的撤销管理器）、在跑的任务、自动存盘都留着。
- **关**：`closeProject(_:)` 有窗口的关窗口、后台的直接收拾（同第五节），都先过 `prepareToClose`。退出时后台的也要落定（在 `all` 里）。
- **工作台「更多 → AI 工程」浮层**（`AIProjectsSidebarSection`，第 ③a 刀后半，方案 I 节）：后台工程和 AI 正在剪的工程窗口各一行 —— 名字 · 短 id、
  在做什么（已停止 / 等你点一下 / 导出 42% … / 排队中 / 在剪… / 空闲；排着队、还没开始的任务问 `AIWorkQueue`，不写成「导出中」）、
  停止（`AIRound.stop`，只停这个工程）、打开窗口（`focus`：后台的先挂窗口，交出键盘）、
  关掉（存过盘、没在跑任务才能点，`close`）。宽档一行的排法：名字独占第一行（从中间截、短 id 留在尾巴上），第二行是状态 + 三个小按钮、状态先拿宽度 ——
  三个按钮和两行字挤一排时，默认宽度下只剩「Ro…p2」「Exportin…」（[案例](../bugfixes/2026-10-18-ai-projects-sidebar-row-status.md)）。
  2026-10-31 单排工作台移除永久侧栏，浮层复用原有宽档行；入口见 [顶部工作台与统一设置](workbench-and-settings.md)。
  只在有这样的工程时出现；这一节只读注册表的 `others`，每一行自己订阅那个工程的 `AIRound`、任务进度每秒问一次（`TimelineView`）。
  **挂进浮层的 List 时不许套 `.equatable()`**：套了整节只算一行、只画出标题（第 ③ 刀就这样合了进去，2026-10-18 补测才发现，
  [案例](../bugfixes/2026-10-18-ai-projects-sidebar-rows-never-shown.md)）；输入只有一个 `Bool`，SwiftUI 自己按值比。

## Focus: one project's window to the front at the user's request (2026-12-11)

The AI never takes the front by itself ([plan](../plans/2026-10-17-multi-project-ai-editing.md) board 3: windows come
forward once, without the keyboard, and never during a screen recording). The one deliberate exception (user,
2026-12-11): `set_view mode=visible project=<id> focus=true`, which the AI calls only when the user asks to switch to or
look at a project, never to check its own work. No other tool activates SkyCut; the only other place in the AI interface
that does is the macOS translation download dialog the user must click (`AITranslationReadiness`).

**It never moves where the AI edits** (Codex CXFOCUS1 finding 1, fix round 1). The router judges set_view's arguments
(`mode`, `focus` as a yes / no, and for focus=true `mode=visible` plus `project`) before it resolves the project, because
resolving can claim an unowned project and make it the session's default: a refused request would then leave the next call
without `project` editing, and autosaving, another project (`ProjectFocusRequest`). A focus request that goes ahead resolves
its project without claiming it (`AIProjectSessions.target(claims: false)`) and its answer carries no project stamp for the
helper, so neither the App's nor the helper's default moves: showing a project is not editing it. Another session's project
is still refused before anything moves.

**What it does** (`AIProjectFocus.focus`):

1. The project's view becomes visible. A screen recording, asked about again right before every move (unhide, reopening
   the main window, placing, activating, un-minimizing and making key), on every round of the main window's reopen wait and
   when it ends, and on every round of the final wait: nothing more is brought forward from then on, and the answer says
   `screen_recording` (findings 2 and CXFOCUS1R2 3).
2. SkyCut is unhidden without activation. The main window's project needs the main window itself, found by its own identity
   (`AIEditorPresenter.isMainWindow`), never `mainWindow()`'s fallback, which with the main window closed is another project's
   window (finding 3). A minimized main window counts as there: AppKit's `canBecomeMain` needs a visible window and a
   minimized one is not visible, so presence is decided by `MainWindowPresence` (listed and visible or minimized; a closed
   window AppKit still lists is neither: measured with a window never put on screen), and it is brought back from the Dock
   in step 3 (CXFOCUS1R2 finding 4). Only a main window that is really gone is reopened (up to 3 s), else the answer is
   `no_window`. `AIViewPlacement.place(.visible)` gives a background project a window, switches the main window to the
   editor and orders it front.
3. `NSApp.activate()` asks macOS for the front, then the project's own window is made key.
4. The check (`ProjectFront` reads AppKit, `ProjectFocusOutcome.decide` judges, pure): every 50 ms with `Task.sleep`, so
   the main thread keeps running, until SkyCut is active and the project's own window itself is the key window, shows that
   project, is not minimized and is on the active Space; a sheet or panel of it holding the keyboard is not focus
   (finding 5). It stops at a recording, when SkyCut is still not active after 0.75 s (macOS declined) or after 2 s
   (`stopsWaiting`).
5. The answer: `focused`, `frontmost_project_id` (the project of the window the keyboard belongs to, null while another
   app is in front), `window_title`; when not focused also `reason` and one plain English `message`, and `frontmost_app`
   while another app is in front. Reasons, in the order they are judged: `screen_recording`, `no_window` (none found), `still_hidden`,
   `another_app_in_front`, `still_minimized`, `other_space` (another Space, or full screen there: it explains the failure
   before any keyboard, finding 7), `no_window` (not on screen), `other_window_has_keyboard` (another SkyCut window, or a
   sheet or panel of the project, which the message names).

**Activation since macOS 14 is cooperative**, which decides the design:

- An app's own `NSApp.activate()` is a request the system grants or declines "after considering the user's intent and
  larger system context"; only the active app can hand the front over, by yielding (`yieldActivation(to:)`) before the
  target activates, and `NSWorkspace` does that by itself when it opens an app (Apple, "Passing control from one app to
  another with cooperative activation"). A request from SkyCut while the user types in their AI app is usually declined,
  and not only then: CI's macOS 26 runner, which keeps an app named Accessibility in front, declined it too (2026-12-11,
  PR #601's first run, where the answer said `another_app_in_front` and named Accessibility). `NSApp.activate(ignoringOtherApps:)` is not used: AppKit marks it to be deprecated
  ("Use NSApp.activate instead"), its `NSRunningApplication` twin's option "will have no effect" since macOS 14, and a
  report on macOS 27.0.1 has it no longer activating even after a click.
- The MCP helper is a command-line tool the AI app started (Terminal or iTerm for Claude Code and the Codex CLI, the
  desktop app itself for Claude and Codex), and Apple DTS states that the frontmost app "should be the responsible code for
  any command-line tools that you run" (developer forums thread 807805, about `open` from Terminal). So when SkyCut answers
  `another_app_in_front`, the helper runs `open -b <SkyCut's bundle id>` (Launch Services, the documented hand-off) and
  sends the same call once more; SkyCut brings the window forward and checks again, and the AI gets that second answer.
  Never a third call. The hand-off comes after SkyCut's own answer, not before: SkyCut decides first (the recording, the
  window). `-b`, not a path: a path could start a second copy. `open` is given 5 s: the same thread reports command-line
  activation on macOS 26 that intermittently fails or does not return (FB21087054). No hand-off for a test App behind
  `SRTFLOW_MCP_SOCKET` (Launch Services would bring the installed SkyCut forward) or a helper outside an app bundle
  (`MCPFocusHandoff.openTool`). An older helper does not hand off; the answer then still tells the truth.
- If the user has switched to another app meanwhile, that app is not the one that asked, and macOS keeps it in front:
  `another_app_in_front` names it, and the AI asks the user to click SkyCut.
- CI's runner (2026-12-11): in PR #601's second and third runs the helper's hand-off never reached Launch Services. The
  suite's App must live under /tmp, and Launch Services never finds an app under /tmp by bundle id (measured on macOS 26:
  `lsregister -f`, then `LSCopyApplicationURLsForBundleIdentifier` -10814; the same bundle under /Users/Shared is found), so
  `open -b` exited 1 while the step passed. Since fix round 1 the step logs what `open` answered, opens the staged App by its
  path (only while Launch Services lists it as running), and is red when the hand-off does not reach Launch Services. Then
  (run 48640869743, both attempts) the runner granted it: SkyCut's own `NSApp.activate()` was declined, the helper's
  hand-off exited 0, and the second answer was `focused` with SkyCut active and the project's window key. The helper there
  is not the front app's tool, so this supports the design without proving the real case: the manual items do.
- A running AI session keeps the helper it started with until its client restarts: one from before this release does not
  hand off, so from Terminal its focus usually answers `another_app_in_front` and the user clicks SkyCut (accepted for the
  release, 2026-12-11).

**get_status** reports beside `project` (this call's own project) `editing_target`, the project a call without
`project` goes to for this session, decided exactly as the router decides it (`AIProjectTargeting.decide` with the
helper's remembered stamp, so a stamp from before a restart reads as the refusal such a call would get), and
`frontmost`: `app` in front, `skycut_active`, and SkyCut's front project window (`project`, `window_title`): its key
window while SkyCut is active, otherwise its front-most visible project window on the active Space. `skycut_hidden` only
when hidden. The main window counts as `primary`'s only while it shows the editor.

Checks: `scripts/check-mcp.sh` → `ProjectFocusChecks` (every reason and its order, sheets and borrowed windows, the stop
rule, set_view's arguments and the string reader on whole numbers beyond Int, the main window's presence, the answer and `get_status` shapes, the helper's decision and the real helper against a fake App
and a fake `open`: one hand-off, one more call, never for anything else) and `checks/MCP/focus-wiring.sh` (who may activate,
the router judging before it resolves and claiming nothing for focus, a recording check before every move, the main window
by identity, the helper's `open -b`); `scripts/check-look-jobs.sh` → `FocusRoutingChecks` (the real router: refused and
accepted focus requests leave ownership and the next `get_timeline {}` where they were; `mode: 1e20` is refused, never a
trap; a late recording stops focus, also while the main window's reopen wait runs and when it ends);
`scripts/check-e2e.sh` → `scripts/gui-smoke/e2e/project_focus.py`: the real App through the real helper, only on a
GitHub-hosted runner (it takes the front and the keyboard): `check-e2e.sh`, the launcher and the driver each require
`RUNNER_ENVIRONMENT=github-hosted` besides `CI` and `GITHUB_ACTIONS`, which local (`act`) and self-hosted Actions runners set
too (CXFOCUS1R2 finding 1); elsewhere the switch is cleared and the suite says it skipped the step. The helper's hand-off
goes through a wrapper (`SRTFLOW_MCP_OPEN`) that opens only the staged App, by its path, while Launch Services lists it as
running, and logs each attempt before `open` and what `open` answered after. The runner decides whether macOS grants the
front, so the step requires SkyCut's answer to match Launch Services' own view of the app in front (`lsappinfo`), one
hand-off that `open` carried out whenever SkyCut stayed behind, every hand-off finished (one that hung past the helper's
bound is red whatever the final focus), the project's own window and an unmoved editing target (`judge`, tested on canned
answers, CI run 3's failed hand-off among them, in `checks/E2E/Harness.py`, which also runs each layer's gate), and prints
the outcome and the hand-off. The hand-off from a real AI app is manual (section 八).

## 六、谁找哪一个

**任何新代码要用到工程时，找注册表（照下表挑 `primary` / `focused` / `all` 里的哪一个）或调用方给的那一个，别再假设只有一个工程。**

| 地方 | 用哪个工程 |
| --- | --- |
| 编辑菜单的拷贝 / 剪切 / 粘贴、它们亮不亮 | `focused` |
| File ▸ 新建 / 打开 / 最近打开，双击工程文件（`.skycut` / `.srtflowproj`） | `primary`（文件已经在工程窗口里开着就摆出那个窗口）；**AI 正在剪它**（`aiIsEditing`）就不换掉、开到新的工程窗口里（`userNew` / `userOpen`，方案 A.5 的做法）。工程窗口里的工程菜单同理，按那个窗口的工程判 |
| File ▸ 存储 / 存储为 | `focused` |
| 「最近打开」菜单什么时候刷新 | 读 `all` 的 `documentURL`（任何一个工程开 / 存都刷新） |
| 退出（App 的、录屏收尾之后答复的） | `all`，一个不放行就不退 |
| 录屏：设置页、残缺的结果、入轨 | 点 Record 的那个剪辑页的工程 / AI 的 `start` 传进来的那一个（`targetProject`）；它不在了交给 `primary`，代号全 App 不重号，入轨前那道代号核对照样拦住 |
| 录屏的崩溃恢复、恢复时的提示 | `primary`（恢复是启动时、主窗口的事） |
| 音频库试听时让时间线让路 | 试听面板所在的那个工程的引擎 |
| 设置 ▸ 优化媒体 ▸ 清空 | `all`：每个工程都 `reset()` 再 `scheduleRebuild()`（只管一个的话，别的工程的表还指着删掉的块） |
| App 一激活重核对素材位置 | `all` |
| 主线程卡顿日志的 context（在不在播） | `primary` |
| AI 的工具 | 按 `project` 参数（短 id），不带就是这个会话最后打开的那个，会话还没碰过工程就是 `primary`（`AIProjectTargeting`，[AI 接口](ai-control-mcp.md) 第四节第 46 条） |
| What the user is looking at (get_status `frontmost`, the check after set_view focus=true) | SkyCut's key window while it is active, else its front-most visible project window; a window's project via `ProjectFront.project(showing:)` (project windows first, the main window only on the editor) |

## 七、守卫

`checks/open-projects-wiring.sh`（`check-all` 里的扫描守卫）：全仓的代码里没有 `VideoEditProject.shared`、`VideoEditProject(` 只在注册表里；
`effectiveUndoManager` 退到 `ownUndoManager`、不碰 `keyWindow`；工程代号正好两处从 `DocumentGenerations.next()` 拿、没有自己数的；
App 的退出和录屏收尾之后的退出都问每个工程；录屏开录时记下 `targetProject`、入轨落回它；
工程窗口的 delegate 交出 `ownUndoManager` 且**先挂 delegate 再放内容**（按行号比）；主窗口的撤销管理器只交给 `.mainWindow` 的剪辑页；
按键先认自己的窗口；录屏的框走 `ScreenRecordingSheets`；换工程只取消自己的翻译、只作废自己的 upscale；关工程停引擎、作废导入、作废 upscale；
存盘前让输入框辞职要先过 `editorIsKey`；**后台工程**：`scheduleRebuild` 开头和防抖之后都问 `showsEditor`、挂上窗口之后重建、摘窗口只停预览
（`keepsProject` 那一支先 return）、关窗先问 AI 还在不在剪（第 ③a 刀，各自反向验证过：拆掉一处就红）；**导出的进度 / 停止 / 成片按工程分**
（第 14 条：编辑窗口和面板里不许只看 `exporter.isExporting`、状态视图先问 `belongs(to: project)`、每个 `exporter.export(` 都带 `for: project`，2026-10-18，三处各自反向验证过）。
Focus (2026-12-11): `checks/MCP/focus-wiring.sh`, sourced by `scripts/check-mcp.sh` (section "Focus"; reverse
validations in the PR).
写死旧字符串的几条也跟着改了：`checks/timeline-clipboard-wiring.sh`（编辑菜单接到 `focused`）、`checks/MCP/router-wiring.sh`（路由拿工程的那一行）、
`checks/project-file-wiring.sh`（转写按代号取消）、`checks/screen-recording-ai-wiring.sh`（设置页搬进 `ScreenRecordingSheets`）。

反向验证（2026-10-17）：①a 的六条 —— 往别的文件里加一行 `VideoEditProject.shared`、在注册表外建一个工程、撤销改回退到键窗口、代号改回 `&+= 1`、
退出改成只问 `primary`、录屏入轨改成落进 `primary` —— 各自当场红，恢复后绿。①b 的见第 ①b 刀的 PR 说明。

进程内冒烟（`scripts/gui-smoke/in-process/run.sh`，2026-10-17，两个工程：主窗口 p1、`projectWindow` 开的 p2，同一个素材文件夹里的两份工程文件）：
往 p2 的窗口按空格只有 p2 在播；在 p2 里加一条文字、沿 p2 窗口的响应链发 `undo:`：p2 的文字 7 → 6、撤销栈空了，p1 的撤销栈从头到尾是空的；
p2 里拨吸附，p1 跟着变；关掉 p2 的窗口之后开着的只剩 p1。

## 八、人工回归（发版前在真机上走一遍）

- [ ] 开一个工程剪几刀，⌘Z / ⇧⌘Z 一步步退、进；切去压缩页再回来，⌘Z 照常。
- [ ] 未命名工程剪了东西直接 ⌘Q：照旧问存不存；点「取消」不退出，工程还在。
- [ ] 时间线上选几段 ⌘C、⌘V：照旧粘在鼠标那一处；编辑菜单里拷贝 / 粘贴亮不亮和以前一样。
- [ ] 录一段屏：落在当前工程的 V1 末尾，⌘Z 一步退掉。
- [ ] 音频库试听一首：时间线的声音让路、停了恢复。
- [ ] 设置 ▸ 优化媒体 ▸ 清空：预览照常，之后后台重新转。
- [ ] 两个工程窗口（让 AI `open_project` 两个工程）：在一个窗口里按空格、⌫、⌘Z 只动这个工程；编辑菜单的「撤销」能不能点跟着键窗口的工程变（AI 的改动没登记动作名，标题都是「撤销」）；
      工程窗口的工具栏（工程菜单、素材库、录屏、字幕、导出）都在；在 B 窗口里点 Record，设置页弹在 B 上、录完落进 B。
- [ ] 一个工程窗口里正在改字幕文字，另一个工程在后台被 AI 改着（自动存盘）：打字不被打断。
- [ ] 让 AI `set_view background` 之后 `open_project` 一个工程：不开窗口；AI 照样改、导出；`set_view visible project=…` 之后窗口出来、预览是改过的样子、
      ⌘Z 撤得到 AI 在后台做的每一步。
- [ ] AI 正在剪一个工程窗口里的工程时，用户点它的关闭按钮：窗口没了、不问存不存，AI 接着改照样成功；AI 停下 5 分钟以上再关窗：照常落盘关掉。
- [ ] 工作台「更多 → AI 工程」浮层：后台工程在列表里，导出时写「导出中 42%」；点停止只停这一个（另一个工程照剪）；点打开窗口出窗口、预览是改过的样子；
      导出完点关掉：工程存好关掉、列表里没了。浮层里每个工程仍有名字、状态和三个操作，右键也有三样。
- [ ] AI 正在剪主窗口里的工程时，用户 ⌘N / ⌘O / 最近打开 / 双击一个工程文件（.skycut / .srtflowproj）：开到新的工程窗口里，主窗口里 AI 的工程原样、AI 接着改照样成功。
- [ ] 两个工程窗口，A 在导出（面板起的、AI 起的各一次）：A 的工具栏有进度条、预览条上有停止；B 的工具栏没有进度条、预览条上没有停止，B 点导出打开面板，
      底下写「“A 的名字”正在导出… 42%」、导出键是灰的、没有停止键；A 导完，B 的面板里不出现 A 的成片，A 的面板里有。
- [ ] Close a project window whose timeline shows a clip with its close button, then move the mouse; let the AI
      `set_view background` another one: SkyCut keeps running each time (the timeline's teardown publishes nothing,
      [case](../bugfixes/2026-11-27-timeline-teardown-publishes-scroll-offset.md); CI closes these windows without AppKit's event loop).
- [ ] Focus (section "Focus"; CI covers SkyCut's own path, never the hand-off from a real AI app). With two projects open
      (p2 in its own window) and SkyCut behind the AI app, tell the AI "switch to p2" in each client: Claude Code in
      Terminal, the Codex app, the Claude desktop app. SkyCut comes to the front with p2's window key (typing lands in
      it); the answer says `focused` true, `frontmost_project_id` p2. Again with p2 minimized, with SkyCut hidden (⌘H),
      and with p2 in the background (`set_view background project=p2` first): each time the same.
- [ ] Focus refusals: during a screen recording nothing moves and the answer says `screen_recording`; switch to another
      app (Safari) after asking and before the AI calls: Safari stays in front and `another_app_in_front` names it; p2
      in full screen on its own Space: macOS switches there, or the answer says `other_space`.
- [ ] `get_status`'s `frontmost` in each case above matches the screen (app, project, window title); `editing_target`
      is the project a call without `project` would change, and stays the AI's own project after it focused another one.
- [ ] Main window closed, p2's window open: "switch to p1" reopens the main window and focuses it (or answers `no_window`),
      never reporting p2's window as p1. With p2's Export sheet open: "switch to p2" answers `other_window_has_keyboard`
      and names the panel.
- [ ] Main window minimized: "switch to p1" brings it back from the Dock and focuses it (never reopens it, never
      `no_window`). Main window closed: "switch to p1" reopens it on the editor and focuses it. Main window on another
      Space: "switch to p1" goes to that Space, or the answer says `other_space`.
