#!/usr/bin/env bash
# Scan guard: the shared module SrtFlowShared stays portable (docs/plans/2026-12-17-edit-receipt.md section 6; the long-term
# rule: docs/architecture/edit-receipt.md). The receipt's logic lives there so a Windows build can use it, fed plain values by
# the App's adapters. Red when:
# 1. a file in Sources/SrtFlowShared imports anything but Foundation: plain, with attributes (@testable, @_exported,
#    @preconcurrency), with an access level (`internal import Darwin` compiles; public, package, fileprivate and private too),
#    or one declaration such as `import struct CoreGraphics.CGPoint`. Foundation's own parts on other platforms,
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
  # fresh <name>: a minimal copy of the parts this guard reads.
  fresh() {
    rm -rf -- "${scratch:?}/$1"
    mkdir -p "${scratch}/$1/Sources"
    cp "${repo}/Package.swift" "${scratch}/$1/Package.swift"
    cp -R "${repo}/Sources/SrtFlowShared" "${scratch}/$1/Sources/SrtFlowShared"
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
  echo "✓ shared-module-imports --self-test: 20 scenarios, 16 red and 4 green, each where it should be"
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

# ---- 1 and 2: every file's imports and platform questions (line comments cut off first) ----
# The awk program in a quoted heredoc: nothing in it passes through the shell (docs/bugfixes/2026-08-06-build-version-and-shell-traps.md, trap 5).
read -r -d '' SCAN <<'AWK' || true
{
  line = $0
  sub(/\/\/.*$/, "", line)
}
line ~ /^[[:space:]]*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*((public|package|internal|fileprivate|private)[[:space:]]+)?import[[:space:]]+/ {
  rest = line
  sub(/^.*import[[:space:]]+/, "", rest)
  sub(/^(struct|class|enum|protocol|func|var|let|typealias)[[:space:]]+/, "", rest)
  module = rest
  sub(/[.[:space:]].*$/, "", module)
  if (module != "Foundation" && module != "FoundationEssentials" && module != "FoundationNetworking") {
    print FILENAME ":" FNR ": imports " module
  }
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

FILES=0
if [ -d "${SOURCES}" ]; then
  while IFS= read -r file; do
    [ -n "${file}" ] || continue
    FILES=$((FILES + 1))
    HITS="$(awk "${SCAN}" "${file}")"
    if [ -n "${HITS}" ]; then
      fail "only Foundation, and no platform questions, in the shared module:"
      printf '%s\n' "${HITS}" | sed "s|^${ROOT}/|    |" >&2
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
