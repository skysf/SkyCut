#!/usr/bin/env bash
# checks/docs-index-drift.sh 自测的场景（二）：条目和小节的形状 —— 索引里一条索引只有一种写法
# （AGENTS.md 的索引小节和别的文件夹的 INDEX.md 另许成形的表格），摘要不能换一种写法塞回来。
#
# **不单独跑**：由 self-test.sh 用 `source` 装进来（见 scenarios-links.sh 开头）。
# 标着 D6R-06 的是 Codex 2026-11-13 审查时实跑出来的输入；标着 F4 的是同一天上一轮复审绕过去的写法。
# Since 2026-12-17 the entries these scenarios bend are in docs/architecture/INDEX.md (X): what AGENTS.md's index
# sections were then, each folder's INDEX.md is now.
# shellcheck disable=SC2016,SC2154

GROUP="shapes"
MANGO="docs/bugfixes/2026-01-05-mango-case.md"
LONG="$(fill_to 390 '摘要')"

# ── 每行的字节数、说明的行数 ──
s_entry_bytes() { edit swap "${X}" "${E_BETA}" "$(fill_to "$1" '- [Beta](beta.md) — ')"; }
scenario green - "INDEX.md 的条目正好 ${ENTRY_MAX_BYTES} 字节（含汉字）" s_entry_bytes "${ENTRY_MAX_BYTES}"
scenario red long "INDEX.md 的条目多 1 字节" s_entry_bytes $((ENTRY_MAX_BYTES + 1))
RUN_LOCALE=en_US.UTF-8 scenario green - "正好 ${ENTRY_MAX_BYTES} 字节，在 en_US.UTF-8 下跑（数的是字节不是字）" s_entry_bytes "${ENTRY_MAX_BYTES}"
RUN_LOCALE=en_US.UTF-8 scenario red long "多 1 字节，在 en_US.UTF-8 下跑" s_entry_bytes $((ENTRY_MAX_BYTES + 1))
s_case_bytes() { edit swap "${B}" "${E_MANGO}" "$(fill_to "$1" '- [2026-01-05 芒果案例](2026-01-05-mango-case.md) — ')"; }
scenario green - "Bug 案例索引的条目正好 ${ENTRY_MAX_BYTES} 字节" s_case_bytes "${ENTRY_MAX_BYTES}"
scenario red long "Bug 案例索引的条目多 1 字节" s_case_bytes $((ENTRY_MAX_BYTES + 1))
s_root_bytes() { edit swap "${A}" "- [README.md](README.md)" "$(fill_to "$1" '- [README.md](README.md) — ')"; }
scenario green - "AGENTS.md 索引小节的条目正好 ${ENTRY_MAX_BYTES} 字节" s_root_bytes "${ENTRY_MAX_BYTES}"
scenario red long "AGENTS.md 索引小节的条目多 1 字节" s_root_bytes $((ENTRY_MAX_BYTES + 1))
s_intro() {  # 架构索引原来有标题和 1 行说明（a whole INDEX.md is one section: the title counts），再加 $1 行
  local i=0 lines=""
  while [ "${i}" -lt "$1" ]; do lines="${lines}说明第 ${i} 行。
"; i=$((i + 1)); done
  edit after "${X}" "${ARCH_INTRO}" "${lines%
}"
}
scenario green - "说明连标题正好 ${INTRO_MAX_LINES} 行" s_intro $((INTRO_MAX_LINES - 2))
scenario red intro "说明多 1 行" s_intro $((INTRO_MAX_LINES - 1))
scenario red long "说明里一行 $((ENTRY_MAX_BYTES + 1)) 字节" edit swap "${X}" "${ARCH_INTRO}" "$(fill_to $((ENTRY_MAX_BYTES + 1)) '说明')"
scenario green - "必读表的表格行 1,800 字节（必读表有意不设每行的上限）" edit after "${M}" "| alpha 那一块" "$(fill_to 1798 '| 很长的一行 | ') |"
scenario green - "the checks: a line of 1,800 bytes (no per-line limit there either)" edit after "${C}" "两份索引是全的" "$(fill_to 1800 '- 很长的一行：')"
s_new_section() { printf '\n## 新加的小节\n\n%s\n' "$(fill_to $((ENTRY_MAX_BYTES + 1)) '新小节里的摘要')" >> "${A}"; }
scenario red long "新加的「## 」小节照索引小节管" s_new_section

# ── 摘要换一种写法塞回来（F4、D6R-06）──
scenario red marker "+ 开头的列表条目（F4）" edit swap "${X}" "${E_BETA}" '+ [Beta](beta.md) — 管 beta。'
scenario red marker "* 开头的列表条目" edit swap "${X}" "${E_BETA}" '* [Beta](beta.md) — 管 beta。'
scenario red marker "1. 开头的列表条目" edit swap "${X}" "${E_BETA}" '1. [Beta](beta.md) — 管 beta。'
scenario red marker "不以链接开头的「- 」" edit after "${X}" "${E_BETA}" '- 见 beta 的摘要。'
scenario red indent "缩进的「- [」条目（F4）" edit swap "${X}" "${E_BETA}" '  - [Beta](beta.md) — 管 beta。'
scenario red indent "条目后面接缩进的续段（F4）" edit after "${X}" "${E_BETA}" "  ${LONG}
  ${LONG}
  ${LONG}"
scenario red after "条目后面接不缩进的续行" edit after "${X}" "${E_BETA}" "${LONG}"
scenario red after "条目中间隔着空行夹一段话" edit after "${X}" "${E_ALPHA}" "
${LONG}
"
s_pipe_paragraph() {
  edit swap "${X}" "${E_ALPHA}" "| ${E_ALPHA}
$(fill_to 380 '| ')
$(fill_to 380 '| ')
$(fill_to 380 '| ')"
}
scenario red table_head "行首一个竖线的多行摘要，没有表头和分隔行（D6R-06）" s_pipe_paragraph
scenario red table_head "条目后面空一行接竖线开头的摘要" edit after "${X}" "${E_BETA}" "
| ${LONG}
| ${LONG}
"
scenario red quote "索引开头用 > 引用写条目（D6R-06）" edit after "${X}" "${ARCH_INTRO}" '> [Beta](beta.md) — 管 beta 的一大段摘要。'
scenario red html "索引开头用 HTML 写条目（D6R-06）" edit after "${X}" "${ARCH_INTRO}" '<p>[Beta](beta.md) — 管 beta 的一大段摘要。</p>'
scenario red bare_entry "说明里以链接开头的一行（少了「- 」的条目）" edit after "${X}" "${ARCH_INTRO}" '[Beta](beta.md) — 管 beta 的一大段摘要。'
scenario red rule "条目前面的说明下面划一道（把说明变成标题）" edit after "${X}" "${ARCH_INTRO}" '---'
scenario red rule "不带竖线开头的表格（a | b 加 --- | ---）" edit after "${X}" "${ARCH_INTRO}" '文档 | 摘要
--- | ---
x | 很长的摘要'
scenario red bracket "任务框冒充条目" edit after "${X}" "${E_BETA}" '- [x] beta 的摘要第一段。'

# ── 条目只有一种写法 ──
scenario red entry_form "条目没有那句话" edit swap "${X}" "${E_BETA}" '- [Beta](beta.md)'
scenario red entry_form "破折号写成连字符" edit swap "${X}" "${E_BETA}" '- [Beta](beta.md) - 管 beta。'
scenario red entry_form "破折号后面是空的" edit swap "${X}" "${E_BETA}" '- [Beta](beta.md) — '
scenario red entry_links "一条里两个链接" edit swap "${X}" "${E_BETA}" '- [Beta](beta.md) — 管 beta，另见 [Alpha](alpha.md)。'
scenario red dup_entry "同一份文档在同一份 INDEX.md 里列两次" edit after "${X}" "${E_BETA}" '- [Beta 又一次](beta.md) — 摘要的第二段。'
scenario red dup_entry "同一份文档在 AGENTS.md 的索引小节里又列一次（带别的锚点）" edit after "${A}" "- [README.md](README.md)" '- [Beta 又一次](docs/architecture/beta.md#别的锚点) — 摘要的第二段。'
scenario red dup_entry "AGENTS.md 的索引小节里同一份文档列两次" edit after "${A}" "- [README.md](README.md)" '- [Readme 又一次](README.md) — 又一次。'
# English entries (new doc text is English since 2026-11-16, AGENTS.md「语言」): same shape rules, nothing looser.
scenario green - "English entry: English title and sentence" edit swap "${X}" "${E_BETA}" "- [Beta notes](beta.md) — Owns beta; written in English."
scenario red entry_form "English entry with an en dash instead of the em dash" edit swap "${X}" "${E_BETA}" "- [Beta notes](beta.md) – Owns beta."

# ── 索引里的表格：表头 + 分隔行 + 每行正好一个链接（AGENTS.md 的索引小节和别的文件夹的 INDEX.md）──
# s_table <表头> <分隔行> <alpha 那一行> [更多行…]：把架构索引的两条换成一张表。
s_table() {
  local body="$1
$2
$3"
  shift 3
  while [ $# -gt 0 ]; do body="${body}
$1"; shift; done
  edit drop "${X}" "${E_ALPHA}" && edit swap "${X}" "${E_BETA}" "${body}"
}
T_HEAD='| 文档 | 管什么 |'
T_SEP='| --- | --- |'
T_ALPHA='| [Alpha](alpha.md) | 管 alpha。 |'
T_BETA='| [Beta](beta.md) | 管 `a` 和 `b`。 |'
scenario green - "成形的表格：表头、分隔行、每行一个链接" s_table "${T_HEAD}" "${T_SEP}" "${T_ALPHA}" "${T_BETA}"
scenario green - "分隔行带对齐的冒号" s_table "${T_HEAD}" '| :--- | ---: |' "${T_ALPHA}" "${T_BETA}"
scenario green - "English table: header and rows in English" s_table '| Doc | What it governs |' "${T_SEP}" '| [Alpha](alpha.md) | Owns alpha. |' '| [Beta](beta.md) | Owns `a` and `b`. |'
scenario red table_head "表头下面不是分隔行" s_table "${T_HEAD}" "${T_ALPHA}" "${T_BETA}"
scenario red table_head "分隔行的列数和表头对不上" s_table "${T_HEAD}" '| --- |' "${T_ALPHA}" "${T_BETA}"
scenario red table_head "表头行尾没有竖线" s_table '| 文档 | 管什么' "${T_SEP}" "${T_ALPHA}" "${T_BETA}"
scenario red row_links "表格里没有链接的行（上一行摘要的续行）" s_table "${T_HEAD}" "${T_SEP}" "${T_ALPHA}" "| | ${LONG} |" "${T_BETA}"
scenario red row_links "表格的一行两个链接" s_table "${T_HEAD}" "${T_SEP}" "${T_ALPHA}" '| [Beta](beta.md) | 见 [Alpha](alpha.md) |'
scenario red table_row "表格行的列数和表头对不上" s_table "${T_HEAD}" "${T_SEP}" "${T_ALPHA}" '| [Beta](beta.md) | 管 beta | 多一列 |'
scenario red table_row "表格行的行内代码里有竖线" s_table "${T_HEAD}" "${T_SEP}" "${T_ALPHA}" '| [Beta](beta.md) | 管 `a | b`。 |'
scenario red dup_entry "表格里同一份文档列两次（D6R-05：表格也查重复）" s_table "${T_HEAD}" "${T_SEP}" "${T_ALPHA}" "${T_BETA}" "${T_BETA}"
scenario red long "表格行多 1 字节" s_table "${T_HEAD}" "${T_SEP}" "${T_ALPHA}" "$(fill_to $((ENTRY_MAX_BYTES - 1)) '| [Beta](beta.md) | ') |"
scenario green - "表格行正好 ${ENTRY_MAX_BYTES} 字节" s_table "${T_HEAD}" "${T_SEP}" "${T_ALPHA}" "$(fill_to $((ENTRY_MAX_BYTES - 2)) '| [Beta](beta.md) | ') |"
scenario red after "表格后面不空行就接一段话" s_table "${T_HEAD}" "${T_SEP}" "${T_ALPHA}" "${T_BETA}" "${LONG}"
s_table_glued() { edit after "${X}" "${E_BETA}" "${T_HEAD}
${T_SEP}
| [Alpha 又一次](alpha.md) | 紧跟在条目后面的表格。 |"; }
scenario red glued "表头紧跟在一条「- [」索引后面（F4）" s_table_glued
s_root_table() { edit swap "${A}" "- [README.md](README.md)" "$1"; }
scenario green - "AGENTS.md 的索引小节写成表格" s_root_table "| 文件 | 管什么 |
| --- | --- |
| [README.md](README.md) | 项目介绍。 |"
scenario red table "INDEX.md 里写表格（D6R-05：那里是纯列表）" edit after "${B}" "${E_ZEBRA}" "
${T_HEAD}
${T_SEP}
| [2026-02-01 斑马案例](2026-02-01-zebra-case.md) | 又列一次。 |"

# ── 案例的条目只进 docs/bugfixes/INDEX.md ──
scenario red stray_case "案例条目写进别的文件夹的 INDEX.md" edit after "${X}" "${E_BETA}" '- [2026-01-05 芒果案例](../bugfixes/2026-01-05-mango-case.md) — 教训三。'
scenario red stray_case "案例条目写进 AGENTS.md 的索引小节" edit after "${A}" "- [README.md](README.md)" "- [2026-01-05 芒果案例](${MANGO}) — 教训三。"
scenario red stray_case "文件夹 INDEX.md 的说明里链案例" edit swap "${X}" "${ARCH_INTRO}" '每份一行，例如[芒果案例](../bugfixes/2026-01-05-mango-case.md)。'
s_case_section() { printf '\n## Bug 修复案例索引\n\n%s\n' "$1" >> "${A}"; }
scenario red stray_case "the old「Bug 修复案例索引」section back in AGENTS.md, a case entry under it" s_case_section "- [2026-01-05 芒果案例](${MANGO}) — 教训三。"
scenario red stray_case "the same section with the case in a > quote (D6R-06)" s_case_section "> [芒果案例](${MANGO})"
scenario green - "必读表和检查清单里可以链案例（不设单条上限的文件）" edit after "${C}" "两份索引是全的" '- 案例：[芒果案例](../bugfixes/2026-01-05-mango-case.md)。'

# ── 索引条目挪进不设单条上限的地方（那里没有每条的上限）──
s_move_entry() { edit drop "${X}" "${E_BETA}" && edit after "${C}" "- 构建与打包" "$1"; }
scenario red entry_in_free "索引条目原样挪进检查清单（不设单条上限的文件）" s_move_entry "- [Beta](../architecture/beta.md) — ${LONG}${LONG}"
scenario red entry_in_free "挪进去、换成编号列表" s_move_entry "1. [Beta](../architecture/beta.md)：${LONG}${LONG}"
scenario red entry_in_free "挪进去、写成嵌套的列表项" s_move_entry "  - [Beta](../architecture/beta.md)：${LONG}${LONG}"
scenario red entry_in_free "索引条目挪进 AGENTS.md 不设上限的小节" edit after "${A}" "规则二" "- [Beta](docs/architecture/beta.md) — ${LONG}"
scenario red entry_in_free "a list entry under the must-read table" edit after "${M}" "| alpha 那一块" "
- [Beta](architecture/beta.md) — ${LONG}"
s_swallow() {  # 把不设上限的小节的标题挪到索引条目上面：名单里每个标题都还正好出现一次
  edit drop "${A}" "## Where to look" && edit before "${A}" "- [README.md](README.md)" '## Where to look
'
}
scenario red entry_in_free "把不设上限的小节的标题挪到索引条目上面（条目被它收走）" s_swallow
scenario green - "不设上限的地方，链接写在句子中间的列表项" edit after "${C}" "- 构建与打包" '- 另见 [Beta](../architecture/beta.md)（只能这样做）。'

# ── Every table, free sections and FREE_FILES too: GitHub splits cells at each pipe first and drops a row's extra cells,
#    so a link there is gone while the guard still counted it (Codex CXSLIM1, 2026-12-17) ──
WTL_PLANS='| Plans | [方案索引](docs/plans/INDEX.md) |'
scenario red table_row "Where to look: three cells under a two-cell header (the plans index link is dropped)" edit swap "${A}" "${WTL_PLANS}" '| Plans | decisions | [方案索引](docs/plans/INDEX.md) |'
scenario red cell_link "Where to look: a pipe inside a link label" edit swap "${A}" "${WTL_PLANS}" '| [方案|索引](docs/plans/INDEX.md) |'
scenario red cell_link "Where to look: a pipe inside a link's anchor" edit swap "${A}" "${WTL_PLANS}" '| Plans | [方案索引](docs/plans/INDEX.md#a|b) |'
scenario red cell_link "Where to look: a pipe inside a link in the header row" edit swap "${A}" "| What you need | Open |" '| [What you|need](docs/must-read.md) |'
scenario red table_head "Where to look: a header with one cell fewer than its delimiter row" edit swap "${A}" "| What you need | Open |" '| What you need |'
scenario red table_row "必读表：一行三格（表头两格）" edit swap "${M}" "| alpha 那一块" '| alpha 那一块 | 只能这样做 | [Alpha](architecture/alpha.md) |'
scenario red table_row "必读表：一行只剩一格、检索词丢了（联动那一行，2026-11-17 到 12-17）" edit swap "${M}" "| alpha 那一块" '| [Alpha](architecture/alpha.md)（只能这样做） |'
scenario red table_row "必读表：行内代码里有竖线（GitHub 照样在那里切格子）" edit swap "${M}" "| alpha 那一块" '| alpha 那一块（`a | b`） | [Alpha](architecture/alpha.md) |'
scenario red table_head "必读表：分隔行比表头少一格" edit swap "${M}" "| --- | --- |" '| --- |'
scenario red after "必读表：表格最后一行下面紧跟一行字（它会变成表格的一行）" edit after "${M}" "| alpha 那一块" '见上表 | [Alpha](architecture/alpha.md) | 多一格'
scenario red cell_link "a folder INDEX.md table: a pipe inside a link label (the guard counted the entry)" s_table "${T_HEAD}" "${T_SEP}" '| [Al|pha](alpha.md) |' "${T_BETA}"
scenario red cell_link "a folder INDEX.md table: a pipe inside a link in the header row" s_table '| [文|档](alpha.md) |' "${T_SEP}" "${T_ALPHA}" "${T_BETA}"
s_table_intro() {  # docs/architecture/INDEX.md as a table under $1 more intro lines: title, intro, $1 lines, header, delimiter
  local i=0 lines=""
  while [ "${i}" -lt "$1" ]; do lines="${lines}说明第 ${i} 行。
"; i=$((i + 1)); done
  edit after "${X}" "${ARCH_INTRO}" "${lines%
}" && s_table "${T_HEAD}" "${T_SEP}" "${T_ALPHA}" "${T_BETA}"
}
scenario green - "a table's delimiter counts: title, two intro lines, header and delimiter are ${INTRO_MAX_LINES}" s_table_intro $((INTRO_MAX_LINES - 4))
scenario red intro "the same with one more intro line (the delimiter used to be free)" s_table_intro $((INTRO_MAX_LINES - 3))

# ── One registry for every kind of index; AGENTS.md lists only the root's files (Codex CXSLIM1) ──
scenario red dup_entry "TEMPLATE.md listed in AGENTS.md's index section as well as in the case index" edit after "${A}" "- [README.md](README.md)" '- [Template](docs/bugfixes/TEMPLATE.md) — Bugfix template.'
scenario red root_only "the must-read table listed as an entry of AGENTS.md's index section" edit after "${A}" "- [README.md](README.md)" '- [必读表](docs/must-read.md) — 改代码前读。'
scenario red root_only "the case index listed as an entry of AGENTS.md's index section" edit after "${A}" "- [README.md](README.md)" '- [Bug 案例](docs/bugfixes/INDEX.md) — 案例。'
scenario red unindexed "README.md's entry dropped from AGENTS.md" edit drop "${A}" "- [README.md](README.md)"
new_root_doc() { printf '# notes\n' > "$1"; }
scenario red unindexed "a new file at the root that AGENTS.md does not list" new_root_doc NOTES.md
scenario green - "TEMPLATE.md and the case index linked inside sentences of a free section" edit after "${A}" "规则二" '- 新案例照 [Bugfix 模板](docs/bugfixes/TEMPLATE.md) 写，插进 [Bug 修复案例索引](docs/bugfixes/INDEX.md)。'

# ── The FREE_FILES indexes still hold their lists (Codex CXSLIM1: a heading or an intro alone passed) ──
s_only_heading() { head -n 1 "$1" > "$1.h" && mv "$1.h" "$1"; }
scenario red empty_list "the must-read table cut to its heading" s_only_heading "${M}"
scenario red empty_list "the must-read table with its intro, header and delimiter, no row" edit drop "${M}" "| alpha 那一块"
scenario red empty_list "the checks cut to their heading" s_only_heading "${C}"
scenario red empty_list "the checks with intro lines only, no check line" edit drop "${C}" "两份索引是全的"

# ── AGENTS.md 小节的名单 ──
scenario red free_missing "改了不设上限的小节的标题" edit swap "${A}" "## 文档目录职责" '## 文档目录'
scenario red free_missing "改了「Where to look」的标题" edit swap "${A}" "## Where to look" '## Where to find things'
scenario red free_missing "不设上限的小节的标题出现两次" edit before "${A}" "## 根目录文档" '## 开始任务前
'
s_drop_heading() { edit drop "${A}" "## 根目录文档"; }
scenario red index_missing "去掉索引小节的标题（条目并进上一节）" s_drop_heading
