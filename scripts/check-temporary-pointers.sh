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
# How: SwiftPM always asks the compiler for serialized diagnostics (.dia) next to the objects: one per source file in a
# debug build (named in <Target>.build/output-file-map.json, so a deleted file's old one doesn't count) and one per module
# in a release build (<Target>.build/<Target>.dia). A file's .dia is rewritten only when that file compiles, so the set is
# complete after an incremental build too. One that names the group, or holds the diagnostic's text, refuses the build.
# The control runs first, every time: a two-file fixture package built with the same toolchain and configuration, the
# bug's pattern in Dangling.swift and the fix's in Kept.swift. The probe must flag exactly Dangling.swift's two settings,
# so a toolchain that stops recording the group turns this red instead of letting everything pass.
#
# Usage:
#   scripts/check-temporary-pointers.sh            # builds the package (debug, incremental) and probes its debug folder
#   scripts/check-temporary-pointers.sh <folder>   # probes a SwiftPM bin folder already built (build-app.sh: release)
# scripts/check-all.sh runs it right after the full App build; scripts/build-app.sh runs it on the release build before
# packaging. Exit 0: clean. 1: a pointer outlives its call. 2: the probe can't see (control failed, nothing to read).
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh

FOLDER="${1:-}"
if [ -z "${FOLDER}" ]; then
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

# Reads every current .dia of a bin folder. Prints "count<TAB>files read" first, then one line per .dia holding the group:
# "label<TAB>diagnostics<TAB>message". The label is the source file (debug) or "<module> (whole module)" (release).
read -r -d '' SCAN <<'PY' || true
import json, os, re, sys

folder, root = sys.argv[1], os.path.realpath(sys.argv[2])
MESSAGES = (b"must be a pointer that outlives the call", b"results in a dangling")
found, read = [], 0
for entry in sorted(os.listdir(folder)):
    build = os.path.join(folder, entry)
    mapping = os.path.join(build, "output-file-map.json")
    if not entry.endswith(".build") or not os.path.isfile(mapping):
        continue
    module = entry[: -len(".build")]
    candidates = [(module + " (whole module)", os.path.join(build, module + ".dia"))]
    with open(mapping, encoding="utf-8") as handle:
        for source, outputs in json.load(handle).items():
            if source and outputs.get("diagnostics"):
                label = os.path.realpath(source)
                label = os.path.relpath(label, root) if label.startswith(root + os.sep) else label
                candidates.append((label, outputs["diagnostics"]))
    for label, path in candidates:
        if not os.path.isfile(path):
            continue
        read += 1
        with open(path, "rb") as handle:
            data = handle.read()
        count = sum(data.count(message) for message in MESSAGES)
        if count == 0 and b"TemporaryPointers" not in data:
            continue
        texts = sorted({run.decode("ascii") for run in re.findall(rb"[\x20-\x7e]{8,}", data)
                        if any(message in run for message in MESSAGES)})
        found.append((label, max(count, 1), " | ".join(texts) or "(the TemporaryPointers group, text not readable)"))
print(f"{len(found)}\t{read}")
for label, count, text in found:
    print(f"{label}\t{count}\t{text}")
PY

# ---- The control: the same toolchain and configuration must flag the bug's pattern and pass the fix's ----
FIXTURE="$(mktemp -d)"
trap 'rm -rf "${FIXTURE}"' EXIT
mkdir -p "${FIXTURE}/Sources/PointerProbe"
cat > "${FIXTURE}/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription

let package = Package(name: "PointerProbe", platforms: [.macOS("15.0")], targets: [.target(name: "PointerProbe")])
SWIFT
cat > "${FIXTURE}/Sources/PointerProbe/Dangling.swift" <<'SWIFT'
import CoreText

// B118's bug: each `&x` is valid only during its CTParagraphStyleSetting init, CoreText reads it later.
public func danglingStyle() -> CTParagraphStyle {
    var alignment = CTTextAlignment.center
    var lineHeightMultiple = CGFloat(1.5)
    let settings = [
        CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: &alignment),
        CTParagraphStyleSetting(spec: .lineHeightMultiple, valueSize: MemoryLayout<CGFloat>.size, value: &lineHeightMultiple),
    ]
    return CTParagraphStyleCreate(settings, settings.count)
}
SWIFT
cat > "${FIXTURE}/Sources/PointerProbe/Kept.swift" <<'SWIFT'
import CoreText

// The fix (Sources/SrtFlow/VideoEditTextLayout.swift): both values stay alive across CTParagraphStyleCreate.
public func keptStyle() -> CTParagraphStyle {
    withUnsafeBytes(of: CTTextAlignment.center) { alignment in
        withUnsafeBytes(of: CGFloat(1.5)) { lineHeight in
            let settings = [
                CTParagraphStyleSetting(spec: .alignment, valueSize: alignment.count, value: alignment.baseAddress!),
                CTParagraphStyleSetting(spec: .lineHeightMultiple, valueSize: lineHeight.count, value: lineHeight.baseAddress!),
            ]
            return CTParagraphStyleCreate(settings, settings.count)
        }
    }
}
SWIFT
echo "==> control: the fixture package (${CONFIG}), the bug's pattern next to the fix's"
FIXTURE_OUT="$(swiftpm build --package-path "${FIXTURE}" --arch arm64 -c "${CONFIG}" 2>&1)" \
  || { printf '%s\n' "${FIXTURE_OUT}" >&2; echo "✗ the control fixture does not build" >&2; exit 2; }
FIXTURE_BIN="$(swiftpm build --package-path "${FIXTURE}" --arch arm64 -c "${CONFIG}" --show-bin-path)"
CONTROL="$(python3 -I -c "${SCAN}" "${FIXTURE_BIN}" "${FIXTURE}")"
CONTROL_FLAGGED="$(sed -n '2,$p' <<<"${CONTROL}" | cut -f1,2)"
WANT_LABEL=Sources/PointerProbe/Dangling.swift
if [ "${CONFIG}" = release ]; then WANT_LABEL="PointerProbe (whole module)"; fi
WANT="$(printf '%s\t2' "${WANT_LABEL}")"
if [ "${CONTROL_FLAGGED}" != "${WANT}" ]; then
  echo "✗ the control failed: only ${WANT_LABEL} should be flagged, with 2 diagnostics. The probe read (flagged, files read;" >&2
  echo "  then label, diagnostics, text):" >&2
  printf '%s\n' "${CONTROL}" | sed 's/^/    /' >&2
  echo "  This toolchain no longer records TemporaryPointers in its .dia files the way the probe reads them (or the fix's" >&2
  echo "  pattern warns now). Fix the probe before trusting a green result: it would pass everything." >&2
  exit 2
fi

# ---- The build ----
RESULT="$(python3 -I -c "${SCAN}" "${FOLDER}" "$(pwd)")"
read -r FLAGGED READ <<<"$(head -1 <<<"${RESULT}")"
if [ "${READ}" -eq 0 ]; then
  echo "✗ no serialized diagnostics (.dia) in ${FOLDER}: nothing to probe (an empty scan passes everything)" >&2
  exit 2
fi
if [ "${FLAGGED}" -ne 0 ]; then
  echo "✗ a pointer outlives the call it was made for (${CONFIG} build, compiler group TemporaryPointers):" >&2
  sed -n '2,$p' <<<"${RESULT}" | while IFS="$(printf '\t')" read -r label count text; do
    echo "  ${label}: ${count}× ${text}" >&2
  done
  echo "  The build log names file:line (search it for TemporaryPointers). Keep the value alive across the call that" >&2
  echo "  reads the pointer: withUnsafeBytes(of:) / withUnsafePointer(to:) around both (docs/architecture/text-overlays.md," >&2
  echo "  \"Pointers handed to CoreText outlive the create call\")." >&2
  exit 1
fi
echo "✓ no pointer outlives its call: ${READ} diagnostics files of the ${CONFIG} build read (control: Dangling.swift flagged, Kept.swift clean)"
