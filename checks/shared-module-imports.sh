#!/usr/bin/env bash
# Scan guard: the shared module SrtFlowShared stays portable (docs/plans/2026-12-17-edit-receipt.md section 6; the long-term
# rule: docs/architecture/edit-receipt.md). The receipt's logic lives there so a Windows build can use it, fed plain values by
# the App's adapters. Red when:
# 1. a file in Sources/SrtFlowShared imports anything but Foundation: plain, with attributes (@testable, @_exported,
#    @preconcurrency, @_implementationOnly), with an access level (`internal import Darwin` compiles; public, package,
#    fileprivate and private too), or one declaration such as `import struct CoreGraphics.CGPoint`, wherever the statement
#    sits (after a `;`, its module on the next line, after any literal, in any `#if` branch): Swift's own parser reads
#    them, and a file it can't read (or a Mac without swiftc), or a `#if`, `#elseif`, `#else` or `#endif` not on a line of
#    its own, is red. Foundation's own parts on other platforms,
#    FoundationEssentials and FoundationNetworking, count as Foundation (a Windows or Linux build gets URLSession from there);
# 2. a file there asks which platform it is on: `#if os(...)`, `#if targetEnvironment(...)`, `#if arch(...)`, or
#    `#if canImport(...)` of anything but Foundation's own parts (FoundationEssentials, FoundationNetworking...);
# 3. the target gains dependencies: Package.swift must declare it on one line as `.target(name: "SrtFlowShared")`;
# 4. the scan finds no Swift file there, or no such target (an empty scan passes everything).
# A proxy for portability: the real proof, a build on another platform, comes with the Windows work (step R1).
#
# Usage: checks/shared-module-imports.sh [repository root]   # a root other than this checkout: the self-test's copies
#        checks/shared-module-imports.sh --self-test          # each violation planted in a scratch copy must be red, the clean copy green
set -euo pipefail

SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

self_test() {
  local repo failures=0 output
  repo="$(cd "$(dirname "${SELF}")/.." && pwd)"
  # Global, not local: the EXIT trap runs after this function has returned.
  scratch="$(mktemp -d)"
  trap 'rm -rf -- "${scratch:-/nonexistent}"' EXIT
  # fresh <name>: a minimal copy of the parts this guard reads: Package.swift and one of the module's files (each file is
  # one run of Swift's parser; the module itself is read whole by the guard's own run).
  fresh() {
    rm -rf -- "${scratch:?}/$1"
    mkdir -p "${scratch}/$1/Sources/SrtFlowShared"
    cp "${repo}/Package.swift" "${scratch}/$1/Package.swift"
    cp "${repo}/Sources/SrtFlowShared/EditTolerances.swift" "${scratch}/$1/Sources/SrtFlowShared/EditTolerances.swift"
  }
  # expect <name> <red|green> <text the output must hold>
  expect() {
    local status=0
    output="$(/bin/bash "${SELF}" "${scratch}/$1" 2>&1)" || status=$?
    if [ "$2" = red ] && [ "${status}" -eq 0 ]; then
      echo "✗ self-test ${1}: expected red, the guard passed" >&2
      failures=$((failures + 1))
    elif [ "$2" = green ] && [ "${status}" -ne 0 ]; then
      echo "✗ self-test ${1}: expected green, the guard said: ${output}" >&2
      failures=$((failures + 1))
    elif ! grep -F -- "$3" <<<"${output}" >/dev/null; then
      echo "✗ self-test ${1}: the output does not say「$3」: ${output}" >&2
      failures=$((failures + 1))
    fi
  }
  # plant <name> <text>: a new file with this text in the copy's module.
  plant() { printf '%s\n' "$2" > "${scratch}/$1/Sources/SrtFlowShared/Planted.swift"; }
  # target <name> <replacement>: the target's declaration in the copy's Package.swift (awk -v turns \n into a line break).
  target() {
    local file="${scratch}/$1/Package.swift"
    awk -v replacement="$2" '
      /^[[:space:]]*\.target\(name: "SrtFlowShared"\),/ { match($0, /^[[:space:]]*/); print substr($0, 1, RLENGTH) replacement; next }
      { print }' "${file}" > "${file}.new"
    mv "${file}.new" "${file}"
  }

  fresh clean
  expect clean green "Foundation only"
  fresh darwin; plant darwin 'import Darwin'
  expect darwin red "imports Darwin"
  fresh testable; plant testable '@testable import SrtFlowCore'
  expect testable red "imports SrtFlowCore"
  fresh declaration; plant declaration 'import struct CoreGraphics.CGPoint'
  expect declaration red "imports CoreGraphics"
  fresh exported; plant exported '@_exported import AppKit'
  expect exported red "imports AppKit"
  fresh internal; plant internal 'internal import Darwin'
  expect internal red "imports Darwin"
  fresh private; plant private 'private import AVFoundation'
  expect private red "imports AVFoundation"
  fresh fileprivate; plant fileprivate 'fileprivate import Combine'
  expect fileprivate red "imports Combine"
  fresh public; plant public 'public import CoreGraphics'
  expect public red "imports CoreGraphics"
  fresh package; plant package "$(printf '@preconcurrency package import Dispatch')"
  expect package red "imports Dispatch"
  fresh publicfoundation; plant publicfoundation 'public import Foundation'
  expect publicfoundation green "Foundation only"
  fresh os; plant os "$(printf '#if os(macOS)\nlet mac = true\n#endif')"
  expect os red "asks which platform"
  fresh canimport; plant canimport "$(printf '#if canImport(AppKit)\nlet appKit = true\n#endif')"
  expect canimport red "asks which platform"
  fresh environment; plant environment "$(printf '#elseif targetEnvironment(simulator)')"
  expect environment red "asks which platform"
  fresh networking; plant networking "$(printf '#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif')"
  expect networking green "Foundation only"
  fresh commented; plant commented "$(printf '// import AppKit\nimport Foundation // not import UIKit')"
  expect commented green "Foundation only"
  fresh semicolon; plant semicolon 'import Foundation; import Darwin'
  expect semicolon red "imports Darwin"
  fresh semicolonfirst; plant semicolonfirst 'import Darwin; import Foundation'
  expect semicolonfirst red "imports Darwin"
  fresh nextline; plant nextline "$(printf 'import\n    Darwin')"
  expect nextline red "imports Darwin"
  fresh onlyimpl; plant onlyimpl '@_implementationOnly import Darwin'
  expect onlyimpl red "imports Darwin"
  fresh blockcomment; plant blockcomment "$(printf '/* import Darwin\n /* nested */ import AppKit */\nimport Foundation')"
  expect blockcomment green "Foundation only"
  fresh literals; plant literals "$(printf 'let a = "import Darwin"\nlet b = """\nimport AppKit\n"""\nlet c = #"import UIKit"#')"
  expect literals green "Foundation only"
  # Codex CXRCPT3 M: literals a token scan misread, so the import after them went unseen.
  fresh rawstring; plant rawstring "$(printf 'let r = ##"a"#b"##\nimport Darwin')"
  expect rawstring red "imports Darwin"
  fresh regexquote; plant regexquote "$(printf 'let r = #/a"b/#\nimport Darwin')"
  expect regexquote red "imports Darwin"
  fresh ifdebug; plant ifdebug "$(printf '#if DEBUG\nimport Darwin\n#else\nimport Foundation\n#endif')"
  expect ifdebug red "imports Darwin"
  # Codex CXRCPT4 3: a directive that shares its line with a comment or code can't be blanked, so the guard fails closed.
  fresh commentdirective; plant commentdirective "$(printf '/* Debug */ #if DEBUG\nimport Darwin\nlet pid = getpid()\n/* Debug */ #endif')"
  expect commentdirective red "on a line of its own"
  fresh codedirective; plant codedirective "$(printf 'let a = 1; #if DEBUG\nimport Darwin\nlet pid = getpid()\nlet b = 2; #endif')"
  expect codedirective red "on a line of its own"
  fresh unparsed; plant unparsed 'let broken = ('
  expect unparsed red "could not read"
  fresh noswiftc
  DEVELOPER_DIR=/nonexistent expect noswiftc red "could not read"
  fresh dependency; target dependency '.target(name: "SrtFlowShared", dependencies: ["SrtFlowCore"]),'
  expect dependency red "gained dependencies"
  fresh multiline; target multiline '.target(\n        name: "SrtFlowShared"),'
  expect multiline red "gained dependencies"
  fresh notarget; target notarget '.target(name: "SrtFlowElsewhere"),'
  expect notarget red "no SrtFlowShared target"
  fresh empty; rm -f "${scratch}"/empty/Sources/SrtFlowShared/*.swift
  expect empty red "no Swift file"

  if [ "${failures}" -ne 0 ]; then
    echo "✗ shared-module-imports --self-test: ${failures} scenario(s) wrong" >&2
    exit 1
  fi
  echo "✓ shared-module-imports --self-test: 33 scenarios, 27 red and 6 green, each where it should be"
}

if [ "${1:-}" = "--self-test" ]; then
  self_test
  exit 0
fi

ROOT="${1:-$(cd "$(dirname "${SELF}")/.." && pwd)}"
SOURCES="${ROOT}/Sources/SrtFlowShared"
PACKAGE="${ROOT}/Package.swift"
FAILED=0
fail() {
  echo "✗ shared-module-imports: $*" >&2
  FAILED=1
}

# ---- 1: every file's imports, as Swift's own parser reads them ----
# `swiftc -frontend -dump-parse` prints one `(import_decl … module="X")` line per import declaration, whatever form it takes
# and whatever literal sits before it (a raw string `##"a"#b"##`, a regex with a quote: a scan of tokens missed the import
# after both, Codex CXRCPT3 M). It prints nothing of `#if` blocks, so their directive lines are blanked first: every
# branch's imports are read (line numbers kept). A directive left after that (one sharing its line with a comment or code,
# Codex CXRCPT4 3), a file it can't read, or swiftc not running, is red: no file passes unread.
# ---- 2: platform questions: compiler directives, whole lines (an awk program in a quoted heredoc: nothing in it passes
# through the shell, docs/bugfixes/2026-08-06-build-version-and-shell-traps.md, trap 5) ----
read -r -d '' PLATFORM <<'AWK' || true
{
  line = $0
  sub(/\/\/.*$/, "", line)
}
line ~ /#[[:space:]]*(if|elseif)[[:space:]].*(os|targetEnvironment|arch)[[:space:]]*\(/ {
  print FILENAME ":" FNR ": asks which platform it is on (" line ")"
}
line ~ /#[[:space:]]*(if|elseif)[[:space:]].*canImport[[:space:]]*\(/ {
  probe = line
  ok = 1
  while (match(probe, /canImport[[:space:]]*\([[:space:]]*[A-Za-z_][A-Za-z0-9_]*/)) {
    name = substr(probe, RSTART, RLENGTH)
    sub(/^canImport[[:space:]]*\([[:space:]]*/, "", name)
    if (name != "Foundation" && name != "FoundationEssentials" && name != "FoundationNetworking") ok = 0
    probe = substr(probe, RSTART + RLENGTH)
  }
  if (!ok) print FILENAME ":" FNR ": asks which platform it is on (" line ")"
}
AWK

PARSED="$(mktemp -d)"
trap 'rm -rf -- "${PARSED:-/nonexistent}"' EXIT
FILES=0
if [ -d "${SOURCES}" ]; then
  while IFS= read -r file; do
    [ -n "${file}" ] || continue
    FILES=$((FILES + 1))
    HITS="$(LC_ALL=C awk "${PLATFORM}" "${file}")"
    COPY="${PARSED}/${FILES}.swift"
    sed -E 's/^[[:space:]]*#[[:space:]]*(if|elseif|else|endif)([^A-Za-z0-9_].*)?$//' "${file}" > "${COPY}"
    LEFT="$(grep -nE '#[[:space:]]*(if|elseif|else|endif)([^A-Za-z0-9_]|$)' "${COPY}" | cut -d: -f1 | paste -sd, - || true)"
    if [ -n "${LEFT}" ]; then
      fail "${file#"${ROOT}"/} line ${LEFT}: a #if, #elseif, #else or #endif that shares its line with a comment or code can't be blanked, so its branches would go unread: put the directive on a line of its own (and keep such words out of comments and strings in this module)"
      continue
    fi
    if ! DUMP="$(xcrun swiftc -frontend -dump-parse "${COPY}" 2>&1)"; then
      fail "Swift's parser could not read ${file#"${ROOT}"/} (or swiftc does not run here): $(printf '%s\n' "${DUMP}" | sed "s|${COPY}|${file#"${ROOT}"/}|g" | head -n 3)"
      continue
    fi
    while IFS=' ' read -r row module; do
      [ -n "${module:-}" ] || continue
      case "${module%%.*}" in
        Foundation | FoundationEssentials | FoundationNetworking) ;;
        *) HITS="${HITS}"$'\n'"${file}:${row}: imports ${module%%.*}" ;;
      esac
    done <<<"$(sed -nE 's/.*[(]import_decl .*range=[[][^]]*:([0-9]+):[0-9]+ - [^]]*[]].*module="([^"]+)".*/\1 \2/p' <<<"${DUMP}")"
    if [ -n "${HITS//$'\n'/}" ]; then
      fail "only Foundation, and no platform questions, in the shared module:"
      printf '%s\n' "${HITS}" | sed '/^$/d' | sed "s|^${ROOT}/|    |" >&2
    fi
  done <<<"$(find "${SOURCES}" -type f -name '*.swift' | LC_ALL=C sort)"
fi
if [ "${FILES}" -eq 0 ]; then
  fail "no Swift file found in ${SOURCES}: if the module moved, change this guard (an empty scan passes everything)"
fi

# ---- 3: the target has no dependencies ----
if [ ! -f "${PACKAGE}" ]; then
  fail "no ${PACKAGE}"
else
  DECLARED="$({ grep -nE 'name:[[:space:]]*"SrtFlowShared"' "${PACKAGE}" || true; } | grep -vE '^[0-9]+:[[:space:]]*//' || true)"
  if [ -z "${DECLARED}" ]; then
    fail "no SrtFlowShared target in ${PACKAGE}: if it was renamed, change this guard"
  elif [ "$(grep -c . <<<"${DECLARED}")" -ne 1 ] \
    || ! grep -E '^[0-9]+:[[:space:]]*\.target\(name:[[:space:]]*"SrtFlowShared"\),?[[:space:]]*(//.*)?$' <<<"${DECLARED}" >/dev/null; then
    fail "the SrtFlowShared target gained dependencies or settings: declare it on one line as .target(name: \"SrtFlowShared\"), found: ${DECLARED}"
  fi
fi

if [ "${FAILED}" -ne 0 ]; then
  exit 1
fi
echo "✓ shared-module-imports: ${FILES} files in SrtFlowShared import Foundation only and ask no platform; the target has no dependencies"
