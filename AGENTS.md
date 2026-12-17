# AGENTS.md — 统一协作入口与文档索引

本文件是本仓库**唯一的代理协作规则入口**，适用于 Claude、Codex、Kimi、Gemini、
Copilot 等所有 AI 代理、它们委派的子代理，以及人类贡献者。作用域覆盖整个仓库。

这里只保留两类内容：**必须全局遵守的规则**和**按任务查文档的索引**。设计细节、
历史事故、实施过程和操作步骤分别放在 `docs/` 的对应目录，不在这里展开。
Since 2026-12-17 the indexes themselves are under `docs/` too (「Where to look」 below): the must-read table, the checks and
each folder's `INDEX.md`, opened when a task needs them.

## 唯一入口约定

- 所有代理开始工作时都只读取本文件作为仓库规则；委派子代理时也必须传递本文件的
  约束，不能为不同模型维护不同版本。
- 不得新建 `CLAUDE.md`、`CODEX.md`、`KIMI.md`、`GEMINI.md`、嵌套
  `AGENTS.md`、`.cursorrules`、`copilot-instructions.md` 等第二套规则入口。
- 工具自己的本地配置只能存权限、Hook 等运行设置，不得复制或改写项目规则。
- 新的细节规则应写进 `docs/architecture/` 等对应文档，并在那个文件夹的 `INDEX.md` 补一行；不要把
  本文件重新堆成实施记录或索引。

## 开始任务前

1. 先读下方“全局规则”。
2. 打开 [按修改范围选必读文档](docs/must-read.md)，定位任务，动代码前读完对应文档。
3. 计划文档记录目标和背景；已实施功能的真实状态优先看实施报告、现有代码和检查
   结果。若三者冲突，不要静默猜测，应在本次改动中同步过期文档或明确报告冲突。
4. 修改后、推之前跑 `scripts/check-local.sh <和改动直接相关的检查>`：全部扫描守卫 + 点名的那几项，一项一项跑，
   自动换成原生 arm64、用和 CI 一样的 `/bin/bash`。完整的 `scripts/check-all.sh` 交给 CI：每个 PR 上 5 台 runner
   全跑，绿了才合（2026-11-04 用户定）。

## 全局规则（必须遵守）

### Bug 修复、守卫与文档

1. 修 bug 之前、碰到眼熟的症状时，先在 [Bug 修复案例索引](docs/bugfixes/INDEX.md) 里按关键词搜一遍，有同类案例就先读它。
   修复任何 bug 后，必须按 [Bugfix 模板](docs/bugfixes/TEMPLATE.md) 在 `docs/bugfixes/` 新增 `YYYY-MM-DD-<slug>.md`，
   完整记录“症状 → 根因 → 修复 → 验证 → 教训”，并在那份索引里按文件名里日期后面那一段的字母序补一行。
2. 自动化能覆盖的 bug，必须在对应 check 中加入一条修复前会失败的回归守卫，并做
   **反向验证**：临时撤掉修复，确认守卫确实变红，再恢复修复。没红过的守卫不能算
   验证。
3. 自动化够不着的行为（例如手势手感、TCC、系统 UI）必须写入对应架构文档的人工
   回归清单，并在发版前实机验证。
4. 案例中形成的长期约束（“这里只能这样做”）必须另写或更新
   `docs/architecture/` 文档，再由案例链接过去，不能只留在一次性事故记录里。
5. 其他新文档归入 `docs/` 对应分类，并在那个文件夹的 `INDEX.md` 补一行（一份文档只在它自己文件夹的索引里列一次）；
   能更新既有文档时不要另造一份相互竞争的说明。**补索引不是礼节，是必需**：别的代理只读本文件和它指向的索引，
   索引里没有的文档它们永远不会打开 —— 由 `checks/docs-index-drift.sh` 钉住（漏一份或留一条死链就红）。

### 合并与分支（2026-09-29 用户定；merge slot since 2026-11-20）

- From a branch to main, step by step: "Author procedure" under "Merge slot" in
  [Build and packaging](docs/build/build-and-packaging.md). In short: one PR per block that can go live alone, in
  several small commits, started from the newest main and pushed when the block is done (user, 2026-12-17); label it
  `merge-slot` once its review clears it (at once if none is pending) and the slot merges it after a green run. Never
  squash, never merge red; don't merge it yourself unless the task says so; PRs that change `.github/workflows/` are
  merged by hand once green. Done when it is MERGED.
- Who writes, who reviews, review rounds by risk, real smokes, fix-round caps: [Code review rounds](docs/testing/code-review.md).
  In short: by default Claude Opus 5.5 at max writes and Codex gpt-6.3-astra at xhigh only reviews (user, 2026-12-17),
  every change's first round (docs-only: the coordinator reads it); one problem gets at most three fix rounds (user,
  2026-12-17): at the third, roll that part back for a new design or make it the last and move on.
- 往索引、必读表、名单里加的那一行放在最后一个 commit；同一行、同一块的几件事别同时开 PR。
- 合进 main 不等于发给用户：发版（打 tag、`gh release create`、DMG）仍然另外拍板。

### 官网本地预览与部署成本（2026-11-04 用户定）

- 官网开发与验收只在本地预览：在 `website/` 运行 `npm run dev`，使用本机地址查看；文案、配色、布局、交互调整不发布到 Vercel。
- 禁止为了预览运行 `vercel deploy`、`vercel --prod` 或云端 Redeploy，也不创建、刷新云端 Preview 部署。功能分支 push、PR 创建和更新均不得触发 Vercel 构建。
- 只有最终 PR 的 CI 通过并合并到 `main` 后，才允许由合并后的 `main` 提交触发官网部署；不从本地未合并工作区上传，不用反复部署替代本地验收。
- 本地命令、API 验证和部署分支配置见 [SkyCut 官网](docs/architecture/skycut-website.md)。官网上线与 Mac App 发版分别管理。

### 打包与签名（2026-10-03 起；Developer ID since 2026-11-26）

- DMG 使用脚本生成的六语 Retina 安装引导背景和固定 Finder 布局，不带旧 txt；正常打包不自动控制 Finder。
  生成 / 模板更新和真挂载验收见 [构建与打包](docs/build/build-and-packaging.md)「DMG 安装窗口」
  （含 macOS 26.5.2 仍沿用用户路径栏 / 状态栏偏好的实测限制；不能把模板字段关闭当成实机已隐藏）。

- User builds (official and Beta) and releases are signed only with the Developer ID
  `Developer ID Application: TIANYU LU (26TVX3S9FR)` (user, 2026-11-25), pinned by SHA-1 in `packaging/signing-identity.sha1`,
  with the hardened runtime, and notarized and stapled: `scripts/build-app.sh` and `build-beta-app.sh` do it only through `scripts/signing/`
  and stop without that Developer ID. A build made with the opt-out `SKYCUT_ALLOW_ADHOC=1` (ad-hoc, not notarized: building from
  source) is **never installed for the user or released**: macOS takes each ad-hoc build for another app and drops its grants.
- The signature names the team, not the certificate, so new builds and a renewed certificate of the team are expected to
  keep every grant (to be confirmed on the next installs; the keychain asks once more first).
  Renew before 2027-12-25 and update the pin; never sign with another team. Notarization uses the keychain profile
  `notary-26TVX3S9FR` (one for all of the user's apps), which the user creates: never ask for, handle or print its password.
  The first Developer ID build asks for the grants once more (accepted: no external users). The old self-signed identity in
  `~/.config/srtflow/signing/` stays untouched as a backup; nothing uses it. 细节见 [签名与系统权限](docs/architecture/code-signing-and-permissions.md)。
- One SkyCut and one SkyCut Beta (user, 2026-11-19): only `/Applications/SkyCut.app` and `/Applications/SkyCut Beta.app` stay
  installed; a local install, only when the user asks, replaces one while it isn't running (never quit the user's copy) and
  deletes the old bundle; test, smoke and probe bundles are never installed and are unregistered and deleted when the run
  ends; the LaunchServices database is never reset: [Build and packaging](docs/build/build-and-packaging.md#installed-copies-on-the-developer-mac).

### 名字（2026-10-18 起）

- 产品名 **SkyCut**（原名 SrtFlow）。仓库里、`docs/` 里出现的 SrtFlow 指的就是它：代码名沿用 SrtFlow（模块、目录、类型名）。
- 给用户和 AI 看的文字写 SkyCut；bundle id、UTType、数据文件夹、UserDefaults 的键、钥匙串、AI 通道、环境变量这些**身份类的名字
  永远沿用 SrtFlow**，改了用户的授权、设置和数据就丢了。新加同类东西照旧用老前缀。由 `checks/product-name.sh` 钉住，
  细节见 [产品名与代码名](docs/architecture/product-name.md)。
- **Sky Studio 的 Google Cloud 项目只有一个**：项目 ID `gen-lang-client-0288826272` 就是控制台里显示名为 `1st-gemini-project` 的那个
  （用户 2026-11-10 确认；这个问题已经被问过很多次）。Sky Studio 生产的 Vertex / Gemini 调用、凭据里的 `project_id`、账单和配额说的
  都是它。文档、日志里看到这两个名字，**不要再问用户是不是同一个项目**。

### 语言

- English: GitHub text (commits, branches, PRs, issues, releases, Actions) and, from 2026-11-16 (user's call), all new code comments and doc text, AGENTS.md and check messages included. Existing Chinese isn't translated.
- Bilingual: README. Chinese: reports to the user.

### 工程原则

1. **轻量化优先。** 优先复用 macOS 原生能力（AVFoundation、AppKit、SwiftUI），
   不随意引入第三方依赖。需要自写合成器、自建文件管理等重量级方案时，先征得用户
   同意。既有产品决策：界面上的文件管理交给 Finder（AI 只在用户开口时帮忙整理点名文件夹里的文件；请求批准模式下删除先问，全部权限直接执行并通知，均进废纸篓，
   见 [MCP 方案](docs/plans/2026-09-27-mcp.md) 第 23、24 条）；混合模式不为此自建 Metal 合成器。
2. **复用优先，抽象克制。** 同一模式出现第二次时，按仓库现有粒度抽成共享组件；
   没有真实第二用例时不提前制造泛型和框架。参考：`ResizableFrameBox`、
   `LenientCodableEnum`、`liveApply` / `perform`。
3. **代码要模块化，单文件不许太长**（2026-09-24 用户定的规范，细则见
   [写代码的规范](docs/architecture/coding-standards.md)，**写代码前必读**）：
   - 一个文件只管一件事，新类型、新功能默认开新文件；文件开头写清它管什么、不管什么。
   - **单文件目标 ≤ 400 行，超过 600 行就红**（Swift / shell / Python，测试和检查脚本
     也算）：`checks/source-file-size.sh`。超了就拆，不许靠删注释、挤行凑数。
   - 当时就超了的老文件登记在 `checks/source-file-size-baseline.txt`，**行数只许降不许涨**：
     往里加代码就在同一次改动里拆出等量的行；变短了跑 `checks/source-file-size.sh --update`
     把基线改小。可以顺手拆出职责独立的部分，但不要借题做一次性大重构。
   - 拆的时候优先抽出**有名字的顶层类型**（纯值、接口窄、自检能单独编），不要给
     `VideoEditProject`、`TimelineState` 这种大对象再开一个只有 extension 的文件。

### 验证纪律

- 不得把“命令没执行到”“依赖缺失后跳过”或“只测了纯函数、生产路径没接上”报告为
  通过；检查脚本必须以非零退出码暴露失败。
- `scripts/check-all.sh` 是 CI 的统一总入口（本地也能全跑，不再要求）。GUI 冒烟不在其中，涉及真实窗口、
  系统权限或手势时，另按 [GUI 冒烟流程](docs/testing/gui-smoke-testing.md) 执行。
- 修改 shell 脚本前，先读
  [构建版本与 shell 陷阱](docs/bugfixes/2026-08-06-build-version-and-shell-traps.md)。
- **推之前跑 `scripts/check-local.sh`**（它先跑 `scripts/check-guards.sh`：全部 `checks/*.sh` 扫描守卫 + `scripts/check-mcp.sh --scans-only` 编译之前的扫描，原生 arm64 约一分钟、不编译；
  再跑你点名的检查）。**别在 Rosetta 下、别用 PATH 上的 `bash` 跑检查**：Rosetta 下全部守卫要 6–7 分钟、笔记本烫；PATH 上的 bash 是
  Homebrew 的 5.x，和 CI 的 `/bin/bash` 3.2 不是一个解析器（2026-11-05 之前用户的 M1 上它还是 Intel 版、连 Claude Code 的命令 shell
  都被它带进 Rosetta，[本地怎么跑检查](docs/build/build-and-packaging.md)）。搬代码 / 改名之后尤其要跑：守卫按文件名找
  接线，挑着跑几条漏掉的那条只会在 CI 上红（[PR #132 首跑](docs/bugfixes/2026-10-01-pr132-first-ci-run-guard-in-moved-insert.md)，
  同一个坑第三次）。

## 文档目录职责

| 目录 | 放什么 | 不放什么 |
| --- | --- | --- |
| `docs/architecture/` | 已生效的长期约束、数据合同、回归清单 | 一次性修复流水账 |
| `docs/bugfixes/` | 可复盘的 bug 案例与验证证据 | 尚未实施的设想 |
| `docs/plans/` | 功能方案、产品决策、阶段计划 | 冒充当前实施状态 |
| `docs/reports/` | 实施进度、实测结果、偏差和阻塞 | 通用架构规则 |
| `docs/build/` | 构建、打包和产物验收 | 功能设计 |
| `docs/testing/` | 测试与人工冒烟流程 | 某一次 bug 的完整经过 |

## Where to look

| What you need | Open |
| --- | --- |
| The docs to read before changing a piece of code | [按修改范围选必读文档](docs/must-read.md) |
| Every check in one line, which to run, where a new one goes | [构建与检查入口](docs/testing/checks.md); what each one verifies: [检查细目](docs/testing/check-catalog.md) |
| Long-term constraints, data contracts, manual regression lists | [架构与长期约束索引](docs/architecture/INDEX.md) |
| Plans and the user's decisions | [方案索引](docs/plans/INDEX.md) |
| Implementation reports and measurements | [报告索引](docs/reports/INDEX.md) |
| Building, packaging, releases, CI, asset pipelines | [Build docs](docs/build/INDEX.md) |
| Testing, smokes, code review | [Testing docs](docs/testing/INDEX.md) |
| Bug cases: search them by keyword before fixing a bug | [Bug 修复案例索引](docs/bugfixes/INDEX.md) |
| How an index line is written, and the size caps | [文档索引怎么写](docs/architecture/doc-indexes.md) |

## 根目录文档

- [README.md](README.md) — 面向使用者的中英双语项目介绍。
- [SrtFlow-Requirements.md](SrtFlow-Requirements.md) — 产品需求与技术结论总表。
