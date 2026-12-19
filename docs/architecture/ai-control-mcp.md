# AI 接口（MCP）：让 AI 客户端调用 SrtFlow 剪辑

> 已生效的长期约束。产品决定、每一条拍板和理由见 [MCP 方案](../plans/2026-09-27-mcp.md)
> （推翻哪一条之前先读它为什么这么定）。这里写「只能这样做」的东西和人工回归清单。

## 一、结构：三段，活只在 App 里做

```
AI 客户端 ──(MCP：stdio，一行一条 JSON)──▶ skycut-mcp ──(Unix socket)──▶ SkyCut（AIToolRouter → AI*Tools）
```

| 部分 | 在哪 | 管什么 |
| --- | --- | --- |
| `SrtFlowMCPKit`（库） | `Sources/SrtFlowMCPKit/` | MCP 协议（`MCPServerCore`）、工具清单（`MCPToolName` + 三个说明文件）、选项词表、通道格式与 socket 收发。只依赖 Foundation，小程序和 App 共用 |
| `skycut-mcp`（小程序） | `Sources/SrtFlowMCP/`，打包进 `SkyCut.app/Contents/Helpers/` | 客户端按配置启动它。握手和工具清单当场回，工具调用转给 App；App 没开就 `open -g` 拉起来 |
| App 这一头 | `Sources/SrtFlow/AI*.swift` | `AIBridgeServer` 听 socket → `AIToolRouter` 排队、摆出剪辑页、记这一轮 → 各组工具 |

1. **工具清单只有一份**（`MCPToolName`）。小程序回清单读它，App 分派也 switch 它 —— 两边都是穷举，
   加一个工具漏了哪一边编译不过。**清单必须由小程序给**：Claude 一启动就要清单，不能为了列清单把
   SrtFlow 拉起来。**App 升级之后会话里跑的还是旧小程序**（它是客户端开会话时启动的进程）：App 的每个回答带上自己清单的指纹
   （`MCPBridge.Response.catalog` = `MCPCatalogSync.fingerprint`），小程序发现和自己的不一样就向 App 要它的清单（`MCPBridge.catalogTool`，
   App 在收发线程上当场答、不经主线程），从此按它回 `tools/list`、认它的工具名（新工具照样转给 App），老一代客户端发一次 `list_changed`，
   那一次的结果里说一句；这只证明 helper 已采用，不能保证客户端已刷新模型可用的名字和参数。缺项时重连并新建会话，
   分层诊断和操作见 [MCP 功能发现](mcp-discovery.md)。总说明只在握手时给，换不了（[案例](../bugfixes/2026-10-14-stale-helper-tool-list.md)）。这只救得了带着这套逻辑的小程序：
   这一版以前的小程序照旧要重开会话。
2. **选项词表**（转场、滤镜、文字动画、画面比例、帧率、分辨率）小程序拿不到 App 的类型，只能在
   `MCPVocabulary` 里抄一份 —— 抄的就会漂，`scripts/check-mcp.sh` 逐项和 App 的 `allCases` 对账。
3. **说明文字用英文，一个汉字都不夹**（模型读英文最准；AI 回用户时用用户的语言；2026-09-30 用户定：中文占 token，
   连「剪辑风格」「嗯、呃」这类举例也换成英文说法，`checks/MCP/CatalogTextChecks.swift` 扫总说明和整份清单）。每条写清：做什么、不传的参数怎么办、
   什么时候会回 `needs_confirmation`。所有工具共用的规矩写在 `MCPInstructions`（客户端会放进模型的上下文），
   其中一条是**只用 SrtFlow 的工具干活**：不拿别的程序（ffmpeg、脚本、终端）裁切 / 转码 / 复制 / 转换素材，不从网上
   下载素材，缺什么能力就告诉用户（方案第 31 条；2026-09-27 实测 Claude Code 拿用户自己 Homebrew 的 ffmpeg 转了副本、
   用 curl 下了配乐）。看画面用 look、量声音用 listen、改画面用 edit_clip —— 这三样补齐之后，这条规矩才站得住。
4. **stdout 只许写 MCP 消息**，一行一条，字符串里的换行必须转义（`JSONValue.encodedData` 就是这么写的）。
   调试输出写 stderr。
5. **工具不按个数卡，守三条**（方案第 33 条，2026-09-28 用户拍板；原来的「最多 40 个」撤了）：
   - **不许有两个长得像的工具**：加工具之前先看现有的加一个参数行不行（第四块的画面识别做成 `look` 的参数就是这样）。
     用途挨着的只能是一个只读、一个会改的（`transcribe` 只读、`generate_subtitles` 改字幕轨），说明里写清彼此的区别。
   - **只读的和写文件的不放进同一个工具**：客户端按 `readOnlyHint` 分组放行（Claude 桌面版分「只读 / 写入」两类，
     Codex 的 `writes` 模式也按它判），混在一起就只能按最严的标。
   - **说明总长度有上限**：整份工具清单（带外壳的 `tools/list` JSON，按 UTF-16 数）**10 万以内**（2026-11-10 MCP 按需说明迁移完收到这里，
     [按需说明方案](../plans/2026-11-09-mcp-guide.md) 4.1、第八节第 2 条；之前 2026-09-28 定 7.2 万、2026-10-02 抬到 8 万（`upscale_clip`）、
     2026-10-14 抬到 9 万（审美盲测的六样功能）、2026-10-17 抬到 10 万（碰工程的工具多一个 `project`）、2026-11-07 抬到 11 万（角色 A/B 的三个工具），
     都是用户定的）。上下文跟着说明总量走、不跟着个数走（合并工具省不了多少），用户那边还开着别的 MCP。**以后加工具只能先把说明挪进说明书，
     不再为说明文字抬上限**。上限和量法只有一份：`checks/MCP/CatalogBudget.swift`（ProtocolChecks 量小程序真发出去的那一份、UsageExampleChecks /
     ProductionSchemaChecks 量清单本身，都调它；以前三处各写一个 110,000、口径还不一样）。
     2026-11-19: 95,703 after moving card and parameter wording of tools no other lane was editing into their guide topics
     ([MCP guide](mcp-guide.md) item 17); keep new wording in the guide so this headroom lasts.
6. **按客户端怎么读来写：总说明是目录**（2026-09-30 用户拍板，[案例](../bugfixes/2026-09-30-mcp-text-truncated-at-2048.md)）：
   - **Claude Code**（默认开 tool search）会话开始只加载**工具名 + 总说明**（加上预先加载的 `skycut_guide`），每个工具的完整定义用到才搜出来加载。
     2.1.296 起总说明和预先加载的工具留 4,096 个字符、按需加载的工具留 16,384（之前一律 2,048，超了静默截掉）。
     **Codex**（0.147 起，GPT-5.6 以后的模型）走代码模式：工具不在初始提示里，模型在 `exec` 里筛 `ALL_TOOLS` 打印条目来找，每个条目带一份整份总说明；
     一次输出约 1 万 token 就截掉中间；参数定义超过 5,000 字节就删光参数说明（`tool_input_schema_max_bytes`）；0.167 在开发者消息里给每个 MCP 服务器
     列一行、带总说明开头约 250 字（2026-11-10 实测，[试点实测](../reports/2026-11-10-mcp-guide-pilot.md)）。官方要求总说明的前 512 个字符自成一体。
     Claude 桌面版的聊天没有核实，按整份清单每轮都进上下文算。
   - 所以给 AI 的文字分层，各管一件事：
     ① **总说明 = 入口 + 主动规矩 + 怎么读说明书**（2026-11-09 用户定，[按需说明方案](../plans/2026-11-09-mcp-guide.md)第八节第 1 条，
     改了 2026-09-30「总说明是目录、每个工具名都要在目录里」那条）：SkyCut 是什么、开头几步、几条要 AI **主动**做的规矩（开头问一次看着剪还是后台、
     只用 SkyCut 的工具、只用给的文件、剪整片先挑剪辑风格、没存过的工程存在哪要告诉用户、结果里叫做什么就做什么、什么时候先读说明书）。
     ≤ 1,200；前 512 字就是完整的最短用法、点到 `skycut_guide`。按需求分组的工具目录（带上用户会说的词：9:16、水印、配乐……）搬进了
     **说明书的地图**（`skycut_guide` 不带 topic）：Codex 每打印一个工具条目就带一份整份总说明（2026-11-03 那批会话里重复的总说明占找工具输出的
     32–59%），Claude Code 本来就把工具名单独列给模型，地图在说明书里一次读全；清单里每个工具都要**作为一项列在地图上**（GuideChecks）。
     ② **每个工具的说明 = 名片**（2026-11-10 两批迁移合完、方案 PR 6 起对**全部工具**）：≤ 450（目标 350），第一句说做什么、按工具性质写固定说法；
     参数说明 ≤ 120 且范围写数字（Codex 不显示 minimum / maximum）；参数定义 ≤ 4,500 字节（Codex 默认 5,000 就删光参数说明；例外 edit_clip、
     generate_media，名单不许变长，它们的名片要带上会影响对错的语义）；长话进说明书（[MCP 说明书](mcp-guide.md)第三节第 14 条）。
     ③ **出结果那一刻才用得上的规矩写在结果里**：`needs_confirmation` 的 `next_step`、任务结果的「用 get_job 等」、
     用户按了停止回的那句、`waiting_for_user` 的原话。
     ④ **说明书 `skycut_guide`**（2026-11-10 起，[MCP 说明书](mcp-guide.md)）：地图、每个工具的完整用法、五个通用主题（rules / conventions / paid /
     workflows / errors），用到才读、一次读一节；报错指到对应的主题（参数名写错的那句、路由 catch 的那一处）。
   - 往总说明里加东西之前先问：它是不是要 AI 主动去做？不是的话放进名片、说明书或者结果。
   - 守卫：`checks/MCP/CatalogTextChecks.swift`（总说明 ≤ 1,200、前 512 字点到 open_folder / get_timeline / look / export_video / skycut_guide；
     每个工具的名片 ≤ 450、参数说明 ≤ 120 且范围写数字、参数定义 ≤ 4,500 字节和例外名单；只用英文）；名片上按性质的固定说法和说明书主题在
     `checks/MCP/GuidePilotChecks.swift`；地图列全每个工具在 `checks/MCP/GuideChecks.swift`。
   - **按需求找工具**（2026-11-03）：总说明前 512 字同时点到批量编辑、换旁白同步、成片检查和快速审阅；完整的需求 → 工具在说明书地图里；
     详细 JSON 示例只在对应工具。
     示例里的身份是占位，先读 `get_timeline` 换成真实 id。`UsageExampleChecks` 按真实 schema 校验字段、必填、类型、枚举和范围，
     不再抄参数表。`sync_voiceover` 的一步撤销、无付费生成、字幕重新对齐和等待任务必须在前 512 字看见。
     结果里给的下一步也要用真实参数名；声音超出画面时，换旁白指向 `sync_voiceover`，普通裁声音写 `source_out`（源时间）/ `fade_out`，
     不许建议不存在的 `end`。需求对应关系见 [MCP 功能发现](mcp-discovery.md)，[本次案例](../bugfixes/2026-11-03-mcp-usage-guidance.md)。

## 二、协议：两代客户端都要接

2026-07-28 版 MCP 去掉了握手（[变更记录](https://modelcontextprotocol.io/specification/2026-07-28/changelog)）。
小程序是「dual-era」：按客户端怎么开口决定说哪一代。

| | 老一代（2025-11-25 及更早） | 新一代（2026-07-28 起） |
| --- | --- | --- |
| 开口 | `initialize`（带 `protocolVersion`、`clientInfo`） | 每个请求 `_meta` 里带 `io.modelcontextprotocol/protocolVersion` 和 `clientInfo`；可先调 `server/discover` |
| 版本 | 客户端要的认得就照回，不认得回我们最新的老一代版本 | 不认得回 `-32022`（`UnsupportedProtocolVersionError`，`data.supported` 列出两代全部版本） |
| 结果 | 原样 | 每个结果加 `resultType: "complete"`、`_meta` 里的 serverInfo；清单类再加 `ttlMs` / `cacheScope: "private"` |

- 支持的版本写在 `MCPServerCore.legacyVersions` / `modernVersions`。新版协议发布后先看变更记录，
  把新版本加进去、补自检，**别只改版本号**。
- 工具自己的失败是**工具结果**（`isError: true` + 一句话），不是协议错误：模型要看得见、能转述给用户。
  只有「没有这个工具」「没有这个方法」「解析不了」才回 JSON-RPC 错误（-32602 / -32601 / -32700）。
- JSON-RPC 的 id 原样回（整数回整数，不能回成 `7.0`：有的客户端对不上号）。

## 三、通道：小程序 ↔ App

- **一次调用一条连接**：连上 → 写一行请求 → 读一行回答 → 断开（`MCPBridge.Request` / `Response`，带通道版本号，
  对不上时 App 回一句「请重启 AI 客户端」）。客户端并排发几个调用也不用在一条连接上配对。
- **socket 按 bundle id 分开**：`~/Library/Application Support/<bundle id>/mcp.sock`（路径超过 103 字节退到
  `/tmp`，用 FNV 哈希区分 —— **不能用 `hashValue`**，每个进程的种子不同，两边算出两个路径）。测试版和正式版
  同时开着各连各的。目录 0700、socket 0600，连进来的再用 `getpeereid` 核一次用户号。
- For the staged `com.srtflow.e2e<PID>.skystudiosmoke` identity, `AIBridgeLocation` puts both the socket and
  provider marker in `bridge/` beside the bundle. The E2E helper gets those two exact paths and launches no App.
  See the [check catalog](../testing/check-catalog.md) for the scratch home's write guard.
- **还有人在听就不抢**：`MCPUnixSocket.listen` 先试着连一下，连得上说明同一个 App 开了两份，后开的那份不删
  前一份的 socket（删了等于把正在用的那份掐断）。
- **阻塞收发只在自己开的 `Thread` 上**，不进 Swift 并发的协作线程池（同
  [阻塞的媒体读取](blocking-media-reads.md)）。那条线程用信号量等主线程做完，它本来就是专门等这件事的。
- **小程序找 App**：从自己的路径往上找 `.app`，读它的 bundle id 算 socket；连不上就 `open -g -a <那个 App>`
  （不抢前台），最多等 45 秒。测试用的环境变量：`SRTFLOW_MCP_SOCKET`、`SRTFLOW_MCP_NO_LAUNCH`、`SRTFLOW_MCP_APP`。
  Since 2026-11-26 the launch carries `--env SRTFLOW_AI_LAUNCH=1`: a SkyCut started this way from the installer disk never
  asks to move itself to Applications ([build and packaging](../build/build-and-packaging.md) «Installing from the DMG»).
- **拉起来的那一次，结果最前面加一句**（`MCPBridge.relaunchNote`，2026-10-03）：之前打开的工程、文件夹都不在了，叫 AI 重新
  `open_folder` / `open_project`。不加的话它只看到「文件不存在」「没有这个 id」，要自己去猜（南极工程那一次就是这样）。
- **每个请求带着「这一次要的是这个会话的哪个工程」**（`Request.project` + 会话号 `session`，2026-10-14；2026-10-17 起一个会话一组工程，第四节第 46 条）：
  小程序一个进程一个会话，它记着这个会话的一组工程（`MCPSessionProject`）；带了 `project` 参数就带组里那个 id 的身份章，没带就带最后打开的那个。
  App 碰了工程的回答带上这次用到的（开 / 建 / 关的回开 / 建 / 关的那个，`Response.project`，身份章里有短 id）。字段都是可选的，老小程序 / 老 App 照旧能通。
- **App 卡住的时候**（2026-10-14，[案例](../bugfixes/2026-10-14-ai-calls-time-out-silently-when-app-hangs.md)）：
  - 小程序**分段等**：每 15 秒没回答就另开一条连接「探一下」（`MCPBridge.probeTool`，不是 MCP 的工具）；App 在**收发线程上当场答、不经主线程**：
    主线程此刻卡了多久（`MainThreadWatchdog.unresponsiveSeconds`；看门狗关着时自己投一个空块、从第一次没落地算起）、这个调用到哪了（`AIBridgeCalls`）。
  - **卡了 30 秒以上就不等**（多数客户端一个调用只等一分钟，要在那之前说出来）；主线程好好的、调用就是不回来，等满 120 秒。规则和话都在 `MCPCallWait`（纯值），
    等的那一段在小程序的 `CallWaiter`。
    The 120 s is a wall for every call, frozen App or not: work that can take longer answers with a job id first (export, `shots`,
    inspect_video, and since 2026-11-17 any look after 25 s, section 4 item 12), and a read must not hold its line until it is done
    (section 4 item 3).
  - **放弃时让 App 也放弃**（`abandon`）：还没开始的就不做了（路由轮到它时 `begin()` 回 false）；已经在做的照做完、照实说「在做」。小程序断开
    （客户端关了）而调用还没开始，App 同样记成放弃。不然 App 缓过来之后照做，AI 以为它失败了、再调一次就做两遍。
  - 回给 AI 的话回答三件事：卡了多久（或忙了多久）、这一步做没做 / 以后会不会做、告诉用户可以等或强退重开、再调之前用 get_timeline 查。
  - 上一次是因为卡死放弃的，下一个调用先探一下，**还卡着就不发**、当场说（`Not sent: …`）；缓过来了、或 App 已经不在了（照常拉起来）就照常发。
- **关掉主窗口不退出 App**（`applicationShouldTerminateAfterLastWindowClosed` 返回 false，2026-10-03 用户定）：SwiftUI 只有一个
  `Window` 场景时默认关窗就退出 —— 工程、AI 打开的文件夹全没了，下一次调用拉起来的是空的 Untitled
  （[案例](../bugfixes/2026-10-03-closing-window-quits-app.md)）。关了窗口 App 留在 Dock 里、工程还开着；点 Dock 图标 SwiftUI 把窗口开回来，
  AI 的一轮开始时 `AIEditorPresenter` 也会开回来。

## 四、工具在 App 里怎么做（每一条都是约束）

**冒烟客户端的失败证据**（2026-10-29）：假扮客户端的 Python 脚本也必须把 EOF、坏协议、JSON-RPC 错误显式报成失败，
超时标明调用名并记为结果未知，不自动重送有副作用的调用。后台记录日志用 `scripts/gui-smoke/run-logged.sh`，原样传出退出码；
不能以最后一条 echo 成功或「本地没任务」推断真实生成成功 / 没扣费。`checks/MCP/SmokeClientChecks.py` 在本地假小程序上守住这条证据链。

1. **一个工具 = 一步撤销。** 规则写成 `TimelineState` 上的纯函数（`AITimelineEdits`、`AIClipEdit`、
   `AISubtitleEdits`），在副本上算好、出错就抛，然后 `project.perform { $0 = next }` 一次提交：撤销登记、
   磁吸收尾、预览重建都走原来那条路。**而且每个改动工具都包在 `AIUndoGrouping.step` 里**：撤销管理器按
   用户事件分组，AI 的调用不是事件，不显式分组的话所有步堆进同一组、⌘Z 一按全退；也不许去手动关它自动开
   的那一组（下一次登记会抛异常、App 闪退）。包的那一段必须同步（没有 await），见
   [案例](../bugfixes/2026-09-27-ai-edits-share-one-undo-group.md)。新加改动工具时，照路由里那几个的样子包上。
   **一次调用里的每一次登记都要在同一个 step 里**：漏一处在外面（`add_clips` 以前先挂字幕、再进 step 放素材），
   它按事件自动开的组在后台关不上，之后每个 step 都嵌进去，撤一步全退；不是用户事件引起的**异步落账**（生成字幕、
   翻译写回、静帧转换失败删占位块、AI 的定格）也各包一层（[案例](../bugfixes/2026-09-27-ai-undo-swallowed-by-subtitle-attach.md)，
   `check-mcp.sh` 钉着）。
2. **能复用手动操作的全复用**：放素材走 `mediaImportLandings` + `insertImported`（撞上了往上抬一轨），
   切走 `split(clipID:at:)`，转场能不能放问 `transitionCapacity`（set_transition 的结果按渲染那几个函数报每条缝放在哪、实际多长、
   被夹短了原来要多长、余料不够定格补了多少、做不出来的为什么，`AITransitionReport`），删和 ⌫ 同一口径（链接开着带上伙伴），
   素材 → 片段走 `clip(for:)`，生成 / 翻译字幕走面板上那同一个任务，导出走 `VideoEditExporter`。
   AI 多出来的只有两条：**给绝对值**（改入出点时起点不动；拖把手则是连起点一起挪）和**V1 往后推 / 往前拉**
   （`insert`、`ripple`，只动 V1 和它们的链接伙伴；别的轨、文字、滤镜、字幕由「联动」开关决定跟不跟 —— 开着（默认）压在挪动 /
   删掉的 V1 片段上的东西跟着挪 / 删（`perform` 收尾统一做，[联动](timeline-linkage.md)），写进了 delete_items / freeze_frame 的说明，
   `get_timeline` 报 `linkage`、改动的结果带 `linkage: {moved, deleted}`）。**磁吸**跟着工程走：`get_timeline` 报 `magnet`；磁吸开着时
   改到 V1 的排布会把 V1 排紧，那次的结果带 `magnet: {moved, note}`（AI 没动 V1、V1 却变了，要让它知道为什么；改字幕、音量、别的轨从来不排，
   [案例](../bugfixes/2026-10-02-magnet-closes-v1-gaps-on-any-edit.md)）。
   同一次 add_clips 里两段都点名「新开一条轨」时第二段放进第一段开的那条；**只认点名要新开的**，前一段只是因为还没有
   音频轨才开了 A1，不算（[案例](../bugfixes/2026-09-28-new-audio-lands-on-a1.md)）。
   **An audio clip that names a track never lands on a track that already had content** (2026-11-17, MCP-2 / MCP-4,
   `AITrackLanding`, [case](../bugfixes/2026-11-17-new-audio-effects-land-on-voice-and-music-tracks.md)): on the named track (`A<n>`
   or the call's `new_audio` track) when it has room at that time, otherwise on another new track (one chain per asked-for track).
   The drop rule's fallback to the first free track sent effects to the voice and music tracks. A-numbers past the last audio track
   are created in the same call, right after the existing ones in number order and without gaps (`A5` with none becomes A1), so one
   call fills A1–A7 in one undo step. Audio that names no track still takes the first free track; video keeps the lift rule. Every
   clip that is not where it asked to be gets a `track` entry in its `adjustments` (`track_busy` / `track_hidden` /
   `tracks_numbered_without_gaps`, `overlaps`). add_voiceover's lines take the same path. duplicate_items still only opens one track
   past the last (`AITrackName.target`).
3. **排队**：改工程的调用按到达顺序一个接一个做（`AIToolRouter` 的 lines, `AICallLines`）。Claude 会在一条消息里并排发
   几个调用，不排队的话「接在 V1 最后」看谁先探完素材。`get_status` / `get_job`（最多等 30 秒）/ `cancel_job`
   不排队。
   **Reads let their line go** (2026-11-17, [case](../bugfixes/2026-11-17-look-hangs-and-dropped-calls.md)): the lines are
   `AICallLines` (one per project, per session and per session's opening / closing; joined in arrival order). A read still waits for
   the edits sent before it, but once it has read what it needs from the project it lets its line go (`AICallLines.letGo()`, after its
   last read of the project and before its first await), so nothing behind it waits for its rendering: look does this (timeline, file,
   files, text_scan; `shots=true` keeps the line, it reads the project at its end). Before, a look slowed by load held its project's line
   until its last frame and everything behind it hit the helper's 120 s give-up and was dropped. A new read-only tool that decodes or
   renders should do the same; anything that holds a line until it is done must not be able to take minutes. Two sessions' calls never
   share a line (different projects); they do share the decoder, GPU and CPU.
   A look's timed lifecycle starts **before queue selection**, including its session's pending open / new / close (2026-11-18,
   [case](../bugfixes/2026-11-18-look-switch-wait-outside-timer.md)). `queueKeys` still waits for the captured switch predecessor
   before choosing the current project. A pending job has session / Stop ownership but no `project`: claiming the old project
   could block the very close it awaits. After selection, `bindLook` records the actual project's line and Stop owner.
   Queued status / position / holder cover both waits. Cancellation never releases another call's line; its gate prevents later work.
   An explicit project or a file keeps its existing queue. A remembered stamp is not an explicit project argument.
4. **看得见**：**窗口只在开工程时摆一次**（2026-10-17 用户定，[多开方案](../plans/2026-10-17-multi-project-ai-editing.md) 板 3，取代方案第 32 条
   「每一轮的第一步摆一次」—— 几个工程各自一轮一轮地往前跳会乱成一团）：开 / 建进主窗口、会话第一次在主窗口那个（这一次打开）上做要摆剪辑页的事
   （`AISession.claimFirstShow`，真摆了才记：后台、录屏中不算摆过）、
   `set_view visible` 时切到剪辑页、窗口 `orderFrontRegardless`（摆到最前面但**不激活 App**，键盘留在用户打字的对话框里; the one exception,
   at the user's request, is `set_view focus=true`, item 70）；工程窗口开的时候
   摆一次（`OpenProjects`）。之后不再摆：用户挪别的窗口上来、最小化、切栏目都照他的来；主窗口的工程每次改之前照样过
   `AIEditorPresenter.prepareEditor`，只有窗口被关了才开回来、剪辑页从没出现过才切过去，然后等剪辑页把窗口的撤销管理器交给工程
   （没有它 AI 的改动进不了 ⌘Z）。每一步之后 `reveal`：选中改到的、播放头跳过去、时间线滚到看得见（不动窗口）。AI 从不移动鼠标、不模拟按键。
   **后台模式**（`set_view`，方案第 7 条；2026-10-17 起**按工程**，多开方案 F 节）：一次都不摆窗口、`reveal` 不选中不挪播放头（`seek` 例外：
   AI 就是要给用户看那一刻）；改动照样进工程、照样一步撤销。带 `project` 只改那一个（工程窗口放到别的窗口后面，主窗口那个不动）；不带改这个
   会话的默认（之后开 / 建 / 收下的照它），它开着的工程也都照它（看得见 = 各摆一次，`AIViewPlacement`）。总说明要求 AI 一次对话问一次
   「要看过程还是后台直接出结果」（用户说了就不问）。这次运行里一直有效，App 重开回到看得见（拉起 App 那一次的提示 `relaunchNote` 叫 AI 再调一次
   `set_view background`）。
   **窗口开得回来**（2026-10-14，[案例](../bugfixes/2026-10-14-ai-calls-time-out-silently-when-app-hangs.md)）：「打开主窗口」的动作两处存 ——
   主窗口出现时、和**菜单建好时**（`ProjectCommands` → `noteMenuOpenWindow`，实测比主窗口早 1.2 秒；主窗口从没出现过也开得回来）；
   刚启动时窗口和这个动作都还没有就等最多 10 秒（内存吃紧的机器上窗口 8 秒后还没出来）。开回来的窗口**从不激活 App**：看得见时
   `orderFrontRegardless`，**后台模式和录屏中 `orderBack`**（开回来只为了让改动进得了 ⌘Z，不该盖住用户在看的窗口、不该被录进去）；
   刚开回来时等剪辑页交出撤销管理器最多 10 秒。真开不回来才叫用户开，话里的快捷键是 `editVideoShortcut`（和菜单对账，以前写着 ⌘3）。
5. **不许弹模态框。** 用户在对话框那边，看不见也点不着，调用就一直挂着。2026-10-17 起 AI 开 / 建工程只在主窗口是空的 Untitled 时装进主窗口，
   否则开自己的窗口（第 46 条 ⑦）—— 主窗口里「从没存过、又剪了东西」的工程不再被换掉，也就不会弹「要不要存」（以前是先替它存进
   `SkyCut/工程` 再换、结果里写 `previous_project_saved_to`）。`close_project` 关主窗口那个之前先替它存好（方案第 34 条：不问也不丢）。
6. **批准只用于删文件、读别处的文件、预算内偏离已授权的生成规格；硬预算不能一次性绕过**（方案第 34 条，2026-09-28 用户拍板：「少问几次，越少越好。核心就是删除文件需要问」；
   2026-10-17 AI 多开方案板 9 把花钱也收进这一套 —— 当时是 fal 的美元，2026-10-28 起是 Sky Studio 的积分）：
   - 删进废纸篓先问（`AIFileTools`）。 So does `clean_motion`, which deletes rendered motion movies for good (item 64).
   - 读点名文件夹以外的文件**问一次**，同意了就记住那个文件夹（`AIReadGrants`：含子文件夹，重启也记得，设置 → 连接 AI 里
     列出来、能删）。文件夹太大（根目录、顶层文件夹、卷的根、个人文件夹本身）时只记那个文件 —— 不然同意读一个文件
     就放开了整个家目录。问题里写明「同意之后记住这个文件夹」。
   - **从不覆盖**：导出、新建、另存撞名都加编号（`ExportFileName.unoccupied`），所以不问；AI 要替换旧文件就先用
     `manage_files` 把它删进废纸篓（会问）。 This holds when the file is written, not only when the folder was listed:
     export_video reserves its name and both export tools claim names atomically ([export settings](export-settings.md) §5 item 6).
   - `generate_media`、`upscale_clip` 超了每日积分硬上限：当场回 `daily_budget_exceeded`，不发越额确认码。
     The result names the limit as SkyCut's own setting with the numbers and options. The first is the exact `set_settings` call with SkyCut's question and a token for exactly that raise: the user's yes to it is the approval (「只问一次」, 2026-11-25); any other value still asks (item 68).
     预算内的草稿越档按批准模式在 `SkyStudioJobGate.decide` 发码；全部权限也不跳过硬上限。都不在提示条上问。
     改这几条（什么时候问、硬上限、草稿怎么挑）时，同一次改动里一起改剪辑风格共用规矩第 11、13 条（中文稿和英文资源，第 32 条），
     它教 AI 的就是这一套（[案例](../bugfixes/2026-11-13-recipe-rules-teach-budget-bypass.md)：11-01 改了这里，那条还教了 AI 十几天用确认码越过每日预算）。
     Since 2026-12-02 (MCP-41) those two rules only point at `skycut_guide topic=paid` and add_voiceover's `paid_confirmation`,
     so such a change goes into those guide texts (how each tool gives its price, who waits for a reply), which
     `RecipePaidGuideChecks` pins (item 32).
   - **声音库的三件事**（2026-11-10 声音 PR 6，第 58 条）也在 `SkyStudioJobGate`：用录音建声音 / 加录音的**授权**和**一次性费用**（建 MiniMax 版、
     设计声音）请求批准模式问；**全部权限**下（声音 PR 7，`SkyStudioVoiceStanding.voiceAsk`）这个账号有有效的长期授权就不问 —— 建声音带
     `consent: "standing_grant"`，设计、建 MiniMax 版直接做，结果的 `full_access` 和工程的提示条说做了什么、最多花多少 —— 没有就照请求批准模式问一次、
     问句后面接打开全部权限时那段说明（令牌另绑那一版），点过头补记长期授权、以后不再问。一次性费用先判每日硬预算；**删声音**请求批准模式问一句、
     全部权限直接删（也说一句）。长期授权怎么记、撤、升级时补记见 [声音库](voice-library.md)第八节第 9 条。
   - **AI-written motion pages never ask** (item 64): the user decided on 2026-12-05 that AI pages never ask: the locked helper
     has no network or file access, and a toggle was declined. (From 2026-11-17 a new page asked once in request-approval mode.)
     The network lock, page locks, limits and the six page checks are the same in both modes; an older client's `confirm_token`
     on `set_motion` is accepted and ignored (`MCPArgumentCheck.retired`).
   - **The 5th identical paid request in a row** (user, 2026-11-25; `SkyStudioRepeatGuard`) asks once in both modes, also in
     change_voice and add_voiceover, which ask nothing else; one question with the draft or fee question when there is one, and a
     yes covers only the identical-request question for the rest of that run ([Sky Studio jobs](sky-studio-jobs.md), "Identical
     paid requests in a row").
   操作确认的入口是以下四处（设置权限另见其合同）（`AIFileTools`（含服务器角色删除）、`AIWorkspace.confirmReading`、`SkyStudioJobGate`、`AISettingsApproval`），`scripts/check-mcp.sh` 扫描钉着。
   `AIConfirmations`（自己的文件，时钟可注入）发的令牌绑着具体那件事（`action` 字符串），一次有效、**三十分钟**过期（2026-10-15 从十分钟延长），
   换一件事拿它来不认、也不消耗它；**同一件事还在等答复就回同一张**（有效期重新算：AI 等用户回话时又调一次，拿到的还是它，不会误以为过期）；
   **拒绝说原因**：结果里的 `confirm_token_refused` 分过期 / 用过了 / 是别的请求的 / 不是 SrtFlow 发的，`valid_for_minutes` 写着有效期
   （[案例](../bugfixes/2026-10-15-confirmation-token-refused-without-reason.md)：反馈说「过期太快」，其实是每问一次发一张新码、被拒又不说为什么）。
   时间线上的改动一律不问。 AI-written motion pages do not ask either (item 64, since 2026-12-05).
7. **长任务回任务号**（客户端对一次调用大多只等一分钟）。结局在任务结束的**那一刻**记下（导出挂在
   `isExporting` 变回 false 上 —— `@Published` 在赋值前发，那时成品路径 / 错误已经写好；导出的结果带 `audio_loudness_lufs`、
   `audio_peak_dbtp`（since 2026-11-17: the exported file's own true peak, measured after encoding; before that `audio_peak_dbfs` was the
   pre-limiter peak and read like a clipped file），混音过了 −1 dBTP 被限幅器压过的还带 `audio_peak_before_limiter_dbtp`、`audio_limited_seconds`、
   `audio_max_reduction_db`，压过 3 dB 的再带一句 `note` 叫 AI 用 `set_track master volume_db` 压下去再导（`ExportAudioReport`），
   [成片的声音](export-audio-mixdown.md) 第二节第 3 条；生成字幕挂在 `stage`
   上并且 `dropFirst`，订阅那一刻发的是上一次任务留下的结局；**开始和做完的结果都带 `video`：成片的宽、高、帧率**（`AIVideoSize.output`，
   和导出管线同一个 `cappedSize`：画布封短边、只降不升，帧率是工程帧率）。AI 指定的分辨率只用于这一次
   （`settingsOverride`），不写回用户在面板上记住的设置；压缩 / 烧录同理（第 24 条）。
   送 Sky Studio 的任务（`generate_media`、`upscale_clip`、`change_voice`；2026-10-28 起，之前送 fal）跑着时 `get_job` 带阶段：`phase`（preparing /
   uploading / queued / processing / downloading / finishing，生成在等退款时是 waiting_for_refund）、`queue_position`、`transfer_percent`、
   `phase_seconds`、`typical_seconds`（`CloudJobProgress.json`，经 `AIJobs.Job.liveDetail` 并进来；处理中没有百分比，给的是阶段 + 排队位置 +
   已用时间 + 典型时长，[Sky Studio 的任务](sky-studio-jobs.md)第一节「阶段」）；交上之后还带 Sky Studio 的任务号 `skystudio_job_id`
   （跑着、做完、没做成、停了都带，第 44 条）。结束了 `get_job` 统一去掉阶段那几个字段（`AIJobResult`）。配旁白报的是几批各在哪（第 40 条）。
   **一次一个的活排队**（2026-10-17，[AI 多开方案](../plans/2026-10-17-multi-project-ai-editing.md) 板 6、K 节；`AIWorkQueue`）：导出（导出器只有一个）、
   转写 / 生成字幕（一个串行槽）、翻译（一个宿主）占着时，AI 的调用不再回「已经在做了」：照样回任务号，`get_job` 报 `status: queued` 和
   `queue_position`（1 = 下一个），道空了自己开始、先来先做。界面上起的（导出面板、生成字幕面板）不进队、照旧在空着时直接开始，队里的等它们做完。
   `listen mix=true` 的按层量（2026-11-16）排在第四条道 `mix` 上（界面上没有对应的活，道空不空只看 AI 起的那一个；第 13 条）。
   取消排着的只从队里拿掉，开始了的才去停那件事（`AIQueuedWork.cancel`，不然会停掉正在做的别人的那个）；排着的导出用的是调用那一刻的时间线，
   几个排着的导出各占各的文件名（`reservedOutputs`）。分镜本来就在 `MediaReadQueue.shots` 上排着、配旁白是同步工具，都不进这条队。
   `checks/ai-work-queue-wiring.sh` 钉着。
   **任务在等用户动手时必须说出来**：结果和 `get_job` 里带 `waiting_for_user`（总说明要求 AI 立刻转告），
   SrtFlow 顶上的提示条同步显示。现在只有一种：翻译缺语言、macOS 弹下载框（只能由用户点，苹果不给静默下载）——
   这时把 SrtFlow **激活**、主窗口摆到最前面（AI 接口里唯一故意抢前台的地方），并由 `AIDownloadWatch`
   每两秒问一次系统真实状态（系统框的进度条会停）。翻译的原文语言**按字现判**（`AITextLanguage`），
   不信工程里记的旧语言（AI 会整轨改写原文）。见
   [案例](../bugfixes/2026-09-27-ai-translation-stale-source-language.md)。
8. **AI 看不见画面**，所以结果里替它量：`set_text` 按成片的画面排一次版，回几行和文字块在画面上的位置
   （`block`：左、上、右、下的比例）；有词被从中间折断（拼音文字的两个字母之间）、或者文字块出了画面（按预览
   选中框那一份版面框量，写明哪条边出去几像素），各给一条提示让它改（`AITextFit`；2026-09-27 竖屏 110 号的
   「Antarctica」被折成两行，同一天冒烟 130 号的「南极探险」折成两行顶出了上沿）。以后加的画面类工具同一个思路：
   能量的就量出来回给它；量不出来的让它用 look 看。
9. **短 id**：UUID 前 8 位，撞了整体加长；收的时候前缀唯一就认。**轨道名** V1 = 主轨、V2… = 上层视频轨、
   A1… = 音频轨，和专业剪辑软件同一套叫法。
10. **AI 做出来的文件**放在起点下面的 `SkyCut/导出`、`SkyCut/工程`（名字跟着 App 语言；2026-10-18 改名之前这个子文件夹叫
   SrtFlow：起点下面已经有的接着用它、两个名字都认，`DefaultFolder.aiFolder`，[产品名与代码名](product-name.md)）。起点只有一条规则
   （`DefaultFolder`，手动的打开 / 存储为面板、导出面板第一次用的位置也用它）：点名的文件夹 → 工程的家 →
   「下载」，**没有「影片」**（2026-09-27 用户拍板）。工程的家一般是工程文件所在的文件夹，AI 存在
   `X/SkyCut/工程/`（或 `X/SrtFlow/工程/`）里的是 X —— 不然下一次的成片会进 `X/SkyCut/工程/SkyCut/导出`，读 X 里的素材也要多问。
   **AI 改了一个从来没存过的工程，改完马上存进 `<起点>/SkyCut/工程`**（`saveIfNeverSaved`，撞名加 2、3，
   不覆盖也不问），结果里带 `project_saved_to`，之后交给自动保存；手动剪的未命名工程照旧等用户存 —— 除非 AI 要打开 / 新建别的工程：
   那时先用同一个办法存下来再换（`saveUntitled`，第 5 条）。
   `open_folder` 不列根上的 `SkyCut/`（和改名之前的 `SrtFlow/`），免得把上次的成片当素材。
编辑参数的当前范围、requested/applied/adjustments、原子性与素材加载状态见 [MCP 编辑参数合同](mcp-edit-parameters.md)。

11. **画面怎么放（`edit_clip` 的 fit / crop / x / y / scale，方案第 31 条）**：只改这一段的 `crop` 和 `placement`，
   **从不改素材文件、不出副本**。规则在 `AIFrameFit`（纯值）：
   - **直接给源矩形（region，2026-11-02）**：`{x,y,width,height}` 按源旋转摆正后的画面、左上原点 0–1；
     默认完整显示，`fit=fill` 在区域内居中铺满。替换旧裁切和摆放，不与 crop / 自动取景 / 手动变换混用；
     整次先验，原生裁切可超过传统 45% 限制，结果返回实际区域及最终变换。单项和批量共用；
     像素边界、动画组合、工程 v33 与回归合同见 [预览自由变换](preview-free-transform.md)「MCP 的源矩形取景」。
   - **铺满（fit=fill）= 源画面上一扇和画布同比例的窗正好映到整幅画布**。先用裁切收（每边最多 0.45，
     `ClipCrop` 的上限），收不下的交给摆放框（把裁剩的画面放大、挪到窗对上画布，框的中心可以在画布外）。
     裁切一次收得下时摆放框就是默认布局、存 nil —— 检查器里看到的只是一个裁切。16:9 转 9:16 焦点偏在
     一边时只靠裁切做不到（右边要裁 0.68），这是两样一起用的原因。
   - **完整显示（fit=fit）**：裁切 = 可用区域，摆放回默认。fit 从整幅画面起算，除非同时给了 `crop`。
   - **按位置和大小（x / y / scale）**：scale 相对默认布局（1 = 裁剩的画面完整放进画布）；只改裁切时中心和
     大小不变、宽高比跟着裁剩的画面走（不拉变形）。
     **中心能到 −2…3**（`AIFrameFit.centerRange`，2026-09-29 验收实剪：放大的幻灯片只看得到中间）：画面比画布大时中心要出到 0–1
     外边，画面的边才够得到画布的边（16:9 铺满 9:16 是 3.16 倍，0–1 只看得到中间那六成多）；scale 最大 6，所以 −2…3 够到任何一边。
     位置关键帧同一个范围。工具说明（edit_clip、set_keyframes）里的范围和它对账（`FramingChecks`）。
   - **去黑边（remove_black_bars）**：从这一段用到的那一截里均匀抽 5 帧（`AIFrameSampler`，小图），`AIBlackBars`
     找四边连续的黑行 / 黑列（最亮的点 ≤ 40、平均 ≤ 20），**几帧合起来每边取最小**：只要有一帧那儿不黑，那儿
     就不是黑边（夜景的暗天不会被当成遮幅）；整帧都黑的帧不算数；遮幅里压着字幕的扫到字就停。**黑边要有一道边**
     （2026-10-14）：黑行后面紧挨着的一两行比黑边亮出 20、或者里面有亮点（字幕、黑底上的东西）才算；水下、暗棚这种一点点
     亮起来的暗处那一边「说不准」—— 单看一帧（look）当没有，几帧合起来时不参加（遮幅电影里碰巧一帧是夜景，别因为它认不出遮幅），
     每一帧都说不准就当没有（[案例](../bugfixes/2026-10-14-ai-tool-small-issues-from-blind-test.md) 第 4 条；黑底上的一个圆和遮幅里的字幕一帧里分不出，照旧算黑边）。找到的黑边
     当作「可用区域」：单独用就是裁掉它，配 fit / fill 就在它里面算。看到什么写进结果（`black_bars`）。
   - **铺满时对准主体（focus 默认 subject）**：窗不用裁（素材和画布同比例）就不去认；要裁时抽 5 帧，用 macOS 自带的
     Vision（`AIVision`）认人脸 → 人（上半身）→ **字多时对准字**（幻灯片、录屏，第 37 条）→ 显眼的东西（注意力显著区），
     `AISubjectFocus` 按帧挑点（几张脸放得进
     窗就对准合起来的中心，放不进对准最大的那张）、几帧取中位数；主体在这一段里走动超过半扇窗时结果里带一句
     提醒（固定的窗跟不住，建议切开分别铺）。认不出来就照正中铺。focus_x / focus_y 直接给点、focus=center 跳过认。
     Vision 的 `perform` 同步卡线程，在 `MediaReadQueue.analysis` 上跑（[阻塞的媒体读取](blocking-media-reads.md)）；
     它的框是左下原点，换成左上原点只在 `AIVision.topLeft` 一处。
   - 「约等于默认就存 nil」只有 `PlacementDefault` 一处（半个输出像素，检查器写摆放也走它）。
   - 位置 / 大小做了关键帧的段不改（静态摆放会被关键帧盖掉），报错请用户先删关键帧。
   - `edit_clip` 分两步：`AIClipTools.plan` 可以 await（要看画面的在这一步抽帧、识别），`apply` 同步提交、
     包在 `AIUndoGrouping.step` 里；中途画布变了（用户换了画面比例）就不提交、请 AI 重来。
   - 读回来：`get_timeline` / `edit_clip` 的结果里每段画面带 `picture`（`fills_frame`，非默认时 x / y / scale / crop）；
     默认布局又正好盖满的段不写，省 token。Since 2026-11-17 `fills_frame` counts rotation, crop, flips and position / size / rotation
     keyframes over every frame the clip is on screen; when it is false the picture adds `fill_scale` (the smallest steady scale that
     covers throughout) and, when it fails only part of the time, `fills_except`; set_keyframes returns `picture` too. One geometry
     with look's `uncovered`: [预览自由变换](preview-free-transform.md) "Does the picture cover the frame".
12. **看（look，方案第 31 条）**：AI 看不见画面，就给它看。两种看法、一次回一张图 + 每帧一段文字：
   - **时间线**（不给 file）：成片在那一刻的样子。`AIFrameComposer` 按预览的层序合成 —— 视频轨（自己调
     `VideoEditCompositionBuilder.build`，**不借播放器上挂着的那份**：AI 刚改完就看时，预览的重建可能还在防抖里）→
     滤镜（预览那串 `FilterStack.ciFilters`）→ 形状（导出那份 PNG）→ 文字（`TextRenderer`，时刻先 `quantize`）→ 字幕
     （预览那个 `BurnInSubtitleOverlay`，`ImageRenderer` 离屏按画布像素渲）。**每一层调现成的那一份，不另写**。
     每帧另附「画面上有谁」：看得见的片段和轨、文字、字幕。
   - **素材文件**（给 file）：挑镜头用，`AIFrameSampler` 抽帧（`MediaAssetCache` 的素材、async 取帧不卡线程）。
     点名文件夹以外的文件先问。一帧都取不出来时说为什么（`AIUnreadableVideo`：文件不在了、HEVC 存成「hev1」macOS 不开、
     这台 Mac 解不开这种编码），解不开的叫 AI 用 compress_videos 转一份 H.264 再用（自带的 ffmpeg 照读）；text_scan、shots、
     一次看几个文件同一句（[案例](../bugfixes/2026-10-14-ai-tool-small-issues-from-blind-test.md) 第 3 条）。
   - **尺寸分开说**（2026-10-14，[案例](../bugfixes/2026-10-14-ai-thinks-export-is-720p.md)）：看文件时结果里 `video` / `image` 是**文件本身**的
     宽高（视频还有帧率、时长），`pictures_scaled_to` 是发给 AI 的图缩到了多大（最长边 1280，只为了看）。以前只回后者、叫 `picture_size`，
     AI 拿 look 看成片时把它当成了成片的尺寸（三条片子都以为是 720p）。看时间线回的 `canvas` 是工程画布，成片多大看 export_video / get_job 的 `video`。
   - 几帧拼成一张（`AIContactSheet`：试每种列数挑最接近 4:3 的、最后一行至少半满、竖画面整张不高过宽的 1.25 倍，
     每格左上角标时刻），JPEG，跟在文字后面作为 MCP 的 `image` 内容回去（`AIToolResult.images`）。一次只回一张：
     几张分开的图每张单算 token。
   - 每帧的文字（`AIFrameDescription`）：Vision 的标签（前 6 个、把握 ≥ 0.3；**只是粗猜**，AI 生成的、少见的画面常认错 ——
     2026-09-29 验收里潜水员认成水母、冰面航拍认成地图，工具说明叫 AI 以画面为准）、人脸框（大的在前）、人数、主体、
     画面上的字（accurate + 自动判语言，**连同它的框**，最多 6 块）、平均亮度、黑边。看不了图的模型传 `image=false` 只拿文字。
   - **uncovered** (2026-11-17): a timeline frame where no picture covers part of the canvas also says where — a bare edge with how deep
     the gap reaches, a bare corner with how far it runs along each edge, in canvas pixels (`AIPictureCoverage.uncovered`). Worked out
     from the clips' geometry at that moment (the same clips `on_screen` lists, with their entrance / exit motion), never from pixels:
     dark footage is not uncovered; black bars inside the footage stay under `black_bars`. Rule: [预览自由变换](preview-free-transform.md)
     "Does the picture cover the frame".
   - **The sound under the frames** (`sound`, 2026-11-18, production feedback MCP-66): the AI matched a hit to a cut by reading
     listen's numbers against look's frames by hand. A timeline look with `sound` (a list of rows, top to bottom, at most 4: `mix`, a
     track `A1`, tracks joined by + `V1+V2`, or `rest`; `true` = `["mix"]`) draws the timeline's sound under the sheet in the same
     picture. Rules:
     ① **One measurement, the export's**: `AISoundStripMeasure` runs `MixMeasurement` over the strip's frames with the rows' layers —
       SkyCut's engine rendering `AudioEngineConfig.make(from:)` offline on `MediaReadQueue.export`, never the preview's engine — so
       each frame's level and true peak are the numbers `listen mix=true` reports (before the limiter). Track rows parse and refuse
       exactly like listen's `layers` (`AIListenMixPlan.layers`). It renders alongside the frames (`async let`), after the look has
       let its line go; a cancelled look stops it between blocks.
     ② **Which seconds**: the frames' times with half their spacing either side (at least a frame, at most a second; one frame gets a
       second either side), or the clip's seconds when the frames are spread over `clip_id` (`AISoundStrip.window`).
     ③ **How it reads** (`AISoundStripDrawing`): one row per sound, each pixel column the frames under it (mean level solid, highest
       true peak light, red above the limiter's −1 dBTP ceiling), height = √amplitude (half height ≈ −12 dBFS: every 12 dB halves it);
       a blue line where each audible segment of the row's tracks starts, labelled with the clip's short id where there is room; tiles
       are labelled `#n` and a white dashed `#n` line marks each on the strip; the ruler is in timeline seconds with frame ticks when a
       frame is at least 4 px wide. The result's `image` note says all of that; `sound` lists the seconds drawn, each row's
       `loudest_at` (start of the loudest frame) and `peak_db` (listen mix=true's definitions) and the starts (≤ 24, the rest counted).
       `image=false` returns the numbers only. How loud and when, never what a sound is (`listen describe=true`).
     ④ **Timeline looks only**: with `file`, `files`, `shots` or `text_scan` it is refused with the reason.
     ⑤ **inspect_video's evidence sheet** draws the same strip under its screenshots (`AISoundStripMeasure.inspection`): the mix its
       report already measured per frame (after the limiter, as delivered, or the supplied export's own levels) over the checked range,
       no second render ([成片疑点检查](finished-video-inspection.md)).
     Catalog: one parameter; the other look notes were reworded shorter so the catalog does not grow; the wording is in the guide's
     look topic (`sound` section). Checks: `checks/MCP/LookSoundChecks.swift` (window, columns, summary, the drawing read back pixel by
     pixel) and `scripts/check-look-jobs.sh` → `LookSoundChecks` (a real project: the engine's render, the loudest frame, the starts,
     the picture, the refusals); the inspection harness checks the evidence sheet carries the strip.
   - 只读：不改工程、不挪播放头、不摆窗口；排队（刚发的改动先做完再看）。
   - **Never more than about 25 s without an answer** (2026-11-17, [case](../bugfixes/2026-11-17-look-hangs-and-dropped-calls.md)): the
     router runs look through `AILookCall` before awaiting line selection. Not done within 25 s (waiting for a project switch, behind edits,
     or rendering on a busy Mac), the
     call answers with a job (`AIJobs` kind `look`): `job_id`, status `running`, or `queued` with `queue_position` and `waiting_for`
     (the call holding the line). The look goes on; its answer becomes the job's `result` and get_job brings the picture with it.
     cancel_job / Stop: still queued, it never starts; running, its task is cancelled and it stops at the next frame
     (`Task.checkCancellation()` in `AIFrameComposer` and the look loops); only its own session may cancel it. Done in time, the answer
     is exactly as before. Where a look's time goes (measured on one-keyframe 1080p clips, like generated footage): about 4 s for 12
     timeline frames on an idle Mac, mostly decoding each requested frame from its clip's keyframe (150–400 ms a frame) and Vision
     (50–150 ms a frame); it grows with the load (20 s for the same look at load 55–80). Checked by `scripts/check-look-jobs.sh`
     (real App objects, including the router entry after the argument check) and `checks/MCP/router-wiring.sh`; the protocol check and
     live helper transport remain in the real helper checklist (section 8).
13. **听（listen，方案第 31 条）**：AI 听不见，就把声音量给它。**Since 2026-11-17 a clip or a file is measured from one bounded read
   of exactly its window per call** (`AIListenAudioWindow`, the read described below, on `MediaReadQueue.analysis`; no range = the
   whole file): `peak_db` is the **true peak** (dBTP, `TruePeak`: the measure the export limiter holds at −1, so listen, mix=true and
   get_job say the same thing), `loudest_at` is **the start of the loudest frame** at the project frame rate (`AIListenFrameGrid` →
   `AIListenSampleFrames` → `AIListenPeaks`; a clip's frames are its timeline frames mapped through its speed, each with its heard
   gain), and one clip or file also gets `peak_at`. Before that `peak_db` was the window peaks of the shared waveform and `loudest_at`
   the middle of the loudest curve step (27.5 for an 80 s track: a 5 s step; [case](../bugfixes/2026-11-17-export-peak-before-limiter-and-binned-loudest.md)).
   Clip gain is applied to each decoded source sample at its mapped timeline time **before** true-peak interpolation and
   energy accumulation (`AIListenSampleGain`, reusing the engine's `AudioGainRamps` / `GainTable.Sampler`, plus the track fader).
   A frame midpoint gain must never scale a raw frame peak. Level, curve, peak and loudest frame share those gained samples;
   only their timestamps are then mapped to the timeline. File PCM stays raw. `ListenSampleGainChecks` covers within-frame
   fades / curves; `ListenGainChecks` in the real App's parameter check covers the clip entry, one read and the raw-file control.
   The waveform can't give either (no samples between its buckets), and making every import pay a 4× oversampling for an AI-only
   number was rejected, so listen pays per call: about 0.13 s per minute of stereo (M1, AAC). The whole-timeline listing reads each
   listed clip's window; what the 40 s budget doesn't reach says "still measuring". A window's first five and last six samples
   count only their own magnitudes (their interpolated points would read past the cut). Edges, frames and the AAC path are in
   `checks/MCP/ListenPeakChecks.swift` and `ListenRangeChecks.swift`. `AIAudioLevels`（纯值）：
   - 窗和均方桶的边对齐（两桶一窗，48kHz 约 43ms）：不对齐的话跨在「响 / 静」交界上的桶会把能量摊进隔壁的静音窗，
     静音段两头各缩一截。
   - **电平只算有声音的部分**（静音窗不进平均：一段话停顿多，整段平均会被拉低，AI 配音乐会配得太响）；dB 走
     `AudioGain.decibels`（电平表也是它，−60 = 静音或更轻）。
   - 片段 = 成片里听到的：窗换成时间线秒，乘 `EditClip.heardGain`（段音量 / 曲线、渐入渐出、轨道推子；波形条画
     「听到的声音」也是它）。静音、藏起来的段、藏起来的轨不量（量出来的数会让 AI 以为它在响）。
   - 三种问法：一段（带静音段列表和响度曲线）、一个文件、整条时间线（每段一行，只给静音段个数）。一次最多等 40 秒
     （clips not measured by then say so; ask them one by one or narrow from/to）。
   - **只听某几秒**（2026-10-14 用户拍板，[剪辑美感方案](../plans/2026-10-05-editing-aesthetics.md) 第二刀）：一段片段和整条时间线收
     `from` / `to`（时间线秒）：片段只量落在里面的那一截（`AIAudioLevels.sourceWindow`：变速按源时间换算，结果带实际量的 `from` / `to`），
     整条时间线只列落在里面的片段、每段也只量那一截；点名的片段不在这几秒里就报错。文件的几秒照旧是 `source_in` / `source_out`
     （文件秒），给文件传 `from` / `to` 报错说清楚。**文件只要显式给了其中一头，就交给 `AIListenFileAudio` → `AIListenAudioWindow`：先读可靠容器时长验范围，
     `AVAssetReader.timeRange` 只解码请求范围（缺入点 = 0，缺出点 = 文件结尾，出点超过文件结尾按结尾收）；原生采样率、最多两声道，复用 `ChunkBuilder` / `AIAudioLevels`，
     再按采样 PTS 裁掉压缩包边界外的数据，统计与静音/曲线时间仍是源秒。**不请求或建立整文件 `WaveformStore`**，不以部分波形时长代替文件时长。
     首尾覆盖不足或中间 PTS 不连续时明确拒绝完整报告，不把后面的声音前移，也不凭空把未知覆盖当静音；原生解码器已经填出的真实零采样照常统计。
     `AIListenReadControl` 把排队、元数据加载和读取都纳入本次截止时间：排队时取消待执行 operation，metadata 移交前可取消加载；已开读时只发停止信号，
     等当前 native copy 返回后由同一 `analysis` 读取体单点取消和释放 reader。不能硬中断不返回的 native copy，也不能跨线程 `cancelReading`；失败/超时不返回成功的部分统计。
     生命周期约束与实际等待边界见[阻塞的媒体读取](blocking-media-reads.md#读取中的取消与释放)。
     Since 2026-11-17 a file without a range is read the same way, whole (no partial waveform report any more); the shared
     waveform stays for the tools that only need levels (cut_speech, cuts=true, inspect_video). **The refusal above is for a
     named range only.** A clip's window and a whole file take the file's sound where it is (`AIListenAudioWindow.Edges.sound`):
     what plays where a file has no sound is silence, and an audio track that stops a few ms before its picture is common
     (2 of 7 sampled camera / generated files, by 14 and 28 ms), so such a clip is measured over its sound at its true times,
     not refused as "incomplete coverage", and nothing is said about the part without sound. A gap inside is refused either way
     (`checkListenSoundEdges` in `ListenRangeChecks.swift`).`beats=true` 是独立的音乐分析：短文件仍走整首共享节拍缓存（最多 15 分钟），
     结果 `beat_note` 说清不只分析请求窗；文件总长超过该限制就不给节拍解码，结果明确说明限制（电平/静音仍可有界返回）。**因此只有 `beats=false` 的显式文件窗承诺不扩展为整首/整文件解码；压缩包边界可有少量相邻采样，统计必须裁回请求范围。**
     扫描守卫在 `checks/MCP/listen-wiring.sh`（`scripts/check-mcp.sh` 里 source 进来），纯值在 `checks/MCP/ListenChecks.swift`；真实文件生产路径回归在 `ListenRangeChecks.swift`：
     本机合成的稀疏长 WAV、晚时间点短窗、暂停 overview 队列仍成功、原生实际帧数/PTS、范围统计、时长边界、原生 AAC 包边界、MOV 空编辑/偏移音轨，
     以及生命周期探针确定真实 reader 已启动/已收尾的取消和超时。**「不扩展为整首/整文件解码」是在被测的那一次文件 listen 里数出来的**（`ListenReadTally.swift`，
     账是绑在这次调用上的 `MediaReadAudit`）：恰好一个 reader、它自己的 `timeRange` 就是请求窗、原生交出的帧数不超过这一窗、一次都没向 `WaveformStore` 要整文件波形、
     没起节拍的读取；排队 / 读到一半的超时和取消先等阶段探针（`queued` / `started` / `stopRequested`）再触发。规矩见[阻塞的媒体读取](blocking-media-reads.md)「回归」。
   - **一次查完 V1 的剪辑点**（`cuts=true`，2026-10-16 测试员的第 10 条，[方案](../plans/2026-10-16-ai-feedback-line-spacing-and-cut-check.md)）：
     不另开工具（会和 listen 长得像）。V1 每一段的头和尾都是剪辑点（`AICutCheck.boundaries`：挨着的两段合成一个、跨着转场的带 `transition`、
     开着缝的各报各的、第一段的头和最后一段的尾也报、from / to 只留落在里面的），每一头在**它声音自己的源时间轴**上判 —— 声音从哪段来
     同 cut_speech 的 `speechClip`，在不在停顿里、挪到哪只有 `AISpeechCutPoints` 一份，**输入也和 cut_speech 同一份**（`AISpeechHearing`：
     整个素材文件的电平、按整个文件量的门限、整个文件估过开口的词；读法只有 `AISpeechCutTool.wholeFile` / `transcript`；2026-10-18 起，
     [案例](../bugfixes/2026-10-18-cut-check-disagrees-with-cut-speech.md)）。**结论就是 cut_speech 在这一刻会怎么做**：`in_pause`（不挪：在量出来的
     停顿里）、`quiet_spot`（附近够不着真停顿，cut_speech 也只能停在两个词之间最安静的那一格，正落在那一格里 —— 不算切到字、不叫词、不再建议；
     2026-10-16 冒烟撞出的，[案例](../bugfixes/2026-10-16-listen-cuts-suggested-spot-reported-on-speech.md)：**检查要和自己的建议闭环**，照建议改完
     再查必须是好的）、`on_speech`（cut_speech 会把它挪走）。**落在一个安静窗上不等于 quiet_spot**：词的尾音里也有几十毫秒的低谷，够得着真停顿时
     cut_speech 挪进停顿，这里就报 on_speech（L16 的「available.」）。**在声音上才报切到的词**（转写把停顿后面第一个词的开口估早了，在停顿里按词判会
     冤枉它；cut_speech 会挪进停顿时只在停顿这一边的词里找，再取盖着的、没有就是 0.3 秒内最近的）和建议的 `suggested_source_in` /
     `suggested_source_out`（= cut_speech 落刀的地方、对齐到工程的帧，换回这一段 V1 片段自己的源时间，AI 直接拿去 edit_clip；落到素材外面的不给）。
     转写**只读缓存、不起任务**（listen 是只读工具），没有就说一句；波形要读完整个文件，没读完的那几头报「还在读」；一个素材文件只听一遍；一次最多
     80 个剪辑点。纯值在 `checks/MCP/CutCheckChecks.swift`、`checks/MCP/SpeechHearingChecks.swift`（L16 原片真量的电平），接线扫描在 `checks/MCP/listen-wiring.sh`。
     **Since 2026-11-19 (MCP-14) speech needs evidence** (`AICutCheck.speechJudged`, the rule inspect_video's `audio_cutoff` uses:
     `AIInspectionSpeech`): a side the levels put on speech stays `on_speech` only where the sound clip's cached transcript has a word
     or narration subtitles a line; otherwise it is `on_sound` with no suggestion (music, an effect, ambience, a noise floor), its clip
     listed in `speech_unchecked` when there is no evidence at all, and `file_edge` at the file's own first or last second (nothing is
     cut). The result counts `on_speech` and `on_sound` apart ([case](../bugfixes/2026-11-19-listen-cuts-reports-sound-onsets-as-speech.md)).
   - **混在一起之后的声音（`mix=true`，2026-11-16，待办总清单 MCP-3、MCP-10）**：前面几种都是一段一段各量各的、0.5 秒一格；`mix=true`
     量整条混音和每一层、到帧，用的是 SkyCut 自己的音频引擎按层离线渲（和成片同一份配置、同一套限幅和响度量法，合同在
     [成片的声音](export-audio-mixdown.md)第五节）。参数：`from` / `to`（时间线秒，落在帧上，不给就是整条）；`layers`（一项一层：`A1`、
     `V1+V2`、`rest`，最多 12 层；不给就每条出声的轨一层，主轨叫 V1）；`clip_id` 是「这一段的那几秒、分成它那条轨和 rest」；`frames=true`
     再给逐帧的数。`file` / `beats` / `cuts` 和它不同时用（报错说清楚）；不带 `mix` 给 `layers` / `frames` 也报错。
     **回的东西**（`AIListenMixReport`，先摘要、逐帧的数只在要的时候；peaks are true peaks since 2026-11-17）：混音的 `loudness_lufs`（限幅之后，= 导出的 `audio_loudness_lufs`）、
     `max_momentary` / `max_short_term`（最响的 400 ms / 3 s 窗）、`peak_db` / `peak_at`（限幅之前，= 导出的 `audio_peak_before_limiter_dbtp`）、`loudest_at`
     （最响那一帧的帧头）、`over`（限幅之前真峰值超过 −1 dBTP 的那几帧，连着的并成一段，带峰值和限幅器压了多少，最多列 20 段；**只报不拦**）、
     `limited_seconds` / `max_reduction_db` / `output_peak_db`、粗曲线；每层的 `level_db`、`loudness_lufs`、`peak_db`、`peak_at`、`loudest_at`、
     `bands_db`（low / low_mid / high_mid / high）。**回多大**（南极 62 秒、8 层实测）：摘要 1.6–2.4 KB；逐帧的数一次最多 2,400 个（混音每帧 4 个、
     每层每帧 5 个，层越多帧越少：8 层 54 帧、1 层 266 帧），带逐帧的结果最多约 12 KB —— 一次读得完，又够看一个切点前后一两秒；超了按
     [MCP 编辑参数合同](mcp-edit-parameters.md)拒绝（`invalid_parameter`，`suggested` 是放得下的 `to`，话里说可以少要几层）。`from` 过了结尾同样拒绝、
     建议最后一帧的帧头。**长任务**：`AIJobs` 的 `listen` 任务（第 59 条）、`AIWorkQueue` 的 `mix` 道（一次一个），离线渲在 `MediaReadQueue.export` 上；
     当场最多等 20 秒（62 秒、8 层约 1 秒，3 分钟约 3 秒），等不到回任务号，`get_job` 拿同一份结果。只读：不改工程、不进撤销、不碰预览的引擎。
     名片 + 说明书 `listen` 主题的 `mix` 一节。量法在 `scripts/check-mix-layers.sh` 真跑，接线扫描在 `checks/MCP/listen-wiring.sh` 的 mix 那一节。
   - **Is each narration line covered? (`voice=…`, 2026-11-17, MCP-39)**: `voice=A1` (several joined by +, or `auto` = the audio tracks
     holding SkyCut's voice-overs) measures every line of that voice against the mix: ESTOI, the verdict in the user's tiers
     (`VoiceClarity`: `probably_unintelligible` < 0.31, `may_be_hard` 0.31–0.41, music only < 0.20, `two_voices`, `too_short`), the two
     layers covering it most with what they are from where they came, and the 20–150 Hz level next to the voice's. A video track's sound
     is refused with the reason (a voice inside a clip's own sound can't be taken out). A separate grey `hint` may suggest
     lowering one added main masker 3–6 dB: only a `clear` line below 0.50 whose removal gain is at least 0.25; clip sound,
     detached camera audio, other voices and `rest` are excluded. `summary.may_be_loud` counts hints separately. Report only. Same job shape as mix=true
     (`AIListenMix.queued`). Contract in [the listening engine](listening-engine.md) section 2 item 3a; the guide's listen topic has a
     `voice` section; one parameter and a few words on the card.
   - **What is in a clip's own sound? (`describe=true`, 2026-11-17, MCP-42 / MCP-44)**: with `clip_id` (or `file`), per 3 s window
     SkyCut's traits and their numbers, macOS's sound classifier's strongest labels each with its own score, and the words the
     on-device speech recogniser found (an installed model only, never a download). Words, never "music / not music". Clips whose
     source is known (our voice-overs, library music and effects, generated audio) are not described: the reply names the source.
     At most 60 s at a time; a listen job. Contract in [the listening engine](listening-engine.md) section 2 item 4a.
     Catalog budget: mix=true arrived with about 940 units left in the whole catalog, so the listen card and parameter notes were shortened
     and the wording moved into the listen guide topic; the catalog is no longer than before mix=true (99,059 vs 99,063 on 2026-11-16).
   - **Music: accents, stops, the end (`beats=true`, 2026-11-18, MCP-43)**: the same call that gives the beats now also lists every
     audible accent as [second, strength], the five strongest, the stops (where the music stops by itself and the hit that brings it
     back) and `ends_at`, from the beats' one read of the song (`AIBeats` → `MusicShape`; no second decode). A clip's are timeline
     seconds for the part it plays, a file's its own. A finished `generate_media kind=music` job's get_job carries the same answer as
     `music` (`AIGeneratedMusicReport`). Rules and measurements in [the listening engine](listening-engine.md) section 9; flat on the
     catalog (no new listen parameter, `beats` reworded), wording in the guide's listen `beats` section.

14. **读文稿（read_document，方案第 22 条）**：用户给的讲稿、大纲、卖点清单读成文字（`AIDocumentReader`）：PDF 用 PDFKit，
   Word / RTF / ODT 用系统的富文本导入，txt / md 按 [用户文本文件的编码](text-file-encoding.md) 读；Pages 和扫描件读不了，
   明说请用户导出 PDF / Word。整理换行和空行省 token，长文稿按 `from_char` / `max_chars` 分段读。读大 PDF 会卡线程，
   在 `MediaReadQueue.analysis` 上跑。点名文件夹以外的文件先问。`open_folder` 把 .txt 列成文稿（文件夹里的 .txt 多半是讲稿；
   当字幕用照样 `add_clips`）。

15. **整理文件（manage_files，方案第 23、24 条）**：移动、改名、建文件夹、删除进废纸篓，规则在 `AIFileOperations`（纯值）：
   **只在点名的文件夹里动**（不动文件夹本身、不往外挪）；**不覆盖**，撞名就报错让 AI 换名字；改名没写后缀沿用原后缀；
   **删除一律先问**（令牌绑着这一批文件）、只进废纸篓。只在用户开口让整理时才整理（写在说明里）。工程里用到的素材挪了、
   改了名，调 `revalidateMediaLocations` 按书签跟过去（和用户在访达里挪素材同一条路）。这些都不进 ⌘Z，结果里写明做了什么。
   `clean_motion` (2026-12-13) is about a project, not files in folders: it deletes rendered motion movies for good (item 64).
   界面上照样不做文件管理（AGENTS.md 工程原则 1）。

16. **访达选中（open_folder from_finder，方案第 22 条）**：用系统自带的 `osascript` 问访达选中了什么（`AIFinderSelection`）；
   选了一个文件夹就点名它、全列，选了几个文件就登记它们共同的上级、只列选中的（先扫全再挑，免得大文件夹里选中的在上限
   之外），什么都没选就用最前面那个访达窗口的文件夹。**Info.plist 必须有 `NSAppleEventsUsageDescription`**（中英文在
   InfoPlist.strings）：没有它 macOS 不弹「想要控制访达」、直接拒绝（`check-mcp.sh` 扫描钉着）。第一次要用户点「好」：
   等授权框时 osascript 不返回，等它的线程在 `MediaReadQueue.analysis` 上，最多等 50 秒，到点请 AI 让用户点完再来；
   用户拒绝（-1743）就告诉 AI 去系统设置哪儿开。边跑边读走输出（选中上千个文件时路径会超过管道的 64KB）。

17. **一段的其余设置（edit_clip，方案「分块」第 2 块的现有功能铺满）**：规则在 `AIClipDetails`（纯值），能调现成的都调 ——
   旋转 / 不透明度照检查器夹紧（±360°、0…1），**做了关键帧的那一行不改**（报错）；入场 / 出场的种类和时长成对改
   （`kind == .none` ⟺ 0 秒：只给时长当渐显、只给种类给默认 0.6 秒）；音量曲线给的是时间线秒、存成源时间，按音量线的容差
   去重，空列表去掉曲线；**有曲线时 `volume_db` 整条平移**（同检查器，[案例](../bugfixes/2026-09-27-ai-volume-ignored-on-curved-clips.md)）；
   声音场景走 `setSoundSceneKind / setSoundSceneValue`（检查器同一份），旋钮名按场景分（喇叭类 distortion / tone，
   空间类 room_size / distance），给错了报错；标记给整份列表，走 `EditClip.addMarker`（半帧容差，同按 M）。
   动画、场景、标记颜色的词表在小程序里抄一份，`check-mcp.sh` 和 App 的类型对账。`get_timeline` 带上这些设置（默认的不写）。
   Markers are the exception since 2026-12-09: get_timeline lists a clip's markers in its one top-level `markers` list with
   the ruler's and every other item's (`on` is the clip's id), not in the clip's entry; edit_clip's reply still shows the
   edited clip's. The AI only reads markers, apart from this parameter ([markers](clip-markers.md) section 13).

18. **轨道（set_track）**：推子走 `TimelineState.setTrackVolume`（夹紧只在那一处，轨道头的推子也是它），总推子照
   `setMasterVolume` 夹紧；藏整条轨给的是绝对值（界面上是按眼睛切换）。只认现有的轨，不开新轨。只动推子的改动由
   `perform` 自己走只换混音的快路径。`get_timeline` 的每条轨带 `volume_db`（非 0 dB 时）、顶层带 `master_volume_db`。
19. **关键帧（set_keyframes）**：规则在 `AIKeyframes`（纯值）。每样给一串（时间线秒, 值；或 `relative=true` 时片段的比例）整行换掉，存成源时间、半帧容差
   （和检查器打关键帧同一把尺）；位置 = 画面中心（0…1），大小相对默认布局（1 = 完整放进画布，存成宽、高两行，
   和 `edit_clip` 的 scale 同一把尺）。空列表去掉那一行、**静态值原样留着**（检查器「清除」会复位静态值，AI 不替它复位）；
   一行都不剩时 `animation` 回到 nil。位置 / 大小做了关键帧的段，`edit_clip` 的画面放法照旧拒绝（第 11 条）。
   **缓动**（2026-09-30）：`easing` 管这一次给的每一段（linear / easeIn / easeOut / easeInOut，2026-10-05 加了 snap / overshoot / spring，词表和 `KeyframeEasing` 对账），
   没给一律 easeInOut（检查器手打的默认线性）；`get_timeline` 报的每个点末尾带那一段的曲线名。

20. **形状（set_shape）**：规则在 `AIShapeChange`（纯值），加新的或改已有的（只改给了的字段），夹紧照检查器 / 预览里拖
   的那一套（线宽 1…24、尺寸 0.02…1、线的角度 ±90°、至少 0.2 秒、中心 0…1），正方形、圆、圆弧高等于宽、只有线和圆弧能转
   （圆弧的 `rotation` 是从 12 点钟顺时针的起点、`sweep` 扫过多少度，2026-10-03，见 [画面上的形状](shapes.md)）；新加的默认大小
   同检查器「加形状」（`ShapeKind.defaultSize` 同一份）。形状不进合成，提交不重建预览（同检查器）。`get_timeline` 列出形状（以前不列），删除走 `delete_items`。
   入场 / 出场（2026-10-03）：`animation_in` / `animation_out`（fade / pop / wipe / draw）和两个时长，参数名照抄 `set_text`、时长夹在 0.1…5、
   盖一块不收；工具说明只加了一句和四个参数（约 620 字，全清单约 75.7k / 80k）。

21. **复制一份（duplicate_items）**：**不另写落点**，直接用 ⌘C / ⌘V 那两个纯函数（`TimelineClipboardPayload(copying:)` →
   `TimelinePaste.apply`），不经过系统剪贴板 —— 撞上往上抬一轨、几组保住上下关系、链接组换新号、换新身份全和手动粘贴一样
   （[复制粘贴](timeline-clipboard.md)）。AI 多出来的只有：按 id 分类（同 delete_items）、链接开着时带上伙伴（同 ⌘C）、
   不给落点紧接着这一批的结尾。静帧没转完的走 `convertPastedStills`（同 ⌘V）。`track` 和 add_clips 同一套名字（`AITrackName`）：
   正好比现有的多一条（只有 A1 时写 A2）或 new_video / new_audio 就新开一条空轨指着它，复制出来的没落在它上面就收掉；结果带
   `tracks`（剪辑落在哪几条轨）。以前借 set_track 的解析，写 A2 报「没有这条轨、set_track 只改现有的轨」（[案例](../bugfixes/2026-10-14-ai-tool-small-issues-from-blind-test.md) 第 2 条）。

22. **定格（freeze_frame）**：和手动定格走同一个 `runFreeze`（准入、抽帧、PNG 放在工程旁边、提交前核对一样都不另写，
   [定格](freeze-frame.md) 末节）。AI 多给一个时长；抽帧转码要 await，所以把「提交那一下」交给定格去包：
   `project.freezeFrame(…) { body in AIUndoGrouping.step(undo, body) }`（`check-mcp.sh` 钉着）。不给 clip_id 时定格那一刻 V1 上的段。
   结果的 source_frame 保留原生 requested / actual CMTime、用窗和源 / PNG 身份，scope 为 upright_source；
   不认证最终合成接缝。普通定格可能返回未知身份或窗外标记，严格制作 anchor 必须拒绝这些证据。
   要收在一段的最后一帧上：定格点落在那一帧里，不到一帧的右半自动拿掉（[定格](freeze-frame.md) 第 4 节）；静帧后面还剩一截
   不到 1 秒的原片时，结果里带 `tail_id` 和一句「要收在静帧上就删它」（2026-09-29 验收实剪：AI 两次手动删尾巴）。

23. **音乐库（find_audio、add_clips 的 library_id）**：搜的是音频库那一页同一个函数（`AudioLibraryManifest.filter`：标题、
   艺人、中英文标签，几个词是「与」）；放上时间线和从音频库拖进来一样 —— 下载进缓存、带 `remoteKey`（清了缓存、换了机器
   也找得回来）、时长按清单、**不按工程总长裁短**，落点走 add_clips 那一套（同一个 `AITimelineEdits.place`）。
   声音比画面长时 add_clips 的结果里带一句（到哪、画面到哪、用 edit_clip 裁短淡出），不然 AI 过几步才发现片尾全黑（2026-09-29 验收：130 秒的曲子把片长拖到 130 秒）。
   署名和署名页同一个口径：句子原样用清单给的 `license.text`，CC0 以外都要署（纯值的 `AIMusicCredits`）；add_clips 的结果、
   get_timeline 的 `music_credits` 都带着，总说明要求 AI 做完告诉用户。get_timeline 里音乐库的段写 `library_id`、不写缓存里的
   路径。清单读失败过就再读一次（`loadIfNeeded` 失败后不会自己重试）；断网用上次的清单并说明。
   Since 2026-12-13, get_timeline also includes `title` for a library clip when its display title is known.
   `AIAudioLibraryTools.projectAudio` starts idle lists for a project containing library clips and returns immediately
   with the available credits and the inspector's `LibraryClipTitles` snapshot. Until the entry loads, and on
   other clips, `title` is absent. The existing `name`, `library_id` and `id` keep their meanings.
   Match a pasted name to `title` or `name`, a library number to `library_id` (possibly several placements),
   and an eight-character clip number to the start of `id`. On collision the tool lengthens its ids and refuses
   ambiguous prefixes. Ask which one the user means. See [inspector layout](inspector-layout.md).
   **音效库（2026-09-30，[音效方案](../plans/2026-09-30-sound-effects.md)）**：第二份清单 `Audio/SoundEffects/manifest.json`
   （`AudioLibraryStore.soundEffects`），`find_audio kind=music|sound_effect|any`（默认 any，两个库一起搜，同一个 `filter`）；
   按 id 找素材（library_id、重链接、署名）**两个库都看、不按 id 前缀猜**（`AudioLibraryLookup`：一个库读失败不拖累另一个，
   失败写进结果的 `warning`）；音效条目带 `hit`（入库时量的落点），`add_clips {library_id, hit_at}` 按它反算开头（同合成音效那条
   `AISoundEffectRequest.placement`，没落点的报错叫用 start）；音效段默认 −8 dB（`SoundEffectClipGain`，面板拖进来也一样）；
   授权 `owned` 不署名（只问 `AudioLibraryLicense.needsCredit`）。**AI 的顺序（用户定）**：先 find_audio 找录音、没有合适的用
   sound_effect 合成、真实声音都没有才 generate_media；工具说明、总说明、风格卡都这么写；别去网上下载。
   音乐每一首都写 `vocals`（true / false，清单每一首都有 has_vocals）：说明里答应了，只写 true 的话 AI 分不清「没有」和「不知道」
   （[案例](../bugfixes/2026-10-14-ai-tool-small-issues-from-blind-test.md) 第 6 条）。

24. **压缩、烧录字幕文件、转字幕格式（compress_videos、burn_subtitles、convert_subtitles）**：不开工程，直接处理文件。
   - 压缩和烧录**排进 App 里现成的那两个队列**（`EncodeQueue.compress` / `.burnIn`，和页面上点「开始」跑的是同一条管线），
     用户在那一页看得见、能取消；回任务号，`get_job` 等结局（每个成品的路径、大小、比原来小了多少；失败的带原因）。
     队列没有完成回调，`AIEncodeTools` 每半秒看一眼这一批，都跑完了（用户从列表里删掉的也算完）才记结局。
   - **底子是用户在那一页记住的设置**（[导出设置](export-settings.md) 第六节：队列创建时就读回来，页面没出现过也对），
     AI 给的四项（quality 三档、fast = 硬件编码、分辨率上限、帧率上限，换算在纯值的 `AIEncodeOptions`）**只用于它排的
     那几条**：存在条目自己身上（`EncodeItem.ownSettings`），跑的时候先用它；页面上改设置、改输出文件夹都不碰这些条目。
     烧录的字幕样式就是烧录页那一套，AI 不改。
   - **不替用户开跑**：`start()` 会把等着的条目一起跑掉，所以队列停着、里面有用户自己排了还没开始的，就不排，请 AI 转告
     用户先开始或移掉。同一个文件已经在队列里（没跑完）也不重复排。
   - 做出来的文件默认放 `<起点>/SkyCut/导出`（第 10 条）；AI 给了 `folder`（绝对路径或相对打开的文件夹、不存在就建，和
     `export_subtitles` 的同名同义）就放那儿 —— 2026-10-15 用户转来的反馈：转出来的字幕文件固定落在导出文件夹里，还得再调一次
     `manage_files` 挪进成品文件夹。三个工具都只在 `AIEncodeTools.outputFolder` 一处读它（since 2026-11-19 `AIEncodeFolder`, which
     makes, checks and lists the folder off the main thread and refuses an unusable one before anything is queued or written,
     [case](../bugfixes/2026-11-19-drive-checks-on-main-thread.md)；`scripts/check-mcp.sh` 扫描钉着，
     定义里有这个参数由 `EncodeChecks` 钉着）。名字是页面那套（`_compressed`、`_sub`），撞了加编号：硬盘上有的、
     队列里别的条目要写的、同一批前面用掉的都算撞 —— **从不覆盖，所以不问**。读点名文件夹以外的文件照样先问
     （`AIWorkspace.confirmReading`，读文件的工具都走它）。Since 2026-11-19 the queue names the AI's items by the page's
     own rule (`EncodeQueue.target`) and ffmpeg writes only the job's own file: a name taken after the call answered moves
     the file on, and `get_job` gives the real file with a `path_note`
     ([case](../bugfixes/2026-11-19-compress-burn-overwrite-and-delete.md), [export settings](export-settings.md) §5 item 8).
   - 转字幕格式当场做完：读和转和批量转换页同一个函数（`SubtitleConverter.convertedContents`，编码只走 `TextDecoding`），
     写的时候 `.withoutOverwriting`。
   - Since 2026-11-19 the files the three tools are given are found and checked, burn_subtitles' subtitle files read and
     convert_subtitles' files read and written off the main thread (`AIEncodeInputs`, through the probe with the folder's
     15 s deadline); a drive that does not answer is refused with the panel's sentence before anything is queued
     ([case](../bugfixes/2026-11-19-ai-encode-inputs-on-main-thread.md)).

25. **词级时间（transcribe，第 3 块的原始数据）**：转写和生成字幕是**同一套**（`TranscriptHarvester`：定语言含自动检测、
   备模型租约、按 2 分钟一窗转写、合进按素材指纹存的缓存），缓存也是同一份 —— 用户在面板上生成过字幕的素材，AI 不用再转。
   - 缓存已经覆盖要的区间就当场按句读出来；没覆盖就起任务（`TranscriptionTask.transcribeOnly`：只转写、不生成字幕、不碰工程，
     **和生成字幕共用一个串行槽** —— 两边同时跑会互相删临时目录、抢同一份缓存；跑的时候面板上照样看得见进度，结束阶段回
     idle），AI 用 get_job 等完再调一次来读。
   - **失败时给 AI 它能照做的话**（2026-09-29，[叫 AI 去面板里选语言](../bugfixes/2026-09-29-ai-told-to-pick-language-in-panel.md)）：
     自动检测没认出语言时检测处抛 `LanguageUndetectedError`（单独一个类型，不挂在只在 macOS 26 上有的 TranscriptHarvester 里），
     面板照旧说「去面板里选」；transcribe、generate_subtitles 的任务失败都经 `AIHarvestFailure`，换成「有人说话就带上 language 再调，
     没人说话就不用转」。以后界面上的报错要叫人去点哪儿的，AI 那一路都要这样换一句（check-mcp.sh 扫描钉着这两个任务）。
   - 按句读（`SpeechTranscript`，Core）：词归哪段、从哪儿开口和生成字幕同一份（`SubtitleSegmenter.placed`：说话中点落在
     片段里才算，停顿后面第一个词按估出来的开口）；成句同一个函数（`SubtitleBreaks.sentences`）；一句超过 40 个词再切，
     优先切在逗号后面。时间：片段是时间线秒（变速换算好），文件是文件里的秒；两位小数。
   - 一次最多约 12000 字，读不完回 `next_from`（`AITranscriptFormat`）；要逐词时每句带 [词, 开始, 结束]。
   - 默认转视频轨上所有带声音的画面段；配乐、音效这类纯声音的段要点名才转。语言给了就用它的缓存；auto 时先认这次运行里
     检测出来的，没有就看已装语言里哪份缓存覆盖了、词的平均可信度最高。缓存配置版本只有 `TranscriptSidecarStore.configVersion` 一个数。

26. **鼓点（listen 的 beats，第 3 块的原始数据）**：`AudioBeatTracker`（纯计算，Accelerate）：频谱通量**分六个频带各自按平均值
   归一再相加** → 起音强度的自相关挑速度（50–200 BPM，偏向 120 附近）→ 动态规划跟拍（Ellis 2007）→ 四种相位里起音加起来最强的
   当小节头。不分频带时宽频的踩镲压过底鼓，拍子会被拉到后半拍上（合成鼓组实测：128 BPM 每拍差半拍）。最强的那 0.5% 起音
   不到中位数的 3 倍就当没有节拍（长音的相位和分帧错开会造出假拍子）；可信度低于 `clearConfidence`（0.3）照给但说一句，
   cut_to_beat 不踩。读采样在 `AIBeats`：11025 Hz 单声道、读的循环是单独的同步函数、在 `MediaReadQueue.analysis` 上跑，
   按「路径 + 大小 + 修改时间 + 区间」记在内存里；时间从读出来的第一帧算（读取器的起点会对齐到包边界）。片段的拍换成时间线秒、
   速度乘播放速度；文件是文件里的秒；一次最多分析 15 分钟。**分析的区间是整首歌**（`BeatAnalysisWindow`，2026-09-29）：
   请求落在文件开头 15 分钟里就分析整段，listen 和 cut_to_beat 各按自己的区间挑拍 —— 各分析各的那一段时，6/8 拍的歌一边
   63.5 BPM 一边 95.3，切点比重拍晚 0.3 秒（[案例](../bugfixes/2026-09-29-beat-analysis-window-differs-between-listen-and-cut-to-beat.md)）。

27. **按文字剪、删停顿和口头禅（cut_speech，第 3 块的智能剪）**：只对 V1 上的口播片段。要剪掉的几截（`AISpeechCuts`，纯值）：
   AI 点名删的 / 只留的（时间从 transcribe 来）、比 `remove_pauses` 长的停顿缩到 `pause_left`（停顿是画波形那一份数据按窗量，
   门限没给就从这一段自己量：底噪往说话走 35%、夹在 −60…−30）、口头禅（英中日常见的几个，按整个词认）、说重了的词（一两个词
   紧接着又说一遍，剪前面那遍）。口头禅和重复词要转写，没调过 transcribe 就报错；按文字剪没有转写也能剪，只是切口不挪。
   - **切口先看量出来的停顿，转写只用来认词**（2026-10-14 起，`AISpeechCutPoints`，[案例](../bugfixes/2026-10-14-cut-speech-trusts-word-times.md)）：
     转写的词时间是给字幕估的（停顿后第一个词的开口故意往前估、句末的词常把后面的停顿并进自己的结尾），前后差 0.1–0.3 秒，
     **不能拿它当切口的真相**。判的输入是整个素材文件一份（`AISpeechHearing`，和 listen cuts=true 同一份，2026-10-18 起）：AI 给的一刻落在
     量出来的停顿里（门限 = AI 给的 `silence_db`，没给就是按**整个文件**量的和 listen 的默认 −45 dB 里宽的那个，不随片段剪成多长变；至少 0.1 秒
     才算停顿，按声音自己的秒、变速的片段也一样；贴着停顿的边、差不到一个电平窗也算）就**照那一刻切**；落在声音上才挪：先按转写挪到
     词间空隙的中点（离词最多 0.3 秒；一个词归哪边按它的中点判，识别器给的相邻两个词会重叠几毫秒），那一刻在停顿里就用它；
     不在，就在这两个词之间（前一个词的中点到后一个词的中点，不跨过整个词）找离它最近的停顿 —— 段的开头切在停顿中间、离后面的
     声音最多 0.3 秒，结尾反过来；没有够长的停顿就切在最近的安静窗里；都没有才按转写切，结果的 `notes` 里标出可能切到字。
     口头禅、重复词的边也这么挪（它们的边就是转写的词边）；`snap=false` 只管 AI 给的时间、一刀不挪；挪完两头碰到一起（整段在
     一个词里）就照给的时间切。AI 给的时间挪了超过 50ms 的逐个报在结果的 `moved` 里（要的、实际切在哪、为什么）；读不到声音
     时只按转写挪，结果里说一句。合并时两刀之间剩不到 0.2 秒就连成一刀、片段头尾剩一点点也剪掉、对齐到工程帧、不到两帧的不剪。
   - 落到时间线上用手动那一套：从最后一刀往前 `LinkRegrouping.split` 切开、`AITimelineEdits.delete` 带波纹删中间那块，后面的
     V1 片段往前补；**链接的声音不管开关都跟着剪**（剪口播剪到画面和声音对不上，不会是 AI 想要的）。片段自己静音了、声音分离到
     音频轨上时，量停顿、读转写都用链接的那段声音。其他轨看「联动」开关（2026-10-02 起，[联动](timeline-linkage.md)）：开着（默认）
     压在剪掉那几块上的东西一起删、后面的字幕 / 文字跟着画面前移（`perform(deletesContent: true)`；跨过切口的字幕两头各自换算、
     说的话剩不到一半就删，[联动](timeline-linkage.md)规矩 12），关着才不动、结果里提醒 AI
     剪完重新生成字幕（有缓存，快）；`next_step` 按开关分两种说法。
   - 两步：`plan` 可以 await（量声音、读转写缓存），`apply` 同步提交、路由包 `AIUndoGrouping.step`（同 edit_clip，
     `check-mcp.sh` 钉着）；中途时间线变了就不提交、请 AI 重来。

28. **音乐踩点（cut_to_beat，第 3 块的智能剪）**：V1 上一串一个挨一个的片段（不点名就是和音乐同时在放的那一串），按一段
   音乐的拍子（或小节头）重排（`AIBeatCuts`，纯值）：第一段的开头不动，每段**只改出点**（入点不动），下一段接上 —— 不给拍数
   时每个切口挪到最近的拍，给了拍数每段正好那么多拍（素材不够长用放得下的最多拍数）；至少 0.4 秒；一拍都放不下、音乐放完了的
   保持原长并在结果里说。落到时间线上：链接的声音跟着挪、出点改同样多（不超出它自己的素材），这一串后面的 V1 片段按总长的
   变化整体挪；音乐和别的轨不动。拍子不清楚（可信度低于 `clearConfidence`）不踩，照实告诉 AI 换一首或手剪。
   拍点先对齐到工程的帧（`AIBeatCuts.onFrames`，同 cut_speech 的切口：落在两帧中间时预览和成片可能各取一边）。
   结果里每段的 `beats` 是这一段里头一拍到切口之间的拍子间隔数（`AIBeatCuts.beatCount`）：音乐自己的引子（第一拍前那一小截）
   不算一拍，每段 4 拍时第一段也回 4。两步 plan / apply，同 cut_speech。

29. **分镜头（look 的 shots=true，第 4 块的本机识别画面）**：一个视频文件（或时间线上一段用到的那一截）按镜头切换点分开，
   每个镜头取**中间那一帧**让 Vision 描述（和别的「看」同一份 `AIFrameDescription`），拼成一张每格一个镜头的图。
   - 切点（`AIShotDetector`，纯值）学 PySceneDetect 的自适应检测：画面缩到长边 48 像素，逐像素 RGB 差的平均当「变化」；
     一帧够大（≥ 0.06）又高出前后两帧平均 3 倍才算切（摇镜头、走动整串都在变，不算）；连着变、不到半秒的一串算一个转场、
     切在变得最多的那一帧；暗下去又亮起来在最暗那一截正中切；两刀至少隔 0.6 秒。叠化认不出来。
   - 扫描（`AIShotScan`）：整个文件从头解到尾，按「路径 + 大小 + 修改时间」缓存，同一个文件同时只扫一次。解码就是全部成本：
     M1 上 1440p 约 17 倍速，分段并行也不更快（硬件解码器只有一个）。读的循环在单开的 `MediaReadQueue.shots` 上，
     不占「看」要用的两条（[阻塞的媒体读取](blocking-media-reads.md)）。调用方最多等 20 秒，没扫完就回任务号
     （`AIJobs` 的 `shots`，get_job 看进度、cancel_job 能停），扫完的结果照样进缓存，再调一次当场就有。
   - 一页 24 个镜头，多了回 `next_from`。看文件时时间是文件里的秒（直接当 add_clips 的 source_in / source_out），
     看一段时是时间线秒、另附源秒（在那儿 split_clip 就按镜头切开）。
   - 同一次扫描还留着逐帧的小信号（`AIFrameSignals`），放素材时的夹帧提醒和成片逐帧扫都读它（第 62 条）。查夹帧**不用**这里的切点：
     两刀至少隔 0.6 秒、片尾不切正好把夹帧滤掉，另有逐帧的刀 `AIShotDetector.hardCuts`（[夹帧提醒与成片逐帧扫](stray-frames.md)）。
30. **一次看好几个文件（look 的 files）**：最多 24 个，视频取正中那一帧、图片就是它，每格标文件名；点名文件夹以外的文件
   这一批只问一次。素材A那种几十个小文件，AI 两次调用就看完（2026-09-28 冒烟：47 个镜头，Vision 的标签把企鹅、冰山、
   冰面和丛林、城市分得开；少数中间那一帧没有把握够的标签，要看图）。
31. **跟拍（edit_clip fit=fill 的 follow，默认开）**：铺满、对准主体时，主体走动大就让那扇窗跟着走（`AIFollowSubject`，纯值）。
   - 每秒抽两帧（至少 5、最多 30 帧）认主体；**只跟人脸、人和字**（「显眼的东西」一帧一跳，只用来定固定的窗），大半的帧
     （60%）认出了、而且散开超过窗宽 / 窗高的 30% 才跟 —— 走动小的一个固定的窗就框得住，不打关键帧（主轨上带关键帧的段
     导出时要先渲一遍中间片，[关键帧动画](keyframe-animation.md)，能不打就不打）。
   - **字**（2026-10-14 用户拍板「跟拍跟着文字」，[剪辑美感方案](../plans/2026-10-05-editing-aesthetics.md) 第二刀；以前 focus=text 一律
     不跟）：每一帧对准谁和固定的窗同一个次序（`AISubjectFocus.focus`）—— 有人跟人；没有人、字多（三块以上或占画面 2% 以上）的帧
     对准字合起来的中间：幻灯片翻页、录屏滚动和换窗口时窗跟过去，翻页本身是换镜头、照下一条跳过去。`focus=text` 每一帧都只看字
     （一行小字也算）。守卫：`checks/MCP/FollowChecks.swift` 的 `checkFollowText`。
   - 前后 0.75 秒的平均抹掉抖动，再用 RDP（1.5%）精简到转折处的点。**裁切不能做关键帧**，所以裁切固定成盖住所有窗的那一块，
     窗怎么走全靠摆放框的中心：窗左上角在 (wx, wy) 时中心 = ((K.midX − wx) / W, (K.midY − wy) / H)（K = 裁剩的那块，W × H = 窗），
     只有一个点时就是固定的那扇窗。自检照合同验：每个关键帧那一刻，窗的左右两边正好落在画布左右两边。
   - 素材里换了镜头：每个镜头各算各的，切点前一帧和切点上各一个关键帧（跳过去，不平移过去）。切点从镜头扫描拿：扫过的用缓存，
     没扫过、素材不超过 2 分钟当场扫（短素材零点几秒）。
   - 铺满换掉这一段原有的位置 / 大小关键帧（旋转、不透明度的留着）；别的放法（fit=fit、x / y / scale）遇到有位置 / 大小关键帧的段
     照旧拒绝。`follow=false` 是一个固定的窗。

32. **剪辑风格（recipes 只读、save_recipe 写，方案第 39–41 条）**：AI 自己挑，不做斜杠命令。中文叫「剪辑风格」、内置的叫「预设风格」
   （2026-09-28 改名，原来叫「剪辑套路」，方案第 53 条）；工具说明要求 AI 对用户也这么叫（英文 editing styles），代码和工具名里仍叫 recipe。
   - 内置五张是 App 资源里的 `recipe-*.md`（英文；中文稿在 [配方卡](../plans/2026-09-28-mcp-recipes.md)，**since 2026-11-17 a history
     record: edit the English resources directly**, AGENTS.md），
     所有剪辑风格共用的规矩在 `recipes-shared-rules.md`，读一套全文时接在后面。
   - 读资源**不用 `Bundle.module`**：打好的 App 里没有 SrtFlow_SrtFlow.bundle（build-app.sh 把资源摊平进 Contents/Resources），
     它会直接崩。`AIBuiltInRecipes` 从 `Bundle.main.resourceURL` 找，`swift run` 时退到可执行文件旁边的那个 bundle。
   - 用户的存在 `~/Library/Application Support/SrtFlow/Recipes/`（测试版和正式版共用，同音乐库缓存），一套一个 .md，格式和内置的一样
     （开头两行 `---` 之间写 id / title / use_for，缺了照收）；按文件里写的 id 认，不按文件名。
   - Each preset's header also says `music: expected` or `optional` (2026-11-20): a film cut in one that expects music
     (cinematic-opening, sci-fi) and has none gets inspect_video's suspect `audio_music_missing`, not the grey hint; only a preset's
     line is read ([finished-video inspection](finished-video-inspection.md), "No music where the style expects it").
   - 合并（`AIRecipeCatalog`）：用户的和内置同一个 id = 用户改过的那一版，盖住内置的；内置按固定顺序在前，用户的按标题在后。
     找的时候认 id 或标题，不分大小写。
   - `save_recipe`：同名 = 改那一套，旧文件先进废纸篓再写新的，**不问**（剪辑风格是 SrtFlow 的设置，不是用户的素材；第 34 条管的是用户的文件）；
     和内置同名 = 用户自己的那一版。删一套只在设置 → 剪辑与声音 里（进废纸篓），AI 不删。两个工具都不碰工程：不排队、不摆窗口、不算这一轮；
     存完路由叫设置页的列表（`AIRecipeLibrary`）刷新。
   - 总说明里一条主动规矩：剪整片之前先用 `recipes` 挑一套、用户说的永远优先（2026-11-10 起目录搬进说明书地图，这一条是 AI 要主动做的，留在总说明）；
     「一句话告诉用户按哪套剪」「用户想留下一种风格时提 `save_recipe`」写在 `recipes` 自己的说明里，`save_recipe` 列在说明书地图上。
   - **卡里提到的名字必须真的存在**：自检把每张卡（和共用规矩）里 snake_case、camelCase 的词对着工具名、所有参数名、选项词表查
     （外加结果里的 `music_credits`）。工具改了名、卡没跟着改，AI 照着卡调就会报错 —— 这条当场红。
   - **卡里的字号写明画幅、9:16 的上限放得下**（2026-09-29，[风格卡给竖屏的字号大了](../bugfixes/2026-09-29-recipe-sizes-too-big-on-vertical.md)）：
     `font_size` 和字幕的 `size` 都是「1080 高的画面上多少像素」，9:16 的画面 1920 高，同一个数字相对宽度大 1.78 倍（共用规矩第 10 条）。
     画幅里有 9:16 的卡，每个字号范围都写 `on 9:16` / `on 16:9`；9:16 的上限用生产那一套量：`set_text` 的排版在 1080×1920 上排
     14 个英文大写（Avenir Next 粗体）、8 个中文（苹方粗体）各一行、不出画面，字幕用 `SubtitleLineFit` 一行至少 9 个字号宽
     （`RecipeSizeChecks`）。工具说明里 `font_size`、字幕 `size` 也写了 9:16 的换算和数。
   - **卡是导演手册**（2026-10-05，[剪辑美感方案](../plans/2026-10-05-editing-aesthetics.md)）：每张卡有「标杆 / 品味 / 别这样」三节，
     清单最后一行指向共用规矩的「交片前再看一遍」；共用规矩有「先出分镜表 / 品味（带数字）/ AI 剪片的通病 / 交片前再看一遍 /
     从参考片学一种风格」五节（`RecipeChecks` 钉着这几节都在）。品味只写现有零件做得到的事；分镜表发给用户就接着做，不等点头
     （第 34 条：少问）；参考片只量用户给的文件，不从网上下（第 31 条），学语法不学内容。
   - **卡里讲花积分、讲目录的话只写剪片时要记住的那一层，合同本身指到说明书**（2026-11-13，[案例](../bugfixes/2026-11-13-recipe-rules-teach-budget-bypass.md)）：
     卡是 App 资源、AI 调 `recipes` 时原样读到，合同却改在别处，改的时候没有一处提醒要同步 —— 2026-10-30 清单始终列出 `generate_media`、
     10-31 目录里有了 1080p 的视频模型、11-01 每日预算改成硬上限，共用规矩第 11 条一直照旧教 AI「存了 Key 才有这个工具」「超了每日上限回
     `needs_confirmation`、带 `confirm_token` 再调」「480p 出草稿、768p 重做」；原来的检查还钉着 `480p`、`needs_confirmation` 这几个词，等于替过期的那句站岗。
     所以：① 花积分的规矩（报价、什么时候问、每日硬上限）以说明书 `skycut_guide topic=paid` 为准，卡里只留剪片时要记住的几句、并指过去；
     ② 档位、模型、价格从目录读（`get_status models=true`；草稿由 `AIDraftPolicy` 挑），卡里不写死；③ 改了第 6、39 条、`SkyStudioJobGate`、
     `AIDraftPolicy`、清单怎么列、配旁白怎么花积分（第 40 条），同一次改动里把 `Sources/SrtFlow/Resources/recipe*.md` 和中文稿的共用规矩第 11、13 条一起改（先中文稿再英文）；
     ④ 检查对着生产行为和现行说法查、不钉旧说法的原词：`RecipeContractChecks` 查条件句不提 Key（清单不按 Key 过滤时）、讲到报价 / 确认码 /
     `daily_budget_exceeded`、每日预算和确认码不写在同一句里、讲生成素材的句子不带档位、不提 fal；卡里叫 AI 用到的花钱工具共用规矩里都有一条说它花积分
     —— 2026-11-13 补：存了 Key 时配旁白也花，共用规矩第 13 条。同一天 Codex 审查（D6R）后补的：花钱的工具生产代码里没有结构化的清单
     （`MCPToolName.provider` 说的是去哪消费，不是花不花钱），钉在检查里的 `recipePaidTools`，说明书 `paid` 主题「Which tools.」那一句和地图「Paid」
     那一行认出来的都要正好是它（原来只照那一句认，说明书换个写法少认一个就悄悄少查）；每日预算的说法认 spending cap / ceiling / quota 这类，
     嵌套的列表项带着父项的话算句；切法和词表是**受限的文字扫描**，扫不出来不等于卡对，所以各自带着坏话和合规的例子（`RecipeTextScan.swift`）。
     ⑤ **卡里讲某个状态、某一步时，每个提前返回的分支上都要成立**（2026-11-13 后续二）：状态码不等于某一个原因 —— `needs_confirmation` 读点名
     文件夹以外的文件也回（连 `quote_only=true` 都先问）、旁白的一次性费用也回，卡里只写「照结果的 `question` 问、同意才带 `confirm_token`」；
     「会问」「回任务号之前整段预留」这种话照实际返回的写 —— 全部权限、用户点名过规格、工程里批准过的不问；声音库的声音要先建这种语言的版本时，
     `add_voiceover` 先回建声音那一步（`kind: voice_enroll`，或在建的那一单 `already_building`），那一笔 `credits` 是建版本的钱，旁白还没读、没预留，
     跟着 `next_step` 走。改第 11、13 条时对着 `SkyStudioGenerateTool`、`SkyStudioJobGate`、`SkyStudioVoiceoverStart` / `SkyStudioVoiceOneTimeStep`
     里每个提前返回的地方核一遍；检查查「不写成某一个原因」「不把会问说满」「讲旁白积分的那一条讲到建声音那一步」。
     Since 2026-12-02 (MCP-41) rules 11 and 13 keep only the editing judgment, which voices spend credits and the pointers to
     `topic=paid` and add_voiceover's `paid_confirmation`, so a contract change goes into the paid topic and the paid tool's own
     topic, where `RecipePaidGuideChecks` pins each step the rules used to spell out and the budget scans run as on the recipes;
     a shared rule describing the narration's job or reservation must still cover the voice-building step
     (`recipeVoiceoverEnrolmentScoped`).
   - **The shared editing rules are for every SkyCut user, with or without a style** (2026-11-16, user decision: general rules and
     checks live in SkyCut; how to cut one kind of film lives on the Sky Studio server later). ① After rules 1–13 the shared rules have
     four sections — Sound belongs to the picture, Cuts, Voice and music, Title cards — that **hold in every style; only the user's own
     words override them**. A style card wins only over the shared Taste section ("When a style says otherwise, the style wins"); a card
     line that contradicts the four sections gets changed in the same edit (2026-11-16: the cinematic opening's generated sound, the
     documentary's 15–18 dB, the sci-fi title's 2 s). ② `recipes id=shared-rules` (`MCPRecipeTools.sharedRulesID`, one value for the
     parameter text, the guide and `AIRecipeTools`) returns only the shared rules; a style that already has that id or title wins, and its
     full text still ends with the rules. The `workflows` guide topic sends edits in no style there and only points: the rules live in
     `recipes-shared-rules.md` alone, never copied into the guide. ③ What goes in comes from the research draft in tiers (only tier 1 on
     2026-11-16; the Chinese draft's 2026-11-16 note lists what waits); later items are **appended at the end of their section**, since
     cards cite them by number. ④ The size: one `recipes id=<style>` answer is the card plus the whole shared rules (largest built-in on
     2026-11-16: product-promo, about 28,400 JSON characters, about 7.9 thousand tokens at 3.6 characters each); Claude Code warns above
     10 thousand tokens, so new tiers need room first (shorter paid rules, or server recipes that do not repeat the shared rules).
     `RecipeChecks` pins the four sections and checks the reserved id (any spelling, a user's style of that name winning, the parameter
     text and the workflows topic naming it).
     ⑤ **The rules send the AI to the tools built for each job** (2026-11-19, MCP-41 / MCP-60 / FL-45): the AI uses what a rule's
     "How:" names, so a new tool for a job a rule covers goes into that rule's How line in the same change. That day: `listen
     describe=true` (Sound belongs to the picture 1, 6), `edit_clip voice_band_db` (Sound 6, Voice and music 2), `set_transition sound`
     for the five crossings (Cuts 1), `source_cuts` (Cuts 2), `listen voice=` and its maskers (Voice and music 2), `listen beats=true`
     accents, stops and `ends_at` with `add_clips hit` / `hit_at` (Voice and music 5, taste 18, 20), `listen mix=true` (rule 7, Look
     again 5), and `inspect_video` as the step before every delivery (Look again 6, 7: every frame of a `quick_review` copy, fix and
     inspect again, mark what was meant with `intentional`, findings mapped to the rules). Tier 2 added FL-45 (Voice and music 5: measure
     generated music, land its own stop and return on the cut) and the title-card placement (where no one speaks, empty and dark
     enough, company cards about 1 s after a hit, the title on a big hit; written so no style card contradicts it).
     ⑥ **The rest of tiers 2 and 3 went in on 2026-12-02** (MCP-41, the user: 「可以做MCP 41」), each appended at the end of its
     section: Sound belongs to the picture 7 (off-screen sound from the scene's own place, up to 2 s before its source appears;
     rule 3's 1 s is for a source in the shot); Voice and music 6 (music placed backwards: lock the title or peak first, then fit
     the other cuts to the music within 6 frames, downbeats only where the scene changes under music) and 7 (quiet is not empty,
     sound over black, a big hit with a run-up and never on a word); taste 23–27 under Story (a reaction after an event, the
     biggest close-up once, every cut oriented, narration that says what the picture cannot, its last line excepted, one world,
     style line, palette and `character_id` in every generated shot); two AI tells (the footage's sound muted almost everywhere;
     a sound or voice that stays over another place's shots past a crossing at the cut, or over another mouth); and the loudness
     target in Look again 5: the whole video about −17 LUFS (±1), speech scenes −15 to −19, the loudest scene about 3 dB over the
     whole, measured with `listen mix=true` (`loudness_lufs`; after export `audio_loudness_lufs`) and set on the master fader.
     Export only reports loudness and never normalizes it (the user's 2026-09-30 decision); the target is the AI's, decided on the
     user's behalf on 2026-11-26. The seconds are the tools' own: `listen file=… beats=true` gives the file's seconds for
     `add_clips hit`, `listen clip_id=… beats=true` the timeline's for `edit_clip start` and `split_clip`; word times are
     `transcribe words=true` (a narration track needs `clip_ids`). Nothing from the research draft is still waiting. Room came
     from rules 11 and 13 (3,112 → 1,190 bytes): they keep the editing judgment (when generation is worth it, never replacing or
     passing off the user's footage, the terms and `music_credits`, which voices are free and which spend credits), the pointers
     to `skycut_guide topic=paid` before the first paid call and to add_voiceover's `paid_confirmation`, and the two results to
     act on (`needs_confirmation`, `daily_budget_exceeded`); every step they spelled out lives in the paid topic or add_voiceover's
     topic. The paid topic says how each tool gives its price (generate_media and manage_characters quote first with
     `quote_only`; upscale_clip, change_voice, add_voiceover and manage_voices design price when called, so their credits are
     relayed at once, and a price question about them is not a call), that only `needs_confirmation` waits for the user (full
     access goes on after reporting the quote, but only when the user asked for the thing to be made: a price-only question
     stops after the price, as both `quote_only` results also say), that add_voiceover's credits are what is reserved now (a
     failed speech-model install re-quotes the script, so its batches and charge can change; `get_job` `credits_charged` is the
     final charge) while `resume` with `generate_missing` is priced only after its job_id, and keeps the draft rule;
     `RecipePaidGuideChecks` pins all of it against the schemas and the quote results' source (fix rounds 1 and 2 after Codex's
     reviews); fix rounds 3 and 4 closed the class of texts an AI follows on its own into a paid call nobody asked for or a call
     SkyCut refuses (every quote result and money section stops after a price-only question; the official film's quote, errors
     and retries name a stable `idempotency_key` and never offer a call without one; paid parameters and cards say which mode
     asks; voice steps that did not happen answer a price question from the result and call again only on the user's go-ahead):
     `RecipePaidRetryChecks`, [MCP guide](mcp-guide.md) item 20. The shared rules went from 25,724 to 27,072 bytes; largest answer after
     it: product-promo, 33,712 characters (about 9.4 thousand tokens; 32,366 before). `RecipeChecks` pins each pointer in its
     section (`toolRouteChecks`, the new rules' too, names matched whole) and every built-in answer, card plus rules as the App
     encodes it, at ≤ 36,000 characters (`answerSizeChecks`, `recipeAnswerLimit`): new rules make room first, the line is not
     raised.
   - **Sky Studio's styles and craft cards name only what SkyCut has** (2026-11-19, MCP-62, SkyCut's half). ① Sky Studio's publish
     gate checks every published text against the vocabulary of the build users have: at each release `VERSION=x.y.z
     scripts/export-tool-vocabulary.sh <file>` (format `skycut-tool-vocabulary/1`: every tool with the schema the App checks
     arguments against, `MCPArgumentCheck.acceptedSchema`, and its aliases; `project`; the guide's topics and sections; every name
     `catalogKnownNames` accepts; version, commit, the shared rules' size). Without VERSION `skycut_version` is null: not a file to
     publish against. A result field new content uses goes into `CatalogNames.swift`, not into a list kept beside the gate.
     ② After each publish the names-only snapshot replaces `checks/MCP/published-content-names.json` (`skycut-published-names/1`:
     release, and per item kind, id, version and each code span or name its text uses, never the text; release null with no items
     until the first publish). ③ `scripts/check-mcp.sh` exports the vocabulary on every PR and compares it with the live catalog
     (`ToolVocabularyChecks`), and checks every snapshot name with the gate's rules (`PublishedNamesChecks`: the tool exists, the
     name is its parameter at any depth, the value is one of its options and in range). A change that renames or removes a
     published name turns red: keep the old name working, or publish content without it first and refresh the snapshot.
   - **Styles published on Sky Studio** (2026-11-19, SS-5 / MCP-61 / MCP-63; the first is `film-trailer`): nothing is bundled in the
     App. ① `recipes` lists the presets (fixed order), then Sky Studio's (in Sky Studio's order, `source: sky_studio` with `version`),
     then the user's. One the AI cannot read now has `available: false` and `why` (needs SkyCut Pro, no trial since 2026-12-11; or Sky Studio cannot
     be reached and this Mac has no copy); the listing's `sky_studio` line says where that part came from (checked just now / this
     Mac's copy from a date / unreachable). ② Reading one needs `features.recipes` (SkyCut Pro; the server decides, and an account
     still inside a trial keeps what it grants until it ends). A refusal says why, what the user can do and that the presets and the
     user's own still work (`SkyCutGates.styleRefusal`, asked through
     `SkyStudioAccount.styleRefusal`). The answer adds `version`, `sha256`, and `cached` + `fetched_at` when it is this Mac's copy;
     `version` reads another published version (`latest` = the current one) and only Sky Studio styles take it. ③ The style is
     followed by the shared rules when both fit 36,000 characters (`AIRecipeTools.answerLimit`); otherwise it comes alone and whole,
     with `next_step` pointing at `recipes id=shared-rules` (Sky Studio's publishing gate keeps a style ≤ 12,000, so that always fits).
     ④ No user file shadows one: a user style with its id or title is left out of the AI's list and shown in Settings with a rename
     hint; a Sky Studio style with a preset's id is left out; `save_recipe` refuses their ids and titles (presets stay saveable).
     ⑤ Settings → Editing & Voices → Editing styles lists every source (Preset style; Sky Studio · version, or · needs SkyCut Pro,
     without Show in Finder / Delete; Your style); AI still picks, the user names one in words. The answers are pure
     (`AIRecipeSkyStudioPart` gathered first by `AIRecipeSkyStudio`); `RecipeSkyStudioChecks` builds those parts by hand. Fetching,
     copies on this Mac and who may read them: [Sky Studio account](sky-studio-account.md), "Sky Studio's editing styles".
     ⑥ **The film records its style** (FL-15, D8): `recipes` takes the shared `project` (whose film; an explicit one is checked like
     any project call). The session's next change to that film records the style it read (`TimelineState.editingStyle`, v40) in
     the change's own undo step, never a read-only call ([project file](video-edit-project-file.md), "The editing style a film was
     cut with"). Reading a Sky Studio style again for that film returns the recorded version (even one Sky Studio no longer lists),
     with `newer_version` and a pointer to `version=latest`, used only when the user asks; `get_timeline` reports `editing_style`.
   - **Craft cards: `craft_cards`** (2026-11-20, SS5 plan 5.6, decision D10; 知识卡 when speaking to the user; no UI): Sky Studio's
     film-craft cards from the same manifest and the same store as its styles. ① A read-only tool of its own beside recipes (same
     Policy row: no queue, no window, no round; no `project`; nothing written to a film; not `openWorld`, like recipes): no
     arguments = the entry page (its answer adds the list's `groups` with their keys), `group=<key>` = that group's catalogue,
     `id=<number>` = one card (three digits; one or two digits are padded) with `related`. Every page is read at the version the
     list names now (cards are not pinned to a film yet; plan 5.5 leaves recording the cards' release for later). ② Gated like the
     styles: the router's MCP gate, then `features.recipes` (`SkyStudioAccount.cardRefusal`, text in `SkyCutGates.cardRefusal`:
     not done, why, what the user can do, "Editing works without them."). ③ One read flow for styles and card pages
     (`SkyStudioStyleLibrary.readText`): this Mac's copy confirmed with its ETag online, served alone only when Sky Studio cannot be
     reached (`cached` + `fetched_at`), a refusal never answered with the copy, a text not the listed one refused, nothing kept when
     the licence ends mid-fetch. ④ Nothing published (the list answers 503, or lists no cards: on day one only `film-trailer` is
     published), an unknown group or card, and `403 not_entitled` by `plan_reason` are said in plain words without asking for a
     page (`SkyStudioCardWords`). ⑤ After any style is read, recipes' `next_step` points at craft_cards, but only while Sky Studio
     lists cards and the licence includes them. ⑥ The card stays short (catalog headroom); how to use the cards is in the guide's
     craft_cards topic, and card text never goes into `skycut_guide` (it answers without a licence). Copies on this Mac and who may
     read them: [Sky Studio account](sky-studio-account.md), "Sky Studio's editing styles on this Mac".
33. **配方卡要用的零件（第 5 块第 ① 刀补的）**：
   - `set_text`：`letter_spacing`（字距）、`animation_in_duration` / `animation_out_duration`、`animation_intensity`、`emphasis`（breathe）、
     `number`（数字滚动：一个对象，只改给了的字段；没有数字的文字从检查器那一套默认值 `NumberRoll.default` 起；`remove` 变回普通文字，
     画面上留着终值，免得整段突然空掉）。都是模型里早就有、AI 调不到的；夹紧照旧只走 `updateTextOverlay`。强调和数字形态的词表
     在小程序里抄了一份，和 App 的类型对账。2026-10-03 又补了 `rotation`（顺时针度数，界面上旋转把手转的那个，`get_timeline` /
     结果里转过才报）；`font_size` 上限 400 → 1000（`TextStyle.fontSizeRange`，检查器同一个范围）—— 南极工程里 AI 想用一个「○」当圆环、
     要更大的字号，还要它转。文字的关键帧（让它一直转）仍然没有，用户没选。
   - `set_shape filled`：长方形、正方形实心（电影遮幅、色块底、HUD 面板），线条永远是线；预览和导出都问 `drawsFilled`，
     导出的画法在 `ShapePNGRenderer`（v24，见 [工程文件](video-edit-project-file.md)）。
   - `get_timeline` 回数字、强调、字距和实心。

34. **配旁白（add_voiceover，方案第 42、43 条；本机的两档：下载了 SrtFlow 自己的声音就用它，见第 35 条，没有 / 读不了的语言用 macOS 的；
   存了 Sky Studio 的 Key 时先走 Sky Studio 的声音、花积分，见第 40 条 —— 当时写的「fal 以后从同一个工具再分出去」，2026-10-29 起是它）**：
   下面讲的是本机这两档和几档共用的部分（落点、撤销、字幕、写文件）。
   - 一次给几句旁白，一句一个文件（`<起点>/SrtFlow/配音`，文件名取这句的开头、撞名加编号），放上音频轨：落点走 add_clips 那一套
     （`AITimelineEdits.place`，撞上往上抬一轨），这一批都放进第一句新开的那条轨；没给 start 的接在上一句后面（this Mac's voices leave 0.3 s;
     lines read by Sky Studio go back to back, their audio holds the pauses: 2026-12-10,
     [case](../bugfixes/2026-12-10-voiceover-batch-cut-inside-words.md)），第一句没给就在播放头（`AIVoiceoverPlacement`）。两步：`plan` 合成（await），`apply` 同步提交、包 `AIUndoGrouping.step`，放素材和加字幕在同一次 perform 里。
   - **挑声音**（`AIVoiceChoice`，纯值）：配方卡写的是角色（`zh_female_lively` 这类六个，小程序的词表里抄一份），运行时在这台 Mac 装的声音里挑：
     同语言同性别里高级 > 增强 > 默认，同质量里大陆普通话 / 美式英语在前；两个女声角色有两个女声就各用一个；没有这个性别就退到另一个并说一声；
     只有默认质量时结果里带「去系统设置哪儿下载」，总说明要求 AI 转告。Eloquence 那一族、老的 speech.synthesis.voice 那一族、新奇声音、
     个人声音都不用。也认系统声音的名字。活泼的音调略高（1.08）、沉稳的略低（0.94）。
   - **语速不是线性的**：`AVSpeechUtterance.rate` 0.5 = 正常，0.55 已经快 1.29 倍，0.3 只慢到 0.77 倍，中间有平台；和声音无关。按实测的表
     （`AIVoiceChoice.measuredRates`）插值反查。**Kokoro 也不线性**：模型把每个音的时长除以 speed 再取整到 25 毫秒一格、停顿不跟着变，要 0.85
     常常只慢 5–7%，所以按时长对准（`KokoroSpeedCalibration`）：先按 1 倍读一遍，目标 = 1 倍的时长 ÷ speed，按读出来的长短调给模型的 speed，
     差 3% 以内就停、最多再读四次（两边都有了就夹在中间插值，不外推；[案例](../bugfixes/2026-10-14-kokoro-speed-barely-changes.md)）。
   - **合成**（`AISpeechSynthesis`）：`AVSpeechSynthesizer.write` 读成 PCM（不出声）、存成 AAC 的 .m4a。**词的标记只从代理方法
     `speechSynthesizer(_:willSpeak:utterance:)` 来**，`write(_:toBufferCallback:toMarkerCallback:)` 那个回调在 macOS 26 上一次都没叫过；
     `byteSampleOffset` 是字节，除以每帧字节数（单声道 Float32 = 4）就是第几帧，和声音对得上（停顿后第一个词正好落在静音结束处）。
     缓冲、标记、didFinish 都在主线程上来，标记全在最后那个空缓冲之前，空缓冲会来两次，按 didFinish 收；缓冲先抄一份再留着；带看门狗。
   - **音量**（`AIVoiceLevel`，纯值）：两种声音写文件**只经** `AIAudioFileWriter.writeVoiceover`。先整句乘一个增益，让**说话部分**
     （20 毫秒一格，−45 dBFS 以下的停顿不算、比中位数响 12 dB 以上的尖也不算）到 −18 dBFS，最多放大 4 倍；再**限幅**：超过 −1 dBFS
     的地方只压那十几毫秒（10 毫秒一格、前后各多压一格、格间渐变，每个采样都不超过上限）。不压缩、不改音色（和音乐库「宁可响度不统一，
     也绝不压动态」一个口径）。词的时间按它返回的那份（写进去的）算。**一个尖峰不许决定整句的音量**：2026-09-28 第一版是「整句一个增益、
     按峰值封顶」，被 Kokoro 炸出来的满幅 90 倍带偏，整句压没（[案例](../bugfixes/2026-09-29-kokoro-short-pieces-explode.md)；
     更早的「啪」见 [案例](../bugfixes/2026-09-28-kokoro-voiceover-clipping.md)）。各个声音原始响度差 6 dB（−15.6 到 −21.6 dBFS），
     统一之后一批旁白换角色音量也齐。真句子写成 AAC 读回来峰值和写进去的差不到 0.05 dB，所以留 1 dB 够。以后加声音也只许经这一处写文件
     （Sky Studio 的声音 2026-10-29 起也经它，第 40 条）。
   - **词**（`AIVoiceWords`，纯值）：标点也会被报成一个词，并进前一个词；词尾 = 下一个词的开头再往回收掉静音；写法照识别器
     （英文词带前面的空格、标点贴在后面）。
   - **字幕**（`subtitles=true`，`AIVoiceoverSubtitles`，纯值）：词直接喂 `SubtitleSegmenter.segment` + `assemble`（断句、去标点、一行多长、
     显示时间都和生成字幕同一套），**只是不按逗号拆小句**（`AIVoiceoverSubtitles.config` 关掉 `splitsAtClauses`：一句旁白是写稿时定好的一条，
     放得下就整句一条、放不下才切；2026-10-14 以前在逗号处切出 0.3–1.1 秒的短条，[案例](../bugfixes/2026-10-14-voiceover-subtitles-split-at-commas.md)），加进原文轨：和已有句子重叠的不加（报几句）；原文轨是别的语言（记的，没记按字判断、字太少不判）一句都不加；
     切不出句子不建空轨；新建的轨记成配音的语言。每句记下是哪段配音生成的（`CueMeta.provenance`）：联动开着时挪 / 删配音段，字幕跟着走
     （[联动](timeline-linkage.md) 规矩 11，[案例](../bugfixes/2026-10-14-voiceover-subtitles-stay-behind.md)）。
     一条几行按工程记的（`subtitleMaxLines`，默认单行）；`max_lines`（只在 subtitles=true 时认）这次说了就按它切、并在放配音
     那一次 perform 里记进工程（见第 36 条「几行」）。
35. **SrtFlow 自己的声音（本机的 Kokoro-82M，CoreML；方案第 44、48–51 条）**：
   - **模块**：`Sources/SrtFlowKokoro/` 从 speech-swift（Apache 2.0，Copyright 2025 Ivan Digital）搬来改过，App 不加第三方依赖；
     每个文件开头写着改了什么，署名和授权全文在随 App 分发的 `THIRD-PARTY-NOTICES.md`。原来 704 行的注音文件拆成了
     `KokoroPhonemizer` / `KokoroEnglish` / `KokoroBartG2P` 三个类型；法、葡、印地的词典改成从模型目录读（`Bundle.module` 在打好的 App 里会崩）。
   - **模型不打进 App**：用户在设置 → 剪辑与声音 点下载，或者 AI 调 `add_voiceover download_voices=true`（回任务号，任务种类 `voices`，
     要告诉用户在下）—— 同一次下载（`KokoroVoicePack`）。从我们自己的 R2 读清单，一个文件一个文件下到临时目录、核大小和 SHA-256，
     全部对上才一次换进 `~/Library/Application Support/SrtFlow/Voices/Kokoro-82M-CoreML`（测试版和正式版共用）；断了再下时核对过的跳过。
     清单是远程数据，路径不许跳出模型目录（`KokoroVoiceManifest`）。怎么传上去见 [本机配音模型的整理与上传](../build/voice-model-pipeline.md)。
     `get_status` 的 `srtflow_voices` 报下没下。冒烟用 `SRTFLOW_VOICES_DIR` 换一个地方下，不碰用户那一份。
   - **挑音色**（`AIVoiceRole` / `AIVoiceChoice`）：八个角色各对应一个音色（用户听样音定的：中文 zf_xiaoyi / zf_xiaoxiao / zm_yunxi，
     英文 af_bella / af_heart / am_fenrir，英式 bf_emma / bm_george），角色名和小程序的词表对账；54 个音色都能按名字点；没点名时中英文用旁白角色
     （zh_male / en_male 的音色，2026-11-10 起：和 Sky Studio 不点名的 gemini:Charon 同一个人设，SkyCut 声音方案 4.3），别的语言用那种语言默认的那个。Kokoro 能读 8 种语言（英、普通话、日、西、法、意、巴西葡萄牙、印地），别的语言用 macOS 的声音。
     没下载时用 macOS 的声音，结果里带「SrtFlow 自己的声音好得多，可以直接下载」（总说明和工具说明都写着，让 AI 知道）。
   - **读一句**（`KokoroVoiceSpeech`，在 `MediaReadQueue.voice` 上，模型闲置两分钟卸掉）：模型一次最多 128 个 token、5 秒声音。
     **放得下就整句读**（`KokoroVoicePieces.whole`，模型自己会在句号处停）；读不下才切成两半：句末 → 逗号 → 空隙，各挑离正中最近的
     一处，紧跟在「Two.」「第二。」这种标号后面的那一刀排最后；标点留在段里（语气要它）。
   - **太短的一段会炸，后面垫一句再读**（`KokoroPieceReader` + `KokoroVoicePadding`）：这个转换版读几个到三四十个 token 的输入，
     输出可能炸到满幅的几十到几万倍（「Two.」+39 dB、「好。」+43 dB，换计算单元一样，是模型的毛病）。不到 72 个 token 就在后面接
     一句中性的话（每种语言两句），读完按每个 token 的时长只留这一段自己的，切口不越过垫的那句开口处（`SpokenPiece.speechLimit`）；
     这一段自己的峰值超过满幅 2 倍（或非数字）就换另一句再读，都炸用峰值最小的那次（限幅兜底）。**所以不许再「一句一句切开读」**
     （[案例](../bugfixes/2026-09-29-kokoro-short-pieces-explode.md)）。
   - **按字 / 词切 token**（`KokoroUnits`，模块里我们自己写的）：中文一个字一个单位（整段一起转拼音，比逐字多读对一些多音字），
     数字换成读法（原来的中文注音遇到数字直接跳过：10,000 → 一万、50% → 百分之五十），夹在中文里的英文词按英语读；拼音文字一个词
     一个单位；日语整段一个单位。**模型给每个 token 一个时长，一格正好 600 个采样（25 毫秒，2026-09-28 实测：加起来正好是声音的长度）**，
     按单位加起来就是每个字、每个词在第几秒开口 —— 字幕和 macOS 配音走同一条路（`AIVoiceWords` → `SubtitleSegmenter`）。
   - **拼起来**（`KokoroVoiceAssembly`）：每一段从第一个字开口前 0.05 秒起，到最后一个字说完之后**第一段 40 毫秒的安静**处切
     （最多往后找 0.2 秒），段间按标点停。为什么在安静处切：Kokoro 读完之后常会冒一截杂音（2026-09-28 用户听出来「学完这门课」
     后面的卡顿声，在安静 140 毫秒之后才冒出来）；声音和时长之间大多差一格，偶尔差两三格，硬按时长切会切掉最后那个音的尾巴。
     每个词带自己的结束格（`Marker.endFrame`）：词尾不越过它，不然下一段开头的一点底噪会把句末的词拉到下一句。
   - 已知不足：第一个字偶尔比时长晚 0.1–0.2 秒出声（字幕略早一点）；多音字只能读对一部分（「银行」「音乐」还是错的）；中文数字按
     基数读（2026 读「二千零二十六」，不是年份的读法）。
36. **字幕长什么样（`edit_subtitles` / `burn_subtitles` 的 `style`，方案第 38、54 条；第 5 块第 ④ 刀）**：
    2026-09-29 补的三样（[案例](../bugfixes/2026-09-29-subtitle-merge-loses-word-times.md)）：`edit_subtitles` 的 `merge`
    走界面「合并」那份合同（`SubtitleTrackEditing.mergeCues`，逐词时间拼起来），别让 AI 拿「改字 + 删句」拼；`get_subtitles`
    每行报 `timed_words`；`style.max_width`（一行最宽占画面宽的几成）按这个工程的画幅换成左右边距（`AISubtitleStyleChange.horizontalMargin`，
    画布宽同 `assDocument` 的 PlayResX），只对工程字幕，`burn_subtitles` 不收。
   - **几行**（2026-10-16 用户定：**字幕默认都是单行，除非用户在软件里调成两行、或者通过 AI 说要两行**）：`generate_subtitles` /
     `add_voiceover` 的 `max_lines`（1 或 2，`AISubtitleLines` 只认这两个数，别的报错；没给按工程记的）落到工程的 `subtitleMaxLines`，
     和生成面板的「每条字幕的行数」同一个开关：generate_subtitles 经 `setSubtitleMaxLines` 自己成一步撤销（生成的落账是另一步），
     add_voiceover 在放配音那一次 perform 里写。`get_subtitles` 回 `max_lines`。说明里写着默认单行、只在用户要两行时传 2、先设样式再生成；
     两行时折行点怎么挑见 [生成的字幕长什么样](subtitle-generation-style.md) 第四节。不加 `style.max_lines`：几行是生成的参数，
     改了也不重排已有的字幕（「不自动重新断句」）。
   - 参数只有一份 schema（`MCPSubtitleExportTools.subtitleStyle`，两个工具共用）：位置（bottom / middle / top，九宫格居中的那一列，
     词表 `MCPVocabulary.subtitlePositions` 和 App 对账）、离边多远（画面高的比例）、字号（1080 高的画面上的像素）、字体、粗细、
     颜色、描边或底条（二选一）、阴影、逐词高亮的颜色和放大倍数、reset。读法和落法只有 `AISubtitleStyleChange`（纯值）一处：先全验过，
     哪一项不对一样都不改。
   - **阴影**（2026-09-29 验收实剪：纪录片的卡写着「白字加浅阴影」，AI 却没有这个参数，只好加粗描边）：`shadow` 给颜色
     （`#RRGGBBAA`）或 none，写成 true / false 也认（`set_text` 的 shadow 是开关，AI 会顺手这么写；true 是烧录页「白字阴影」那套的
     颜色）。偏移沿用那套的 3。阴影只跟描边一起画（预览、烧录都是，底条模式没有阴影）：底条模式里给阴影就回到描边，和底条一起给报错。
   - `own_style` 只说「字长什么样」是不是这个工程自己的；逐词高亮本来就属于工程，只改高亮时它还是 false（工具说明写着）。
   - **edit_subtitles 只改工程自己的样式**（`projectSubtitleStyle`，用户拍板），从此刻用的那套（`subtitleStyle(appWide:)`）改起，
     烧录页记住的那套不动。给了位置 / 离边距离就收掉拖框的布局（它锚定在底部中心，会盖住位置）；只给字号就把布局的字号倍率归一
     （倍率会乘在字号上）。高亮落到 `subtitleHighlight`。结果和 `get_subtitles` 都回「现在长什么样」（`describe`）和几句知道词的时间
     （`lines_with_word_times`：高亮只亮这些）。说明里写着**先设样式、再生成字幕 / 配音字幕**：一行放多少按设的字号和放大倍数切。
   - 给了字体要等字体表（`FontCatalogStore.loadedFonts`，最多 5 秒）：只认**烧录能用**的字体（libass 读得到文件的；苹方这种系统私有
     的预览看着对、烧出来会换成别的字，所以不认）。族名之外**字体文件 name 表里的别的族名也认**（`FontFamilyNames`、`SubtitleFont.aliases`）：
     用户自己装在 ~/Library/Fonts 的苹方族名是「蘋方-簡」，AI 说的「PingFang SC」也写在那份文件里；认出来回清单里的族名，报错列字体时带上
     英文的别名（[案例](../bugfixes/2026-10-14-ai-tool-small-issues-from-blind-test.md) 第 5 条）。所以 edit_subtitles 先 await 读好 style，再把同步的提交包进 `AIUndoGrouping.step`
     （同 edit_clip，check-mcp.sh 的撤销分组扫描钉着）。
   - **burn_subtitles 的 style 只用于这一批**：落到这一批自带的一份上（`BurnInRequest.style`，烧录页记住的那套不动；页面上给这一条
     换字幕文件时它留着）；字幕文件里没有词的时间，给高亮直接报错。
   - 配方卡里带货、vlog 用高亮（带货放大 1.1、vlog 不放大），纪录片、电影开头、科幻不用；9:16 时 `margin 0.22` 放在平台按钮之上。

37. **扫画面里的字（look 的 text_scan=true）与按字取景（edit_clip 的 focus=text，方案第 55 条）**：
   - 一个视频文件（或一段用到的那一截，`AILookTarget` 和分镜头共用）每隔约 2 秒认一帧字（accurate、1280 像素、带框），最多 24 帧
     （长的就摊开），`AITextRegions`（纯值）叠起来统计，只回文字不拼图（M1 上 24 帧约 12 秒）：
     - **字幕带**：只认**画面最下面、正中**的一行（中心离正中不超过 12%、在 78% 以下、够宽不太高、不是被画面底边切掉的薄片：底边贴着 0.99 以下的边、高不到 0.04），25% 以上的帧有、字在变（不同的字 /
       有字的帧 ≥ 0.4）。报那一条的框、从哪到哪、裁掉它要 `crop bottom` 多少。**不认顶上**：2026-09-28 拿课程录屏实测，居中的幻灯片
       标题会被当成顶上的字幕，烧在顶上的字幕又少见。
       **框只量字幕那几行**（`subtitleLines`，2026-09-29，[字幕带把幻灯片标签也框进去](../bugfixes/2026-09-29-text-scan-band-swallows-slide-labels.md)）：
       烧进去的字幕底边在同一条线上、字一直在换；幻灯片居中的字随页换位置、一页停几帧就是同一句。按底边分堆（相差 0.02 以内），
       **够多的几堆里最下面的一堆**是字幕（够多 = 至少 3 句不同的话、也至少是最多那堆的三分之一；选定后按它底边的中位数再收一遍；[案例](../bugfixes/2026-09-29-text-scan-cutoff-text-and-sparse-subtitles.md)：字幕稀疏、幻灯片字多时「不同的字最多」会选成幻灯片，滚出画面只露一道的 PDF 行也会偏袒着混进来），再带上同一帧里紧贴在它上面、一样大的字（两行的字幕）——**这一行也要像字幕一样每句都换**
       （至少两帧、两句不同才认；幻灯片自己的标题恰好贴在字幕上面的一帧不是第二行，
       [案例](../bugfixes/2026-09-29-text-scan-crop-hint-stretched-by-slide-title.md)）。以前按所有居中的字取，课程录屏的框从 0.77 起、叫人裁 0.24，
       会切掉幻灯片自己的标签；现在六节课都在 0.88–0.90，裁 0.11–0.13。
       **提示写明裁的是整条带**：条里别的字（幻灯片自己贴底边的小字、PDF 页最后一行）一起没了，裁完要抽几帧看。**已知不足**：字幕压在幻灯片
       自己的字上（L16 的「三步走」页，两行说明文字在 0.83–0.95、字幕在 0.90–0.96）时，裁掉字幕必然连它一起裁，改数字没用；要盖住旧字幕又不裁，
       得等遮盖（模糊 / 马赛克块，方案第 56 条，暂缓）。**框的左右不可靠，上下才可靠**：Vision 会把字幕和同一条线上的幻灯片字并成一个宽框（L18 的 x 0.09–0.92、L28 的 0.26–0.94），报出来的 x 范围因此比真字幕宽，还随抽到的帧变（L27 生产抽样 0.12–0.85、真字幕约 0.23–0.77）；要盖住旧字幕就用整条带的宽度、只取上下。
     - **固定的字**：同样的字（只看字母数字、至少 3 个）30% 以上的帧有。按出现的地方分堆，最大那堆占八成就是固定在那儿（报框），
       不然报「会动」和去过的几处 —— 同一批课程素材里的「Sky Studio」台标就在几个角之间跳。同一处挨着的词并成一块（上下叠的按读的顺序）。
       先拿掉固定的字再找字幕带：底部正中一行不变的标题不许把字幕带撑大。**已知不足**：OCR 认小字、淡字不稳（同一个台标 24 帧里只认出
       3–17 帧），门槛因此放在三成；不是字的台标认不出来；结果里写着「看几帧确认」。
     - **满屏的字**：除去上面两样，一帧三块以上或占画面 2% 以上（和按字对准同一个 `AISubjectFocus.isTextHeavy`），40% 以上的帧这样，
       报它们通常占的那一块，提示竖屏用 `focus=text`。
   - **按字取景**：铺满时 `AIPictureProbe` 连字在哪也认一下（fast，一帧几十毫秒）；自动模式（focus=subject）里没有人脸、没有人、字多
     就对准字合起来的中间；`focus=text` 只看字、不跟拍。字合起来比窗宽时结果里报宽出去多少（`text_cut`）并建议 fit=fit。
   - 每帧的描述里的字带框（第 12 条），AI 挪字幕、按字取景、找水印都用得上。

38. **盖一块：`set_shape kind=blur|mosaic` 与 `look text_scan` 给的 `cover`（方案第 56 条，2026-09-29）**：模糊 / 马赛克是形状的一种（不新开工具、不开一个长得像的工具），
    合同和取舍在 [盖一块](cover-blur-mosaic.md)：
   - `set_shape` 加两个种类和 `strength`（2…80，1080 高画面上的像素；模糊的半径 / 马赛克每格的边长），不画东西所以没有颜色 / 线宽 / 实心 / 旋转，写回给 AI 的带 `strength` 不带 `color`；
     工具说明只加了约 330 字（总长约 66.8k / 72k）。走 `AIUndoGrouping.step` 的老路（`set_shape` 早就包着），一步撤销。
   - `look text_scan` 看的是时间线上的一段时，结果里的字幕带和固定的字各带一个 `cover`（`AICoverBox`）：源画面上的框按片段**此刻**的裁切 / 翻转 / 摆放 / 旋转换成画布上的框，
     写成 `set_shape` 直接能抄的 `x`、`y`（中心）、`width`、`height`（画布的比例）、`start`、`duration`（时间线秒）；字幕带盖整条画面宽（报出来的左右不可靠）；水印四周留一圈，
     会跳角的每处一块；顶层再有一句 `cover_hint`。看的是文件（没有片段）时没有 `cover`（没有画布可换）。
   - **盖完靠 `look`（时间线）核对**：`AIFrameComposer` 合成时把盖一块盖上（`CoverCompositing`，和预览同一份 `CoverFilters`），AI 看得到自己盖没盖住。
   - 已知不足：位置不跟着片段走（片段挪 / 缩放之后要重盖）；只按此刻的摆放换算、不看关键帧动画。
39. **生成素材（`generate_media`，方案第 6 块、第 57 条；2026-10-28 起送 Sky Studio、花积分，之前送 fal.ai、花美元）**：合同在
    [Sky Studio 的任务](sky-studio-jobs.md)「谁在用」的「生成」一条（fal 时代的在 [fal.ai 生成](fal-generation.md) 第八节），这里只记它怎么接进 MCP 这一层。
    2026-10-30 起 `model` 可选，按 [Sky Studio 的任务](sky-studio-jobs.md)的用户偏好和完整输入兼容性选；`options` 仍不收。
    `get_status models=true` 只读查询模型默认值、可选参数和每种输入模式的图片 / 视频 / 音频数量、格式、字节、时长、组合限制（可 `model=<id>` 过滤）。
    分辨率 / 画幅不再用静态 H3 枚举限制所有模型。首尾帧是 `image` / `last_image`，多模态是三个有序 `reference_*` 数组；全部经授权、测量、报价、上传。
    **2026-11-07 图片操作**：`kind=image operation=camera_angle` 换机位 / 换角度，`camera_angle:{rotate,tilt,zoom}` 为离散移动，
    缺的轴为 0、全零拒绝；`operation=upscale upscale_factor=x2|x3|x4` 放大单张图片，默认 x2。
    两者都必须正好一张 `image` 或一项 `reference_images`，省略 prompt；图片 upscale 还省略画幅 / 分辨率，不能调视频专用 `upscale_clip`。
    两者均不收 film，模型、档位和画幅读目录，价格只问 `/quote`，确认码绑定完整角度 / 倍率、输入、模型和报价。
    新普通图片模型均可用公开 id 点名；默认仍 Seedream Flash / Nano 2，Nano 2 的画幅不写死。JPEG / PNG 按实际下载字节定扩展名，
    `get_job.file_content_type` 报本机格式；原单、扣退费规则照旧。完整合同和上线后人工清单见 [Sky Studio 的任务](sky-studio-jobs.md)第十二节。
    给 AI 的英文工具说明前 512 字写清两种用途、单图输入、禁用字段及 get_job / add_clips；角度与倍率字段都进入 schema，
    没有新增别名，受清单的上限守着（当时每工具 2,048 / 全清单 110,000；2026-11-10 起名片 ≤ 450、全清单 ≤ 100,000，第一节）。
    Camera stops (2026-12-05): Sky Studio moved `qwen-angles` to fal's 2511 multiple-angles endpoint, so tilt is −30 / 0 / 30 / 60,
    zoom the absolute shot distance −1 / 0 / 1 (wide shot, medium shot, close-up) and every move one call (a ±135° move no longer
    runs as two steps); what each stop means, the refusal of the old ones and the release order: [Sky Studio jobs](sky-studio-jobs.md)
    section 12.
    Music (2026-11-19, MCP-18): the length follows each music model's `length` in `/models` (none written in SkyCut): the first model in the
    server's order that takes it (Lyria 3 Pro: 60–180 s or its own; Stable Audio 3 Medium: an exact 1–380 s, instrumental only;
    `exact_length=true` asks for an exact one); `instrumental=false` may carry `lyrics`. Video `audio_mode` (full / ambient / none, `none`
    only where the model lists it) and the result's `audio` block: [Sky Studio 的任务](sky-studio-jobs.md)「Music length and video sound」.
    结果报 `credits`（开始时）、`credits_charged`、实际 `model_id` 和任务号（做完时），成品留作品库。
    真人参考拒绝和未知状态不自动切模型或重交；退款晚到只查原单。替换是新的明确操作，重新核对完整参考、规格、报价及批准。
    官方原创短片的公开 `film`、真实引用准备、报价锁定和双侧审查见 [官方原创短片](official-film.md)；普通 `quote_only` 仍不上传。
    `save_project.production` / `expected_revision` 原子作者提交一次本工程 undo；get_timeline 回传 plan、当前快照与派生待办。
    普通保存不带这两项；单独带 expected_revision 拒绝，原样计划不增版本、不增加 undo。
    官方 quote / 每次收费 POST 复核权威镜头、实际源 / 帧角色和声音身份；原单恢复早于计划校验。
    完整制作 schema 按需由 film_contract 提供，常驻工具预算不扩张；状态详情和失效规则见上述合同。
    风格卡里提它**只写条件句**（2026-09-29 用户拍板：「如果你的工具里有 generate_media……」）—— 旧版清单可能没有这个工具，当前清单始终列出，是否能消费在调用时核对；
    共用规矩第 11 条和每张卡的「Generated media」一节说了有它时能补什么、不能替什么（`RecipeChecks` 钉着：提到就得在条件句下、
    词表和结果字段名都得对得上；不写死档位、硬上限和确认码分开说，`RecipeContractChecks`，第 32 条）：
   - **工具和总说明始终列出生成、upscale**（2026-10-30 替代方案第 36 条的按 Key 隐藏）：客户端可以在会话开始时缓存清单，不能靠
     `list_changed` 或短 TTL 保证添加 Key 后获得新工具。`MCPToolName.provider` 只描述服务归属；Key、套餐和积分在 App 执行时核对。
     App 给旧 helper 的清单不携带提供方过滤条件，新 helper 也忽略旧 App 的过滤条件；升级 App 的通知照旧保留，Key 变化不再发清单通知。
     `mcp-providers.json` 继续同步，供尚未升级的 helper 使用，不放密钥。回归覆盖真 helper 首次无 Key 的完整清单、中途添加 / 删除 Key、旧清单兼容，
     不把「模拟客户端主动重新请求成功」当成「真实客户端已刷新」。见[案例](../bugfixes/2026-10-30-generation-tools-missing-after-key-added.md)。
   - **生成是任务**：立刻回任务号（带积分、通常几分钟、今天已花、每日积分上限），`get_job` 等；不改工程、不进撤销分组，放上时间线是 `add_clips`。
   - **先守每日硬预算，再审批预算内的草稿越档**：`SkyStudioJobGate.decide` 和 upscale 共用，超预算直接 blocked，什么都不起、不记账，
     不发一次性越额码。请求批准模式的规格偏离才回 `needs_confirmation`；用户点头后带码、同样参数才预留。
     令牌绑定完整请求与精确报价，不只显示摘要。配旁白整体预算不足同样暂停，不以退档绕开硬预算。
   - 图生视频的首帧图、克隆的素材都会传给 Sky Studio：点名文件夹以外的先问一次（同读别处的文件，`confirmReading` 的动词是
     「send to Sky Studio」）。
40. **云端配旁白（`add_voiceover`，方案第 42 条，2026-10-29 起走 Sky Studio；2026-11-10 声音 PR 3 起照 [SkyCut 声音方案](../plans/2026-11-09-voice-features.md) 4.2–4.4）**：声音三档 Sky Studio > SkyCut 自己的（Kokoro，第 35 条）> macOS（第 34 条）。
    - **认声音**（`SkyStudioVoicePick`，4.3 的顺序）：不给 = `/models` 里 `default: true` 的预设（现在是 `gemini:Charon`，男声）；8 个角色照 `/models` 的 `voice_roles`（SkyCut 不写死，旧的 Eleven 角色表删了）；`gemini:<名字>` 或不带前缀的预设名；`eleven:<名字>`；不带前缀的旧 Eleven 名（`Rachel` 这类）不再收。英式男声碰上不是英文的文字改用那种语言的男声角色（没有就用默认预设）并在 `voice.note` 说一声。点名 Kokoro 的音色、这台 Mac 的声音照点名，不走云端。没有 Key 时不点名的默认改成旁白角色（中文 `zh_male`、英文 `en_male`，和 Charon 同一个人设）。
      `voice_…`（用户声音库里的声音，2026-11-10 声音 PR 6）：读稿 kind 是 `voice_clone`、`params.voice` 原样，模型 `auto` 或点名 index-tts-2 /
      minimax-speech-2.8-hd / heygen-voice-turbo；没有 Key 当场报错。
    - **`model`**：不给 = `auto`，服务器选；点名的要在 `/models` 里有（读稿的那几个），不然当场拒。
    - **整段报价挪到回任务号之前**（`SkyStudioVoiceoverStart`）：静默读 Key → `/models`（缓存 10 分钟）→ 分批（普通旁白现在一句一单、上限读 `limits.max_characters_by_language`）→ **整段 `POST /quote` 一次**（`params.batches`、拉丁字母的非英文稿带 `params.language`）→ 要字幕而选中的模型不报字的时间（`/models` 的 `output.words`，Gemini 不报）时先确认这台 Mac 能转写，不能就在花钱之前拒 → 按每批的 credits 整体预留，额度不够当场回 `daily_budget_exceeded`、什么都不起、不换声音 → 起任务，回 `job_id` + `voice_plan` + `voice.note`（服务器的 warnings、英式男声、语速被忽略），有 note 时 `next_step` 叫 AI 在用户听之前先转告。
    - **退本机只在付费请求之前**：读不到 Key / 目录 / 报价（断网、5xx、Key 不认）当场换本机的声音（角色照旧、预设按它在这种语言里的性别挑角色），`voice.note` 说为什么；服务器明说这个请求不行（4xx：模型和声音配不上、语言不支持）原话转给 AI、一分不花、不换声音。付费请求交出去之后不再退本机。**声音库的声音（`voice_…`）从不退本机**：Key / 目录 / 报价读不到、声音库用不了（503 `voice_library_unavailable`）都报错、一分不花（`checks/sky-studio-wiring.sh` 第 11 节钉着）。
    - **一次性费用**（声音 PR 6，`SkyStudioVoiceOneTimeStep`）：报价的 `one_time` 不为空（`voice_plan.rule: default_needs_one_time`：默认要的 MiniMax 版还没建，selection 先给不花钱的那个；或者点名的模型就要 MiniMax 版）时回任务号之前先定：`skip_one_time=true` 照不花钱的那个读（只对 `default_needs_one_time` 有用）；没带就经 `SkyStudioJobGate.voiceOneTime` 问（先判每日硬预算，问句带价、不建这一单用什么，令牌绑 kind / 模型 / 声音 / 语言 / 精确积分；全部权限 + 长期授权不问，声音 PR 7）；点过头 / 不用问就记账、起一单 `voice_enroll`（`SkyStudioVoiceLibraryJob`，回它的任务号），做完叫 AI 再调一次 `add_voiceover`（那时报价不再要一次性费用）。不在旁白任务里串着建：建要几十秒、价要等建完再报，回任务号之前整段报价、整体预留这条规矩不能在任务里绕过去。任务里某一批的备用要先建 MiniMax 版（任务结束码 `fallback_needs_one_time`，声音 PR 4 让那一批停下）：get_job 带问句、价和 `confirm_token`，`resume` + 令牌 = 建、做完 `resume` + `generate_missing=true`，`resume` + `skip_one_time=true` = 照原来的模型重试；全部权限 + 长期授权直接建（get_job 带 `enroll_job_id`）（`SkyStudioVoiceFallbackFee`，[Sky Studio 的任务](sky-studio-jobs.md)第五节）。
    - 任务里：每批 `/jobs` 带同一个 `params.plan`（`voice_plan.selection`，整段一个模型）和这一批报价的 credits 当 `max_credits`；逐批结算，未知提交保留账并报任务号与幂等 key，不重生成。词时间：Eleven v4 拼全部全局时间 chunk、尾端按实际媒体时长夹住；不报字的模型在本机转写对齐。合批（声音库的声音和普通旁白，声音 PR 5 起）在本机转写后按词间静音切句（eleven-v4 读的按它的字符时间切），切不准保留完整文件并失败。字幕时间（声音 PR 5，`subtitle_timing`：provider / aligned / estimated / mixed）：字幕的字永远是稿子的字；转写模型没装的在第一批之前装；转写不了的预设要字幕整段点名 eleven-v4，声音库的声音、点名的模型、Eleven 不读的语言按字数估；一句对不上这一句按字数估，整段不失败（[Sky Studio 的任务](sky-studio-jobs.md) 第五节「字幕时间」）。所有声音只经 `AIAudioFileWriter.writeVoiceover` 落盘；完成后只对发起工程做一次音频 / 字幕撤销，工程已换或关闭只留文件。
      **几批同时交**（2026-11-10 声音 PR 4，方案第八节）：按原来的顺序在声音池领槽（`SkyStudioJobSlots`，`/me` 的 `max_running_audio_jobs`；服务器还没有声音池时和别的共用 3 个）、同时跑，回来的顺序不管，切句和落地照原来的顺序；一批出了事，后面还没交的不再交、交出去的收好再以可恢复的 failed 结束；`get_job` 报 `batches_done` / `batches_running` / `batches_waiting`。某一批服务器换了备用（`fallback_used`），后面还没交的改带 `voice_plan.fallback.selection`，结果带 `line_models`、`voice.note` 说前后可能听得出差别；`fallback_needs_one_time`（备用要先花一次性费用）这一批停下、钱退了，`generate_missing` 照原来的模型重试（付一次性费用是声音 PR 6）。
    - **`clone_from` 去掉了**（决定第七节第 8 条）：带了就是说明上没有的参数名，整个调用不做；克隆一律先进声音库（`manage_voices`，声音 PR 6）。
    - 名片照 MCP 按需说明的新规矩写（≤ 450，固定说法），用法在说明书的 `add_voiceover` 主题（`MCPGuideVoiceTopics`，和试点的五个同一张表 `MCPGuideWrittenTopics`，[MCP 说明书](mcp-guide.md)第 14 条）。
    完整合同、免费冒烟和人工清单见 [Sky Studio 的任务](sky-studio-jobs.md) 第五节。
    **失败恢复（2026-11-01）**：云端生成、本地分句、字幕对齐分别报 `failure_stage`；每批原音频、原文映射、原单与进度持久保留。`add_voiceover resume=<recovery_file>` 默认只处理已有结果；`generate_missing=true` 才报价 / 生成明确没成功的批次（照记录里的 `voice_plan.selection` 再报价，服务器回的选择不一样就不交：恢复不重新选模型），未知单只 GET 不重放。恢复记录 2026-11-10 起是 version 2（记整段的选择、每批实际跑的模型和 `fallback_used`），只认 version 2。`get_job` 返回完成 / 待恢复 / 未生成清单、`voice_plan`、每批的 `model` / `fallback_used`（各句不全是同一个模型时另有 `line_models`）及恢复参数；中途换过备用的，补的批照备用的那份再报价。入轨前记稳定 UUID、成功记回执，重复恢复或用户撤销后重试均不重复插入。实现与可重开工程恢复边界见上述任务文档第五节。

41. **婚礼工程那一轮之后补的五条小规矩（2026-09-29，[案例](../bugfixes/2026-09-29-mcp-tool-followups-from-wedding-session.md)）**：
    ① 说明里写的记号客户端会照字面传：`set_text` 的 `text` 把字面的 `\n` 也当换行（`AITextChange.unescapingNewlines`）。
    ② 切工程只取消绑工程的转写：`TranscriptionTask.cancelIfBound(toGeneration:)`（生成字幕绑「哪个工程的哪一次打开」、AI 的 `transcribe` 只转文件不绑；
    2026-10-17 起几个工程开着时只取消换掉的那一个的，[开着的工程](open-projects.md)），
    `new_project` / `open_project` 不许顺手把文件级的 transcript 取消了；用户按「停止」照旧全取消。③ `look` 建完合成先
    `isValid`，无效就报错说「这是 SrtFlow 的 bug，不是素材黑」，不许把黑底交给 Vision 描述。④ 整批的工具（`delete_items`）
    先把 id 全认一遍，认不出的一起列出来、说明一个都没做（`AITimelineEdits.deletion(of:in:)`）。⑤ `get_timeline` 顶层带
    `project`（工程文件名 / `unsaved`）：几个 AI 会话连着同一个 App 时，谁刚换了工程一眼能看出来。
42. **为机器设计接口的三条（2026-09-29 用户拍板：现在主要是 AI 在剪，不照搬给真人的惯例；[案例](../bugfixes/2026-09-29-keyframes-outside-clip-after-ai-edits.md)）**：
    ① **没有隐藏状态** —— 报出来的就是存下来的，AI 看不见的东西不许影响下一步（关键帧永远在片段范围里、分割后两半各留自己的）；
    ② **坐标只用它用的那一套** —— 时间线秒，或片段的比例（`set_keyframes relative=true`），不让它自己换算素材时间；
    ③ **每个改动的结果把连带发生的事说清楚**，意图用参数说而不是靠拖拽的惯例（`edit_clip keyframes` = keep_frames / stretch / clear，
    结果里 `keyframes_note`；`split_clip` 的结果给两半各自的关键帧）。以后每个工具都照这三条审。
    ③ 的反面教材：`edit_clip` 的 source_in / source_out 是绝对值 —— 片段在时间线上的**开头不动、结尾动**（拖左把手是连开头一起挪），
    要保住结尾就同时给 start。这条有意的差别 2026-10-16 之前只写在 `AIClipEdit` 的注释里，测试员挑一段试了才知道；现在写在说明和
    两个参数旁边，`ProtocolChecks` 钉着说明里的那句（[案例](../bugfixes/2026-10-16-edit-clip-trim-semantics-undocumented.md)）。
    **和界面惯例不一样的行为本身就是要写进说明的事实，注释给人、说明给 AI，两边各一份。**

43. **合成音效（`add_clips` 的 `sound_effect` 条目 + `hit_at`，2026-09-30；合同全在 [合成音效](sound-effect-synth.md)）**：不另开工具
    （第一节第 5 条：先看加参数行不行），条目和 `file` / `library_id` 并列，三个只给一个；预设名走词表 `MCPVocabulary.soundEffectPresets`
    （和 App 的 `SoundEffectPreset` 对账）；`hit_at` 是时间线秒，工具按声音自己的落点反算开头（负了从声音中间放），没给 `hit_at` 也没给
    `start` 就放在播放头，结果里报出 `hit_at`；文件放 `<起点>/SrtFlow/音效`、同参数同文件不重写（不算覆盖、不问）；写文件只经
    `AIAudioFileWriter`、渲染在 `MediaReadQueue.analysis` 上；段默认 −8 dB。**AI 的顺序（用户定）**：先 `find_audio` 找录音（音效库做完后）、
    没有合适的用 `sound_effect`、真实声音都没有才 `generate_media` —— `find_audio` 和 `generate_media` 的说明、风格卡都这么写；总说明目录
    Sound 那一行带着它。清单预算：加它之前 71,612 / 72,000，把二十几个工具的说明各收了一截才放进去（71,813；音效库的 kind 加上后又收了
    find_audio 的说明）。音效库那一半在第 23 条。
    2026-11-17 (MCP-8, MCP-15, P5 walkthrough item 2; [synthesized sound effects](sound-effect-synth.md) section 2 items 4–6 and 9):
    `duration` is the clip length of a short sound (padded with silence, never under the timeline's 0.1 s), a tail runs past it and
    the reply's `audible_duration` says how long it is heard; only `sound_effect.volume_db` is compared for `adjustments` (in range =
    none); a call that fails leaves none of the files it made. The wording is in the guide's add_clips topic, not the catalog.
    2026-11-18 (MCP-43): `hit_at` lands a hit for **every source with sound**, not only sound effects: `hit` (new, a source second)
    names the hit, by default a made or library sound effect's own hit and otherwise the strongest accent of a file or library music
    between source_in and source_out (the same analysis listen beats=true reports). start = hit_at − (hit − source_in) has one copy,
    `AIClipHit.placement`; a start before 0:00 moves source_in later instead (adjustment `hit_lands_on_hit_at`), images are refused,
    a hit outside the window is `invalid_parameter`; the reply gives `hit_at` (read back from the placed clip) and `hit`. One new
    parameter; to fit it after three other lanes had filled the catalog (100,128 with it), the add_clips and listen notes were
    reworded shorter with the same facts in the guide (add_clips `music_sound_effects`): 99,912 / 100,000 on 2026-11-18.
44. **放大片段（`upscale_clip`，2026-10-02 起；2026-10-28 起送 Sky Studio、花积分，之前送 fal）**：合同全在 [视频 upscale](video-upscale.md) 第五节和
    [Sky Studio 的任务](sky-studio-jobs.md)，这里只记它怎么接进 MCP 这一层。
   - **始终列出来**（2026-10-30，和 `generate_media` 同一条规则，第 39 条）；总说明末尾的「Paid」那一行始终带着它，Key、授权和积分在 App 核对。
     清单的说明总长度上限为它从 72,000 抬到 **80,000 字符**（2026-10-02 用户定；`ProtocolChecks`；2026-10-14 又抬到 90,000、2026-10-17 抬到 100,000、2026-11-07 用户定抬到 110,000、2026-11-10 说明书迁移完收回 100,000，见第一节）。
   - **参数和面板同一份数**：`clip_id`，可选 `tier`（Sky Studio 的模型名，词表 `MCPVocabulary.upscaleTiers`：`topaz-starlight`（默认）/ `bytedance-upscaler-pro`；
     词表里有、Sky Studio 此刻 `/models` 里没有的说清楚）、`target`（`1080p` / `1440p` / `2160p`，按短边叫，4K 写成 2160p，换成 Sky Studio 的 1080p / 2K / 4K）、
     `range`（`clip` / `longest` / `file`）；默认和面板一样（目标按画布、范围别处用得更长就 longest）；范围、模型送不送得了（没有这一档、超过 30 秒、超过 30 fps）
     都由 `UpscalePanelModel` 算（`AIUpscaleNames` 认词），价问 `/quote`。源已经不比目标小就拒绝；音频 / 图片 / 定格段拒绝；同一个原片正在做就拒绝；
     问 Sky Studio 的那一两秒里工程换了就什么都不起。`get_timeline` 给每个画面段 `source_size`，AI 据此判断该不该放大。
   - **是任务**：回任务号（带积分 `credits`、通常几分钟、送去几秒、输出尺寸、会换哪些段、今天已花 / 每日积分上限、`next_step`），`get_job` 带阶段（第 7 条：
     `phase` / `queue_position` / `transfer_percent` / `phase_seconds` / `typical_seconds`）；做完带 `credits_charged`；**交上之后带 Sky Studio 的任务号
     `skystudio_job_id`**（跑着、做完、没做成、停了都带，2026-10-28 真积分测试时补的：对账、找客服时说得出是哪一单，停不下来的那单也一样；
     `checks/sky-studio-wiring.sh` 第 8 条钉着）；任务种类 `upscale`；`cancel_job` / 停止把它从
     `UpscaleActivity` 拿掉：**排队中的替它向 Sky Studio 取消、退钱；已经开始的取消不了**，结局照实说积分花了、成品在作品库里。
   - **花积分先守每日硬上限、再看权限**（`SkyStudioJobGate.decide`，和 `generate_media` 同一关，在问完 `/quote` 之后、建任务之前；2026-11-01 起，第 6 条）：
     超了每日硬上限当场回 `daily_budget_exceeded`、什么都不起；付费的 upscale 本身超出低成本草稿，请求批准模式下回确认码、带码再调才记账
     （用户原话点了名的、本工程批准过的不再问），全部权限直接记账；任务拿到的是记好的那一笔 `Approval.ai`。**Key 不弹钥匙串授权框**
     （读不到就请用户去设置里点「允许…」）。面板起的不经 `decide`（面板本身就是确认），开跑时照每日硬上限记账，超了不起。`checks/sky-studio-wiring.sh` 第 8 条钉着。
   - **做完直接换源**（2026-10-02 用户定：AI 起的不弹对比窗口）：`UpscaleActivity.add(job, opensCompare: false)`，`onFinished` 里一次
     `applyUpscale`（工程里用这个原片且范围被盖住的段一起换），**自己包一层 `AIUndoGrouping.step`**（异步落账，第 1 条；
     `scripts/check-mcp.sh` 的扫描钉着）、算这一轮的一处改动、选中换了的段并把播放头放过去（后台模式不动）、没存过的工程存一下；
     结局带 `replaced_ids` / `file` / 宽高 / `credits_charged`（Sky Studio 的实收，做完就知道；fal 时代是 `cost_usd`，查到实收前是估价）。原片留在旁边：用户随时右键
     「Compare with Original…」/「Revert to Original Clip」，⌘Z 一步撤回。工程中途换了（`documentGeneration` 变了）就不换、结果里说明。
   - 失败 / 取消各自一句话（`settle`），交上了的带 `skystudio_job_id`；用户在状态行上按 Stop 也算取消。花没花照 Sky Studio 的规矩：没交上、排队中取消、
     它说没做成的退回；已经开始的停不下来、积分花了、成品进作品库（上面「是任务」那条）。用户没点头就什么都没起、没记账。
45. **录屏（`record_screen`，2026-10-03，[方案](../plans/2026-10-03-screen-recording-mcp.md)）**：手动录屏那一整套（`ScreenRecordingCoordinator`、journal 提交、
    崩溃恢复、入轨）不另写一份，AI 起的录制只是一个 driver 为 AI 的 `ScreenRecordingSession`（[录屏生命周期](screen-recording-lifecycle.md)「AI 起的会话」）：
   - **AI 自己挑来源、从不开系统的选择窗口**（用户：「授权了以后，日后就不要再自己弹了」）：整屏按编号（`get_status screen=true` 列出来，主屏 1、其余从左到右）、
     窗口按编号 / App 名 / 标题里的字（编号 > App 名一样 > App 名里有 > 标题里有，同一档挑最前面的）、区域按显示器的比例（取整、夹进屏内、太小报错），规则在
     `AIScreenSourceMatch`（纯值）；整屏 / 窗口的 filter 现取 `SCShareableContent`、当 preset 交给协调者，`chooseSource` 头一行就认它；只有 `source=drag` 才弹区域框
     让用户拖（不激活 App：激活会把 SrtFlow 的窗口拎到最前面、盖住要录的地方）。列窗口用 `CGWindowListCopyWindowInfo`（只读一张表、不碰捕获）。
   - **授权**：要广域的「屏幕与系统音频录制」。没有时**一次运行只请求一次**（`requestScreenAccess`：先删一次钉着旧签名的记录、再让系统弹），之后只在结果里说
     去哪开、退出重开 SrtFlow（授权下次启动才生效）。授权之后 SrtFlow 自己不再弹任何窗口；**macOS 自己约 30 天提醒一次**（`ScreenCaptureApprovals.plist` 的
     `kScreenCapturePrivacyHintPolicy` = 2592000，2026-10-03 本机实测），只有 MDM 关得掉，工具说明里照实写着。
   - **开录不问**（同第 6 条）；start **等到真开录才回来**（倒数 `countdown` 默认 3、AI 自己操作电脑时给 0），AI 好接着操作；`duration` 到点自己停，
     不给就录到 `action=stop` 或用户按浮窗的停止。**AI 起的浮窗在主屏左下角**：浮窗 `sharingType = .none`，AI 的截屏里看不见它，顶部正中又正好压着浏览器的
     地址栏；工具说明叫 AI 录的时候别点那儿。
   - **录制中不摆窗口**：路由在 `ScreenRecordingCoordinator.shared.isBusy` 时不把 SrtFlow 摆到前面（第 4 条的「开工程时摆一次」、`set_view visible` 都暂停：摆了就盖住正在录的画面、
     被录进去）；record_screen 自己不摆剪辑页。
   - **落地**：默认和手动一样入轨（V1 末尾、麦克风新开一条轨、同一链接组、一步撤销），`add_to_timeline=false` 只留文件。入轨那一下是**异步落账**（用户按停止、
     duration 到点都不在 AI 的调用里）：会话的 `landing` 把那一次 perform 包进 `AIUndoGrouping.step`、后台模式不选中不挪播放头；AI 去停一段手动的录制、处置残留时
     也换上它（`handOver`）。结局记在 `AIJobs`（种类 `screen_recording`）：文件、时长、尺寸、片段 id、不完整的原因（`incomplete`：声音晚到、麦克风断了、
     窗口被关了都算，不叫「截短」）；落地时算这一轮的一处改动、没存过的工程存一下（`AIScreenRecordingJob`）。**按时长停从文件里已经有的那一截算起**：
     画面在 `startCapture()` 返回之前就开始写，协调者开录时带上 `alreadyRecorded`，任务只等剩下的（不然要 3 秒录成 3.4–3.7 秒，真机首测）。
   - **残缺的不弹框**：AI 起的照样落地、原因写进结果（弹框 AI 点不着，工程会一直锁着）；手动的照旧弹框问。
   - **文件**：`<起点>/SrtFlow/录屏/`（第 10 条），默认名同手动「Screen Recording <日期 时间>」，`title` 能改，撞名加编号；**从不覆盖**：录完提交时又撞上了，
     `ScreenRecordingFileCommit` 也先避让、写进 manifest 再挪；不写回手动记住的目录和麦克风选择（AI 给的设置只用于这一次）。
   - **停止 = 留着**：`action=stop` 等收尾和入轨做完直接回结局；`cancel_job`、用户在横幅上按停止也是停下来留着（录下来的东西从不扔）；倒数、拖区域、
     等麦克风授权时停是干净取消。
     **2026-11-06：已经停止时再 Stop 必须返回真正录好的那段**，不能拿 `current` 上后一次未开录尝试的 cancelled 顶替。
     回执带 `job_id / status / file / project / clip_ids / clips[{id,track}] / stopped_by / stop_method`，文件用完整路径；
     `get_job` 与 `get_status.screen_recording.last_recording` 同源。无可用文件、无法读取的残留、卷不可达三种事实分开说。
   - **用户按 Stop 后 AI 也要知道**：发起录制的会话下一次任意工具结果最前面附一句，说明用户已停止、保存位置、目标工程与 clip。
     附言按发起时的会话号保留，一次交付，不给其他会话，不由已在执行的请求抢走；错误结果、图和原有 `isError` 保留。
     接在路由最外层，经 `MCPBridge.addingNote`，不只在 get_job 上加。晚到 Stop 不改写第一次停止的来源。
   - **用户界面也要知道**：全 App 的非模态录屏 notice 在主窗口和所有工程窗口显示同一份回执，成功也必须提示完整路径与实际落点；
     后台工程明确说无窗口，提供「在访达中显示 / 打开录制工程」，只有用户点才切过去。失败或残缺说原因与可用文件。
     手动残缺结果在 notice 内选入轨 / 仅留文件，不再弹模态结果框；详见 [录屏生命周期](screen-recording-lifecycle.md)「收尾回执、界面与 AI」。
   - **上次没收完的**（崩溃恢复的 `pendingRecovery`、手动录制的残缺结果）：`get_status` 的 `screen_recording.leftover` 报出来（报**保存之后叫什么**，
     不报隐藏的 `.partial` 临时文件名；还没保存的带 `saved: false`）、挡住新开录（manifest 只有一份）；
     `action=resolve decision=add|keep|discard` 走恢复框 / 残缺框那同一份处置（`resolveRecovery` / `resolvePartial`）；discard 是删文件：**先问**
     （`AIFileTools.confirmTrash`，和 manage_files 同一处 —— 会问的入口照旧只有第 6 条列的那四处）、**进废纸篓**，已经提交成用户文件的不给丢（同恢复框）。
   - **录制中的锁换成 AI 能照做的话**：换工程（`open_project` / `new_project`）、`set_canvas` 改帧率先挡（以前 `set_canvas` 静默不改还回成功，
     [案例](../bugfixes/2026-10-03-set-canvas-fps-ignored-while-recording.md)），**按为什么锁来说**（`AIScreenRecordingTool.lockMessage`）：在录 / 在收尾说 stop 或等它完，
     在等决定说先问用户、resolve —— 那时根本没在录（[真机首测](../bugfixes/2026-10-03-record-screen-first-device-test.md)）。
   - **没授权时不列窗口**：系统那时只把 SrtFlow 自己的窗口算作能录（真机：授权前 1 个、授权后 8 个），`get_status screen=true` 的 `windows` 换成一句「授权后才列得出」。
   - 预算（2026-10-03 当时）：加它之后全清单 79,483 / 80,000；总说明配了 fal 2,044 / 2,048（目录里加了 Record 一行，别的几行收了措辞）。往后再加东西先腾地方。
     （后来：2026-10-30 起总说明不再按提供方多一行，2026-11-10 起目录搬进说明书的地图、上限按第一节第 5、6 条。）

46. **几个工程、几个 AI 会话：一个会话一组工程，改动只落在会话自己的工程上**（2026-10-14 起会话只改自己的工程，
    [案例](../bugfixes/2026-10-14-ai-edits-land-in-another-sessions-project.md)；2026-10-17 起一个会话能同时剪几个，
    [方案](../plans/2026-10-17-multi-project-ai-editing.md) 板 1、2、7 和 B–D 节；几个工程怎么同时开着见 [几个工程同时开着](open-projects.md)）。规矩：
    ① **工程是谁**：`MCPBridge.ProjectStamp`：`token` = 这一次运行的代号（`AIProjectBinding.runID`）+ 工程代号 `documentGeneration`（全 App 不重号，
    `DocumentGenerations`）；`id` = 短 id（p1、p2…，`OpenProjects` 发，主窗口那个永远是 p1，App 重启从 p1 重来）。同一个 token 或同一个文件路径
    就是同一个工程（存储为、第一次自动存盘改了路径还是它；App 重启过不是）；同一个短 id 还要同一次运行（`ProjectStamp.run`）才算。
    ② **AI 怎么指**：碰工程的工具都收可选的 `project`（`MCPToolName.takesProject`，schema 在 `definition` 里统一加，说明全清单只有一句
    `MCPProjectTools.projectParameter`）；`open_project` / `new_project` 回 `project`（短 id）和 `shown_in`（main window / own window）；**不带 `project`
    的落在这个会话最后打开的那个**，子代理要一直带（方案板 1）；碰工程的结果都带 `project`（路由补，`stamped`），带错了一眼看得出。
    `get_timeline` 的工程名因此改叫 `project_name`。`get_status` 报 `id` 和 `projects`（开着的每个工程：id、名字、开在哪、有没有没存的改动、路径、
    是不是你的 / 谁在剪、在跑的任务）。2026-10-31 起另报 `cloud_task_summary` / `cloud_task_ids`，
    `cloud_tasks` 全局按原工程代号与 token 分组，包含名字、媒体类型、模型、报价、阶段、排队 / 传输 / 用时和异常，后台及已关闭工程的任务也可查询；
    AI 可直接转述进展，有真实 `job_id` 时再用 `get_job` 等。它与轻盈卡片同源、只读，不开窗、不提交或取消；详见 [Sky Studio 的任务](sky-studio-jobs.md)第九节。`close_project project=pN` 只关自己的：先落盘（没存过的先存进 SkyCut/工程）、有任务在跑不关（说是哪几个，
    叫它等或取消）、主窗口那个换成空的 Untitled、别的关窗口；结果有 `saved_to` 和 `your_open_projects`。开到 8 个（`OpenProjects.limit`）
    `open_project` / `new_project` 就拒，列出这个会话能先关的（存过盘、没任务在跑）。
    ③ **小程序记**（`MCPSessionProject`）：一个小程序进程一个会话（Claude Code 的子代理共用它）；记这个会话的一组工程和最后打开的那个：
    `open_project` / `new_project` 做成了收进来、成为最后打开的；`close_project` 做成了拿掉（最后打开的被关了，退到剩下的里最近打开的）；
    还没开过工程的会话第一次碰工程时 App 回的那个（主窗口那个）收进来；别的回答按身份章更新路径和名字，不改「最后打开的」。被拒的调用不带
    身份章，记的不变。每个请求带会话号和这一次要的那个。
    ④ **App 定落在哪**（`AIProjectTargeting`，纯值，自检直接测；`AIProjectSessions` 记谁在剪哪个）：碰不碰工程照旧按工具和参数判
    （`AIProjectBinding.usesProject`：读时间线也算；`look` / `listen` / `transcribe` 给了文件、只下载声音、录屏只留文件、只碰文件 / 设置 / 任务的
    不算；新加工具要在那个 switch 里归类，会改东西的除了只碰文件的几个都必须碰，收不收 `project` 和碰不碰对得上，`ProjectBindingChecks` 钉着）。
    **排到这个调用之后、摆窗口和开一轮之前**定（排队时前面可能正是这个会话或别人的 `open_project` / `close_project`）。会话还没碰过工程 =
    主窗口那个（没人剪就收下，老用法）；带了别的会话的 id 一律不做；主窗口那个被别的会话收下、那个会话 5 分钟内还在调用也不做（安静 5 分钟以上算
    放手，可以接手 —— 会话结束时 App 不知道，昨天那个会话没关的工程不能一直锁着；`AIProjectOwnership.releaseAfter`）；App 重启过、id 关掉了 /
    不认识、主窗口那个的内容被用户换了（代号变了）都不做。回的话都有：「Nothing was changed」、为什么、这个会话自己开着哪几个、怎么拿一个自己的
    （`open_project` / `new_project`，带路径）。`open_project` 开一个已经开着的文件：自己的 / 没人剪的给它的 id；别的会话 5 分钟内还在剪就拒。
    ⑤ **排队按工程**（`AIToolRouter`，方案 C 节）：碰工程的按工程排（`project:pN`），不碰工程的按会话排，开 / 建 / 关按会话另一条（关还要等那个
    工程自己那条）；不带 `project` 的先等这个会话还没做完的开 / 建 / 关、再按那时最后打开的那个排。五个子代理剪五个工程互不等待，同一个工程上
    仍一个接一个（「接在 V1 最后」不会乱）。
    ⑥ **每个调用带上下文**（`AICallContext`，task-local）：哪个会话、客户端、落在哪个工程 —— 只放「是谁」。`AIWorkspace.current` 按它**现查**
    文件夹（这个工程打开 / 新建时这个会话点名的文件夹，没有就是这个会话最后点名的；`AIWorkspace.folder(project:session:)`）—— 几个子代理各
    `open_folder` 一个文件夹不再串台；文件夹不抄进上下文，不然调用当中 `open_folder` 换了文件夹、同一个调用报的 `output_folder` 还是旧的
    （[案例](../bugfixes/2026-10-17-open-folder-reports-previous-output-folder.md)）。相对路径先按工程的文件夹找，那里没有、这个会话后来点名的文件夹里有才用后来的（`AIPathResolution`：一个 AI 建好工程后
    再开第二个素材文件夹照旧能用；两边都有同名文件时按工程的，宁可不串到别的子代理的文件夹里）；任务（`AIJobs`）记下它归哪个工程、哪个会话（`get_job` 报 `project`），`close_project` 据此判断有没有任务在跑。
    ⑦ **开在哪**：看得见的模式、主窗口那个是空 Untitled（没存过、没内容、没改动）且没有别的会话正在用（`AIProjectSessions.primaryIsFree`；
    这个会话自己先读过一下的不挡）→ 装进主窗口、摆到前面一次（一个会话剪一条时
    和以前一模一样）；否则开在自己的窗口里（`OpenProjects.open` / `newProject`）；**后台模式开成没有窗口的后台工程**（第 ③a 刀，方案板 8：不建播放器 /
    合成 / 音频引擎，[开着的工程](open-projects.md) 第五节之二；`shown_in: background (no window)`），`set_view visible project=…` 给它挂上窗口、
    `set_view background` 把工程窗口摘掉转到后台；用户关掉 AI 还在剪的工程的窗口也是转到后台、不关工程。工程窗口只在开的时候摆一次
    （方案板 3），之后的调用不摆。录屏中开 / 建 / 关都先挡（`AIScreenRecordingTool.lockMessage`；主窗口那个可能正是素材要落进去的工程）。
    ⑧ 「这一轮」/ 停止 / 撤销这一轮 / 横幅每个工程一份（第五节）；看得见还是后台按工程、窗口只在开工程时摆一次（第 4 条）；后台工程的停止 / 打开窗口 /
    关掉在工作台「更多 → AI 工程」浮层里（[开着的工程](open-projects.md) 第五节之二）；用户在 AI 正剪着的工程上新建 / 打开工程时开到新的工程窗口里，
    AI 的工程不被换掉（主窗口的内容被换掉的老情况还剩一种：AI 停下 5 分钟以上之后用户再换，那时 AI 下一步按 ① 被拒、说清楚）。
    ⑨ **同一个文件夹出几个版本**（方案板 5、L 节）：`new_project` / `export_video` 收 `version`，文件名写成「名字 - 版本」（`AIVersionName`：整理字符、
    太长截掉、名字里已经带着就不再叠）；这个会话在同一个文件夹里已经开着工程、`new_project` 又没给 `version` 就拒，叫 AI 给一个 —— 只靠撞名加编号
    （「南极 2」）用户分不清哪个是哪个。撞名照旧加编号。`checks/MCP/router-wiring.sh` 钉着，纯值在 `VersionNameChecks`。
47. **视频的声音单独放（J/L cut，2026-10-14 用户拍板，[剪辑美感方案](../plans/2026-10-05-editing-aesthetics.md) 第二刀）**：盲测里两条课程片
    想用一段口播的声音、画面换成别的，只能把口播放到 V2、不透明度 0 绕过去（`add_clips` 不许把视频放到音频轨上）。现在：
    ① `add_clips` 每一项的 `sound`（`ClipSoundMode`，词表 `MCPVocabulary.clipSounds`，只对有声音的视频文件）：`separate` = 画面照放，
    落地之后马上**分离音频** —— 和界面上的 Detach Audio（右键 / 工具栏）**同一份规则** `ClipSoundSeparation.separate`：画面静音，声音成
    音频轨上的一段（同一个文件、同一截、音量 / 曲线 / 渐变 / 场景跟着走），两边一个链接组，声音落第一条放得下的音频轨、都放不下新开一条；
    结果里那一项带 `sound_id` / `sound_track`。`only` = 只要声音（`detachedAudio(linkGroup: nil)`，不链接），按音频的规矩落轨。
    视频放到音频轨上的报错改成指向 `sound=only`。
    ② `edit_clip` 的 `alone`：只改这一段，**它自己的**链接伙伴不跟（`AIClipEdit` 里跟随伙伴那一步）；别的片段的链接照旧（ripple 推后面的
    V1 片段时它们的伙伴照样跟）。联动（压在主轨块上的东西跟着画面走）不归它管：画面单独裁了头、内容挪了，分出来的声音照联动的规矩跟着
    画面保持同步。界面上相当于把「联动」关掉再拖把手。
    ③ 两样都只加参数说明，没加工具；腾地方把所有工具共用的 `confirm_token` 说明写短了一截。
    守卫：`checks/MCP/ClipSoundChecks.swift`（分离的结果、批量落轨、不能分的不改、alone 的 J / L 两种和不加 alone 的老行为）、
    `ConfigChecks` 词表对账、`checks/MCP/clip-sound-wiring.sh`（界面和 AI 同一份规则、alone 只挡自己的伙伴）。
48. **一段换成另一个文件（`edit_clip` 的 `file`，2026-10-14 用户拍板，[剪辑美感方案](../plans/2026-10-05-editing-aesthetics.md) 第二刀）**：
    以前 AI 想换一个镜头只能删了再放，位置、长度、动画、转场、调好的音量全得重来。规矩（`ClipFileReplacement`，纯值）：
    ① **只换读哪个文件、从第几秒读**（`source_in`，默认 0）；起点、长度、速度、裁切摆放、动画、音量、渐变、转场、标记都不动，同一个 id。
    锚在源时间上的关键帧、标记、音量曲线跟着入点整体平移（`ClipSourceSwap.shift`，和 upscale 换源同一个挪法），留在段里原来的相对位置。
    ② **类型对得上才换**：有画面的段收视频 / 图片，声音段收声音文件或有声音的视频（只取声音）；新文件从 `source_in` 起不够这段的长度、
    图片比一张静帧能放的还长，就报错、什么都不改（叫 AI 提前入点、换长的、或先裁短）。
    ③ **图片先转好再提交**：plan 那一步就转成静帧视频（同拖图片进来那条路），转不了什么都不改 —— 不像放新素材那样先占位再后台转
    （转失败会删掉占位块，换素材时那就是删掉用户的段）。
    ④ **链接伙伴不跟换文件**：分出来的声音还是旧文件的声音，不随画面换源挪源时间；同一次调用里别的改动（挪起点等）照旧带着它
    （`AIClipEdit` 里伙伴按「换完之后的那段」比）。
    ⑤ 画面按换完的那段放：同一次调用给了 fit / crop / 去黑边，看的是新文件。新画面的长宽比和旧的不同时，结果带 `picture_note`
    叫 AI 重新铺一次（旧的裁切 / 摆放是按旧画面算的）。换成另一个文件也清掉音乐库的身份和 upscale 的来源记录。
    ⑥ 点名文件夹以外的文件这里不问（edit_clip 没有 `confirm_token`，清单字数要省着用）：报错叫 AI 先 `look file=…` 看一眼（look 会问用户、
    同意了记住那个文件夹），再换。
    守卫：`checks/MCP/ClipFileSwapChecks.swift`（换视频 / 图片 / 声音、关键帧和标记跟着平移、几种拒绝都不改段、伙伴不跟换文件）、
    `checks/MCP/clip-file-wiring.sh`（读参数、画面按换完的那段放、只在 AIClipEdit 落到段上）。

49. **导出字幕文件（`export_subtitles`，2026-10-15 用户拍板：独立工具、第一版不做 ASS）**：导出面板「高级」里「导出字幕文件」的 AI 版
    （以前 AI 只能在 export_video 里选烧不烧，要 .srt 只能叫用户去点）。规矩（`AISubtitleFileExport`，起名是纯值的 `AISubtitleFiles`）：
    ① **一条轨一份**，`track` = original / translation / both（默认 both = 有句子的每一条）；点名的轨没有句子就报错并说该先用哪个工具。
    双语合在一个文件里不做（那只给烧录用）。
    ② **名字和导出面板同一个函数**：`<名字>.<语言>.<格式>`（`SubtitleExportPlanner.fileName`），名字默认工程名（同 export_video 的
    `AIExportTools.defaultName`），AI 传导出的视频的名字就和视频配成一对、播放器自动挂上；默认放 export_video 的那个文件夹，`folder` 可改。
    两份同一个语言标签（或都没有）时译文那份用 `translation`，免得同名互相盖掉。**语言标签按每条轨现在的文字判**（`SubtitleFileLanguage`，
    导出面板同一份）：`AITextLanguage.dominant` → 判不出来用工程记的 → 都没有才省略；文字先于记录，和 translate_subtitles 认原文语言
    同一个顺序（手写、导入的轨工程里没记语言；AI 也可能把整轨改写成别的语言而记的还是旧的）；判出来的只用来起名、不写回工程
    （2026-10-15：只读记录时手写的译文导出成不带标签的 `promo.vtt`，播放器当成默认字幕，
    [案例](../bugfixes/2026-10-15-subtitle-file-export-missing-language-tag.md)）。
    ③ **从不覆盖**（第 34 条）：任何一份已经有了，整组换成 `<名字> 2`、`<名字> 3`……，几份还是一套；写盘走界面那一条
    （`SubtitleExportPlanner.writeValidated`：临时名 → 回读校验 → 原子替换）。
    ④ **和预览、烧录、界面导出同一份句子**（`subtitleDocument(for:)`）：藏起来的句子不写；时间是时间线秒，正好对上从这条时间线导出的视频。
    ⑤ 不改工程：不是一步撤销、不摆窗口；碰工程（读它的字幕），所以照第 46 条核对会话的工程。格式词表 `MCPVocabulary.subtitleFileFormats`
    （srt / vtt）是 `SubtitleFormat` 的扩展名。
    守卫：`checks/MCP/SubtitleFileChecks.swift`（选哪几条轨、起名、同标签时译文叫 translation、撞名整组加编号、词表对账、
    语言标签按文字判 → 记的 → 省略且文字先于记录、从时间线读时藏起来的句子不算）、
    `checks/MCP/tool-result-wiring.sh`（写盘只经 writeValidated、读去掉藏起来句子的那份、起名经 AISubtitleFiles、
    标签经 SubtitleFileLanguage 且导出面板同一份）。
50. **批量改字幕文字（`edit_subtitles` 的 `replace` / `strip_punctuation`，2026-10-15 用户转来的反馈：去标点只能一句一句改字，改了 37 + 6 行）**：
    - `replace`：几条查找替换（`AISubtitleReplacement`，纯值），每条 find / with / regex / track。字面匹配区分大小写；regex=true 时 find 是 ICU 正则、
      with 是模板（`$1`）。find 不许空、**with 必填**（漏写就把匹配的删掉了，所以不默认成空）、坏正则当场报错且一句都不改。套在那条轨此刻的每一句上。
    - `strip_punctuation`：整轨去标点，用的是**生成字幕落字时那一份规则**（`SubtitlePunctuation.strip`，[生成的字幕长什么样](subtitle-generation-style.md)），
      不另写一份；用户手打、导入的字平时不碰，只有 AI 点名时才去。
    - **顺序**：改字 / 改时间 → 加句 → 合并 → replace → strip → 删句（同一次调用里新加的那句也去标点）。每一句都走 `SubtitleTrackEditing.setText`：
      没改的字保住词的时间（`SubtitleCueWords.realigned`，逐词高亮不丢）。
    - 结果里 `rewritten` 是批量改到几句、`emptied` 列出被掏空的句子（替换成空、去完标点什么都不剩），删不删 AI 定；改到的句子一并选中、播放头到最早那句。
    守卫：`checks/MCP/SubtitleBulkChecks.swift`（字面 / 正则 / 限定轨、坏正则和漏 with 报错、去标点连新加的那句、词的时间保住、顺序、掏空的报出来）。
51. **每句字幕在画布上占哪一块、撞没撞上水印（`get_subtitles` 的 `box` / `lines`，`look text_scan` 的 `subtitle_overlaps`，2026-10-15 用户转来的反馈：
    三行字幕碰到左下角的台标，AI 只能一帧一帧 look 才发现）**：text_scan 早就认得出固定的字，缺的是另一半 —— 工程字幕每一句画在哪。
    - `SubtitleLineBoxes`（纯值，Core Text）：一句字按此刻的样式画出来占哪一块、折成几行。字体和大小按 `SubtitleFontScale.runs`（每一截实际画它的字体、
      libass 的比例），一行的高按 `SubtitleLineMetrics`（= 字号），块的上下沿和左右边距只问 `SubtitleFrameGeometry`（拖框那一份换算，把算出来的块高喂它，
      不算第二遍），在哪儿折行只问 `SubtitleLineWrap`（没有中日文的段照 libass 的 WrapStyle 0 摊匀算、中日文在词和词之间折，预览画的、烧录写进 ASS 的 `\N` 都是它算的
      那几行，2026-10-15）；一个词比画面宽（超长的英文单词）时不折，框照实比画面宽（`box_note` 里说了：比画面宽 = 一个词放不下）；描边 / 底框 / 投影算进墨迹。
      坐标先在 1080 高的基准画布上算，再换成画布的比例（左上原点）。和预览 / 成片的差只剩墨迹和步进差的一两个像素（`check-subtitle-burn-size` 的 `WrapChecks` 钉着）。
    - `AISubtitleBoxes`：从画面上排好的几块（`subtitleScreenBlocks`，预览和烧录同一份）算每一句的框，按这句的中点那一刻整块的样子；叠在一起的两条轨
      原文在上、译文在下，各占整块里属于自己的那一截；藏起来的句子、关着眼睛的轨没有框。
    - `get_subtitles` 每一句带 `box`（`[x, y, width, height]`，画布的比例）和折行时的 `lines`，外加 `box_note`；`look text_scan` 看时间线上的一段时
      （`AISubtitleOverlaps`）报 `subtitles_checked`、`subtitle_overlaps`（画在固定的字 / 旧字幕带上的句子：id、轨、字、框、撞上了什么；相交的宽高都超过
      画面 0.5% 才算，最多 40 句）和一句提示（改短 / 重切、收窄 `style.max_width`、挪位置、或者 `set_shape` 盖住）。
    - **不自动重新断句**（用户批的建议里「能自动重新断行就更好了」）：收窄 max_width 或挪位置就能避开，重新断句要动生成那一套，先不做。
    守卫：`checks/MCP/SubtitleBoxChecks.swift`（一行的位置和高按样式、字多就宽、太长就折（行数同 `SubtitleLineWrap`）、没有空格的中文在词和词之间折、框在边距以内、带空格的折、max_width 小了折得早、底框的内边距、拖框的布局、
    竖屏、文字里的换行；叠在一起 / 分开摆 / 藏起来；撞上 / 不撞 / 不在这段时间里 / 擦过不算 / 结果里的字段 / 旧字幕带也算）。
52. **参数名按说明核对，说明上没有的名字整个调用不做（2026-10-27，[案例](../bugfixes/2026-10-27-unknown-tool-arguments-silently-ignored.md)）**：
    `AIToolRouter.handle` 认出工具之后、建调用排队之前问 `MCPArgumentCheck.problem`：第一层、里层写了字段的对象、数组里的对象，有一个名字说明上没有，
    就整个不做，回一句「没有这个参数、什么都没做、这里收这些」；大小写 / 下划线写得不一样时猜一个，给了 `end` 而工具收 `duration` 时说怎么换；
    句末指到说明书（`Fields: skycut_guide topic=<工具名>.`，2026-11-10）。路由 catch `AIToolError` 那一处给所有工具报错统一加
    「Guide: skycut_guide topic=<工具名>」（结构化的报错多一个 `guide` 字段），约 430 处抛出的地方一个都不改。
    以前不认识的名字直接丢掉：真 Codex 冒烟里它给 `set_text` 传 `end`，时长悄悄用了默认的 3 秒。
    - 值是 null 的不算；`project` 哪个工具都能带（不收它的工具带了也不碍事，子代理被要求每次都带）；里层没写字段的对象（`generate_media` 的 `options`）照收。
    - **实现里认、说明上没写的别名要登记进 `MCPArgumentCheck.aliases`**（现在只有 `set_shape` 的 `length`），不然会被挡掉；能写进说明更好。
      新加的参数只要写进说明就自动认（`ArgumentCheckChecks` 拿每个工具说明上的全部名字验一遍）。
    - **A parameter a tool stops reading leaves its schema but goes into `MCPArgumentCheck.retired`** (accepted, ignored, not
      exported to the tool vocabulary), so a client holding the older tool list is not refused: since 2026-12-05 only
      `set_motion`'s `confirm_token` (AI-written pages stopped asking; `GuidePilotChecks` pins it to set_motion alone).
    - **会回 `needs_confirmation` 的工具说明里要有 `confirm_token`**：问的那一处（`AIWorkspace.confirmReading`、`SkyStudioJobGate`……）从参数里读令牌，
      说明上没有它，点过头再调就被这里挡掉、永远做不成（`add_voiceover` 撞过，[案例](../bugfixes/2026-11-10-voiceover-confirm-token-refused.md)）。
      `ArgumentCheckChecks` 钉着：名片写着 `needs_confirmation` 的工具，带着 `confirm_token` 再调都过核对。
    守卫：`checks/MCP/ArgumentCheckChecks.swift`（冒烟里那次原样的调用、null、project、猜名字、别名、两层里层、自由对象、每个工具说明上的全部名字），
    `checks/MCP/router-wiring.sh`（核对在建 Call 之前）。
53. **AI editing on every plan (2026-12-11; before it, 2026-10-28, the licence gate refused every tool but get_status and the guide
    without SkyCut Pro or a trial; [plan](../plans/2026-10-27-paid-plans-and-sky-studio-key.md) items 39–45, rules in
    [Sky Studio account](sky-studio-account.md) "AI editing on every plan")**: no tool is ever refused for the plan, the key or the
    licence (no key, not checked, expired, the Mac limit, free, a trial, Pro). `AIToolRouter.handle` asks nothing about the plan;
    neither does the helper. **No AI call waits for the Sky Studio account** (PR #603 review round 3; the user approved deleting the
    waits of rounds 1–2 rather than guarding them): right after the argument check, one synchronous check from memory
    (`AIAccountStep.check`, rules in [Sky Studio account](sky-studio-account.md) "The account check") answers a call that needs the
    key, `/me` or Sky Studio while the account is being checked (the launch's first look, an ask, Allow or a key change in flight, an
    answer that ran out being asked again in the background) — before any line, claim, round, window or quote — with
    `{"code": "account_checking", "retry_after": 2, "error": "…", "changed": false}` (seconds; a plain `isError` tool result, no new
    schema field). It did nothing, so the AI calls again with the same arguments: a new call, judged then by its project and Stop as
    any other (no `retry_token`). A failed check (a key, no answer in force, the last ask failed, or an answer already run out when
    it arrived) answers its real reason, as `skycut_plan.next_step` says it, and asks nothing again within the 5-minute backoff; a paid tool without a key (upscale_clip, change_voice, generate_media, a voice from the user's
    library) its own missing-key error. Without a key nothing reaches the network. The checked calls: generate_media, upscale_clip,
    change_voice, craft_cards, list_voices / manage_voices, list_characters / get_character / manage_characters, save_recipe,
    set_settings when it really changes the permission mode (the current mode sent again takes no check), add_voiceover with a Sky
    Studio voice or a recovery. Edits, reads, the guide (item 57),
    a voice download and a Kokoro voice by name never touch the account. Three decide by their real branch, still without waiting:
    **export_video** takes its real snapshot when its project's line reaches it, before it claims anything (a sound-only export goes
    on; a video while the account is being checked answers account_checking there) and decides its watermark when the encode
    really starts, from one licence result taken then and used for the whole job (`SkyStudioAccount.licenceMoment`; export_video
    and quick_review alike; an account being checked at that moment fails the job with the same `code` / `retry_after`, frees the
    reserved name and writes no file); **recipes** lists from this Mac while
    the account is being checked and answers account_checking when asked to read a Sky Studio style; **get_job** checks the account
    only when it finds a Character receipt. **get_status** / **get_settings** answer from memory: their plan JSON says only
    `checking: true` (and `retry_after`) while the account is being checked, `api_key_configured` is null then, `models: true` flags
    the model list the same way; every other field is answered as usual. `skycut_plan` has no `ai_tools`; its `next_step` appears only
    when the user must fix something, and on a plain free plan or a trial how to get Pro is in `pro`, to mention when the user asks.
    The watermark is kept for its job: `export_video` says it when it starts (a queued one says it is decided when it starts),
    `get_job` says what the file got, with the action that fits a refused key, an old SkyCut or no answer (as
    `skycut_plan.next_step`); the AI's quick_review exports keep it too (plan item 41). Sky Studio's styles and craft cards still
    need SkyCut Pro and say so.
    守卫：`checks/sky-studio-wiring/ai-for-everyone.sh` (no gate; the one synchronous check after the argument check, export_video's
    snapshot before the claim and its encode-start decision, no `await` on the account on the router's path, the deleted waits stay
    deleted, the class; where the licence is read; wording), `checks/ExportProfile/PlanChecks.swift` and its `Plan*Checks` (real
    router: every licence, what answers while the account is being checked, no key, the exports' snapshot and encode-start decision
    with pixels, the other states, Stop and a replaced project as on main), `checks/SkyStudio/GateChecks.swift` (`skycut_plan` and the
    AI's sentences under every licence).

54. **批量编辑片段、文字和形状（2026-11-01）**：保留 `edit_clip` / `set_text` / `set_shape`，增加
    `edit_clips {clips: […]}` / `set_texts {texts: […]}` / `set_shapes {shapes: […]}`。每批 1–100 项，只作用在一个工程，
    `project` 放在批次外层，条目里不收。条目字段、默认值与单项完全相同；文字 / 形状省略 id 为新增，给 id 为修改。
    - **先全部校验，再一次提交**：每项按输入顺序在候选时间线上算，后项看到前项的结果；重复 id 会继续修改同一个对象，
      不是覆盖整份字段。片段的重叠也逐项检查，要先把挡路的挪开。任何一项类型、参数、id、素材窗口或重叠失败，整批不改工程，
      不登记撤销、不请求重建；错误用 `clips[1]` 这类从零起的下标指出失败项。所有新增叠层的默认 start 都取调用开始时同一份播放头。
    - **规则只有一份**：单项和批量片段共用 `AIClipTools.plan`（异步素材探测 / 画面识别）与 `AIClipEditPlan.applying`
      （再交 `AIClipEdit`）；单项和批量叠层共用 `AIOverlayEdits`，最终都走 `AITextChange` / `AIShapeChange` 与模型的 update 方法。
      `AIClipBatch` / `AITextBatch` / `AIShapeBatch` 只累积副本和结果身份；不能在循环里调用会提交的单项工具。
    - **提交只一处**：`AIBatchEdit.commit` 在同步段里核对当前时间线仍等于准备前的快照，再用工程自己的撤销管理器开一次
      `AIUndoGrouping.step`；`AIBatchEditTools` 只调一次 `project.perform`。磁吸、联动、轨道补色照现有 perform 的收尾，整批做一次。
      片段最多请求一次预览重建（纯音量仍允许现有音频快路径）；文字和形状沿用 `rebuildsPreview: false`，只刷新叠层。
      整批没有变化就不提交、不占撤销栈。成功后只 reveal 一次，选中整批、定位到最早一项；后台仍不选中、不挪播放头。
    - **异步准备不覆盖用户修改**：片段批量准备期间换了工程代号、时间线或联动开关，提交前整批拒绝，叫 AI get_timeline 后重试。
      准备阶段的抽帧 / 素材缓存不属于时间线修改；失败时不会把已经算好的前半批落下去。
    - **清单和结果**：批量条目的发现 schema 只列身份字段，允许其余字段；完整参数说明引用对应单项工具，不复制三套，
      受全清单的上限守着（当时 110,000；2026-11-10 起 100,000，第一节）。`MCPArgumentCheck` 核对批量调用时用 `MCPBatchTools.validationSchema` 展开单项完整 schema
      （去掉条目里的 project、保留形状 length 别名），未知和嵌套字段照样整批拦；实际类型 / 范围继续由原编辑规则核对。
      结果按输入顺序回各项最终状态、`count`，保留单项的排版警告 / 取景发现 / 关键帧提示；
      `linkage` / `magnet` 汇总在批次层，空改动带 `unchanged: true`。
    - **守卫**：`checks/MCP/BatchEditChecks.swift` 验后项失败不落半份、结构和嵌套字段、上限、顺序和默认落点、重复 id、
      单项的夹紧 / 链接伙伴 / ripple、过期快照、一次提交与真实 UndoManager 的一步撤销 / 重做、连续两批分开、无变化不登记、
      小程序原样转发三个工具；`checks/MCP/batch-edit-wiring.sh` 钉住路由、工程策略、单项复用、唯一提交点和预览参数。
      都接进 `scripts/check-mcp.sh`（扫描也进 `--scans-only`）。
      2026-11-01：完整 MCP 自检 2,842 项通过，其中批量组 124 项；隔离生产源文件副本撤掉旧快照检查 → 4 项红，
      撤掉撤销分组 → 2 项红，原始生产文件保持不变。另用 App 实际链接清单编译临时验证程序，直接调用真实
      `VideoEditProject` 与三个生产批量入口：片段的 `rebuildGeneration` 只增 1，文字 / 形状不增；一次撤销 / 重做整批、
      后项失败后的状态 / 撤销栈 / 选择 / 播放头不变、准备后用户修改不被覆盖，均通过。此证据不代替下方真窗口的视觉回归。

55. **换旁白同步画面（2026-11-01）**：`sync_voiceover` 接收连续旧段落范围、新音频 id 和关联画面 / 文字 / 形状 / 字幕，实测新音频排段；字幕复用本机转写与字符对齐，原稿及繁简体不改。先全验，再用现有 `AIBatchEditTools.commit` 一步采用已算好的时间线，不重跑磁吸 / linkage。支持已有变速、裁切和末帧定格，超限及最终同轨冲突整批拒绝。返回 `job_id`，本地失败保留音频重试，无付费生成。参数、边界与回归见 [按旁白段落同步时间线](voiceover-timeline-sync.md)。

56. **Sky Studio 角色 A/B（2026-11-07）**：`list_characters` / `get_character` 免费、只读、不碰工程，分页只回每条 ≤1 KiB 的角色选择摘要（available_roles、无资产地址），完整视图地址留给详情；不隐藏于无 Key 的会话清单。`generate_media` 收服务器角色 id、可选视图和报价 revision；服务器选择最终视图和视频模式，不把角色当本机路径或下载重传。报价不上传、不预留，确认和提交绑定 revision / 视图 / 模式 / 精确价格；换图重新报价，换 Key / 账户清缓存和待确认。`get_job` 独立报告实际用图与账单。完整合同、官方短片真实引用规则和回归见 [Sky Studio 的任务](sky-studio-jobs.md)第十三节。
    `list_characters capabilities=true` 读取原生角色模型 / 档位 / 价格；唯一写工具 `manage_characters` 的六个 action 是 create / import / update / replace_view / headshot / delete。创建 / 头像先报价、走同一个付费确认和硬预算；免费导入 / 编辑 / 换图不增加确认，删除在请求批准模式下由现有 `AIFileTools` 发码，全部权限直接通知。原生创建 / 头像 / 导入和换图用稳定 key、私有持久回执和跨重启 job_id；get_job 原单恢复不上传、不报价、不再次付费。原生任务不可服务器取消，源图 / 角色整理 / billing 三份状态分开；源图成功但整理失败只查原单。免费导入的显式同 key POST 恢复、换图丢答只现读，以及无 job_id 的付费丢答待核查，详见上述任务合同。角色 id 不自动成为四个时间线片段；库写入不进入工程撤销。
    **任务结果（2026-11-07）**：get_job 的 done / failed / cancelled 不再报告进行中 phase 或其排队 / 传输字段，不受远端旧 provider_meta 影响；正常完成不写成恢复。没有提示词的图片操作按源图短名加 angle / x2 起名，显式 name 优先；图片宽高从落盘字节补齐。完整约束与[真积分验收后修复](../bugfixes/2026-11-07-ai-tool-results-after-character-smoke.md)见任务合同。
    工具清单总上限由用户 **2026-11-07 定为 110,000 字符**（原 100,000，角色 A/B 三工具）；每工具 2,048、前 512 字自成一体和英文规则保持。
    （后来：2026-11-10 说明书迁移完收回 100,000，每工具的 2,048 换成名片 ≤ 450 等几条，第一节第 5、6 条。）

57. **说明书 `skycut_guide`（2026-11-10，[MCP 按需说明方案](../plans/2026-11-09-mcp-guide.md) PR 1；合同见 [MCP 说明书](mcp-guide.md)）**：
    只读、免费、马上回、不碰工程；不带 topic 回目录，`topic=<工具名>` 回那个工具的说明书，长的分节、按 `section` 取。由 App 答（`AIGuideTools`，
    Policy 和 recipes 同一行：不排队、不摆窗口、不算这一轮），内容在 `SrtFlowMCPKit`（`MCPGuide` / `MCPGuideTopics` / `MCPGuideFields`）；
    never waits for the licence or the keychain (item 53: no tool is refused for the plan since 2026-12-11)；清单里排第一个、只有它带 `_meta` 的
    `anthropic/alwaysLoad`。没迁移的工具，主题的概要就是它现在的说明原文；`fields` 从参数定义现算且一样事实都不漏（可选值、类型并集、anyOf、条数、长度），
    太长时按整个参数自动切成 `fields`、`fields_2`……。迁移过的工具（2026-11-10 起试点 5 个和 add_voiceover，同一天两批把其余的都迁了）名片写短，概要以迁移前的说明原文开头、后面是手写的用法和坑（add_voiceover 例外：行为同时改了，
    概要按新行为写，[MCP 说明书](mcp-guide.md)第 14 条）；
    剩下的分两批搬，2026-11-10 都搬完了（PR 4、5，#359、#360；只有 `skycut_guide` 自己不迁移），过程见 [实施报告](../reports/2026-11-10-mcp-guide-progress.md)。
58. **声音库：`list_voices`、`manage_voices`（2026-11-10 声音 PR 6，[SkyCut 声音方案](../plans/2026-11-09-voice-features.md) 4.5、4.6；合同见 [声音库](voice-library.md)）**：
    读和写分开（同角色 A/B 的先例）。`list_voices` 只读免费：预设按语言（`listed` 的、按打分高到低、默认的标出来、按这种语言报性别和说明，
    没有自己名单的语言照英文那份）+ 我的声音（`GET /voices`，没有任何服务商 id）；声音库用不了时照回预设、`mine` 说暂时用不了。
    `manage_voices` 写用户的声音库（服务器上的事，不登记时间线撤销）：`create` / `add_reference` 要 `file` 和 `name` / `voice`；`language` 可选
    （2026-11-11，[案例](../bugfixes/2026-11-11-manage-voices-language-required.md)）：给了就照给的、不识别、不盖掉；没给就在做好的参考录音上识别，
    和新建声音对话框同一份（`VoiceSampleLanguage` → `SpokenLanguageProbe`），识别成了什么写进问句和结果（`language`、`language_detected`）；
    识别不出来不猜，一样都不问、不传，报 `reason: language_undetected`、叫 AI 带上 `language` 再调（不叫它去点界面）；加一种语言时识别出来的
    那种这个声音已经有，和 AI 给的那种一样在问之前就说。本机做参考录音（[声音库](voice-library.md)第一节的规格）、问授权（问句带 `/models` 的
    `voice_consent.per_recording` 原文和版本，
    令牌绑文件身份、那段参考录音的内容哈希、用的那一段、语言、名字 / 声音、版本、账户）、点过头才传 `voice_reference`、建声音带 `consent: true` + 版本；
    `design` 先报价、问一次性费用、点过头记账起 `voice_design` 任务（`get_job` 报新声音和 1 小时的 `sample_url`，账按实收）；`rename` 直接改；`delete`
    请求批准模式问一句、全部权限直接删，存储一时不可用（503 + `reason: storage_unavailable`）再发一次。授权、一次性费用、删除都只经 `SkyStudioJobGate`
    （第 6 条），全部权限下有有效的长期授权就不问（声音 PR 7）。错误码换成能照做的话（`SkyStudioVoiceLibraryErrors`）。
    **收费单只下一次**（2026-11-11 审查之后，[声音库](voice-library.md)第十节）：这个声音这种语言的 MiniMax 版还在建时再调 `add_voiceover`
    （或 `resume` 答那笔费用），回在建那一单的任务号和 `already_building: true`，不再问、不再记账；设计 / 建没做成，`get_job` 带 `failure`、`code`，
    改了价的带 `credits_now` / `credits_approved` 和下一步（重新调一次、按新价再问，旧令牌作废）；授权那句升了版本，`manage_voices` 用新文案
    再问一次（`consent_statement_updated: true`）。
    名片 + 说明书主题（`MCPGuideVoiceLibraryTopics`，新工具没有迁移前的原文）；全清单 2026-11-10 是 106,921 / 110,000。
59. **AI 在干活时别让 App Nap 把 SkyCut 降速（2026-11-10，[案例](../bugfixes/2026-11-10-ai-work-throttled-by-app-nap.md)）**：SkyCut 不在前台、
    窗口藏起来或被挡住时（用户在别的 App 里干活、AI 用后台模式剪），macOS 的 App Nap 把它降到最低的调度优先级（`ps` 里是 4），机器一忙，本机转写、
    本机读稿、等 Sky Studio 这些 AI 的活就慢到超时。规矩：AI 的一次工具调用（`AIToolRouter.handle`：从收到到回答，含排队）和 AI 起的每个长任务
    （`AIJobs`：从 `start` 到 `finish`）各领一份 `AIKeepAwake.Lease`，还有没还的就持有**一个** `ProcessInfo.beginActivity`
    （`.userInitiatedAllowingIdleSystemSleep`：不降速、不合并计时器，但不拦系统空闲睡眠 —— Mac 什么时候睡是用户的事），最后一份还掉就 `endActivity`。
    **领和还成对**：路由领了下一行就 `defer` 还；任务只在 `start` 领、只在第一次 `finish` 还 —— 新写的长任务必须走 `AIJobs.start` / `finish`，
    结局不写就一直不还（断言永远不放，整台 Mac 的耗电）。`beginActivity` / `endActivity` 只在 `AIKeepAwake` 和录屏（录屏另有一份，还要拦系统睡眠、
    要低延迟）。用户在界面上起的活（面板导出、生成字幕）这一刀没有管。
60. **变声：`change_voice`（2026-11-11 声音 PR 9，[SkyCut 声音方案](../plans/2026-11-09-voice-features.md) 4.8、4.9；合同见 [声音库](voice-library.md)第十一节）**：
    把一段（视频段或音频段，有声音、没静音）的人声换成另一个声音。改时间线、是长任务、花积分，和 `upscale_clip` 同一类，单独一个工具（不能并进
    `add_voiceover`：输入是一段现成的声音；也不能并进 `generate_media`：那个不改工程）。参数 `clip_id`（方案写 `clip`，照全清单的习惯）、`voice`
    （声音库的 `voice_…`，或预设 `gemini:<名字>` / 不带前缀的预设名）、可选的 `language`（这段说什么语言，ISO 639-1）、`project`。
    一次调用里、**收费之前**：核对这一段（超过 `/models` 的 `max_source_seconds` 拒、叫它先 `split_clip`；静音 / 没声音 / 几乎没声音拒；同一段正在变拒）→
    认目标声音（声音库的问 Sky Studio 一次）→ 截这一段的声音（单声道 WAV，`MediaReadQueue.analysis`）→ 定语言（给了就用，否则本机检测、最多等 20 秒）→
    `/quote` → **只判每日硬预算**（不是一次性费用：两种权限模式都不问，不发确认码、不收 `confirm_token`；超了回 `daily_budget_exceeded`）→ 起任务、回任务号
    （种类 `voice_change`）。任务（`VoiceChangeJob`）：传 `voice_convert_source` → 一次 `voice_convert`（`max_credits` 是报价；只经 `SkyStudioJobRun`，
    结果不明不重交）→ 下两个文件到原素材旁边 → **落地是异步落账、自己包一层 `AIUndoGrouping.step`**：原段静音、两条新音频轨、三段链接，一步撤销。
    这一段没了 / 被动得盖不住了 / 工程换了：只留文件、`landed: false`，不落到别的工程。和片段右键的面板同一条路（[声音库](voice-library.md)第十一节第 1 条）。
    路由：排队、摆剪辑页、算这一轮的改动（同 `upscale_clip`）；碰工程、收 `project`、属于 `skystudio`。名片 + 说明书主题
    （`MCPGuideVoiceChangeTopic`，新工具没有迁移前的原文；价和上限都不写数）；全清单 2026-11-11（说明书 PR 6 把参数说明收短、上限收到 100,000 之后）是 98,443 / 100,000。
    **Direct change (2026-11-21, [voice library](voice-library.md) section 11 item 12)**: optional `skip_separation` (boolean, default false) for a clip
    that is already a clean voice (AI or TTS speech, an isolated dialogue track, no music or noise). The quote and the job both carry
    `params.skip_separation`; only the conversion is charged, nothing can fail at the separation, and the voice lands alone on one new track (one undo
    step; get_job has `skip_separation` and no `background_clip_id` / `background_file`). A direct quote Sky Studio does not confirm
    (`voice_plan.skip_separation`) is refused before anything is reserved. A default job ending `separation_failed` fails with nothing landed and
    only the separation charged; get_job carries `code` and a `next_step` to call again with `skip_separation=true` only for a clean voice. The card
    gained one clause, the schema one parameter, the topic the `direct_change` section; no limit was raised.
61. **声音怎么过一刀：`set_transition` 的 `sound`（2026-11-16，生产反馈 MCP-32；合同全在 [声音怎么过一刀](cut-sound.md)）**：
    以前 J / L 切、叠着换只能 `add_clips sound=separate` + `edit_clip alone` 一段一段对帧，24 个接点就是 24 次手工。现在选一刀（`after_clip_id`，V1 或上层轨；
    或 `all=true`）、一种过法（crossfade / lead / lag / bed / on_beat / gain / cut）、给帧数，一次调用 = 一步撤销，画面一帧不动；
    要挪的那一边的声音先照分离音频那一份分出去，另一头照它此刻实际响的样子；余料不够、会伸过隔壁镜头就整个不做、回最多几帧。
    **没开新工具**：全清单离上限只剩约 1.5k 字，而 sound 和画面转场都是「怎么过一刀」（同 MCP-32 的建议）；名片多一句、四个参数，长话在说明书
    set_transition 主题的三节。和 `type` 不在同一次调用里。路由先 await 量电平 / 找拍子（`AICutSoundTool.plan`），再把同步的提交包进 `AIUndoGrouping.step`
    （同 cut_to_beat）。全清单 2026-11-16 是 99,063 / 100,000。
    守卫：`checks/MCP/CutSoundChecks.swift` / `CutSoundLevelChecks.swift`、`checks/MCP/router-wiring.sh`（提交包在 step 里）；分出去的声音跟着画面走见
    [联动](timeline-linkage.md)规矩 13。

62. **放素材、改入点出点时提醒夹帧（2026-11-16，MCP-36；合同见 [夹帧提醒与成片逐帧扫](stray-frames.md)）**：add_clips 落地之后、edit_clip / edit_clips
    给了 `source_in` / `source_out` / `file` 时，看每段用到的源范围跨没跨过素材自己的刀（`AISourceCuts`），跨了就在结果里加 `source_cuts`
    （刀在素材第几帧、刀前刀后各露几帧、建议的入点或出点）。**只提醒、不改**（用户定）。不加工具、不加参数：结果里多一个字段，说明书的
    add_clips / edit_clip 主题写着它。接线在共用文件里只有一行（add_clips）和 `AIClipTools` 的两行，逻辑都在 `AISourceCutCheck`。
    扫素材不让调用干等：短素材当场扫、一次调用最多等 10 秒，长的放的时候不扫（列进 `source_cuts_unchecked`），交片前 inspect_video 再查一遍。

63. **动效预设：`set_text` 的 `motion_preset`（2026-11-16，研究清单 MCP-45，[动效预设](motion-presets.md)）**：一次调用放一套现成的动效
    （`frame_reveal` 框住再放开、`focus_pull` 对焦出字、`title_counter` 标题 + 滚动的数字）= 一组普通的字和形状，一步撤销；`hit_at` 是落在哪一下、
    `small_text` / `small_text_below` 是标题上下那行小字，`text`、`number`、位置、字体、颜色用 set_text 原来的参数。带某一块的 `text_id`：
    `motion_preset` 换一套（字不变、标题 id 不变），只给 `hit_at` 整套挪；标题挪了、改了字，同一套的别的几块跟上。规则只在 `MotionPresetGroups`
    （和界面上加字的「动效预设」、检查器「预设」同一份，`AIMotionPresetEdit` 只读参数、报结果）；结果带 `motion_preset`（哪一套、落点、尾、每一块的 id），
    `get_timeline` 的字和形状带 `motion_preset`。不另开工具（第一节第 5 条）。Catalog kept flat (2026-11-17): the four parameters carry
    one-line descriptions, and wording the guide already had moved out of set_text's card and of some set_text / set_shape parameter
    descriptions, so the whole catalog went from about 99,063 to 99,051 / 100,000 and set_text's schema is 4,040 / 4,500 bytes;
    怎么用写在说明书 `topic=set_text` 的 `motion_presets` 一节。`set_texts` 每一项也可以是一套。

64. **Web motion inside a project** (2026-11-17, MCP-74): `set_motion` places a stored web template or an AI-written page on an
    upper video track. Native presets remain `set_text motion_preset`. Which tool for which words (user, 2026-12-05,
    [motion presets](motion-presets.md) section 7): signature moments (an opening, a title card, a key emphasis, motion graphics)
    get the AI's own page first; ordinary text uses `set_text` with an animation the AI designs; presets and official templates
    are the fallback (an exact fit, speed, or the user names them). `get_timeline.motion_library` exposes native presets, official
    web designs, then project pages (a list order, not a preference). A project web template identifies the stored
    page by its clip's full UUID; another placement keeps an independent parameter set. A new tool is needed because the result is
    a movie clip, not a native text id, and page parameters would exceed set_text's 4,500-byte schema limit.

    - `page` supplies the AI's own full HTML; `template` reuses a web entry. `parameters` merges top-level keys with stored values;
      `fields` describes the editable text / font / colour / number controls, and `fonts` records the page's installed fonts.
      `clip_id` updates the same web-motion clip. `at` is the start, while `hit_at` places the page-relative `hit` at a timeline second;
      they are exclusive. `duration` covers the full page. Only upper video tracks are allowed; overlapping additions lift to a free track.
    - `format` (2026-12-13, MCP-101): the AI may pick `hevc` (an opaque page, a quarter of the size) or `prores4444` (an opaque page that will
      be enlarged a lot, keyed or graded hard); left out, SkyCut decides from the frames. A see-through page is ProRes 4444 whatever was
      asked, and the answer says so (`format`, `movie_mb`, `format_note`). The guide's `format` section says when to pick which; the
      contract is in [web-motion renderer](web-motion-renderer.md) section 8.
    - Official ids are `official:box_to_earth`, `official:word_collision` and `official:ice_crack_light`. They use the same tool,
      locked helper, upper-track placement and project-owned source as custom pages, with independent parameters for each placement.
      Text, installed font, colour, duration and local hit remain editable; the collision adds a second word and does not shake the
      whole picture. The guide's `official_templates` section describes them;
      neither the tool schema nor the catalog grows for these presets.
    - Rendering uses the existing isolated helper and its unchanged locks, page clock, memory/time limits and six page checks
      ([renderer contract](web-motion-renderer.md)). No page asks, in either permission mode (item 6, since 2026-12-05);
      `confirm_token` left the schema, and an older client still passing it is not refused.
    - Work runs through `AIJobs` and may answer with `job_id` before completion. The accepted result carries the clip, `render_seconds`,
      `checks` and suggested `look_times`. Page errors are returned verbatim with all check states; failed rendering keeps the old clip
      and cache. The successful commit uses `AIUndoGrouping.step` and one `perform`; an obsolete document or timeline is refused.
    - Page and parameters belong to the project; the movie is a fingerprinted cache next to it under `SkyCut/Motion/`, excluded from
      ordinary missing-media repair. Moving a project carries its rendered movie without redrawing on a different OS. A parameter
      change renders locally and updates provenance; system or font differences are reported. A missing movie can be regenerated
      from the stored page. The cache and project-file contract are in [project files](video-edit-project-file.md).
    - Motions cleaned up on purpose (2026-12-13, MCP-101; [web-motion renderer](web-motion-renderer.md) section 17): `manage_files
      action=clean_motion`, only when the person asks to free space, deletes a project's rendered movies, the one thing an AI may delete for
      good (they can be made again). It is that tool's only project call: it takes `project`, waits in its line and is refused for another session's
      project; `include_other_projects` is refused while another session works on one of them. Ask mode asks with the dialog's facts
      (`AIFileTools.confirmMotionCleanup`) and the yes holds for this project as it is open, this folder, this choice with the films it named and exactly these movies; full
      access does it and reports. `get_timeline` and `look` then report `motions_without_picture`, `export_video` and `inspect_video` refuse, and
      `set_motion restore=true`, alone, renders them all again as one job without an undo step (`cancel_job` keeps what is done).
    - The new tool uses a short card and a written guide from its first version. Its schema stays below 4,500 bytes and the whole
      catalog stays below 100,000 UTF-16 units. Existing utility cards were shortened; their full previous descriptions remain verbatim
      in the corresponding written-topic overviews. No catalog budget or exception list was raised.
65. **Ducking under speech: `set_track` `duck_others_db`** (2026-11-18, MCP-29; contract in [volume curve](audio-volume-curve.md)
    section 5): on the track that speaks, one call dips every other track (or only `duck_tracks`) under each of its lines, drawn
    into the clips' volume curves; one undo step (plan awaits the lines; apply opens `AIUndoGrouping.step` only when a curve
    changes, so a call that finds every dip in place leaves no empty step). Lines come
    from a cached transcript or, for a narration file, its pauses; a camera's sound needs a transcript first. Calling again sets
    the dip anew (measured, never stacked); 0 takes it out. A parameter on `set_track`, not a new tool: the catalog had under
    1 KB left, so the card gained one sentence and a guide pointer, and the rules are in the guide's `ducking` section.
66. **A clip's voice band: `edit_clip` `voice_band_db`** (2026-11-18, MCP-30 first slice; contract in [sound scenes](sound-scenes.md)
    section 5): lowers only 300 Hz–3 kHz of the clip's own sound, −30…0 dB (0 = off), keeping its lows and highs — for a shot
    whose own rumble covers a voice line while its low hits must keep their weight. One parameter on `edit_clip` / `edit_clips`
    (requested / applied; out of range refused with a suggestion), shown in get_timeline; the engine runs it in the render
    block, so preview, export and `listen mix=true` agree (`listen clip_id` and the waveform show the clip before it).
67. **A clip's saved sound role: `edit_clip` `sound_role`** (2026-11-19, MCP-40; contract in [finished-video inspection](finished-video-inspection.md),
    "Saved sound roles"): voice, music, effects, ambience or object saved on the clip (`EditClip.soundRole`, project format v39) for
    inspect_video's sound checks, so a role SkyCut can't infer is said once instead of in `sounds` on every call (`sounds` still wins
    for that call); `auto` clears it. One parameter on `edit_clip` / `edit_clips` (vocabulary `MCPVocabulary.soundRoles` =
    `ClipSoundRole` + auto, reconciled in `SoundRoleToolChecks`), one undo step, shown in get_timeline and the reply; it changes no
    sound and never rebuilds the preview. It waited for the tool catalog's room (#511).
68. **A refusal says which system stopped it, the numbers and what the user can do** (2026-11-24, MSG1,
    [case](../bugfixes/2026-11-24-daily-limit-refusal-unclear.md)). A result that refuses, blocks or limits a request names the system
    (a SkyCut setting, the Sky Studio account, the plan, a provider), gives the numbers it has (limit, used, left, needed, reset) and
    says what the user can do: who, where (the path in the app's own words, or the URL Sky Studio sent) and what the AI may do for
    them, with the exact call when there is one (SkyCut still asks where it asks). The user's own line says the same in the app's
    language. The AI fills a gap with the most common meaning: told "only 12 credits left today", a user read SkyCut's daily limit as
    the Sky Studio balance. Models: the daily limit (`SkyCutDailyLimit`, `blocked_by: skycut_daily_credit_limit`, its `options`) and
    Sky Studio's balance (`SkyStudioBalanceRefusal`, `blocked_by: sky_studio_balance`, in every paid job), both in
    [Sky Studio jobs](sky-studio-jobs.md) section 11; the plan's refusals (`SkyCutGates`) already followed it. Keep it short.
69. **get_status reports SkyCut's own updates: `app_update`** (2026-11-27, MCP-85; the updater: [App updates](app-updates.md)
    "Who reads the state"). One object, read on the main actor from `AppUpdater`'s current state (`AppUpdater.statusReport` →
    `AppUpdateStatusReport`, pure, every state in `scripts/check-app-update.sh`); it never starts a check, a download or an
    install, and no tool lets the AI install, restart or quit SkyCut. It says what the pill and Settings say. Fields:
    `state` (stable names, below); `version` (the release on offer, or just installed); `percent` (downloading, when known);
    `from` (just_updated); `reason` (available, off); `last_checked` (up_to_date: when a check last found nothing newer, ISO
    8601 UTC); `automatic` (the Settings switch, only for a copy that installs); `restart_pending` (ready: the user chose
    Restart and Update, SkyCut waits for running work); `notes` (ready, available, just_updated: the release's lines in the
    App's language, falling back to English); `hint` (ready and available only: the user's own steps, quoting the App's
    buttons in its language, the same strings as the UI).
    - States: `up_to_date`, `not_checked` (no check yet this launch and none known), `checking`, `check_failed`,
      `downloading`, `ready` (verified; installs at quit or with Restart and Update), `available`, `just_updated` (this whole
      first launch after an update), `off` (a copy that never updates). A release in play wins over just_updated, which wins
      over checking, which wins over the last check's result.
    - Reasons: available in a copy that installs: `automatic_off`, `download_failed` (an asked download that didn't finish;
      or an automatic one: nothing is shown and SkyCut tries again at its next check), `held_back` (the DMG came down whole
      and failed its check: the retry record keeps automatic checks off it for a day, for good after three; the hint says
      which); a newer release SkyCut found this launch stays `available` after such a failure, until a check finds nothing
      newer (`AppUpdateState.lastFound`, reporting only); in a copy that only tells
      (`AppUpdateEligibility.CannotUpdate`): `installer_disk`, `translocated`, `protected_folder` (these three add that a copy
      in the Applications folder updates itself), `folder_not_writable`, `bundle_not_writable`, `volume_cannot_swap`,
      `staging_on_other_volume`; off: `other_build` (SkyCut Beta, test bundles), `development_build` (source, local or dev
      builds), `updates_folder`, `scripted_run`.
    - The guide's get_status topic (`updates` section): mention it only when the user asks about versions or updates, or
      when a newer version may fix what they hit, once; never nag (the user's quiet rule); pass on the hint, never act.
70. **Bring one project's window to the front: `set_view focus=true`; get_status's `editing_target` and `frontmost`**
    (2026-12-11, user: an AI client asked to switch and check in one call; the full rule, the activation research and the
    manual items are in [open projects](open-projects.md) "Focus"). A parameter of set_view, not a new tool (section 1
    item 5: no two look-alike tools, and set_view already places windows; open_project needs a path, set_view works by id,
    also for unsaved and background projects). `mode=visible project=<id> focus=true` is the one AI call that takes the front and the
    keyboard, the exception to item 4's "never activates" and to the plan's board 3; the card and the guide say to use it
    only when the user asks to switch to or look at a project, never to check the AI's own work (look, get_timeline).
    It needs `mode=visible` and `project`; the router judges set_view's arguments before it resolves the project and
    resolves a focus request without claiming it or stamping the answer, so a refused or a granted focus never moves where
    calls without `project` go (Codex CXFOCUS1 finding 1); another session's project is refused before anything moves.
    A screen recording is asked about before every move and in the wait. The answer is checked, not assumed: `focused`, `frontmost_project_id`,
    `window_title`, else a stable `reason` with one plain `message` (`screen_recording`: nothing moves while recording;
    `another_app_in_front` with `frontmost_app`; `still_hidden`, `still_minimized`, `other_space`,
    `other_window_has_keyboard` naming a sheet or panel that holds the keyboard, `no_window`; focused only when the
    project's own window itself is key, the main window found by its own identity). Since macOS 14 SkyCut's own request for the front is usually declined while
    the user types in the AI app, so on `another_app_in_front` the helper, which macOS counts as that app's own tool, hands
    the front over with `open -b` and sends the same call once more (`MCPFocusHandoff`, `ActivationHandoff`). get_status
    adds `editing_target` (where a call without `project` goes, decided as the router decides it) and `frontmost` (the
    app in front, `skycut_active`, SkyCut's front project window). No other tool activates SkyCut; the macOS translation
    download dialog (item 4's other exception, `AITranslationReadiness`) is the only other place that does.
71. **The edit receipt's fixes: `edit_clips apply_fixes=<revision>`** (2026-12-18, edit receipt PR 2; the contracts:
    [the edit receipt](edit-receipt.md) contracts 15–17). A parameter of edit_clips, not a new tool (the catalog had 605 units
    left; with `apply_fixes` and `confirm_token` it is at 99,672 of 100,000). It goes alone, without `clips`, and applies the
    ready fixes of the project's latest `get_timeline changes=true` read (its `fixes.revision`), only while the project still
    equals that read. By permission mode (the user, 2026-12-17: 「这里是全部权限就不问了，因为用户这么选择，就是相信我们，想省力」):
    full access applies at once and says what it fixed; request approval answers `needs_confirmation` with the list and a
    `confirm_token` bound to the project, the revision and the ready ids (`EditFixApproval`, the fifth file allowed to ask,
    `checks/MCP/approval-wiring.sh`). The banner's "Fix these" takes the same path in either mode, for the list the popover
    showed when the person clicked. A stale or busy project
    applies nothing (`stale_revision`, `busy`, `stopped`, `nothing_to_fix`) and says to read the changes again; the result lists
    `fixed`, `held` and `before_fixes_version`; the fixes are one undo step ("Apply AI Fixes") and count as the round's own.
72. **Code shots: set_motion `range` and `ties`, add_clips `follow`; get_timeline's `moments` and `follows`; get_status's
    `motion_rendering`** (2026-12-19; the contracts: [code shots](code-shots.md)). Ties and part renders are the AI's only in this
    block (user, 2026-12-18: the person ties nothing by hand and has no part render in the inspector); code shots cost no credits
    and never ask, in either permission mode, like every AI-written page (items 6 and 64).
    - `set_motion clip_id=<shot> range=[from, to]` (page seconds; with a changed page, template, parameters or fonts; never beside
      at, hit_at, hit, duration, format, track, ties or restore) draws only those frames over the shot's movie, keeps the rest byte
      for byte and answers `part` (`drawn`, `kept_byte_for_byte`, `seams_checked_at`) and `range` (`requested`, `applied`: an end past
      the shot's is drawn to its end). A refusal is `isError` with `reason`, plain words, `changed: false` and `next_step`: the same
      call without `range`, or for a movie from before code shots one render of the shot as it is first (reasons in
      [code shots](code-shots.md) section 4).
    - `set_motion clip_id=<shot>` without `range`, with something that changes the drawing or nothing else at all, is an explicit whole
      render: every frame with the newest page, a composite's recipe dropped (`note`), a movie from before code shots drawn again once
      and bound. A call that only moves or renames the shot reuses its movie. `unchanged: true` only when the movie was taken as it was
      and neither the clip nor its lane differs. A range, and a render that names no place and keeps the length, stay in the shot's
      slot, on V1 too.
      `range[]` is one of set_motion's time paths, refused in the router outside 0–86,400 s
      ([MCP edit parameters](mcp-edit-parameters.md)).
    - `set_motion clip_id=<shot> ties: ["<item id>:<moment>", "<item id>:"]` goes alone and is a plain edit: one `perform` in one
      `AIUndoGrouping.step`, `changed` read from the state, the round noted as for any edit; never AIMotionTool's render path,
      which could call it unchanged. Every refusal has a `reason` and a `next_step`: `not_tieable`, `tied_elsewhere`,
      `moment_unknown`, `moment_not_shown`, `too_far`, `unknown_item`, `not_a_shot`, `ties_with_other`, `ties_invalid`.
    - `add_clips` `follow: "<shot id>.<moment>"` lands an item's hit (else its start) on a moment and ties it there; refused
      beside start, hit_at, insert=true or sound=separate (`follow_with_other`), and for a picture not bound for V2 or higher
      (`not_tieable`), each with its `next_step`. Right before the commit, after the call's last await, the moment is looked at again:
      gone or no longer shown, the call is refused and adds nothing; moved, the landing is worked out again from where it is now (near
      0:00 the item's head is trimmed), refused when too little of it would be left (`moment_too_early`), when its hit is outside what
      plays of the file (`hit_outside`) or when the tie couldn't be stored or wouldn't hold (`too_far`, `not_tieable`).
    - set_motion's answer adds `moments`, `moment_warnings`, up to three shown moments in `look_times`, `note` when a whole render
      dropped a recipe, and `method {used, wanted, why}` when the movie was drawn with a simpler method; its renders are the only
      strict ones (a malformed `window.motion.moments` fails `frame_entry` in the AI's own call). Results that report linkage add
      `followed` and `not_followed` ([linkage](timeline-linkage.md) rule 14); sync_voiceover's too.
    - get_timeline: a web motion lists its `moments` (`name`, `local`, and `at` while its piece shows it), only when its page
      names some; a tied clip says `follows: "<shot>.<moment>"`. The plan had every tied item say it, with `off_by` when off;
      the code marks tied clips only; the edit receipt says which ties a round made, removed or changed (`ties`) and who is off and by
      how much (`off_moment`), for texts, shapes, filters and lines too.
    - get_status's `motion_rendering`: `"unknown"` until this launch's first calibration (when a page that names its methods first
      renders), else the methods this Mac was measured to draw with and why WebGPU isn't one. It only reads what is kept: no probe,
      no job.
    - Catalog: 99,672 → 99,908 of 100,000; set_motion's parameters 2,348 bytes and add_clips' 2,538, of 4,500. No limit rose; the
      room came from set_motion's own descriptions, which now point at its guide ([MCP guide](mcp-guide.md) item 22).
73. **The Neural Engine: no call waits on macOS's compile service; get_status `neural_engine`; `set_settings
    restart_neural_engine=true` only asks** (2026-12-19, the [Neural Engine plan](../plans/2026-12-18-neural-engine-status.md);
    the rules: [the Neural Engine](neural-engine.md)). Vision, the sound classifier and Kokoro run only through `NeuralWork`,
    each caller answered by its deadline (a look's frames share 60 s, subject focus 15 s, listen's words 60 s, a voice line
    60 s): looks say per frame what Vision found or `not checked` and why, with `vision_coverage` over the frames asked for (the
    ones SkyCut couldn't read apart, `not_read`, their entries `picture: not read`), and a timeline look names the clips its
    composition leaves out (`clips_without_picture`); text_scan says that no text stays on screen only with every frame described,
    else how many it is from; subject focus centres and says the Neural Engine was busy; listen describe says `coverage.labels` /
    `coverage.words`; a Kokoro line fails with `retryable: true`. Every look, shots included, lets its project's line go once it
    has read the project. get_status's `neural_engine` (and get_settings' general section, the same object) reads the one
    report like `motion_rendering`: never a probe. The AI can only ask for a restart (the user's decision 4): the field goes
    alone (else refused, nothing written), runs on no line, and only in slow, stuck or unknown shows the pill and answers
    `waiting_for_user` and `next_step`, whose words send the person to Restart… only while it is there (else: nothing to stop
    now, SkyCut hasn't looked yet, or they have clicked already, with macOS's password only as an "if"); a repeat while pending
    gets the same answer; both permission modes alike, never a
    confirm_token. Only the person's click does anything: it asks macOS for an administrator's permission to stop the service, and
    macOS starts it again when it needs it (no answer promises a restart). Catalog: set_settings'
    daily-limit clause moved into its guide topic to make room for the field (no limit raised).

## 五、这一轮、停止、撤销这一轮

- **每个工程一份**（`AIRound`，2026-10-17 用户定，[方案](../plans/2026-10-17-multi-project-ai-editing.md) 板 4、E 节）：剪 5 条时停一条，别的照剪；
  撤销这一轮只退这个工程上这一轮的改动。`AISession.round(for:)` 按短 id 发，工程关掉就扔掉。全 App 一份的只剩看得见还是后台、
  要用户动手的那一句（`hint`）和要用户点头的问题（`question`）—— 这两样每个剪辑页的横幅都摆，回答一次就算数。
- **一轮按时间划分**：服务器看不到对话。AI 开始改这个工程时开一轮、存一份时间线快照；30 秒没有新调用算结束，
  横幅换成「改了 N 处 · 撤销这一轮」。剪它的会话不碰工程的调用（`get_job` 等导出）也算还在剪（`noteActivity`）。
- **撤销这一轮** = 把时间线**原样**换回快照（一步，可以再 ⌘Z 回来）。AI 刚开 / 建好这个工程时快照换成它此刻的样子（`rebase`）；
  主窗口那个的内容被用户换了，快照的代号对不上就不许撤。`undo round=true` 带 `project` 撤那个工程的。
  `undo round=true` itself starts no round and is no change of its own (the router's `Policy`): after the round ended (30 s)
  it used to start a new one for itself and find nothing to undo ([case](../bugfixes/2026-12-17-undo-round-after-round-ended.md);
  `scripts/check-project-versions.sh` calls it through the real router). It is refused when the timeline changed after the
  round's last AI change (a hand edit while the AI waited): the snapshot would take that back too. Since 2026-12-18 (B139,
  [case](../bugfixes/2026-12-18-round-undo-takes-back-hand-edits.md)) every change is marked with who made it as it commits
  (`EditOrigin`): a round with anyone else's change inside it (a hand edit, a saved state put back, a job of another round; not
  the person's own undo or redo) is never undone as a whole: `undo round=true` answers `changed_during_round`, and the banner
  shows why instead of its button (step back with ⌘Z, or go back to the version saved before the round).
  The round's own jobs landing later (generated subtitles, a translation: commits in that call's `AICallContext`, which names
  the round the call ran in) are the round's changes, not someone else's; a job of an earlier round is not, and a person's
  draft (a subtitle or marker note being typed) is always settled as the person's, even by an AI save or the autosave an AI
  edit scheduled: then the AI's `undo round=true` refuses. A draft typed over a change since it began (the AI changed its cue
  meanwhile) would be dropped by settling, so it is left pending: when the round's starting point (or the version) puts back
  what it began on, the undo goes ahead and the draft commits right after it, as the person's own undo step; otherwise
  `undo round=true` and `undo version=` answer `user_typing` (tell the user to copy what they typed, wait until they say it is
  safe, then try again) and the banner says to copy the text before leaving the field: ending the field drops that draft
  ([edit receipt](edit-receipt.md) contract 14).
  只许走 `VideoEditProject.restoreTimeline`（和 ⌘Z 同一条收尾 `adopt`），**不许走 `perform`**：那是一次编辑的收尾，磁吸会把快照里
  V1 的缝又合上、联动再按合拢挪一遍，结果音频字幕回了原位、V1 没回（[案例](../bugfixes/2026-10-02-undo-round-repacks-v1.md)，
  守卫 `checks/timeline-drag-wiring/linkage.sh` 第 12e 节）。
- **Saved versions** (2026-11-17, [saved project versions](project-versions.md)): the round's first change saves its starting point
  as a version and names it in that result (`before_round_version`), the round's end (idle or Stop) saves what it made, and going back
  (`undo version=<id>`, the Versions sheet, "Undo This Round") saves the state it leaves first — each only when the project changed
  since its newest version. `undo version=` puts the whole project back to a saved version as one undo step; `get_status` lists them.
  "Undo This Round" above is unchanged (in memory, exact, latest round only); the versions are what survive a restart.
  A round's version is named only for the document it began on (another file opened into the window keeps the round), and
  in the folder of the project's file now: Save As saves the round's starting point again in the new folder and names that,
  and a file moved behind a symbolic link (same path, another folder) names none until a save follows it.
- **Time per round** (2026-12-18, [edit receipt plan](../plans/2026-12-17-edit-receipt.md) section 10, `AIRoundTime`):
  `get_status`'s project info has `round` for the project's latest round that began, kept until the next one begins (none
  before the first; open_project on the open project keeps it; another file opened into the window has none until its first
  change begins one): `phase`, `edits` (its changing calls), `fixes` (the receipt's
  fixes applied), `skycut_seconds` (SkyCut's own wall time: each AI call on the project that got its turn while the round
  worked, from that turn to its result, and each job such a call started, its attempts only, overlaps once) and
  `queued_seconds` (its calls only waiting for their turn). The AI's thinking and the idle tail count nowhere; two timestamps
  per call, nothing that grows with the timeline.
- **停止按工程**：取消跟着这个工程停的任务（`AIJobs.cancel(stoppingWith:)`：碰这个工程的导出 / 生成字幕 / 翻译 / upscale / 生成，加上剪它的
  会话起的、不碰工程的任务里记在它身上的 —— 起任务时这个会话最后打开的那个，`AICallContext.stopsWith`），它们挂着的问题算「不要」；之后 AI 落在
  **这个工程**上的调用一律回「用户按了停止」，直到它安静 10 秒 —— AI 收到拒绝会停下来问用户，用户再说话时新的一轮照常开。排在队里、还没轮到的
  也不做。查停止在路由定了工程之后、摆窗口之前（`checks/MCP/router-wiring.sh` 钉着），没有全 App 一份的停止。`cancel_job` 只能取消自己会话起的任务。
- 工具栏的 AI 状态（`AIActivityBanner`）只订阅 `AISession` 和这个工程的 `AIRound`（since 2026-12-18 its details also show the
  round's receipt, read only when the person opens them and never as an AI call: [edit receipt](edit-receipt.md) contracts
  18–21）；每个剪辑页各一份。2026-10-31 用户确认改为单排顶部工作台：状态 / 停止不再占预览高度；详情可反复开关，工作时不能隐藏。百分比只报真实的单任务进度，不估整轮。布局与回归见 [顶部工作台与统一设置](workbench-and-settings.md)。

全 App 的偏好由 `get_settings` / `set_settings` 提供：五类快照、语言 / 缓存 / AI 每日额度的白名单写入，与原生设置窗口共用 Store。参数全部验证后再写；不切工程、不开一轮，密钥与新权限不开放。打开全部权限的问句后面接那段说明（不再先问的事、声音的一次性费用价目、额度、长期授权那句），点过头记长期授权、关掉撤掉，结果报 `voice_standing_consent`（声音 PR 7，[声音库](voice-library.md)第八节第 9 条）。合同见 [顶部工作台与统一设置](workbench-and-settings.md)「MCP 合同」。

## 六、「连接 AI」（设置 ⌘,）

| 客户端 | 配置 | 怎么改 | 为什么 |
| --- | --- | --- | --- |
| Claude 桌面版 | `~/Library/Application Support/Claude/claude_desktop_config.json` | 直接改（第一次改前备份成 `.skycut-backup`） | 官方就是让用户改这个文件 |
| Claude Code | `~/.claude.json` | 走它自己的命令行 `claude mcp add --scope user`；找不到命令行就「复制一段话」 | 正在跑的 Claude Code 会整份重写这个文件，直接改会被冲掉 |
| Codex | `~/.codex/config.toml` | 直接改 `[mcp_servers.skycut]`（先备份） | 桌面版和命令行共用一份，很少被程序重写 |
| Antigravity | `~/.gemini/config/mcp_config.json` | Add the local stdio command under `mcpServers.skycut` | User-wide Antigravity settings, including the CLI |
| WorkBuddy China / International | `~/.workbuddy/` / `~/.workbuddy-ai/` | Edit the existing `.mcp.json`, otherwise `mcp.json`, in that edition only | Each edition owns a separate user profile |
| Doubao Work (豆包工作: Doubao Desktop and Doubao Work) | A custom STDIO connector in the app's own UI, stored in its account | The user adds it by hand with the sheet's three steps; SkyCut never writes Doubao's storage | One tile for both apps (user, 2026-12-05). Copying means awaiting verification; only a read through Doubao's own connector verifies it for the current SkyCut session (below). |

WorkBuddy 5.11.3's bundled client was tested with two competing files. It selected the hidden file's command and could not find a server unique to the plain file. Connect and Disconnect therefore edit only the active file, including when an inactive file contains a different configuration. Gemini for Mac with an embedded Antigravity helper and modern `agy` use the shared global configuration. A classic-only IDE installation with an existing `~/.gemini/antigravity/mcp_config.json` uses that file.

Each edition occupies an equal cell in the two-column grid; with seven tiles the eighth cell stays empty for a later app (user, 2026-12-05), with the row line above it and no column line beside it. Every copy action refers to the executable inside the running SkyCut bundle, including Beta, and refuses from the installer disk. "Connect other AI apps" copies the universal chat instruction (a read-only `get_status` and the open project names) or the JSON.

**Doubao Work** (tested 2026-12-05 on Doubao 2.38.20 and Doubao Work 2.39.17; [case](../bugfixes/2026-12-05-doubao-verified-without-its-connector.md)):

- **The tile** shows when either app is installed (`com.bot.pc.doubao`, `com.work.pc.doubao`, or the app by name). Its id in
  `get_settings` is `doubaoWork`.
- **The sheet** (「连接豆包工作」) has three steps with Doubao's labels in Chinese, exactly as Doubao shows them (English and
  Spanish add a gloss): open a work task (sidebar 「新工作任务」; on Doubao Desktop's new chat page also the middle 「工作」, which
  an open chat doesn't show; inside a chat the top left 「豆包」 → 「豆包工作」; the bar under the message box must say
  「本地电脑」); add the connector (「插件 · 技能」 → 「+ 添加」 → 「新建自定义连接器」,
  「服务器名称」 skycut, 「传输类型」 STDIO, the program path in 「命令」, no 「参数」, 「保存」); start a new work task and paste the
  copied text. Buttons: "Copy program path" and "Copy message for Doubao" (「复制发给豆包的消息」: not "Copy to AI chat", whose
  "chat" is the gloss of 对话 in the hint); no JSON (the dialog has no import). After either copy a line says what to paste
  where; after the message it says to paste into 「工作任务 · 本地电脑」, not into a 「对话」.
- **What Doubao does**: saving the connector starts the helper at once, from `McpService.xpc/Contents/Helpers/McpHelperWorker`
  inside the app's `… Browser.app`. The connector names itself `rmcp` on the wire. A task sees only the connectors that existed
  when it started, so step 3 needs a new task. 「命令」 is split at spaces (a path with one fails with 「运行失败」) and reads
  double quotes, so "Copy program path" quotes a path that needs it (the Beta's; `AIConnectClient.doubaoCommand`). Doubao's
  agent runs its commands as `/bin/bash` under `AgentInfraService`, inside the same bundle.
- **The copied text** only asks for one `get_status` through the skycut connector. A chat model cannot tell it is in a 对话
  (asked to check first, it still answered 「还没加」), so whenever it can't use the connector the text makes it answer with
  the way into a work task (and to add the connector first if needed), never a web search. It forbids starting or ending
  `skycut-mcp` or any process and changing Doubao's files. Doubao's agent must never start the helper itself: on 2026-12-04
  it did, and ended a Codex-started helper while probing.
- **Verification** (the rule): a successful `get_status` verifies the tile only when the request's `host` names a Doubao app.
  The helper sets `host` from its own parent process (`MCPLocalClient.doubaoHost`): the parent's executable must be Doubao's
  `McpHelperWorker` inside Doubao Desktop or Doubao Work. A helper started by a shell, an interpreter or any other process,
  even one inside Doubao's bundle, and any client that only names itself after Doubao, never verify. The helper still shows
  Doubao's connector as "Doubao Work" (its wire name is `rmcp`). `host` is a display hint and verifies a status line only,
  never an authorization. An older helper (from before 2026-12-05) still running in a connector sends no `host`, so its
  reads verify nothing: the tile stays "Awaiting verification" if something was copied this session, otherwise "Manual
  setup" (its button "Set up…"), until Doubao restarts the connector.

JSON edits require an object-valued `mcpServers`. A linked configuration is updated at its target and its original symlink survives. Coordinated writers re-read the original before replacement. See [client configuration preservation](../bugfixes/2026-11-29-client-config-shape-and-links.md).

只动 `skycut` 这一项，别的原样留着；文件格式不对就报错、一个字节都不写（`AIClientConfigFiles`，自检钉着）。
第一次改之前存的备份（`<原名>.skycut-backup`）**一建出来就和原文件同样的权限**：这几份配置里可能直接写着密钥，原文件一般是 600，
备份不许变成谁都能读的 644（`AIClientConfigWrite`，2026-10-27 [案例](../bugfixes/2026-10-27-client-config-backup-world-readable.md)；
`ConfigBackupChecks` 和 `checks/client-config-backup.sh` 钉着，只有它许写 `.skycut-backup`）。

2026-10-18 改名 SkyCut 之前这一项叫 `srtflow`（放行规则 `mcp__srtflow`）。连接只认 `skycut`，**不替用户删旧的那一项**（当时只有用户自己装着，
本机手动去掉；[产品名与代码名](product-name.md)、[改名方案](../plans/2026-10-18-rename-to-skycut.md)）。

**连上的同时放行 SrtFlow 的工具**（方案第 35 条，2026-09-28）：客户端自己第一次用每个工具都会问一次「允许吗」，
40 多个工具就是 40 多次。这一层全放行，SrtFlow 那一层只拦删文件（第四节第 6 条）。

| 客户端 | 放行写在哪 | 断开时 |
| --- | --- | --- |
| Claude Code | `~/.claude/settings.json` 的 `permissions.allow` 加 `mcp__skycut`（官方写法：匹配这个服务器的每一个工具；第一次改前备份） | 只去掉这一条 |
| Codex | `[mcp_servers.skycut]` 里 `default_tools_approval_mode = "approve"`（Codex 0.144 起认这个键） | 跟着整张表去掉 |
| Claude 桌面版 | 没有能写的文件：「总是允许」存在它自己那里。连上之后的提示里告诉用户在它的连接器设置里一次设好（按只读 / 写入两类） | —— |

以前连的、还没放行的显示「已连接 · 每次都会问」，再点一次「连接」补上。「复制一段话」里同样写了这一步。

**连 Codex 时还写参数定义的字节上限**（[按需说明方案](../plans/2026-11-09-mcp-guide.md)第八节第 6 条、PR 7，2026-11-10）：`[mcp_servers.skycut]` 里
`tool_input_schema_max_bytes = 8192`。Codex 默认把参数定义超过 5,000 字节的工具的参数说明全删掉，代码模式里只剩名字和类型；SkyCut 里超过的只有
`edit_clip`、`generate_media`（约 6.7 KB，方案 4.1 的例外）。2026-11-10 在本机 Codex 0.167 实测：这个键被接受、不报「不认识的设置」，
打印这两个工具的条目，参数注释从 0 条回到 58 / 54 条（条目各长约 3.1–3.4 千字）。跟着整张表去掉；这一版之前连上的没有这一行，状态照旧是「已连接」，
再点一次「连接」就写上（`AIClientConfigFiles.tomlKeepsParameterDescriptions` 认它）。「复制一段话」里也写了这一行。自己手动配 Codex 的用户仍是
默认的 5,000，所以 4,500 的上限和例外名单照留，这两个工具会影响对错的语义仍写在名片上。

设置页**一行只放一个按钮**（2026-09-28 用户：没连上的时候不该显示断开，精简下）：连上了是「断开」；没连上、连着另一份、每次都会问都是「连接」；「连接」在这台机器上用不了（Claude Code 找不到命令行）时换成「复制一段话」（`AIClientSetup.canConnect`）。
配置里写的是**这一份 App 包里**的小程序路径，状态里「连着另一份」= App 挪过位置或装过测试版，点一下重连。

## 七、守卫

`scripts/check-mcp.sh`（CI 第 4 组）：真起小程序，两代客户端各喂一遍（握手、清单、discover、版本错误、
工具调用转发、客户端名字、整数 id、App 没开）；AI 改时间线的规则；客户端配置的增删；参数名按说明核对（`ArgumentCheckChecks`：不认识的名字整个调用不做、
里层也查、`project` 和登记过的别名照收）；文字 / 颜色参数、
字放不放得下；字幕批量改（含 replace / strip_punctuation：字面 / 正则 / 限定轨、坏正则报错、去标点用生成那一份、顺序、词的时间保住、掏空的句子报出来）；每句字幕的框和撞水印（`SubtitleBoxChecks`：位置 / 高 / 折行 / 叠在一起 / 撞上报出来）；词表对账；打包脚本把小程序拷进 Helpers 并且先签它再签外层；**每个改动工具各是
一步撤销**（扫描路由的包装 + 用真的 UndoManager 验分组、验不会再抛异常）；窗口只在开工程时摆到前面（扫描）；
**画面的放法**：铺满时窗的四个角正好落在画布四个角上（6 种素材比例 × 4 种画布 × 49 个焦点，按合同自己换算，
不借被测代码）、裁切每边不超过 0.45、焦点落在画布正中、只改裁切不拉变形、参数冲突挡掉；去黑边的几种画面
（遮幅、柱边、黑场、星空、遮幅里的字幕、几帧取最小），以及真画一张图读回来第一行是画面最上面；对准主体的挑法
（人脸优先、放得下对准中间、放不下对准最大的、中位数、走动大了要说），以及真画一张图（黑底左上角一块亮色）让 Vision
认、框必须落在左上；look 的拼图排法和尺寸、JPEG、每帧的文字描述、图跟在文字后面，以及几百 KB 的图原样穿过
小程序 ↔ App 的通道（假 App 回一张大图）；listen 用生产的 `ChunkBuilder` 攒一份波形（响 1 秒 → 静 1 秒 → 轻 1 秒），
验电平只算有声部分、峰值、静音段两头不被隔壁拖短、曲线、变速和音量换到时间线上；音乐库的署名句（CC0 不署、同一句
只出一次、按艺人和标题排）和 get_timeline 里音乐库的段写 `library_id`；第 3 块：转写结果按句读、翻页（`next_from` 接得上）、
鼓点（合成的鼓点声和鼓组：速度、每拍离真拍点多远、不许跟到后半拍的踩镲上、长音不许造出拍子）、cut_speech 的切口（读不到声音时落在空隙中点、
按词的中点判归属；有声音时落在量出来的停顿里、AI 给的静音处不挪、挪了超过 50ms 的报出来、snap=false 不挪；合并与对齐帧、
真落到带链接声音的时间线上）、cut_to_beat 的排法和落到时间线上；压缩 / 烧录的参数怎么落到设置上（不给就是页面记住的、
只改那四项、两种编码器的画质档）、输出起名（硬盘上撞、同一批里撞都加编号）、三个文件工具和 export_subtitles 都收 `folder`、GBK 字幕转格式，以及扫描：队列跑一条先用
它自带的设置、重算输出位置跳过 AI 的条目、有用户没开始的条目就不排、不改页面上的设置、`folder` 只在一处读；什么时候问（扫描：会回
`needs_confirmation` 的只有第四节第 6 条那四处（删文件、读别处的文件、Sky Studio 花积分和声音库、改设置）、点过头就记住那个文件夹、导出 / 新建 / 另存撞名走
`ExportFileName.unoccupied`）、记住哪里（`ReadGrantChecks`：文件所在的文件夹，太大的只记文件，子文件夹算、名字相像的兄弟
不算）、确认令牌（`ConfirmationChecks`：同一件事回同一张且续期、别的事不认也不消耗、一次有效、三十分钟过期、拒绝按原因说）、连接时写的放行配置（Claude Code 那条规则的增删不碰别的设置、坏文件不写；Codex 那一行只认 srtflow 那张表里的）、
工具清单的总长度（10 万字符以内：2026-11-07 用户定抬到 11 万，2026-11-10 说明书迁移完收回 10 万，第一节）；第 4 块：镜头切点的规则（硬切、摇镜头、动作里的硬切、几帧的转场、淡出淡入、闪光、
太近的两刀、片尾片头的黑）、镜头按区间裁和翻页，跟拍（要不要跟、只跟人、人只在少数帧出现不跟、平滑与精简、换镜头处一帧之内
跳过去、一个点就是固定的那扇窗、每个关键帧那一刻窗的两边正好落在画布两边、关键帧写在源秒上、铺满换掉位置 / 大小关键帧而
旋转和不透明度留着）；第 5 块：配方卡的格式和写回、名字 → id、内置和用户的合并与查找、存一套（同名改那一套、旧的挪走、内置的名字 =
用户的版本）、删一套、recipes / save_recipe 的结果、五张内置卡都在而且每张说了什么时候用、**卡里提到的工具名 / 参数名 / 选项值都存在**、
**卡里的字号写明画幅、9:16 的上限真排得下**，
总说明里有「先挑剪辑风格」；set_text 的字距、动画时长和强度、强调、数字滚动（默认值起、只改给了的、remove 留终值），set_shape 的实心
（线条永远是线、回给 AI 的是 filled）；add_voiceover 的挑声音（角色、质量、地区、两个女声、退性别要说、默认质量要提示、几族不用、按名字）、
语速表（1 倍 = 0.5、越快越大、夹住）、标记 → 词（标点并进前一个、词尾收静音、每个词从标记开始）、每一句放在哪、配音的字幕（去标点、从开口算、
不覆盖已有的、字太少不判语言、别的语言一句不加、没句子不建空轨）、配音的音量（峰值超过满幅的一句真写成 .m4a 读回来不削波、峰值正好压在
−1 dBFS、调响一句轻的也不冲过上限、说话部分同一个响度、停顿不算、静音原样、底噪最多放大 4 倍；两种声音都只经 `writeVoiceover` 写文件是扫描）；
SrtFlow 自己的声音：装了就用、角色对应的音色、没下载时点名要报错并叫
AI 下载、读不了的语言用 Mac 的，切段（句末、逗号、正中间）、拼接（在第一段安静处切掉尾巴杂音、词的开口和结束）、R2 清单的校验（路径不许
跳出模型目录、SHA-256）、按字 / 词切 token（中文一个字一个单位、数字换读法、夹着的英文词、英文按词）；字幕的 style（参数全验过、
只改工程自己的样式、给了位置收掉拖框的布局、只给字号把倍率归一、高亮的开关和倍数、烧录一批时描边 / 底条互换、阴影（颜色 / 开关、
底条模式里给阴影回到描边、和底条一起给报错）、烧录用不了的字体
报错、位置词表对账）；扫画面里的字（字幕带只认下面正中、会变的字；固定的字先拿掉、会动的报几处、挨着的词并成一块；满屏的字；
没人、字多时按字对准，focus=text 只看字、字比窗宽报多少）。真合成、真下载要系统声音、
网络和模型，靠人工回归清单。合成时间线画面、下载音乐、真编码要真 App，靠下面的人工回归清单。

**给 AI 的文字按客户端怎么读来守**（`checks/MCP/CatalogTextChecks.swift`，跟着 `scripts/check-mcp.sh` 跑）：总说明（没配 / 配了提供方两种样子）
≤ 1,200（2026-11-10 起）、每个工具的说明在 Claude Code 的 2,048 字以内（按 UTF-16 数，同它的 JavaScript 长度）、总说明前 512 字点到
open_folder / get_timeline / look / export_video / skycut_guide、总说明和整份清单没有汉字；按任务分组的目录在说明书地图里，每个工具都列成一项
（`checks/MCP/GuideChecks.swift`）。
2026-09-30 反向验证：把工具说明换回改之前的版本，红 36 项（总说明 4,433 / 4,775 字超长、前 512 字缺三个、目录缺 13 个工具名、
edit_clip 2,074 字超长、清单里有汉字）。

`checks/timeline-drag-wiring.sh` 的「落点单一」一节把 AI 放素材单独数：拖文件进来那套仍是恰好两处
（画框、落地），`AITimelineEdits.swift` 里恰好一处 —— 一处都没有就是 AI 另算了一份落点
（2026-09-27 反向验证：拿掉那一处调用，守卫当场红）。

**说明书 skycut_guide（第 57 条）**：`checks/MCP/GuideChecks.swift`（跟着 `scripts/check-mcp.sh` 跑：位置、客户端提示、名片 ≤ 450、每个工具一个同名主题、
目录里每个工具有自己那一行、大小上限、分节、写错的 topic / section、手写的文字只提真有的名字、只用英文、App 那一头）、`checks/MCP/GuideContentChecks.swift`
（走一遍真实清单：fields 写全每个参数的事实；例子、related、不含凭据，各配坏样本）、`checks/MCP/GuidePilotChecks.swift`（迁移过的工具：名片 ≤ 450 和固定说法、
参数说明 ≤ 120 且写范围、参数定义 ≤ 4,500 字节、迁移前的原文还在、fields 切节不丢行）；`checks/MCP/router-wiring.sh`（和 recipes 同一行 Policy）；
`checks/sky-studio-wiring/ai-for-everyone.sh` (the guide never waits for the licence)。细节和反向验证见 [MCP 说明书](mcp-guide.md)第四节。

**Sky Studio content (section 4 item 32)**: `scripts/check-mcp.sh` runs `scripts/export-tool-vocabulary.sh` on every PR;
`ToolVocabularyChecks` compares the file with the live catalog and `PublishedNamesChecks` checks every published name
(details and the reverse verification in the [check catalog](../testing/check-catalog.md)).

**云端媒体**：`scripts/check-sky-studio.sh` 验证现行接口 / 报价 / 任务 / 积分 / 配音；`scripts/check-cloud-media.sh` 验证共用每日账和阶段；`scripts/check-mcp.sh` 的 ProviderChecks / SkyStudioVoiceChecks 验证工具清单、选声、词时间与 WAV；`checks/no-legacy-generation.sh` 禁止旧 fal 运行路径回来。`scripts/check-keychain.sh` 为本机真实钥匙串回归，免费端到端见 [GUI 冒烟](../testing/gui-smoke-testing.md)四之八。


**录屏（第 45 条）**：`scripts/check-mcp.sh` 的 `ScreenRecordingToolChecks`（参数怎么读、只属于某种来源的参数给错地方报错、窗口 / 屏幕 / 麦克风怎么挑、
区域比例换成点、词表和 `RegionAspectRatio` 对账、状态的说法、工具定义）；`checks/screen-recording-ai-wiring.sh`（扫描守卫：不开系统选择窗口、设置页 / 残缺框只给手动的会话、
不覆盖、不写手动偏好、入轨包 step、录制中不摆窗口、丢弃先问进废纸篓、授权一次运行只请求一次、浮窗左下角、录制中的锁按原因说；真机首测补的：
按时长停扣掉已录的、没授权不列窗口、残留报保存后的名字）。2026-10-03 反向验证：参数 / 挑法改坏四处、接线改坏十三处，各自当场红。
真录要真屏幕和授权，靠第八节；第一轮真机测试的记录在[真机首测](../bugfixes/2026-10-03-record-screen-first-device-test.md)。

合成音效（第 43 条，`SoundEffectChecks`）：16 个预设渲得出、峰值 −1 dBFS / 响度 −9 LUFS 封顶、落点在声音里且实测峰值离它不远、末尾淡完、同参数逐采样一致、换 variation 就不同、同参数同文件名、频谱走向（whoosh 先升后降、riser / suction 升、downlifter 降）、参数范围、`sound_effect` 条目怎么读、落点怎么算开头、词表对账、总说明提到它；扫描：合成器和工具不碰 `AVAudioFile`、渲染在 `MediaReadQueue.analysis` 上。
Since 2026-11-17: short durations render, every file is placeable, `audible_duration`; `TrackLandingChecks` (the track rules of item 2); on real App objects `scripts/check-parameter-limits.sh` (`AddClipsChecks`: 13 crowded new_audio effects, A1–A7 in one call, tick / click, clean gain, failed-call files).
**几个工程、几个会话（第 46 条）**：`scripts/check-mcp.sh` 的 `ProjectBindingChecks`（小程序记一组工程：开 / 建收进来、关拿掉、退到哪个、
带 `project` 的带那个的身份章、App 重启过的同名 id 是另一个；真起小程序接假 App，子代理并排带不同的 `project` 各带各的、一个进程一个会话号；
每个工具碰不碰工程的表、收不收 `project` 和碰不碰对得上；老格式照样解得开）、`ProjectTargetingChecks`（落在哪 / 归谁 / 什么时候拒、每种拒绝
说什么、5 分钟放手、开着的文件给谁、到顶列出能关的），以及扫描（`checks/MCP/router-wiring.sh`：路由在摆窗口、开一轮之前定工程，用到的工程回给
小程序，按工程排队、不带 `project` 的先等开 / 建 / 关，工具在 `AICallContext` 里跑；小程序带上、记下；`checks/screen-recording-ai-wiring.sh`：
录屏中开 / 建 / 关工程先挡）。

**Focus (item 70)**: `scripts/check-mcp.sh` → `ProjectFocusChecks` (every reason and its sentence, the answer's and
get_status's shapes, when focus may be asked, the helper's decision, and the real helper against a fake App and a fake
`open`: one hand-off and one more call, never for another answer or tool) and `checks/MCP/focus-wiring.sh` (only
AIProjectFocus and the translation download dialog activate; request, then recording, then the window; Task.sleep; the
wiring; `open -b` from `openTool`); `scripts/check-e2e.sh` → `scripts/gui-smoke/e2e/project_focus.py`, the real App
through the real helper with its real hand-off, CI's graphical shard only: the answer checked against Launch Services.

**App 卡住的时候（第三节）**：`scripts/check-mcp.sh` 的 `HangChecks`（什么时候放弃、各种情况怎么说；App 那份记录；真起小程序接卡死的假 App：
第一次探就说清楚、让 App 放弃、下一个调用不发；接忙的假 App：说还在做、不是卡死），扫描（`checks/MCP/router-wiring.sh`，由 check-mcp.sh source 进来：
探一下不经主线程、断开即放弃、路由先问还做不做、主窗口开得回来、快捷键和菜单对账；路由的撤销分组、窗口什么时候摆、几个会话的核对也搬进了这个文件）；`scripts/check-main-thread-watchdog.sh` 第 1b 组（主线程卡了多久别的线程读得到）。

`checks/ai-keep-awake.sh`（扫描）+ `scripts/check-voice-recovery.sh` 的 `KeepAwakeChecks`（真 App 对象）：AI 的工具调用和任务领不降速的那一份、
领和还成对（第 59 条）：活动断言只在 `AIKeepAwake` 和录屏开关、路由领了紧跟 `defer` 还、任务 `start` 领 `finish` 还；几份同时领只开一次、
最后一份还掉才关、同一份还两次只算一次、忘了还的放掉时也还；一次真的工具调用（`skycut_guide`）开过一次、回答之后还掉；跑完全部声音检查一份都不剩。

`scripts/check-look-jobs.sh` (2026-11-17, real App objects; [case](../bugfixes/2026-11-17-look-hangs-and-dropped-calls.md)): the router's lines
(`AICallLines`: joining order across several lines, a read letting go early, positions and the holder, no letting go before the turn); two
sessions' parallel 12-frame looks all answered with their pictures (directly or through get_job); a look behind an edit becomes a queued
job (position, `waiting_for`) and runs after it; cancelled while queued it never starts, while running it stops; another session cannot
cancel it; an edit behind a look gets its turn before the look's frames are done. `checks/MCP/router-wiring.sh` pins the router's side:
look goes through `AILookCall` before queue selection, the lines are `AICallLines`, and each way of looking lets go once, after its last
read of the project and before its first await (`shots=true` never). `RouterSwitchChecks` exercises actual `queueKeys` / `execute` / look
after the existing authorization gates: implicit calls with / without remembered stamps, the exact switch wait, late binding, the new
project's distinct on-screen clip and picture, cancellation / Stop, explicit-project / file controls and real close_project behind an edit.

## 八、人工回归清单（发版前在真机上走一遍）

- [ ] Slow looks through the full router and helper (section 4 item 12; CI exercises the authorized route, not the account gate / transport): run
      `scripts/gui-smoke/sky-studio/look_jobs.py` against the isolated smoke App ([GUI smoke](../testing/gui-smoke-testing.md) 四之八, 7a).
      Every look of two sessions' four parallel 12-frame looks answers within 30 s with its picture or a job_id whose get_job brings it;
      an edit right behind a look answers first; looks behind a long `edit_clips` answer as queued jobs with `queue_position` and
      `waiting_for`, and `cancel_job` cancels one.
      Hold an open / new / close for longer than 25 s, then send an implicit look with and without a remembered stamp: both answer
      as queued jobs before the switch finishes; after it, the result / picture belongs to the new current project. Cancel one while
      switching and use Stop on another; neither may run later. An explicit-project or file look does not wait for that switch.
- [ ] 让 AI 给一刀做 `set_transition sound=lead frames=16`（第 61 条）：下一场的声音在切点前淡进来、画面照旧在切点上换，分出来的声音在音频轨上、和画面链接着；⌘Z 一步回去。`all=true sound=crossfade`：一串刀的声音在 A1 / A2 交替叠着换，结果里 `room_frames` 对得上剩下的素材。
- [ ] 素材左下角有台标的工程：让 AI `look clip_id=… text_scan=true`，结果里 `subtitle_overlaps` 列出的句子在预览里确实压在台标上、没列的不压；
      `get_subtitles` 里每句的 `box` 和预览上字幕的位置对得上（底边、左右、折成两行的高）。
- [ ] 让 AI 把一个文件删进废纸篓、先不回答它，让它再调一次：拿到的是同一张确认码（结果里 `valid_for_minutes` 30）；回答同意后它带码再调一次成功；
      拿同一张码再删一次：结果的 `confirm_token_refused` 说这张用过了、给了新的一张。
- [ ] 一个会话剪几个工程（第 46 条）：`open_project` 两个工程（回 p1 在主窗口、p2 在自己的窗口；后台模式时 p2 不开窗口，第 ③ 刀起），不带 `project` 的
      `add_clips` 落在 p2、带 `project=p1` 的落在主窗口；两个窗口各自 ⌘Z 只撤自己的；`get_status` 的 `projects` 列出两个、都是 `yours`。
- [ ] 另开一个会话（另一个 Claude Code）带 `project=p2` 调 `get_timeline`：拒、说是另一个 AI 会话的、什么都没改；`open_project` 同一个文件也拒；
      前一个会话停 5 分钟之后再开：接手成功。
- [ ] `close_project` 一个正在导出的工程：拒、说出任务号；导出完再关：窗口关掉、结果有 `saved_to`，之后不带 `project` 的调用落回剩下的那个。
- [ ] 两个工程同时在剪（各有一条横幅）：在 p2 的窗口里按停止，p2 的导出取消、AI 改 p2 被拒；p1 照剪、它的导出照跑；p1 那条横幅还是「正在剪辑」。
      等一轮结束后在 p1 上「撤销这一轮」只退 p1；另一个会话 `cancel_job` p1 的任务被拒。
- [ ] 先在导出面板上导出一条长的，导出途中让 AI 导出（第 7 条）：AI 拿到 `queued`、`queue_position` 1，面板那条导完它自己开始；
      AI 的导出在导时，面板上的导出按钮是灰的（面板起的不进队，AI 的排在它后面）；AI 导的是别的工程时，面板底下写着在导哪个工程、没有停止键、
      导完也不挂它的成片（[案例](../bugfixes/2026-10-18-export-progress-shown-in-every-project-window.md)）。
- [ ] SkyCut 藏起来（⌘H）或被别的 App 盖住时让 AI 配一段要等的旁白（第 59 条）：等的时候 `ps -o pri= -p <SkyCut 的 pid>` 不是 4（2026-11-10 实测 28），
      做完、AI 不再调用之后过一会儿回到 4（断言还掉了）；活动监视器的「App Nap」一栏同样。
- [ ] 设置里连接 Claude 桌面版 → 重启 Claude → 工具列表里有 srtflow 的全部工具（个数 = `MCPToolName` 的条数）。
- [ ] 装上这一版、新开一个 Claude Code 会话（`claude -p` 就行，可以 `--strict-mcp-config --mcp-config` 只挂 srtflow），看它的 MCP 日志
      `~/Library/Caches/claude-cli-nodejs/<会话所在目录，/ 换成 ->/mcp-logs-srtflow/` 里最新的 .jsonl：服务器版本是这一版、**没有**
      「truncated」（截了会写「Server instructions truncated from … to 2048 chars」「Tool "…" description truncated from …」）。
      再让模型照抄总说明的最后两行、用 ToolSearch 加载 edit_clip、generate_media 照抄说明结尾，都不是「… [truncated]」（generate_media
      2026-10-30 起不管存没存 Key 都在清单里）。Claude Code 的截断上限 2.1.296 起是总说明和预先加载的 4,096、按需加载的 16,384（第一节第 6 条），
      SkyCut 自己的上限更严（`CatalogTextChecks`：总说明 ≤ 1,200、名片 ≤ 450）；它哪天改到比这还小，才要跟着改那几个上限。
- [ ] SrtFlow 没开时让 AI 调一个工具：SrtFlow 在后台启动，对话窗口不被挤下去，调用成功；结果最前面一句「SrtFlow was not running,
      so it was just started…」（AI 会重新打开文件夹 / 工程）。
- [ ] 开着一个工程时关掉 SrtFlow 的主窗口（红点 / ⌘W）：App 留在 Dock 里没退出；点 Dock 图标窗口回来、还是那个工程；
      这时让 AI 改一处：窗口被摆回来、改动照样进 ⌘Z；⌘Q 才是真退出（没存过的工程照旧问存不存）。
- [ ] 让 AI 打开一个文件夹、放几段素材：剪辑页被摆到最前面但键盘还在对话框里；每一步时间线滚过去、选中、
      预览跳到那一刻；顶上横幅「Claude 正在剪辑这个工程」。
- [ ] Tell the AI "switch to p2" from Claude Code in Terminal, the Codex app and the Claude desktop app (item 70): the
      three Focus items in [open projects](open-projects.md) section 八.
- [ ] 跟 AI 说「后台做就行」：它调 `set_view background`；之后 SrtFlow 不跳到前面、时间线上的选中和播放头不跟着动，
      改动照样在、⌘Z 照样一步一步退；说「让我看着」后回到看得见。
- [ ] AI 连续改的时候切到别的 App、把它的窗口盖在 SrtFlow 上面：之后 SrtFlow 不再跳到前面（横幅、时间线照样在后面跟着动）；
      停 30 秒以上再让 AI 改（新的一轮）也不跳；让 AI `set_view visible` 才摆到前面一次。
- [ ] ⌘Z 一步退掉 AI 的一个调用；停 30 秒后横幅变成「改了 N 处」，「撤销这一轮」整轮退回，再 ⌘Z 又回来。
- [ ] 一批挪 / 裁两段片段、一批加 / 改两行文字、一批加 / 改两个形状：各自只需一次 ⌘Z / ⇧⌘Z，预览与 get_timeline 一致；
      把每批最后一项改成无效 id，时间线、选择和播放头原样，撤销栈没有多一步；后台模式同样整批生效且不摆窗口。
- [ ] 磁吸开着、打开一个 V1 有缝的工程，让 AI 改几处之后按「撤销这一轮」：V1 的缝和压在上面的旁白、字幕一起回到原位（不是只有音频字幕回去）。
- [ ] SrtFlow 在后台时让 AI 放素材并**带一个字幕文件**、再改几步、再让 AI 生成字幕或翻译、再改几步：`undo` 一步只退掉
      最后那一处（以前从挂字幕 / 字幕回写那一刻起全并成一步）。
- [ ] 按「停止」：在跑的导出被取消，AI 下一个调用收到「用户按了停止」并停下来问你。
- [ ] 导出到已有同名文件：自动加编号（「标题 2.mp4」），不问、没动原来那个。
- [ ] 自己在未命名的工程里剪几刀、不存，再让 AI 新建工程：不问，原来那个被存进 `SkyCut/工程`（AI 说得出存在哪），
      SrtFlow 里**没有**弹任何对话框。
- [ ] 把一个工程改到预览合成无效（本地临时把 `CompositionSlices` 的去重改回按秒、开用户的最小复现工程）再让 AI `look`：
      收到「preview composition is invalid … a SrtFlow bug」的报错，不是一张黑图配「夜空」的描述。
- [ ] 让 AI `transcribe` 一个文件，任务在跑时让它 `new_project`：`get_job` 照样跑到 done；让它 `generate_subtitles` 时
      `new_project`：那个任务是 cancelled（绑工程的才取消）。
- [ ] 让 AI 看 / 听 / 放点名文件夹以外的一个文件：第一次在对话里问；同意之后同一个文件夹里别的文件不再问；
      设置 → 连接 AI 里列着那个文件夹，点「移除」之后再读又会问；退出重开 SrtFlow 仍然记得。
- [ ] 设置里连接 Claude Code / Codex，新开一个会话：用 SrtFlow 的工具不再弹「允许吗」；让 AI 删一个文件时 SrtFlow
      仍在对话里问。以前连过的显示「已连接 · 每次都会问」，再点「连接」之后变成「已连接」。
- [ ] 连接 Claude 桌面版：提示里说去它的连接器设置把 srtflow 的工具设成总是允许；照做之后不再弹。
- [ ] 让 AI 分镜头看一节十几分钟的课（look shots=true）：第一次回任务号，get_job 有进度，完了再调一次按页列出镜头（带幻灯片上的字）；
      再问同一个文件当场就有。
- [ ] 让 AI 一次看二十几个镜头（look files）：图上每格标着文件名，和文字里的标签对得上。
- [ ] 横屏素材放进 9:16 工程、一个人在画面里走动的镜头 fit=fill：预览里人一直在画面里，窗跟着平移、不抖；素材中间换镜头的地方
      窗直接跳过去；导出的成片和预览一样（带关键帧的段走预渲染）。只有风景 / 动物、没有人的镜头：一个固定的窗，不打关键帧。
- [ ] 生成字幕 / 翻译：AI 拿到任务号，用 get_job 等到 done；时间线上的字幕和手动生成的一样。
- [ ] 在一个没存过的工程上让 AI 改一处：`<点名文件夹>/SkyCut/工程` 里马上出现工程文件，窗口标题换成它的名字，
      AI 告诉用户存在哪；没点名文件夹时在「下载/SkyCut/工程」。手动 ⌘⇧S、⌘O、导出面板第一次打开，都不再是「影片」。
- [ ] 翻译到一种没下载过的语言：SrtFlow 跳到最前面、弹出系统的下载框；提示条和 AI 都说「去点下载」；
      下完之后提示变成「点 Done」，翻出来的语言对（原文先被 AI 改写成别的语言也对）。
- [ ] Codex 连接同一套走一遍。设置页每行只有一个按钮：连上了只有「断开」，没连上只有「连接」；Claude Code 找不到
      命令行时那一行只有「复制一段话」，贴进 Claude Code 它自己装好。
- [ ] 同时开两份 SrtFlow（正式版 + 测试版）：各自的 AI 只连自己那份。
- [ ] Doubao Work (section 6; needs a Doubao account with free quota left): in Doubao and in Doubao Work, follow the sheet's
      three steps with "Copy program path" (the Beta's path comes in quotes and the connector runs), paste "Copy message for
      Doubao" into a new 「工作任务 · 本地电脑」: it reads the open projects and the tile shows "Verified this session". In Doubao
      Desktop (Doubao Work.app has no 「对话」), the same text in a 「对话」 answers with the way into a work task, not a web
      search; in a work task without the connector it answers only that, and starts no process. A helper started by a shell, or by a client that only names itself "doubao", reads
      but never verifies. Delete the test connector (「连接器」 count back) and quit the app you opened.
- [x] **Done** 2026-12-05 on the fixed build (`fee50d93`, a staged test app): a live read through Doubao Work.app's own
      connector (com.work.pc.doubao 2.39.17; the helper's parent `McpHelperWorker`) read the open projects in 9 s, including
      a random project name that was in no prompt, and the tile showed "Verified this session" (`get_settings`: `doubaoWork`
      = `verified_this_session`). Doubao Desktop passed the same read that day
      ([case](../bugfixes/2026-12-05-doubao-verified-without-its-connector.md)).
- [ ] 让 AI 用 look 看时间线上有文字、字幕、滤镜、裁切过的一刻：回来的图和预览里那一刻长得一样（文字位置、字幕、
      调色、铺满与否都对得上）；看一个素材文件：6 帧拼成一张、每格标着时刻。
- [ ] On a real project with an impact on a cut (the MCP-66 acceptance: the South Pole fourth draft at 0:28–0:32), have the AI
      `look times=[…] sound=["mix"]` across those seconds: the impact's spike is plainly in one tile's column of the strip, its
      `loudest_at` matches what you hear, and the blue lines sit where the effects start (section 4 item 12).
- [ ] 让 AI 把一段横屏素材 `fit=fill` 放进 9:16：人脸在画面里、没被裁掉一半；带遮幅的素材 `remove_black_bars`
      之后上下的黑边没了。
- [ ] 在访达里选几个视频，跟 AI 说「用我在访达里选中的」：第一次弹「SrtFlow 想要控制访达」，点好之后 AI 拿到的正好是
      选中的那几个；什么都不选、只开着一个访达窗口时拿到的是那个文件夹。点「不允许」时 AI 说得出去系统设置哪儿开。
- [ ] 让 AI 整理点名文件夹（「把企鹅的镜头放进一个文件夹」「删掉 .tmp」）：移动 / 建文件夹直接做；删除先在对话里问，
      同意后进了废纸篓；工程里用到的素材被挪了，预览照样找得到。
- [ ] 给 AI 一份 Word / PDF 讲稿让它读：文字对；给 Pages 文件时它说请你导出 PDF 或 Word。
- [ ] 让 AI 配一首平静的钢琴曲：它用 find_audio 搜、add_clips 带 library_id 放上音频轨；没下载过的先下载（音频库页上
      那一首也变成已下载）；做完它给出署名句，和音频库「署名」页上那一句一字不差。
- [ ] 让 AI 把两段视频压成 720p：压缩页的队列里出现这两条并开始跑，页面右边的设置没被改；`SkyCut/导出` 里是
      `…_compressed.mp4`，再压一次变成 `…_compressed 2.mp4`；AI 报的大小和访达里一致。压缩页里先放一条自己的、不点开始，
      再让 AI 压：AI 说要你先开始或移掉，你那条没被启动。
- [ ] 让 AI 把一个 .srt 烧进对应的视频：字幕的样子和烧录页预览里一样；让 AI 把一批 .srt 转成 .vtt：`SkyCut/导出` 里
      多出同名 .vtt，原来的文件没动。
- [ ] 有原文和译文的工程，让 AI 导出视频再导出字幕文件（export_subtitles，name 用视频的名字）：`SkyCut/导出` 里视频旁边多出
      `<名字>.<语言>.srt` 两份，IINA / VLC 打开视频自动挂上、时间对得上；藏起来的句子不在里面；再导一次是 `<名字> 2.…`，前一套没被盖掉。
      译文是 AI 用 edit_subtitles 手写的（工程没记它的语言）、或原文是 add_clips 导入的 .srt 时，文件名照样带 `.zh-Hans` / `.en`，
      不是不带标签的 `<名字>.vtt`（播放器会把它当成默认字幕）；导出面板「高级」里导同一个工程，名字一样。
- [ ] 让 AI 转写一节课（transcribe）：第一次回任务号、等完再调一次秒回；句子的时间点下去，预览里说的正是那句。
- [ ] 让 AI 把一段口播的停顿缩短、去掉口头禅（cut_speech）：听起来不吞字、不切半个词，停顿处还留一点气口；⌘Z 一步整个回来；
      片段分离过声音时，画面和声音在同样的地方剪。
- [ ] 让 AI 对一条剪过的口播 `listen cuts=true`：切在停顿里的报 in_pause、切进字里的报 on_speech 带词和建议的入出点，照建议 edit_clip 之后再查一遍全是 in_pause；
  没转写过的工程结果里有 `transcript: none…`，转写之后带词。切在一个词的尾音上（哪怕正好是尾音里的低谷）报 on_speech、词是那个词，建议的出点和
  cut_speech 同一刀挪到的地方一样（L16 测试工程第 3 段的尾巴：on_speech、available.、77.75）。
- [ ] 让 AI 先用 listen 量出停顿、再按文字只留几句（cut_speech keep）：每一刀就在 AI 挑的静音处（结果里没有 `moved`），句子开头的字
      没被切掉、也没带进上一句的尾音；故意给一个落在字中间的时间：切口挪进旁边的停顿，`moved` 里说清楚挪到了哪。
- [ ] 让 AI 把几段镜头踩在一首有节奏的配乐上（cut_to_beat）：切点和鼓点对得上；换一首很平的钢琴曲，AI 说拍子不清楚、不踩。
- [ ] 让 AI 用 listen 量一段有停顿的口播：静音段落在停顿上（前后差不过一两个字）；把配乐压到比人声低 15 dB 左右
      之后，预览里听着人声清楚。

- [ ] 让 AI 把一个文件夹剪成整条片子（「剪成 30 秒的推广」「做个电影感的开头」）：它先调 recipes、用一句话说按哪套剪；剪出来的时长、
      节奏、字、滤镜照那一套。你说了别的要求（比如不要音乐）它照你的。
- [ ] 同一个请求里看它是不是照导演手册剪的：动手前先发了一张分镜表（每一拍的作用、镜头、动词、转场、声音）；镜头有长有短、
      转场不是全叠化、不是每个镜头都慢推、字不是都卡在切点上出；导出前说了做了哪几项「交片前再看一遍」。
- [ ] 跟 AI 说「以后都这么剪，存成我的剪辑风格，叫课程推广」：设置 → 剪辑与声音 的「剪辑风格」里出现这一行，「在 Finder 中显示」打开的 .md 读得懂；
      再让它改这一套：废纸篓里有旧的那份；点「删除」之后那一行没了，文件在废纸篓里。
- [ ] Sky Studio styles (item 32, after one is published): with a Pro or trial key, ask for a story trailer from a footage folder.
      AI names the style and its version; Settings → Editing & Voices lists it as "Sky Studio · <version>" between the presets and
      your own, in English, 简体中文 and Español at the default window size. Offline after one read it reads this Mac's copy
      (`cached`, `fetched_at`); asking it to save the style under its own name is refused. With an account without
      `features.recipes` the row says "needs SkyCut Pro" and reading it is refused with what to do. Ask which style and version
      the project uses: `get_timeline`'s `editing_style` names it; after Sky Studio publishes a newer version, reading the style
      again for that project stays on the old one and mentions the newer.
- [ ] 电影开头的上下黑条（实心长方形）：预览和导出的成片里都是整块黑、上下一样高；检查器里「实心」开关打开时线宽那一行消失。
      用 0.16.1 打开这个工程：因为是 v24，它拒绝打开，不会把黑条悄悄变成一圈描边。
- [ ] 让 AI 加一个从 0 滚到 10,000+ 的数字：预览里老虎机滚到位；让它「变回文字」之后画面上留着「10,000+」。
- [ ] 让 AI 给几段画面配中文旁白（subtitles=true）：`SrtFlow/配音` 里一句一个 .m4a，时间线上新开一条音频轨、一句一段；预览里听到的就是
      系统的声音，字幕和声音对得上（停顿之后那一句不早出）、没有句号逗号；⌘Z 一步把旁白和字幕一起退掉。只装了默认质量的声音时，AI 转告
      「去系统设置 → 辅助功能 → 朗读内容 → 系统声音 → 管理声音下载」；下载一个高级的中文女声之后再配，结果里是那个声音。
- [ ] 已经有字幕的地方再配一句带字幕的旁白：原来的字幕不动，AI 说有几句没加；原文轨是中文时配英文旁白：字幕一句不加、AI 说明原因。
- [ ] 设置 → 剪辑与声音 的「SkyCut 配音声音」点下载：进度走完（约两分半）变成「已下载」；中途点「停止」再点下载，从停下的地方接着下。
      之后让 AI 配中文旁白：用的是 SrtFlow 的声音（结果里 quality 是 SrtFlow voice），听起来自然、句尾没有卡顿声、「10,000」读成「一万」；
      字幕对得上。点「删除」之后再配：退回 Mac 的声音，AI 说可以下载 SrtFlow 的声音。
- [ ] 没下载时跟 AI 说「用好一点的声音配」：AI 调 download_voices、告诉你在下，下完接着配。
- [ ] 让 AI 按带货风格剪一段竖屏：它先 `edit_subtitles style`（大字、高亮、margin 0.22）再生成字幕；预览里说到的词变黄、稍微变大，
      导出的成片同一时刻一样；烧录页记住的样式没变；字幕表表头说「这个工程用自己的字幕样式」。
- [ ] 让 AI 用一个烧录用不了的字体（「用苹方」，在没把苹方装进 ~/Library/Fonts 的机器上）：它收到报错和能用的字体表，换一个再设；
      装了的机器上（字体表里叫「蘋方-簡」）说「PingFang SC」也认，结果里回「蘋方-簡」，烧出来是苹方。
- [ ] 让 AI 对一段带中文字幕的课程录屏做 `look text_scan`：报出底部的字幕带和要裁多少；台标报成固定的字（跳角的标「会动」）；
      满屏的字提示 focus=text。然后让它把这段转成 9:16：幻灯片那段按字取景，字比窗宽时它说宽出去多少、问要不要改完整显示。
- [ ] 照 text_scan 的提示裁掉旧字幕后抽几帧（课程录屏 L16 的「三步走」页、L27 的 PDF 页）：旧字幕没了；幻灯片自己贴底边的小字
      会被一起裁掉一截 —— 提示里已经写了，AI 应该看出来并告诉用户，而不是说「干净了」。
- [ ] 让 AI 烧一批外部视频的字幕、给黄色大字：出来的是黄色大字，烧录页的样式和队列里用户自己的条目不受影响。
- [ ] 用 en_male（am_fenrir）配「One. …」「Two. …」「Three. …」这样一字开头的三句：开头没有爆音（2026-09-28 用户听到过）、**后面的话
      也不会变得几乎听不见**（2026-09-29 第一版修法之后就是这样）；同一批里再换 zh_female_warm、en_male_british 各配一句，几句听起来一样响。
      再配几句只有一两个字的（「Go!」「好。」「我们开始吧。」），听着是正常的字、没有杂音。

- [ ] Sky Studio 的生成、旁白、声音库、变声：人工回归清单在 [Sky Studio 的任务](sky-studio-jobs.md)第七节（配音）、第八节（多模型 / 多参考）、
      第十二节（图片）和 [声音库](voice-library.md)各节末尾（花真积分的先请用户批准预算），免费的端到端在 [GUI 冒烟](../testing/gui-smoke-testing.md)四之八；
      upscale 在 [视频 upscale](video-upscale.md)第四节。
      fal 时代那一套（[fal.ai 生成](fal-generation.md) 第十一节）2026-10-28 起只是历史。
- [ ] 录屏（第 45 条）在一台没给过 SrtFlow「屏幕与系统音频录制」的机器上让 AI「录 10 秒屏幕」：macOS 弹一次授权框，AI 说去系统设置哪儿开、退出重开；
      再让它录一次不再弹授权框。照做之后让 AI 录：**不弹任何窗口**，主屏左下角的浮窗倒数 3、2、1 后红点计时，10 秒后自己停；V1 末尾多一段，⌘Z 一步退掉；
      AI 报出文件在 `<点名文件夹>/SrtFlow/录屏/`（中文界面）。
- [ ] 让 AI 录 Safari 的窗口、开麦克风（这台 Mac 第一次让 SrtFlow 用麦克风）：macOS 问麦克风，AI 转告；点允许后开录；成片里只有那个窗口，
      麦克风在自己的一条音频轨上、和视频对齐。让它录屏幕左上四分之一（rect）：录到的正是那一块；让它叫你拖一块（source=drag）：区域框出来、
      SrtFlow 的窗口**没有**跳到前面，拖好按 Record 才倒数。
- [ ] AI 录屏期间让它顺手改时间线（加一句字幕）：SrtFlow 不跳到前面，录出来的画面里没有 SrtFlow 的窗口闪出来。录屏期间让它 open_project：它说先停录屏；
      让它 set_canvas fps=60：报错，帧率没变。
- [ ] countdown=0、让 Claude 一边操作电脑一边录：浮窗只写「Starting…」、不画 0；Claude 的截屏里看不到浮窗，它也没去点左下角。
- [ ] 录屏期间按浮窗的停止：AI 用 get_job 拿到结局（文件、片段 id）。录到一半关掉被录的窗口：结局里有 `incomplete` 和原因，片段照样在时间线上，SrtFlow 没弹框。
- [ ] 录屏中强退 SrtFlow（kill -9）再让 AI 开录：AI 说有上次没收完的录制（报的是保存后叫什么，不是隐藏的临时文件名）、问你怎么处置；这时让它 open_project：
      它说先处置那段（resolve），不是叫它 stop；说「丢掉」时它先在对话里问，同意后隐藏的 .partial 文件在废纸篓里，之后能正常开录。
- [ ] 让 AI 录 3 秒（duration=3）：成片约 3.2 秒（真机首测修之前 3.4–3.7 秒，修之后 3.20 / 3.22 秒）。
- [ ] 一个多月没让 SrtFlow 直接录过屏：macOS 弹它自己的录屏提醒，AI 说请你点允许（结果里带着 macOS 的错误）。
- [ ] 手动开录（Record Screen 按钮）：设置页照旧、浮窗在顶部正中、残缺照旧弹框、记住的目录照旧更新 —— AI 的改动没影响手动录屏。
- [ ] 让 AI 「在 12.0 秒的切点上放一个 whoosh」：时间线上块的最响处压在 12.0 秒、块开头在它前面约 0.55 秒，结果里 `hit_at` = 12.0；同参数再放一次，`SrtFlow/音效` 里不多出文件（第 43 条）。

- [ ] 两个 Claude Code 会话（或 Claude Code + Codex）连同一个 SrtFlow：A 打开工程甲改几处；B 打开工程乙；A 再让它加一段字：
      A 收到「another AI session (…) switched SrtFlow to another project」、两个工程的路径、「Nothing was changed」，工程乙里没有多出字；
      A 问你之后 `open_project` 甲再加，字进了甲。你自己在界面上 ⌘O 换一个工程，A 再改：说的是「the user switched」。
      退出重开 SrtFlow 后 A 再改：说「SrtFlow was restarted」，不往空的 Untitled 里放东西。

- [ ] App 卡住（模拟：`kill -STOP <SrtFlow 的 pid>` 冻住整个进程，测完 `kill -CONT`）时让 AI 改一处：两分钟内回「does not answer at all」，
      不是一句 errno；`kill -CONT` 之后它查过 get_timeline 才重做，那一步没有做两遍。真的主线程卡死（导出卡死那种）由 CI 的假 App 守着：
      约半分钟回「not responding … stuck for …」。
- [ ] 关掉主窗口、`set_view background`，让 AI 改一处：窗口开回来但在别的 App 的窗口后面、前台 App 没变；改动照样能 ⌘Z。看得见时开回来在最前面、
      键盘仍在原处。强退 SrtFlow 后让 AI 接着做：拉起来之后它照提示重新 open_folder / open_project / set_view，不再叫你去开窗口。

## 九、已知不足（第一期）

- 「一轮」按 30 秒没动静划分：AI 想得久会被切成两轮。
- 「撤销这一轮」换回的是整条时间线：这一轮里用户自己动过的也会一起退回。
- 压缩 / 烧录的进度在各自工具页；从工作台「更多」打开。AI 起的任务不会把主窗口切到那一页。
- 音效：写这一条时（2026-09-28）音效库还没做；2026-09-30 起有音效库（`find_audio kind=sound_effect`）和本机合成（第 43 条），
  两边都没有的真实声音存了 Sky Studio 的 Key 才能生成（`generate_media` 的 `sound_effect`，花积分）。
- 转写要 macOS 26（SpeechAnalyzer）；macOS 15 上 transcribe 报「需要 macOS 26」，cut_speech 只能删停顿和按时间剪。
- 鼓点对很平、没有鼓的音乐不可靠（照实说「拍子不清楚」）；小节头是猜的（四种相位里起音最强的那个）。
- Claude 桌面版的「总是允许」只能用户自己在它的界面里设，Claude 更新之后可能被重置（官方已知问题）。
- 叠化认不出镜头切换（照一个镜头算）。描述一页 24 个镜头要十几二十秒：关键帧稀的长课（10 秒一个），每个镜头的中间帧都要
  从关键帧解起。扫描本身 M1 上 1440p 约 17 倍速。
- 跟拍只跟人（动物、车走动时是固定的窗）、只平移不缩放。
- ChatGPT 聊天框连不上（只认网上的地址），用 Codex 代替；DeepSeek / Qwen 放第二期。
- 录屏（第 45 条）：macOS 约 30 天一次的录屏提醒关不掉（只有 MDM 能关）；AI 的截屏看不见控制浮窗（放在左下角、说明里提醒，还是有被点到的可能）；
  按比例给区域时 AI 没看见屏幕（要框住某个界面就录那个窗口，或者叫用户拖）；整屏录到的就是屏幕上的样子（SrtFlow 的窗口在前面就会录进去，和手动一样）；
  授权刚生效、进程里第一次录时，电脑声音可能比画面晚 1 秒开始，被报成不完整（真机首测 7 段里有 1 段，之后都在 0.05 秒以内；0.5 秒的容差没动）。
- 配方卡进 App 的只有英文；中文稿在 docs 里，两份要手动保持一致（改剪辑风格先改中文稿）。
- 音乐库 79 首几乎都是氛围、古典、钢琴，带货和 vlog 要的轻快配乐很少；卡里写了找不到就不放、请用户给一首自己的。
- macOS 自带的默认质量声音比较机械（2026-09-28 本机中文只有默认的婷婷）；好的声音要用户自己在系统设置里下载。语速表是在 macOS 26 上量的，
  系统升级后可能要重量。
- 几个会话共用一个 App（第 46 条）：Claude 桌面版的几个对话共用一个小程序（它只起一份 MCP 服务器），在它里面算一个会话 ——
  协议里没有对话号可用；Claude Code、Codex 每个会话各起一个小程序，分得开。Claude Code 的子代理和主会话共用一个小程序：「最后打开的那个」
  是它们共用的，所以子代理要一直带 `project`（总说明的 `project` 参数说明、`open_project` 的 `next_step` 都这么说）。
- App 卡住的时候（第三节）：要卡满 30 秒才判卡死（之前的调用照常等）；卡住时已经在做的那一步可能缓过来后照做完（如实说「在做」）；
  老 App 不认「探一下」，只能等满两分钟、说不出主线程怎样。窗口晚到 8 秒那一次是内存吃紧时的竞态，空闲的机器上复现不出来。
