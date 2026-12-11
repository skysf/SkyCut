#!/usr/bin/env bash
# One part of checks/sky-studio-wiring.sh: one-click «Connect Sky Studio» (2026-12-11, impl-briefs CONNECT0 Revision 1 §7.2).
#
# Not run alone: sky-studio-wiring.sh sources it (before its final gate) and shares fail / count / code_files_with.
# The behaviour is checked by scripts/check-sky-studio.sh (ConnectChecks, ConnectRunnerChecks, ConnectInstallChecks); this part
# pins the wiring:
#   - Connect's five routes are written only in SkyStudioConnectAPI, every one through SkyStudioAPI.request and the one sender
#     whose task delegate refuses redirects (a 3xx is never followed: it would carry the verifier or the key elsewhere); start,
#     poll and cancel send no key; that file makes no session of its own;
#   - the browser opens only from the runner, at the address SkyStudioConnectFlow.verificationURL accepted (after the check), and
#     only from the user's Connect / Open the Browser Again; NSWorkspace opens nothing else for Connect;
#   - no AI tool, no MCP file and no background path names the runner: only the Settings rows start it;
#   - the install credential's keychain item is named and read only in SkyStudioConnectInstall, its value sent only by the runner;
#   - the key's origin (kSecAttrGeneric) is written and read only in KeychainSecret;
#   - nothing on the Connect path calls the voice standing-grant migration (migrateIfNeeded: CONNECT0 F7);
#   - the verifier is never stored: the only UserDefaults the runner writes is the confirmed mark, a SHA-256 of the key.
# Long-term rules: docs/architecture/sky-studio-account.md "Connect".

CONNECT_API="Sources/SrtFlow/SkyStudio/SkyStudioConnectAPI.swift"
CONNECT_FLOW="Sources/SrtFlow/SkyStudio/SkyStudioConnectFlow.swift"
CONNECT_RUNNER="Sources/SrtFlow/SkyStudio/SkyStudioConnect.swift"
CONNECT_INSTALL="Sources/SrtFlow/SkyStudio/SkyStudioConnectInstall.swift"
CONNECT_ROWS="Sources/SrtFlow/SkyStudio/SkyStudioConnectSection.swift"
for file in "${CONNECT_API}" "${CONNECT_FLOW}" "${CONNECT_RUNNER}" "${CONNECT_INSTALL}" "${CONNECT_ROWS}"; do
  [ -f "${file}" ] || fail "can't find ${file}: renamed? update checks/sky-studio-wiring/connect.sh (an empty scan is a false green)"
done

# 1. The routes, their headers, no redirects.
for route in connect/start connect/poll connect/confirm connect/cancel key/revoke; do
  others="$(code_files_with "\"${route}\"" | grep -v "^${CONNECT_API}\$" || true)"
  [ -z "${others}" ] || fail "these files write Connect's route ${route}: $(tr '\n' ' ' <<<"${others}")— only SkyStudioConnectAPI does"
  [ "$(count "connectSend(\"${route}\"" "${CONNECT_API}")" -eq 1 ] || fail "${CONNECT_API}: ${route} goes out through connectSend, once"
done
for route in connect/start connect/poll connect/cancel; do
  grep -qF "connectSend(\"${route}\", key: nil," "${CONNECT_API}" || fail "${CONNECT_API}: ${route} takes no key (key: nil, so no Authorization at all)"
done
[ "$(count 'var post = request(path, key: key, method: "POST", body: try body.encodedData())' "${CONNECT_API}")" -eq 1 ] \
  && [ "$(count 'session.data(for: post, delegate: SkyStudioConnectRedirects())' "${CONNECT_API}")" -eq 1 ] \
  && [ "$(count 'session.data(' "${CONNECT_API}")" -eq 1 ] \
  && [ "$(count 'completionHandler(nil)' "${CONNECT_API}")" -eq 1 ] \
  || fail "${CONNECT_API}: every Connect request is SkyStudioAPI.request sent once through the redirect-refusing delegate"
! grep -qE 'URLSession\(|URLSessionConfiguration' "${CONNECT_API}" \
  || fail "${CONNECT_API}: makes no session of its own (it uses SkyStudioAPI's session; URLSession only for the delegate's type)"

# 2. The browser: the checked address only, from the user's clicks only.
[ "$(count 'NSWorkspace.shared.open' "${CONNECT_RUNNER}")" -eq 1 ] && grep -qF 'open: { NSWorkspace.shared.open($0) },' "${CONNECT_RUNNER}" \
  || fail "${CONNECT_RUNNER}: the browser opens through services.open (NSWorkspace once, in the production services)"
[ "$(count 'services.open(' "${CONNECT_RUNNER}")" -eq 2 ] || fail "${CONNECT_RUNNER}: services.open only in begin and openBrowserAgain"
python3 - "${CONNECT_RUNNER}" <<'PY' || fail "${CONNECT_RUNNER}: the browser opens only after SkyStudioConnectFlow.verificationURL accepted the address"
import sys
from pathlib import Path
source = Path(sys.argv[1]).read_text()
begin = source.split("private func begin(", 1)[1].split("private func poll(", 1)[0]
assert begin.index("SkyStudioConnectFlow.verificationURL(") < begin.index("services.open(url)")
again = source.split("func openBrowserAgain()", 1)[1].split("func cancel()", 1)[0]
assert "services.open(attempt.url)" in again
PY
starters="$(code_files_with 'SkyStudioConnect\.shared\.connect\(\)|connect\.connect\(\)' | LC_ALL=C sort | tr '\n' ' ')"
[ "${starters}" = "${CONNECT_ROWS} Sources/SrtFlow/SkyStudio/SkyStudioSettingsSection.swift " ] \
  || fail "only the Settings rows start Connect (the Connect button, and Connect again after a refused key): ${starters:-nowhere}"
others="$(code_files_with 'SkyStudioConnect' | grep -E '/AI[A-Za-z]*\.swift$|SrtFlowMCP' || true)"
[ -z "${others}" ] || fail "an AI tool or MCP file names the Connect runner: $(tr '\n' ' ' <<<"${others}")— no tool starts Connect"

# 3. The install credential and the key's origin.
others="$(code_files_with '"connect-install"|SkyStudioConnectInstall\.(secret|cache)' | grep -v "^${CONNECT_INSTALL}\$" || true)"
[ -z "${others}" ] || fail "the install credential's keychain item is used outside SkyStudioConnectInstall: $(tr '\n' ' ' <<<"${others}")"
others="$(code_files_with 'SkyStudioConnectInstall\.proof\(' | grep -v "^${CONNECT_RUNNER}\$" || true)"
[ -z "${others}" ] || fail "the install credential is read outside the runner: $(tr '\n' ' ' <<<"${others}")"
others="$(code_files_with 'kSecAttrGeneric' | grep -v "^${KEYCHAIN}\$" || true)"
[ -z "${others}" ] || fail "the key's origin (kSecAttrGeneric) is touched outside KeychainSecret: $(tr '\n' ' ' <<<"${others}")"

# 4. No voice standing-grant migration on the Connect path; the verifier never stored.
for file in "${CONNECT_API}" "${CONNECT_FLOW}" "${CONNECT_RUNNER}" "${CONNECT_INSTALL}" "${CONNECT_ROWS}"; do
  ! grep -qF 'migrateIfNeeded' "${file}" || fail "${file}: Connect never calls SkyStudioVoiceStanding.migrateIfNeeded (CONNECT0 F7)"
done
marks="$(grep -F 'marks.set(' "${CONNECT_RUNNER}" || true)"
[ -n "${marks}" ] && ! grep -vqF 'SkyStudioConnectFlow.keyMark(' <<<"${marks}" \
  || fail "${CONNECT_RUNNER}: the runner stores only the confirmed mark (a SHA-256 of the key), never the verifier or the key"
