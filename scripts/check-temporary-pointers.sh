#!/usr/bin/env bash
# No pointer outlives the call it was made for: refuses a SwiftPM build whose compile reported a diagnostic of the
# compiler's TemporaryPointers group, i.e. an `&x`, an array or a string turned into a pointer that the callee keeps
# (CTParagraphStyleSetting's `value`, `UnsafeRawPointer(&x)`, a C struct's pointer field).
#
# Why (docs/architecture/text-overlays.md, "Pointers handed to CoreText outlive the create call"; the case:
# docs/bugfixes/2026-12-10-text-layout-dangling-paragraph-pointers.md): such a pointer is undefined behaviour that worked
# so far and that an optimized build may turn into garbage. Swift only warns, and the warning can't be made an error:
# the compiler lists these diagnostics as errors that it downgrades to warnings, and neither `-Werror TemporaryPointers`
# nor `-warnings-as-errors` reaches them (Swift 6.4.2, 2026-12-10).
#
# How: SwiftPM always asks the compiler for serialized diagnostics (.dia) next to the objects, and a file's .dia is
# rewritten only when that file compiles, so after an incremental build they still cover everything. Only the current
# build counts (fix round 1, 2026-12-10): the package's Swift targets and sources come from `swift package describe`, so
# a removed target's or file's old .dia, which stays in .build, is never read.
#   - debug: the .dia of every current source and of the sources SwiftPM generates (resource accessors), as
#     <Target>.build/output-file-map.json names them;
#   - release (whole-module): <Target>.build/<Target>.dia of every current target.
# A .dia that names the group, or holds the diagnostic's text, refuses the build (exit 1). One that should be there and
# isn't makes the verdict incomplete (exit 2): rebuild those files.
# The control runs first, every time: a fixture package (the bug's pattern in Dangling.swift, the fix's in Kept.swift)
# built with the same toolchain and configuration must come out with exactly Dangling.swift's two settings flagged, and
# with its .dia removed, incomplete. The fixture builds with every SWIFTPM_* variable cleared, so it never writes into the
# build under test (SWIFTPM_BUILD_DIR beats even --scratch-path). Without an argument it also runs the selection cases:
# a removed target and a removed module-named file leave old .dia files that must not count, and a current file whose
# .dia is gone must not pass.
#
# Usage:
#   scripts/check-temporary-pointers.sh            # builds the package (debug, incremental), runs the cases, probes it
#   scripts/check-temporary-pointers.sh <folder>   # probes a SwiftPM bin folder already built (build-app.sh: release)
# scripts/check-all.sh runs it right after the full App build; scripts/build-app.sh runs it on the release build before
# packaging. Exit 0: clean. 1: a pointer outlives its call. 2: the probe can't tell (control or case failed, .dia missing).
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh

FOLDER="${1:-}"
CASES=0
if [ -z "${FOLDER}" ]; then
  CASES=1
  echo "==> swift build --arch arm64 (the package, debug)"
  # SwiftPM prints compile errors on stdout: quiet when it builds, the whole output when it fails.
  BUILD_OUT="$(swiftpm build --arch arm64 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
  FOLDER="$(swiftpm build --arch arm64 --show-bin-path)"
fi
if [ ! -d "${FOLDER}" ]; then
  echo "✗ no SwiftPM bin folder at ${FOLDER}" >&2
  exit 2
fi
CONFIG=debug
if [ "$(basename "${FOLDER}")" = release ]; then CONFIG=release; fi
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

# scan <bin folder> <package root> <describe json>: line 1 "flagged<TAB>files read<TAB>missing", then "missing<TAB>what"
# and "flagged<TAB>label<TAB>diagnostics<TAB>text" lines. The label is a source file (debug) or "<module> (whole module)".
read -r -d '' SCAN <<'PY' || true
import json, os, re, sys

folder, root, described, config = sys.argv[1], os.path.realpath(sys.argv[2]), sys.argv[3], sys.argv[4]
MESSAGES = (b"must be a pointer that outlives the call", b"results in a dangling")
found, missing, read = [], [], 0


def label(path):
    return os.path.relpath(path, root) if path.startswith(root + os.sep) else path


def scan(name, path):
    global read
    read += 1
    with open(path, "rb") as handle:
        data = handle.read()
    count = sum(data.count(message) for message in MESSAGES)
    if count == 0 and b"TemporaryPointers" not in data:
        return
    texts = sorted({run.decode("ascii") for run in re.findall(rb"[\x20-\x7e]{8,}", data)
                    if any(message in run for message in MESSAGES)})
    found.append((name, max(count, 1), " | ".join(texts) or "(the TemporaryPointers group, text not readable)"))


with open(described, encoding="utf-8") as handle:
    targets = [t for t in json.load(handle)["targets"] if t.get("module_type") == "SwiftTarget"]
for target in targets:
    module = target.get("c99name") or target["name"]
    build = os.path.join(folder, module + ".build")
    if config == "release":
        dia = os.path.join(build, module + ".dia")
        if os.path.isfile(dia):
            scan(module + " (whole module)", dia)
        else:
            missing.append(f"{module} (whole module): no {module}.dia")
        continue
    mapping = os.path.join(build, "output-file-map.json")
    if not os.path.isfile(mapping):
        missing.append(f"{module}: no output-file-map.json")
        continue
    with open(mapping, encoding="utf-8") as handle:
        entries = {os.path.realpath(source): outputs for source, outputs in json.load(handle).items() if source}
    current = {os.path.realpath(os.path.join(root, target["path"], source)) for source in target.get("sources", [])}
    for source in sorted(current - entries.keys()):
        missing.append(f"{label(source)}: not in {module}'s build plan")
    for source, outputs in sorted(entries.items()):
        # A file the package no longer has: its old .dia doesn't count. Generated sources exist in .build.
        if source not in current and not os.path.isfile(source):
            continue
        dia = outputs.get("diagnostics")
        if dia and os.path.isfile(dia):
            scan(label(source), dia)
        else:
            missing.append(f"{label(source)}: no .dia")
print(f"{len(found)}\t{read}\t{len(missing)}")
for what in missing:
    print(f"missing\t{what}")
for name, count, text in found:
    print(f"flagged\t{name}\t{count}\t{text}")
PY

# probe <bin folder> <package root> <describe json> <config>: prints the scan's lines.
probe() { python3 -I -c "${SCAN}" "$@"; }
# verdict <scan output>: says why, returns 0 clean, 1 flagged, 2 incomplete or nothing read.
verdict() {
  local result="$1" flagged files missing
  read -r flagged files missing <<<"$(head -1 <<<"${result}")"
  if [ "${flagged}" -ne 0 ]; then
    echo "✗ a pointer outlives the call it was made for (compiler group TemporaryPointers):" >&2
    awk -F '\t' '$1 == "flagged" { print $2 "\t" $3 "\t" $4 }' <<<"${result}" | while IFS="$(printf '\t')" read -r label count text; do
      echo "  ${label}: ${count}× ${text}" >&2
    done
    echo "  The build log names file:line (search it for TemporaryPointers). Keep the value alive across the call that" >&2
    echo "  reads the pointer: withUnsafeBytes(of:) / withUnsafePointer(to:) around both (docs/architecture/text-overlays.md," >&2
    echo "  \"Pointers handed to CoreText outlive the create call\")." >&2
    return 1
  fi
  if [ "${missing}" -ne 0 ]; then
    echo "✗ the build's diagnostics are incomplete: ${missing} current file(s) or module(s) without a .dia, so no verdict:" >&2
    awk -F '\t' '$1 == "missing" && shown++ < 20 { print "  " $2 }' <<<"${result}" >&2
    echo "  Rebuild them (touch the files, or remove the build folder) and run this again." >&2
    return 2
  fi
  if [ "${files}" -eq 0 ]; then
    echo "✗ no serialized diagnostics (.dia) to read: nothing to probe (an empty scan passes everything)" >&2
    return 2
  fi
  return 0
}
# expect <what> <wanted status> <scan output>: one control or case.
expect() {
  local what="$1" wanted="$2" result="$3" status=0
  verdict "${result}" > "${WORK}/verdict.txt" 2>&1 || status=$?
  if [ "${status}" != "${wanted}" ]; then
    echo "✗ ${what}: the probe answered ${status}, not ${wanted}. What it read (flagged, files, missing; then the lines):" >&2
    printf '%s\n' "${result}" | sed 's/^/    /' >&2
    sed 's/^/    /' "${WORK}/verdict.txt" >&2
    echo "  Fix the probe before trusting a green result: it would pass what it should refuse, or refuse a clean build." >&2
    exit 2
  fi
}
# Fixture packages build in a clean SwiftPM environment: SWIFTPM_BUILD_DIR would send them into the build under test.
fixture_swiftpm() {
  (
    for variable in $(compgen -e | grep '^SWIFTPM_' || true); do unset "${variable}"; done
    swiftpm "$@"
  )
}
# make_fixture <folder> <manifest targets> then <target>/<file> <pattern> pairs: dangling or kept.
make_fixture() {
  local root="$1" targets="$2" path function_name
  shift 2
  mkdir -p "${root}"
  printf '%s\n' "// swift-tools-version: 5.9" "import PackageDescription" "" \
    "let package = Package(name: \"PointerProbe\", platforms: [.macOS(\"15.0\")], targets: [${targets}])" > "${root}/Package.swift"
  while [ $# -ge 2 ]; do
    path="${root}/Sources/$1"
    mkdir -p "$(dirname "${path}")"
    function_name="$(basename "$1" .swift | tr -cd 'A-Za-z')Style"
    if [ "$2" = dangling ]; then
      # B118's bug: each `&x` is valid only during its CTParagraphStyleSetting init, CoreText reads it later.
      printf '%s\n' "import CoreText" "" "public func dangling${function_name}() -> CTParagraphStyle {" \
        "    var alignment = CTTextAlignment.center" "    var lineHeightMultiple = CGFloat(1.5)" "    let settings = [" \
        "        CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: &alignment)," \
        "        CTParagraphStyleSetting(spec: .lineHeightMultiple, valueSize: MemoryLayout<CGFloat>.size, value: &lineHeightMultiple)," \
        "    ]" "    return CTParagraphStyleCreate(settings, settings.count)" "}" > "${path}"
    else
      # The fix (Sources/SrtFlow/VideoEditTextLayout.swift): both values stay alive across CTParagraphStyleCreate.
      printf '%s\n' "import CoreText" "" "public func kept${function_name}() -> CTParagraphStyle {" \
        "    withUnsafeBytes(of: CTTextAlignment.center) { alignment in" "        withUnsafeBytes(of: CGFloat(1.5)) { lineHeight in" \
        "            let settings = [" \
        "                CTParagraphStyleSetting(spec: .alignment, valueSize: alignment.count, value: alignment.baseAddress!)," \
        "                CTParagraphStyleSetting(spec: .lineHeightMultiple, valueSize: lineHeight.count, value: lineHeight.baseAddress!)," \
        "            ]" "            return CTParagraphStyleCreate(settings, settings.count)" "        }" "    }" "}" > "${path}"
    fi
    shift 2
  done
}
# build_fixture <folder> <config>: builds it, describes it; prints its bin folder.
build_fixture() {
  local out
  out="$(fixture_swiftpm build --package-path "$1" --arch arm64 -c "$2" 2>&1)" \
    || { printf '%s\n' "${out}" >&2; echo "✗ the fixture package at $1 does not build" >&2; exit 2; }
  fixture_swiftpm package --package-path "$1" describe --type json > "$1/describe.json"
  fixture_swiftpm build --package-path "$1" --arch arm64 -c "$2" --show-bin-path
}

# ---- The control: the same toolchain and configuration must flag the bug's pattern and pass the fix's ----
echo "==> control: a fixture package (${CONFIG}), the bug's pattern next to the fix's"
CONTROL="${WORK}/control"
make_fixture "${CONTROL}" '.target(name: "PointerProbe")' PointerProbe/Dangling.swift dangling PointerProbe/Kept.swift kept
CONTROL_BIN="$(build_fixture "${CONTROL}" "${CONFIG}")"
RESULT="$(probe "${CONTROL_BIN}" "${CONTROL}" "${CONTROL}/describe.json" "${CONFIG}")"
expect "control: the fixture's bug" 1 "${RESULT}"
FLAGGED="$(awk -F '\t' '$1 == "flagged" { print $2 "\t" $3 }' <<<"${RESULT}")"
WANT_LABEL=Sources/PointerProbe/Dangling.swift
REMOVE="${CONTROL_BIN}/PointerProbe.build/Dangling.dia"
if [ "${CONFIG}" = release ]; then
  WANT_LABEL="PointerProbe (whole module)"
  REMOVE="${CONTROL_BIN}/PointerProbe.build/PointerProbe.dia"
fi
if [ "${FLAGGED}" != "$(printf '%s\t2' "${WANT_LABEL}")" ]; then
  echo "✗ the control failed: only ${WANT_LABEL} should be flagged, with 2 diagnostics; the probe read:" >&2
  printf '%s\n' "${RESULT}" | sed 's/^/    /' >&2
  echo "  This toolchain no longer records TemporaryPointers in its .dia files the way the probe reads them (or the fix's" >&2
  echo "  pattern warns now). Fix the probe before trusting a green result: it would pass everything." >&2
  exit 2
fi
rm -f "${REMOVE}"
expect "control: the fixture with its flagged .dia removed" 2 \
  "$(probe "${CONTROL_BIN}" "${CONTROL}" "${CONTROL}/describe.json" "${CONFIG}")"

# ---- The cases (no argument: CI and check-local): old diagnostics of removed code never count ----
if [ "${CASES}" = 1 ]; then
  echo "==> cases: a removed target and a removed module-named file, then a current file without its .dia"
  CASE="${WORK}/case"
  make_fixture "${CASE}" '.target(name: "Probe"), .target(name: "Gone")' \
    Probe/Probe.swift dangling Probe/Kept.swift kept Gone/Gone.swift dangling
  CASE_BIN="$(build_fixture "${CASE}" debug)"
  expect "cases: both dangling files flagged before the removal" 1 \
    "$(probe "${CASE_BIN}" "${CASE}" "${CASE}/describe.json" debug)"
  # Probe.swift's .dia is Probe.build/Probe.dia, the name a whole-module build gives the module's.
  rm -rf "${CASE}/Sources/Gone" "${CASE}/Sources/Probe/Probe.swift"
  make_fixture "${CASE}" '.target(name: "Probe")'
  CASE_BIN="$(build_fixture "${CASE}" debug)"
  for stale in "${CASE_BIN}/Gone.build/Gone.dia" "${CASE_BIN}/Probe.build/Probe.dia"; do
    [ -f "${stale}" ] || { echo "✗ cases: SwiftPM removed ${stale}: the case tests nothing now, rework it" >&2; exit 2; }
  done
  expect "cases: a removed target and a removed module-named file leave old .dia files that don't count" 0 \
    "$(probe "${CASE_BIN}" "${CASE}" "${CASE}/describe.json" debug)"
  rm -f "${CASE_BIN}/Probe.build/Kept.dia"
  expect "cases: a current file without its .dia" 2 "$(probe "${CASE_BIN}" "${CASE}" "${CASE}/describe.json" debug)"
fi

# ---- The build ----
swiftpm package describe --type json > "${WORK}/describe.json"
RESULT="$(probe "${FOLDER}" "$(pwd)" "${WORK}/describe.json" "${CONFIG}")"
STATUS=0
verdict "${RESULT}" || STATUS=$?
if [ "${STATUS}" -ne 0 ]; then
  echo "  (${CONFIG} build at ${FOLDER})" >&2
  exit "${STATUS}"
fi
read -r _ FILES _ <<<"$(head -1 <<<"${RESULT}")"
CHECKED="control"
if [ "${CASES}" = 1 ]; then CHECKED="control and cases"; fi
echo "✓ no pointer outlives its call: ${FILES} diagnostics files of the current ${CONFIG} build read (${CHECKED} passed)"
