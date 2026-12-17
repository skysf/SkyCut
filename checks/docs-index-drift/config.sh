#!/usr/bin/env bash
# checks/docs-index-drift.sh 的一节：小节的名单和几个数。
#
# **不单独跑**：由 docs-index-drift.sh 和它的自测（self-test.sh）用 `source` 装进来，两边用同一份 ——
# 自测照这几个数打边界（改了数不用改自测）；它造的最小副本里小节的标题是照这份名单抄的，改了名单要同步改
# self-test.sh 的 make_base（不改的话基线场景先红）。
# 规矩本身见 docs/architecture/doc-indexes.md 第二节。

# shellcheck disable=SC2034  # 这几个变量由 source 它的脚本用

# ── 数字（2026-11-13 定的，那天定了三回）────────────────────────────────
#   · 收短索引那次：400 份文档、约 153 KB（最长的一条索引 303 字节），上限 58,000 + 250 × 400 = 158,000。
#   · Bug 案例的索引搬去 docs/bugfixes/INDEX.md 之后：AGENTS.md 100,067 字节，docs/bugfixes/ 以外 137 份文档。
#     基数 = 100,067 − 250 × 137 = 65,817，加余量取整到 71,000：上限 105,250，余量 5,183 字节。
#     余量留给新案例在必读表里加的链接：案例不算进文档数，上限不跟着它涨，可修 bug 的人常要在必读表那一行加一个
#     案例链接。表里当时 103 个案例链接，平均 112 字节（含顿号）；10-14 到 11-13 这 30 天新写了 118 份案例，22 份链进了
#     必读表，约 2.5 KB / 月。余量 ≈ 35 个这样的链接（约 3.9 KB，照这个速度约一个半月）+ 约 1.2 KB 规则和左列的零碎改动。
#     用完了照下面「超了怎么收」收，别抬基数。
#   · 复审之后（条目识别能绕过去，docs/bugfixes/2026-11-13-index-entry-limit-bypassed.md）：400、71,000、250 都没动；
#     新加 INTRO_MAX_LINES —— 那时条目以外的行最多的是「Bug 修复案例索引」一节的 4 行（一段话 + 三条要点），留一行。
#   · 2026-12-17 (the user: AGENTS.md is only a table of contents): the four lists left AGENTS.md (108,807 bytes then,
#     against 71,000 + 250 × 156 = 110,000), so the formula went. A doc's index line is now in its folder's INDEX.md (400
#     bytes an entry, no cap on the file: it grows with the docs it lists), and the three files read whole got fixed caps,
#     each its size that day plus a margin (SIZE_CAPS below):
#       AGENTS.md 11,929 → 13,000. The rules in one or two sentences each, with links; read by every session, so the margin
#         is about one more rule (about 1.1 KB, what PR #615 changed in「合并与分支」), not room for a list.
#       docs/must-read.md 42,954 → 47,000. The same margin as 2026-11-13's (about 5 KB then; 4,046 bytes now): almost 40 new
#         case links of about 107 bytes (the 112 bytes of 11-13 less the "docs/" each link lost), about a month and a half
#         at that day's pace. It used to be paid out of AGENTS.md's cap; without a cap of its own nothing would bound it.
#       docs/testing/checks.md 21,363 → 23,000: about ten new checks of about 170 bytes; details go to the catalog.
# 超了怎么收（2026-11-13 用户定），只有两种：① 摘要挪进它指向的文档；② 撤掉必读表里的旧案例链接，但**只许撤这一种**：
#   同一行链着的架构文档已经写了那条规矩，并且那份架构文档里链着这份案例 —— 规矩和案例都还找得到，只是不在入口上重复；
#   案例本身照旧留在 docs/bugfixes/INDEX.md。别的链接（规矩只写在案例里的、架构文档没链它的）不许撤；这几个数也不许抬。
#   Since 2026-12-17 ① is the way for AGENTS.md (a rule's detail into the doc that owns it) and for the checks (a check's
#   detail into docs/testing/check-catalog.md); ① and ② for the must-read table. None of the caps is raised.
ENTRY_MAX_BYTES=400       # 索引小节里每一行（条目、表格行、说明、小标题）
INTRO_MAX_LINES=5         # 每个索引小节里条目以外的行（说明、小标题、表头）
# Whole-file caps in bytes, one "path cap" per line (since 2026-12-17; the numbers' reasons are above).
SIZE_CAPS="AGENTS.md 13000
docs/must-read.md 47000
docs/testing/checks.md 23000"

# ── 不设单条上限的索引文件（2026-12-17 起）────────────────────────────
# The two indexes that moved out of AGENTS.md on 2026-12-17 and have **no per-line limit**: the must-read table (a row
# carries a string of search words and several docs' links and one or two hard rules; a per-row limit only makes people
# cut the search words, as the 2026-11-13 review's F2 did) and the checks (one line per script). The whole file follows
# the free sections' rules (lines.sh). Each must exist (AGENTS.md sends every task to them); renaming one means renaming
# it here, in AGENTS.md and in the self-test's minimal copy. One "path content" per line: the content the file must
# still hold (Codex CXSLIM1: a heading or an intro alone passed every other rule): rows = at least one table row with a
# link, checks = at least one list item that starts with inline code (a check's line).
FREE_FILES="docs/must-read.md rows
docs/testing/checks.md checks"

# ── AGENTS.md 小节的名单 ──────────────────────────────────────────────
# 标题要和 AGENTS.md 里一字不差：改了标题就同步改这里。名单里的每一节在 AGENTS.md 里都要正好出现一次，
# 对不上守卫先说找不到它，不会悄悄换一种管法。

# 不设单条上限的小节，只受整份上限：都是规则本身和指路的表（since 2026-12-17 the must-read table and the checks are
# FREE_FILES above, and「Where to look」points to every index file）。
FREE_SECTIONS="## 唯一入口约定
## 开始任务前
## 全局规则（必须遵守）
## 文档目录职责
## Where to look"

# 索引小节：一条索引一行。名单以外新加的「## 」小节也按索引小节管；名单里的这一节不许悄悄没了
# （去掉标题，下面的条目就并进上一节 —— 要是上一节不设上限，每条 400 字节就管不到它们了）。Since 2026-12-17 the
# other indexes are each folder's INDEX.md, so a doc listed here as well is listed twice (dup_entry in judge.sh).
INDEX_SECTIONS="## 根目录文档"
