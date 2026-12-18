# AGENTS.md — 统一协作入口与文档索引

本文件是本仓库**唯一的代理协作规则入口**，适用于 Claude、Codex、Kimi、Gemini、
Copilot 等所有 AI 代理、它们委派的子代理，以及人类贡献者。作用域覆盖整个仓库。

这里只保留两类内容：**必须全局遵守的规则**和**按任务查文档的索引**。设计细节、
历史事故、实施过程和操作步骤分别放在 `docs/` 的对应目录，不在这里展开。
Since 2026-12-17 the indexes themselves live under `docs/` too (user: 「AGENTS.md 只是一个目录索引，细节在单独的 docs 里面」):
the must-read table, the checks and each folder's `INDEX.md`, opened when a task needs them (「Where to look」 below). Every
session reads this file whole, so a rule here is one or two sentences and a link to the doc that holds the rest.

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
   自动换成原生 arm64、用和 CI 一样的 `/bin/bash`；搬代码 / 改名之后尤其要跑。完整的 `scripts/check-all.sh` 交给 CI：
   每个 PR 上 5 台 runner 全跑，绿了才合（2026-11-04 用户定）。别在 Rosetta 下、别用 PATH 上的 `bash` 跑检查
   （[本地怎么跑检查](docs/build/build-and-packaging.md)）；每项检查管什么：[构建与检查入口](docs/testing/checks.md)。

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
- When CI gives no answer for a shard (cancelled with no steps, or queued over 10 minutes), that shard runs on this Mac
  within its load limits and the PR merges on the local result (user, 2026-12-19); a shard CI ran red is fixed, never
  replaced by a local run: [Build and packaging](docs/build/build-and-packaging.md#when-ci-gives-no-answer-the-local-fallback).
- Who writes, who reviews, review rounds by risk, real smokes, fix-round caps: [Code review rounds](docs/testing/code-review.md).
  In short: by default Claude Opus 5.5 at max writes and Codex gpt-6.3-astra at xhigh only reviews (user, 2026-12-17),
  every change's first round (docs-only: the coordinator reads it); one problem gets at most three fix rounds (user,
  2026-12-17): at the third, roll that part back for a new design or make it the last and move on.
- 往索引、必读表、名单里加的那一行放在最后一个 commit；同一行、同一块的几件事别同时开 PR。
- 合进 main 不等于发给用户：发版（打 tag、`gh release create`、DMG）仍然另外拍板。

### Long sessions (user, 2026-12-18)

- A session compacted twice hands its task to a new window before a third compaction. At its next safe point it writes a
  handoff note, opens a new cmux window with the same model and effort that reads the note and carries on, checks that it
  took over, then closes its own window: [Session handoff](docs/architecture/session-handoff.md).

### 官网本地预览与部署成本（2026-11-04 用户定）

- 官网开发与验收只在本地预览（在 `website/` 运行 `npm run dev`）；禁止为了预览运行 `vercel deploy`、`vercel --prod` 或云端
  Redeploy，也不创建、刷新云端 Preview 部署，功能分支和 PR 不得触发 Vercel 构建；只有最终 PR 的 CI 通过并合并到 `main` 后，
  才由合并后的 `main` 提交触发官网部署。细节见 [SkyCut 官网](docs/architecture/skycut-website.md)「运行与部署」。

### 打包与签名（2026-10-03 起；Developer ID since 2026-11-26）

- DMG 使用脚本生成的六语 Retina 安装引导背景和固定 Finder 布局，不带旧 txt；正常打包不自动控制 Finder：
  [构建与打包](docs/build/build-and-packaging.md)「DMG 安装窗口」。
- User builds (official and Beta) and releases are signed only with the Developer ID
  `Developer ID Application: TIANYU LU (26TVX3S9FR)`, pinned by SHA-1, with the hardened runtime, and notarized and stapled,
  only through `scripts/signing/`. An ad-hoc build (`SKYCUT_ALLOW_ADHOC=1`, building from source) is **never installed for the
  user or released**. Never sign with another team; renew before 2027-12-25; never ask for, handle or print the password of
  the notary profile `notary-26TVX3S9FR`: [签名与系统权限](docs/architecture/code-signing-and-permissions.md).
- One SkyCut and one SkyCut Beta (user, 2026-11-19): only `/Applications/SkyCut.app` and `/Applications/SkyCut Beta.app` stay
  installed; a local install, only when the user asks, replaces one while it isn't running (never quit the user's copy) and
  deletes the old bundle; test, smoke and probe bundles are never installed and are unregistered and deleted when the run
  ends; the LaunchServices database is never reset: [Build and packaging](docs/build/build-and-packaging.md#installed-copies-on-the-developer-mac).

### 名字（2026-10-18 起）

- 产品名 **SkyCut**（原名 SrtFlow；仓库里、`docs/` 里出现的 SrtFlow 指的就是它，代码名沿用 SrtFlow）。给用户和 AI 看的文字写 SkyCut；
  bundle id、UTType、数据文件夹、UserDefaults 的键、钥匙串、AI 通道、环境变量这些**身份类的名字永远沿用 SrtFlow**（改了用户的授权、
  设置和数据就丢了），新加同类东西照旧用老前缀：[产品名与代码名](docs/architecture/product-name.md)（`checks/product-name.sh` 钉住）。
- **Sky Studio 的 Google Cloud 项目只有一个**：项目 ID `gen-lang-client-0288826272` 就是控制台里显示名为 `1st-gemini-project` 的那个
  （用户 2026-11-10 确认；这个问题已经被问过很多次）。Sky Studio 生产的 Vertex / Gemini 调用、凭据里的 `project_id`、账单和配额说的
  都是它。文档、日志里看到这两个名字，**不要再问用户是不是同一个项目**。

### 语言

- English: GitHub text (commits, branches, PRs, issues, releases, Actions) and, from 2026-11-16 (user's call), all new code comments and doc text, AGENTS.md and check messages included. Existing Chinese isn't translated.
- Bilingual: README. Chinese: reports to the user.

### 工程原则

1. **轻量化优先。** 优先复用 macOS 原生能力，不随意引入第三方依赖；自写合成器、自建文件管理等重量级方案先征得用户同意
   （既有决策：界面上的文件管理交给 Finder，混合模式不自建 Metal 合成器）：[写代码的规范](docs/architecture/coding-standards.md)第七节。
2. **复用优先，抽象克制。** 同一模式出现第二次时才抽成共享组件，没有真实第二用例时不提前制造泛型和框架（同一份规范第三节第 5 条）。
3. **代码要模块化，单文件不许太长**（2026-09-24 用户定，**写代码前必读** [写代码的规范](docs/architecture/coding-standards.md)）：
   一个文件只管一件事；单文件目标 ≤ 400 行、超过 600 行就红（Swift / shell / Python，测试和检查脚本也算：`checks/source-file-size.sh`），
   超了就拆、不许靠删注释挤行凑数；老文件的基线只许降不许涨。

### 验证纪律

- 不得把“命令没执行到”“依赖缺失后跳过”或“只测了纯函数、生产路径没接上”报告为
  通过；检查脚本必须以非零退出码暴露失败。
- GUI 冒烟不在 `scripts/check-all.sh` 里：涉及真实窗口、系统权限或手势时，另按 [GUI 冒烟流程](docs/testing/gui-smoke-testing.md) 执行。
- 修改 shell 脚本前，先读
  [构建版本与 shell 陷阱](docs/bugfixes/2026-08-06-build-version-and-shell-traps.md)。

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
