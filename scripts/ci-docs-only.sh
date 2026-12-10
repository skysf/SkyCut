#!/usr/bin/env bash
# CI 用：这一次改动是不是「只改了文档」。是就打印 true，别的情况（包括算不出来）一律打印 false。
#
# Docs-only PRs skip compilation and self-checks; one shard runs scan guards (including docs-index-drift).
# Pushes never select this scan-only path: a docs merge must cover any ancestor's full run that it cancelled. Its main
# run is short only through scripts/ci-verified-tree.sh, which also needs proof that the inherited code passed a full
# run (since 2026-12-10). Standard-input mode only classifies paths (used by verified-tree). Originally both PR and main
# runs occupied all five macOS runners for about ten minutes each.
# 2026-10 下旬到 11-04 合的 60 个 PR 里有 10 个只改了文档。
#
# 「文档」是一份严格的白名单：docs/ 下的文件，根目录的 AGENTS.md、README.md、SrtFlow-Requirements.md。
# 查过（2026-11-04）：自检里读这几样内容的只有扫描守卫 docs-index-drift，编译、跑二进制的检查一样都不读。
# 白名单外的任何一个文件（代码、脚本、检查、CI、资源、Package.swift……）、一个文件都没改、git 算不出来、
# 路径被 git 加了引号（非 ASCII 文件名）都按「不是」：宁可多跑一轮，不许漏跑。
# Every git call that lists paths here (and in scripts/ci-verified-tree.sh) pins core.quotePath=true (2026-12-10): a
# person's core.quotePath=false would show docs/中.md unquoted, so the answer and the code id below would disagree.
# 改名按「删掉旧的 + 加上新的」算（--no-renames）：把 Sources/ 下的文件挪进 docs/，旧路径照样算改了代码。
#
# 用法（在仓库根目录跑）：
#   scripts/ci-docs-only.sh                                    # 比 HEAD 和它的第一个父提交
#   printf '%s\n' docs/a.md AGENTS.md | scripts/ci-docs-only.sh -   # 从标准输入读改了哪些路径（自检用）
#   scripts/ci-docs-only.sh --code-id [commit]                 # the commit's code id (below); default HEAD
#
# 比 HEAD^1：PR 上检出的是 GitHub 造的合并提交（第一个父提交是 main 的最新提交），合并进 main 之后检出的是
# `gh pr merge --merge` 的合并提交（第一个父提交是合并之前的 main）—— 两种都正好是「这个 PR 带来的改动」。
#
# --code-id (since 2026-12-10): one id for everything in a commit's tree outside the whitelist. It hashes the tree's
# listing (mode, type, object and path of every entry) without the whitelisted paths, so two trees get the same id
# exactly when they differ in docs alone. A run whose every shard ran its checks leaves verified-code-<id>
# (scripts/ci-verified-code.sh), and a docs-only merge's main run looks for its own id (scripts/ci-verified-tree.sh).
# Paths git quotes stay in the listing, as they count as code above. Prints the id, or nothing and exits 1.
set -uo pipefail

# The whitelist, its only copy: the classification below and --code-id both use it.
DOCS_PATHS='(docs/.+|AGENTS\.md|README\.md|SrtFlow-Requirements\.md)'

if [ "${1:-}" = "--code-id" ]; then
  TAB="$(printf '\t')"
  LISTING="$(git -c core.quotePath=true ls-tree -r --full-tree "${2:-HEAD}" 2>/dev/null)" || exit 1
  [ -n "${LISTING}" ] || exit 1
  # grep -v exits 1 when every entry is a doc: no code, no id.
  CODE="$(grep -vE "${TAB}${DOCS_PATHS}\$" <<<"${LISTING}")" || exit 1
  printf '%s\n' "${CODE}" | git hash-object --stdin 2>/dev/null || exit 1
  exit 0
fi

# Main runs are a push or, since 2026-11-20, the merge slot's dispatch on main: never the scan-only path.
if { [ "${GITHUB_EVENT_NAME:-}" = "push" ] || [ "${GITHUB_REF:-}" = "refs/heads/main" ]; } && [ "${1:-}" != "-" ]; then
  echo false
  exit 0
fi

if [ "${1:-}" = "-" ]; then
  CHANGED="$(cat)"
elif ! CHANGED="$(git -c core.quotePath=true diff --no-renames --name-only HEAD^1 HEAD 2>/dev/null)"; then
  echo false
  exit 0
fi

if [ -z "${CHANGED}" ]; then
  echo false
  exit 0
fi

# 白名单外的路径有几条（全在白名单里时 grep -c 打印 0、退出码 1，所以兜 || true）。
OUTSIDE="$(grep -cvE "^${DOCS_PATHS}\$" <<<"${CHANGED}" || true)"
if [ "${OUTSIDE}" = "0" ]; then
  echo true
else
  echo false
fi
