#!/usr/bin/env bash
# checks/docs-index-drift.sh 的自测：在一份最小的副本上一个场景一个场景跑守卫，该红的要红在对的那一条上、该绿的要绿。
#
# 为什么要有：这条守卫被绕过三轮（D1 写的 → 复审修 → Codex 又跑出 4 类），每一轮都是「换一种 Markdown 里合法的写法，
# 守卫认不出就当没看见」。场景里的每一条都是真被绕过去过、或者写守卫的人当对手试出来的写法；以后谁改这条守卫，
# 先过这一道（docs/bugfixes/2026-11-13-index-entry-limit-bypassed.md 的「后续」）。
#
# **不单独跑**：`checks/docs-index-drift.sh --self-test [选项]` 转到这里（第一个参数是主文件的绝对路径）。
#   （不带选项）        断言：有一个场景对不上就退出 1。CI 上 scripts/check-all.sh 跑的是这个。
#   --table            不断言，一个场景打一行「组 ␟ 场景 ␟ 该怎样 ␟ 实际退出码 ␟ 红在该红的那一条上没有」。
#   (--against, which ran the scenarios against the single-file guard of 2026-11-13, went on 2026-12-17: that guard
#   cannot read the per-folder indexes, so the table it gave said nothing.)
#
# 管什么：造最小副本（make_base）、改副本的小工具（edit、fill_to …）、跑一个场景（scenario）、最后的结论。
# 不管什么：场景本身 —— 在 scenarios-links.sh（链接怎么认）、scenarios-shapes.sh（条目和小节的形状）、
#           scenarios-order.sh（顺序、重复、磁盘上的文件）。加场景：在对应的文件里加一行 scenario。
set -euo pipefail

GUARD="${1:?第一个参数是 docs-index-drift.sh 的路径（由 --self-test 传进来）}"
shift
PARTS="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=checks/docs-index-drift/config.sh
. "${PARTS}/config.sh"

MODE="assert"
while [ $# -gt 0 ]; do
  case "$1" in
    --table) MODE="table"; shift ;;
    *) echo "✗ 不认识的参数：${1}" >&2; exit 2 ;;
  esac
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/docs-index-drift-self-test.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT
SEP="$(printf '\037')"
TOTAL=0
WRONG=0
GROUP=""

# ── 最小副本 ──────────────────────────────────────────────────────────
# The layout of 2026-12-17: AGENTS.md keeps the rules and points to the indexes; each folder's INDEX.md lists that
# folder's docs; the must-read table (docs/must-read.md) and the checks (docs/testing/checks.md) are FREE_FILES. AGENTS.md's
# section titles are copied from config.sh's lists (change a list, change this too: the baseline goes red first). Its
# lines are written like the real ones: a numbered list with a continuation line, a nested list, tables in free sections,
# and inline code holding angle brackets, square brackets, a backslash, a pipe and a path in parentheses: all green.
# beta is listed once, in docs/architecture/INDEX.md (to try "its only index line is hidden"); the four cases in their
# order are apple, kiwi, mango, zebra, with dates out of order (01-09, 03-01, 01-05, 02-01): ordered by date, or by file
# name from the largest, they would be in another order.
make_base() {
  local root="$1"
  mkdir -p "${root}/docs/architecture" "${root}/docs/build" "${root}/docs/plans" "${root}/docs/testing" "${root}/docs/bugfixes"
  printf '# readme\n' > "${root}/README.md"
  printf '# alpha\n' > "${root}/docs/architecture/alpha.md"
  printf '# beta\n' > "${root}/docs/architecture/beta.md"
  printf '# gamma\n' > "${root}/docs/build/gamma.md"
  printf '# plan\n' > "${root}/docs/plans/2026-01-01-some-plan.md"
  printf '# template\n' > "${root}/docs/bugfixes/TEMPLATE.md"
  for name in 2026-01-09-apple-case 2026-03-01-kiwi-case 2026-01-05-mango-case 2026-02-01-zebra-case; do
    printf '# case\n' > "${root}/docs/bugfixes/${name}.md"
  done
  cat > "${root}/AGENTS.md" <<'MD'
# AGENTS.md — 自测用的最小副本

这里只有两类内容：规则和去哪儿找文档。行内代码里可以有 `<尖括号>`、`[方括号]`、`\N`、`a | b` 和 `(docs/x.md)`。

## 唯一入口约定

- 规则一：不建第二套入口（`CLAUDE.md`、`.cursorrules`）。
- 规则二：细节写进 `docs/architecture/`。

## 开始任务前

1. 先读「全局规则」。
2. 打开 [按修改范围选必读文档](docs/must-read.md)，动代码前读完对应文档。
3. 修改后跑 `scripts/check-local.sh <相关检查>`：一项一项跑，
   完整的交给 CI。

## 全局规则（必须遵守）

### Bug 修复、守卫与文档

1. 修复任何 bug 后，必须按
   [Bugfix 模板](docs/bugfixes/TEMPLATE.md) 新增 `YYYY-MM-DD-<slug>.md`，并在
   [Bug 修复案例索引](docs/bugfixes/INDEX.md) 补一行。
2. 代码要模块化：
   - 一个文件只管一件事。
   - 超了就拆，跑 `checks/source-file-size.sh --update`
     把基线改小。

## 文档目录职责

| 目录 | 放什么 |
| --- | --- |
| `docs/architecture/` | 长期约束 |
| `docs/bugfixes/` | 案例 |

## Where to look

| What you need | Open |
| --- | --- |
| Before changing code | [按修改范围选必读文档](docs/must-read.md) |
| Checks | [构建与检查入口](docs/testing/checks.md) |
| Constraints | [架构与长期约束索引](docs/architecture/INDEX.md) |
| Building | [构建索引](docs/build/INDEX.md) |
| Plans | [方案索引](docs/plans/INDEX.md) |
| Testing | [测试索引](docs/testing/INDEX.md) |
| Bug cases | [docs/bugfixes/INDEX.md](docs/bugfixes/INDEX.md) |

## 根目录文档

- [README.md](README.md) — 项目介绍。
MD
  cat > "${root}/docs/must-read.md" <<'MD'
# 按修改范围选必读文档

先在左列找到你要改的东西，动代码前读完右列的文档。

| 修改范围 | 动手前必读 |
| --- | --- |
| alpha 那一块（`AlphaThing`） | [Alpha](architecture/alpha.md)（只能这样做）、[芒果案例](bugfixes/2026-01-05-mango-case.md) |
MD
  cat > "${root}/docs/testing/checks.md" <<'MD'
# 构建与检查入口

- 构建与打包：[Gamma](../build/gamma.md)。
- `checks/docs-index-drift.sh` — 两份索引是全的。
MD
  printf '%s\n' '# 架构与长期约束索引' '' "${ARCH_INTRO}" '' "${E_ALPHA}" "${E_BETA}" > "${root}/docs/architecture/INDEX.md"
  printf '%s\n' '# 构建索引' '' "${E_GAMMA}" > "${root}/docs/build/INDEX.md"
  printf '%s\n' '# 方案索引' '' '每份一行：链接 + 一句话。' '' "${E_PLAN}" > "${root}/docs/plans/INDEX.md"
  printf '%s\n' '# 测试索引' '' "${E_CHECKS}" > "${root}/docs/testing/INDEX.md"
  printf '%s\n' '# Bug 修复案例索引' '' '每条一行：日期 + 链接 + 一句教训。' '' \
    '怎么排见[Alpha](../architecture/alpha.md)。' '' '- [Bugfix 模板](TEMPLATE.md) — 新案例必须使用的结构。' \
    "${E_APPLE}" "${E_KIWI}" "${E_MANGO}" "${E_ZEBRA}" > "${root}/docs/bugfixes/INDEX.md"
}
E_APPLE='- [2026-01-09 苹果案例](2026-01-09-apple-case.md) — 教训一。'
E_KIWI='- [2026-03-01 奇异果案例](2026-03-01-kiwi-case.md) — 教训二。'
E_MANGO='- [2026-01-05 芒果案例](2026-01-05-mango-case.md) — 教训三。'
E_ZEBRA='- [2026-02-01 斑马案例](2026-02-01-zebra-case.md) — 教训四。'
E_ALPHA='- [Alpha](alpha.md) — 管 alpha。'
E_BETA='- [Beta](beta.md) — 管 beta。'
E_GAMMA='- [Gamma](gamma.md) — 管 gamma。'
E_PLAN='- [某方案](2026-01-01-some-plan.md) — 拍过的板。'
E_CHECKS='- [构建与检查入口](checks.md) — 每项检查一行。'
ARCH_INTRO="每份一行：链接 + 这份文档管什么。"
A="AGENTS.md"
B="docs/bugfixes/INDEX.md"
X="docs/architecture/INDEX.md"
M="docs/must-read.md"
C="docs/testing/checks.md"
P="docs/plans/INDEX.md"

# ── 改副本的小工具（都在副本的根目录里跑；找不到要改的那一行就失败 —— 没改成的场景不能算跑过）──
# edit <after|before|swap|drop|sub> <文件> <锚：这一行里有的一段字> [新的字，可以多行]
#   after / before 在那一行后面 / 前面加；swap 整行换掉；drop 删掉那一行；sub 只把那一段字换掉。只动第一处。
edit() {
  local op="$1" file="$2"
  if DRIFT_T_ANCHOR="$3" DRIFT_T_TEXT="${4:-}" LC_ALL=C awk -v op="${op}" '
    BEGIN { a = ENVIRON["DRIFT_T_ANCHOR"]; t = ENVIRON["DRIFT_T_TEXT"] }
    !done && index($0, a) {
      done = 1
      if (op == "after") { print; print t }
      else if (op == "before") { print t; print }
      else if (op == "swap") print t
      else if (op == "sub") { p = index($0, a); print substr($0, 1, p - 1) t substr($0, p + length(a)) }
      next
    }
    { print }
    END { if (!done) exit 3 }' "${file}" > "${file}.edit"; then
    mv "${file}.edit" "${file}"
  else
    rm -f "${file}.edit"
    echo "edit ${op}：${file} 里找不到「$3」" >&2
    return 3
  fi
}
bytes_of() { printf '%s' "$1" | wc -c | tr -d ' '; }
# fill_to <字节数> <开头> —— 把「开头」用汉字（3 字节一个）和 x 补到正好那么多字节。
fill_to() {
  local want="$1" text="$2" have
  have="$(bytes_of "${text}")"
  while [ $((want - have)) -ge 3 ]; do text="${text}字"; have=$((have + 3)); done
  while [ "${have}" -lt "${want}" ]; do text="${text}x"; have=$((have + 1)); done
  printf '%s' "${text}"
}
# pad_to <文件> <锚：那一行后面加> <字节数> —— 往一个不设单条上限的地方加几行，把文件补到正好那么多字节。
pad_to() {
  local file="$1" anchor="$2" want="$3" have need
  have="$(wc -c < "${file}" | tr -d ' ')"
  need=$((want - have))
  [ "${need}" -ge 3 ] || { echo "pad_to：${file} 已经有 ${have} 字节，补不到 ${want}" >&2; return 3; }
  edit after "${file}" "${anchor}" "$(LC_ALL=C awk -v need="${need}" 'BEGIN {
    while (need > 0) {
      chunk = (need > 1000 ? 1000 : need)
      if (need - chunk > 0 && need - chunk < 3) chunk -= 3
      line = "- "
      for (i = 3; i < chunk; i++) line = line "x"
      printf "%s%s", sep, line
      sep = "\n"; need -= chunk
    }
  }')"
}
pad_agents() { pad_to "${A}" "规则二" "$1"; }

# ── 跑一个场景 ────────────────────────────────────────────────────────
# scenario <green|red> <红在哪个代号上，绿的写 -> <场景的名字> <改副本的命令…>
# 前面写 RUN_LOCALE=en_US.UTF-8 就在那个 locale 下跑守卫（守卫自己把 awk / sort / grep 钉在 LC_ALL=C，结果不该变）。
run_guard() {
  OUT="$(LC_ALL="${RUN_LOCALE:-${LC_ALL:-}}" /bin/bash "${GUARD}" --root "$1" 2>&1)" && RC=0 || RC=$?
}
scenario() {
  local expect="$1" code="$2" name="$3" hit="-" verdict
  shift 3
  rm -rf "${WORK}/run"
  cp -R "${WORK}/base" "${WORK}/run"
  if ! (cd "${WORK}/run" && "$@"); then
    echo "✗ 自测自己坏了：场景「${name}」的改动没做成（上面是原因）" >&2
    WRONG=$((WRONG + 1)); TOTAL=$((TOTAL + 1))
    return 0
  fi
  run_guard "${WORK}/run"
  TOTAL=$((TOTAL + 1))
  if [ "${expect}" = "red" ]; then
    case "${OUT}" in *"[${code}]"*) hit="yes" ;; *) hit="no" ;; esac
  fi
  if [ "${MODE}" = "table" ]; then
    printf '%s\n' "${GROUP}${SEP}${name}${SEP}${expect}${SEP}${RC}${SEP}${hit}"
    return 0
  fi
  verdict="ok"
  if [ "${expect}" = "green" ] && [ "${RC}" -ne 0 ]; then verdict="该绿的红了（退出 ${RC}）"; fi
  if [ "${expect}" = "red" ] && [ "${RC}" -ne 1 ]; then verdict="该红的没红（退出 ${RC}）"; fi
  if [ "${expect}" = "red" ] && [ "${RC}" -eq 1 ] && [ "${hit}" != "yes" ]; then verdict="红了，但不是红在 [${code}] 上"; fi
  if [ "${verdict}" != "ok" ]; then
    WRONG=$((WRONG + 1))
    echo "✗ 场景「${name}」：${verdict}" >&2
    printf '%s\n' "${OUT}" | sed 's/^/      /' | cut -c1-300 | head -n 8 >&2
  fi
}
keep() { :; }   # 什么都不改

make_base "${WORK}/base"
for part in links shapes order; do
  [ -f "${PARTS}/scenarios-${part}.sh" ] || { echo "✗ 找不到 ${PARTS}/scenarios-${part}.sh：自测的场景没了" >&2; exit 1; }
  before="${TOTAL}"
  # shellcheck source=/dev/null
  . "${PARTS}/scenarios-${part}.sh"
  # an emptied or cut-off group file would leave the total above the floor below (Codex CXSLIM1): each group must run
  if [ "${TOTAL}" -le "${before}" ]; then
    echo "✗ docs-index-drift 自测：scenarios-${part}.sh ran no scenario — an emptied group is a false green; restore it from git" >&2
    exit 1
  fi
done

if [ "${MODE}" = "table" ]; then
  exit 0
fi
if [ "${TOTAL}" -lt 100 ]; then
  echo "✗ docs-index-drift 自测只跑了 ${TOTAL} 个场景（该有一百多个）：场景文件读漏了就是假绿" >&2
  exit 1
fi
if [ "${WRONG}" -ne 0 ]; then
  echo "✗ docs-index-drift 自测：${TOTAL} 个场景里 ${WRONG} 个对不上" >&2
  exit 1
fi
echo "✓ docs-index-drift 自测：${TOTAL} 个场景，该红的都红在对的那一条上、该绿的都绿"
