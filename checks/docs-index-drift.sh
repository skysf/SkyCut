#!/usr/bin/env bash
# 扫描守卫：AGENTS.md 是**唯一入口**，那它和它指向的索引就必须是全的、点得开的、不长回去的。
#
# AGENTS.md 只保留「全局规则」+「按任务查文档的索引」，细节全在 docs/ 下。Bug 案例的索引例外：2026-11-13 起单独放在
# docs/bugfixes/INDEX.md，AGENTS.md 只链到它 —— 两百多条每个会话一开就整份读进来（约 2.4 万 token），可只有修 bug、
# 碰到眼熟的症状时才用得上，那时按关键词搜那一份就行；改某块代码时该读的案例，必读表里已经逐行链着。
# Since 2026-12-17 (the user: AGENTS.md is only a table of contents) every index left AGENTS.md: each folder's docs are
# listed in docs/<folder>/INDEX.md, the must-read table is docs/must-read.md and the checks docs/testing/checks.md;
# AGENTS.md keeps the rules and links each of those files.
# 这套分工要成立，有五件事必须一直为真：
#
#   1. docs/ 下的每一份文档都找得到 —— 否则写了等于没写：别的代理（Codex / Kimi / Gemini…）只读 AGENTS.md，索引里没有的
#      文档它们永远不会打开。**这不是假设，是已经发生过的事**：2026-09-20 那四份案例写完之后都没进索引，一直到 09-21 才被
#      发现，而其中「播放头断线」那份正好是当天新 bug 的孪生兄弟。docs/bugfixes/ 下的每一份（INDEX.md 自己除外）
#      在 docs/bugfixes/INDEX.md 里当条目列着；every other doc is an entry of its own folder's INDEX.md, once; every
#      INDEX.md and every doc directly in docs/ is linked from AGENTS.md.
#   2. 索引里的链接都指向真实存在的文件 —— 死链比没有索引更坏：它会让人以为查过了。
#      An empty doc is as lost as a dead link (step 1d): the file still exists, so nothing else notices.
#   3. 索引每条只有「链接 + 一句话」，AGENTS.md 整份不再长回去 —— 它每个会话一开就整份读进来。2026-11-13 之前每条索引都带着
#      一大段摘要：339 KB，一个会话光读它就约 14.7 万 token，而规则本身只有 11 KB。AGENTS.md's sections are of two kinds
#      (index sections, and free sections with no per-line limit); the index files are of four (AGENTS.md, the cases' INDEX.md,
#      the other folders' INDEX.md, the FREE_FILES with no per-line limit). The lists, the numbers and where they come from:
#      docs-index-drift/config.sh.
#   4. docs/bugfixes/INDEX.md 整份按文件名里日期后面那一段排、一份案例只列一次 —— 两个同时开着的 PR 各加一条，落在不同的
#      地方就不撞。以前都加在模板下面（200 个 PR 里真撞 14 回）；改成按文件名从大到小之后，同一天的头两条还撞（历史上两边
#      各加一行的 15 次合并重放还剩 5 次）；按日期后面那一段排，重放 0 次。GitHub 的 PR 合并不认 merge=union，所以靠排序。
#   5. 上面四条查的都是「守卫认得出来的写法」—— 所以索引文件里**只许出现规定的几种写法**（白名单），别的一律红、并说出是
#      哪一行。以前是认出不许的写法才红，被绕过三轮：换一种 Markdown 里合法的写法（别的列表记号、缩进的续行、不成表格的
#      竖线行、引用、注释和代码围栏里的路径、引用式链接、a 标签），守卫认不出就当没看见。
#
# 文件分工（主文件只管读清单、串起来、算整份大小；每一节不单独跑，由这里 source）：
#   docs-index-drift/config.sh     小节的名单、不设单条上限的索引文件、几个数
#   docs-index-drift/lines.sh      逐行认写法：链接、方括号、行内代码、条目、表格、说明
#   docs-index-drift/judge.sh      链接对着磁盘：死链、漏索引（each doc in its folder's INDEX.md）、案例只进 INDEX.md、重复、顺序
#   docs-index-drift/messages.sh   每个代号对应的那句话
#   docs-index-drift/self-test.sh  自测：在最小副本上一个场景一个场景跑，该红的红在对的那一条、该绿的绿
#                                  （场景在 docs-index-drift/scenarios-*.sh；每条都是真被绕过去过、或当对手试出来的写法）
#
# 用法：
#   checks/docs-index-drift.sh                 # 查仓库
#   checks/docs-index-drift.sh --self-test     # 跑自测（改这条守卫之前之后都跑；CI 上 check-all 也跑）
#   checks/docs-index-drift.sh --root <目录>   # 查另一棵树（自测用：目录里要有 AGENTS.md 和 docs/）
#
# 规矩写在 docs/architecture/doc-indexes.md；细目在 docs/testing/check-catalog.md。「手抄的清单会漂」在这个仓库已经栽过两回
# （docs/bugfixes/2026-09-18-check-script-source-list-drift.md、docs/bugfixes/2026-09-21-source-list-guard-only-watched-the-hub.md）。
# 按 docs/bugfixes/2026-08-06-build-version-and-shell-traps.md 写：变量一律 ${VAR}，awk 程序放在带引号的 heredoc 里，
# 总闸在最后，用 /bin/bash（3.2）调试。

set -euo pipefail

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
PARTS="${SELF_DIR}/docs-index-drift"
ROOT="${SELF_DIR}/.."
case "${1:-}" in
  "") ;;
  --self-test)
    shift
    exec /bin/bash "${PARTS}/self-test.sh" "${SELF_DIR}/docs-index-drift.sh" "$@" ;;
  --root)
    if [ -z "${2:-}" ] || [ ! -d "${2}" ]; then
      echo "✗ --root 后面要跟一个存在的目录" >&2
      exit 2
    fi
    ROOT="$2" ;;
  *)
    echo "✗ 不认识的参数：${1}（用法见文件开头）" >&2
    exit 2 ;;
esac
for part in config lines judge messages; do
  if [ ! -f "${PARTS}/${part}.sh" ]; then
    echo "✗ 找不到 ${PARTS}/${part}.sh：守卫的一节没了" >&2
    exit 1
  fi
  # shellcheck source=/dev/null
  . "${PARTS}/${part}.sh"
done
cd "${ROOT}"

INDEX="AGENTS.md"
BUG_DIR="docs/bugfixes"
BUG_INDEX="${BUG_DIR}/INDEX.md"
SEP="$(printf '\037')"
NL='
'
FAILED=0
FOUND=""   # problems collected so far, one per row: E␟<file's path, or F for a file on disk>␟line␟code␟value 1␟value 2␟value 3

# found <file's path|F> <line> <code> [value 1] [value 2] [value 3]
found() {
  FOUND="${FOUND}E${SEP}$1${SEP}$2${SEP}$3${SEP}${4:--}${SEP}${5:--}${SEP}${6:--}${NL}"
}

[ -f "${INDEX}" ] || { echo "✗ [missing] 找不到 ${INDEX}：唯一入口没了，守卫失去目标" >&2; exit 1; }
[ -f "${BUG_INDEX}" ] || { echo "✗ [missing] 找不到 ${BUG_INDEX}：Bug 案例的索引没了，守卫失去目标（2026-11-13 从 AGENTS.md 搬出来的，AGENTS.md「Where to look」链着它）" >&2; exit 1; }
while read -r free_file _; do
  [ -n "${free_file}" ] || continue
  [ -f "${free_file}" ] || { echo "✗ [missing] ${free_file} is gone: it is one of the indexes AGENTS.md sends every task to (FREE_FILES in ${PARTS}/config.sh); restore it from git, or move its lines and update FREE_FILES" >&2; exit 1; }
done <<< "${FREE_FILES}"

# ── 1. 磁盘上的文档：一份清单，漏索引、死链、算上限都用它 ─────────────
# 只数普通文件：叫 xxx.md 的文件夹不是文档（以前查漏索引的两处 find 没带 -type f，会说它「没索引」，补了链接又成死链）。
DOCS_ALL="$(find docs -type f -name '*.md' | LC_ALL=C sort)"
ROOT_MD="$(find . -maxdepth 1 -type f -name '*.md' | sed 's|^\./||' | LC_ALL=C sort)"
DOC_COUNT="$(LC_ALL=C awk -v p="${BUG_DIR}/" '$0 != "" && index($0, p) != 1 { n++ } END { print n + 0 }' <<< "${DOCS_ALL}")"
BUG_COUNT="$(LC_ALL=C awk -v p="${BUG_DIR}/" -v idx="${BUG_INDEX}" 'index($0, p) == 1 && $0 != idx { n++ } END { print n + 0 }' <<< "${DOCS_ALL}")"

# 1a. 文件名只许字母、数字、. _ -：索引里的链接只认这样的路径（所以不用去支持带括号、空格的链接写法）。
while IFS= read -r doc; do
  [ -n "${doc}" ] || continue
  found F 0 name "${doc}"
done <<< "$(LC_ALL=C grep -vE '^docs/[A-Za-z0-9._/-]+\.md$' <<< "${DOCS_ALL}" || true)"
# 1b. docs/bugfixes/ 下只放带日期的案例、TEMPLATE.md、INDEX.md（顺序的键是文件名里日期后面那一段）。
while IFS= read -r doc; do
  [ -n "${doc}" ] || continue
  found F 0 case_name "${doc}"
done <<< "$(LC_ALL=C grep -E "^${BUG_DIR}/" <<< "${DOCS_ALL}" \
  | LC_ALL=C grep -vE "^${BUG_DIR}/([0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-[A-Za-z0-9._-]+|TEMPLATE|INDEX)\.md$" || true)"
# 1c. 符号链接、别的后缀：守卫当它不是文档，所以不许有。
while IFS= read -r doc; do
  [ -n "${doc}" ] || continue
  found F 0 symlink "${doc}"
done <<< "$(find docs -type l -name '*.md' | LC_ALL=C sort)"
while IFS= read -r doc; do
  [ -n "${doc}" ] || continue
  found F 0 ext "${doc}"
done <<< "$(find docs -type f \( -iname '*.md' -o -iname '*.markdown' -o -iname '*.mdown' -o -iname '*.mkd' -o -iname '*.mdx' \) -not -name '*.md' | LC_ALL=C sort)"
# 1d. No doc here or at the root is empty (only whitespace counts): it still exists, so its index line and the dead-link check
#     stayed green when a script's no-op rewrite emptied a linked doc (PR #555). Each file is read up to its first non-blank line.
read -r -d '' BLANK_AWK <<'AWK' || true
$0 != "" { f = $0; blank = 1
  while ((getline line < f) > 0) if (line ~ /[^[:space:]]/) { blank = 0; break }
  close(f); if (blank) print f }
AWK
while IFS= read -r doc; do
  [ -n "${doc}" ] || continue
  found F 0 empty_doc "${doc}"
done <<< "$(printf '%s\n' "${DOCS_ALL}" "${ROOT_MD}" | LC_ALL=C awk "${BLANK_AWK}")"

# ── 2. 逐行认索引文件的写法（docs-index-drift/lines.sh）──────────────
# The index files and their kinds, one "path kind" per line. Every other folder's INDEX.md is found on disk (a folder
# without one: its docs are unindexed, judge.sh). AGENTS.md goes last, so a doc listed both in its folder's INDEX.md and
# in AGENTS.md is reported at AGENTS.md's line (dup_entry).
FILES="$(
  { find docs -mindepth 2 -maxdepth 2 -type f -name INDEX.md | LC_ALL=C grep -v "^${BUG_INDEX}\$" || true; } | LC_ALL=C sort | sed 's/$/ folder/'
  echo "${BUG_INDEX} cases"
  while read -r free_file _; do [ -z "${free_file}" ] || echo "${free_file} free"; done <<< "${FREE_FILES}"
  echo "${INDEX} agents"
)"
FILE_COUNT="$(LC_ALL=C grep -c . <<< "${FILES}")"
# scan_lines <file> <kind>: every row it prints names the file by its path (lines.sh)
scan_lines() {
  DRIFT_FREE_SECTIONS="${FREE_SECTIONS}" DRIFT_INDEX_SECTIONS="${INDEX_SECTIONS}" \
    DRIFT_DASH=" — " LC_ALL=C awk -v tag="$1" -v kind="$2" -v max="${ENTRY_MAX_BYTES}" -v intro_max="${INTRO_MAX_LINES}" \
    "${LINES_AWK}" "$1"
}
LINES_OUT=""
KINDS=""
while read -r file kind; do
  if [ "$(LC_ALL=C tr -d '\000' < "${file}" | wc -c | tr -d ' ')" != "$(wc -c < "${file}" | tr -d ' ')" ]; then
    found F 0 nul "${file}"
  fi
  LINES_OUT="${LINES_OUT}$(scan_lines "${file}" "${kind}")${NL}"
  KINDS="${KINDS}T${SEP}${file}${SEP}${kind}${NL}"
done <<< "${FILES}"

# ── 3. 链接对着磁盘：死链、漏索引、重复、顺序（docs-index-drift/judge.sh）──
JUDGE_OUT="$({
  sed "s/^/K${SEP}/" <<< "${DOCS_ALL}"
  sed "s/^/K${SEP}/" <<< "${ROOT_MD}"
  printf '%s\n' "${KINDS}" "${LINES_OUT}"
} | LC_ALL=C awk -v bug_dir="${BUG_DIR}" -v agents="${INDEX}" "${JUDGE_AWK}")"

# 指向 docs/ 和根目录以外的链接（平时没有）：一段一段对着目录里真实的名字核，大小写不对也算死链。
exists_exact() {
  local rest="$1" dir="." seg
  while [ "${rest#*/}" != "${rest}" ]; do
    seg="${rest%%/*}"
    rest="${rest#*/}"
    [ -n "$(find "${dir}" -mindepth 1 -maxdepth 1 -type d -name "${seg}" 2>/dev/null | head -n 1)" ] || return 1
    dir="${dir}/${seg}"
  done
  [ -n "$(find "${dir}" -mindepth 1 -maxdepth 1 -type f -name "${rest}" 2>/dev/null | head -n 1)" ]
}
while IFS="${SEP}" read -r row file nr resolved written; do
  [ "${row}" = "X" ] || continue
  exists_exact "${resolved}" || found "${file}" "${nr}" dead "${written}"
done <<< "${JUDGE_OUT}"

# 扫空 = 假绿：每份索引文件都真的读过（各有一行 N）、文档清单和 AGENTS.md、docs/bugfixes/INDEX.md 里的链接都不是空的
# （一行 J），才往下算。
SCANNED="$(LC_ALL=C awk -F "${SEP}" -v files="${FILE_COUNT}" '
  $1 == "N" && $3 > 0 { n++ }
  $1 == "J" && $2 > 0 && $3 > 0 && $4 > 0 { j++ }
  END { print ((n == files && j == 1) ? "yes" : "no") }' <<< "${LINES_OUT}${NL}${JUDGE_OUT}")"
if [ "${SCANNED}" != "yes" ]; then
  echo "✗ [empty] 守卫扫空了：有一份索引文件是空的、${INDEX} 或 ${BUG_INDEX} 里一个链接都没有，或者 docs/ 下一份文档都没找到 —— 扫空就是假绿，看看这几份文件和守卫的几节（${PARTS}/）" >&2
  exit 1
fi

# ── 3b. A FREE_FILES index still holds its list (lines.sh's C rows): a heading or an intro alone passes every other rule ──
while read -r free_file want; do
  [ -n "${free_file}" ] || continue
  counts="$(LC_ALL=C awk -F "${SEP}" -v f="${free_file}" '$1 == "C" && $2 == f { print $3 " " $4 }' <<< "${LINES_OUT}")"
  rows="${counts%% *}"
  checks="${counts##* }"
  case "${want}" in
    rows) [ "${rows:-0}" -gt 0 ] || found "${free_file}" 0 empty_list "table rows with a link" ;;
    checks) [ "${checks:-0}" -gt 0 ] || found "${free_file}" 0 empty_list "check lines (a list item that starts with inline code)" ;;
    *) echo "✗ [missing] ${free_file}: FREE_FILES in ${PARTS}/config.sh names no content to require (rows or checks), it says \"${want}\"" >&2; exit 1 ;;
  esac
done <<< "${FREE_FILES}"

# ── 4. 整份的大小：AGENTS.md and the two FREE_FILES each have a fixed cap (config.sh SIZE_CAPS, since 2026-12-17) ──
# Each is read whole when it is needed (AGENTS.md by every session). A capped file that is missing was reported above.
SIZES=""
while read -r capped cap; do
  [ -n "${capped}" ] || continue
  [ -f "${capped}" ] || { echo "✗ [missing] ${capped} has a cap in ${PARTS}/config.sh (SIZE_CAPS) but is not on disk: a cap on nothing is a false green — restore the file or update SIZE_CAPS" >&2; exit 1; }
  size="$(wc -c < "${capped}" | tr -d ' ')"
  SIZES="${SIZES}${SIZES:+, }${capped} ${size} bytes (cap ${cap})"
  if [ "${size}" -gt "${cap}" ]; then
    found "${capped}" 0 size "${size}" "${cap}"
  fi
done <<< "${SIZE_CAPS}"

# ── 5. 把问题说出来 ──────────────────────────────────────────────────
# 同一份文件上同一种问题最多说 SHOWN_MAX 处，再说一共还有几处（整份换了顺序、整份带回车时一行一处，会刷屏）。
SHOWN_MAX=5
read -r -d '' TALLY_AWK <<'AWK' || true
BEGIN { FS = "\037"; OFS = "\037" }
$1 == "E" { n++; row[n] = $0; key[n] = $2 FS $4; seq[n] = ++count[key[n]] }
END { for (i = 1; i <= n; i++) print row[i], seq[i], count[key[i]] }
AWK
ALL="$(printf '%s\n' "${FOUND}" "${LINES_OUT}" "${JUDGE_OUT}" | LC_ALL=C awk "${TALLY_AWK}")"
while IFS="${SEP}" read -r row file nr code d1 d2 d3 seq total; do
  [ "${row}" = "E" ] || continue
  FAILED=1
  if [ "${seq}" -le "${SHOWN_MAX}" ]; then
    echo "✗ [${code}] $(explain "${file}" "${nr}" "${code}" "${d1}" "${d2}" "${d3}")" >&2
  elif [ "${seq}" -eq $((SHOWN_MAX + 1)) ]; then
    echo "✗ [${code}] 同样的问题还有 $((total - SHOWN_MAX)) 处（上面只列了前 ${SHOWN_MAX} 处）" >&2
  fi
done <<< "${ALL}"

if [ "${FAILED}" -ne 0 ]; then
  exit 1
fi
echo "✓ docs-index-drift: the ${BUG_COUNT} files in ${BUG_DIR}/ are entries of ${BUG_INDEX} (ordered by the part after the date, none twice); the other ${DOC_COUNT} docs are each an entry of their folder's INDEX.md, and every INDEX.md and doc directly in docs/ is linked from ${INDEX}; the ${FILE_COUNT} index files have no dead links, only the allowed shapes and one line per entry; ${SIZES}"
