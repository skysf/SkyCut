#!/usr/bin/env bash
# One part of checks/sky-studio-wiring.sh: one-click «Connect Sky Studio» (2026-12-11, impl-briefs CONNECT0 Revision 2 §7.2).
#
# Not run alone: sky-studio-wiring.sh sources it (before its final gate) and shares fail / count / code_files_with.
# The behaviour is checked by scripts/check-sky-studio.sh (Connect*Checks) and scripts/check-export-profile.sh
# (ConnectAccountChecks); this part pins the wiring:
#   - Connect's five routes are written only in SkyStudioConnectAPI, every one through SkyStudioAPI.request and the one sender
#     whose task delegate refuses redirects (a 3xx is never followed: it would carry the verifier or the key elsewhere); start,
#     poll and cancel send no key; that file makes no session of its own;
#   - the browser opens only from the runner, at the address SkyStudioConnectFlow.verificationURL accepted (after the check), and
#     only from the user's Connect / Open the Browser Again; NSWorkspace opens nothing else for Connect;
#   - no AI tool, no MCP file and no background path names the runner: only the Settings rows start it;
#   - the install proof's keychain item is named and read only in SkyStudioConnectInstall (made with `add`, never an update), its
#     value read only by the production services; the candidate item only in SkyStudioConnectCandidate (the promote that deletes
#     it in SkyStudioKeyWrites, the account forgetting its cached copy): the candidate never goes into the daily key but by promote;
#   - the key's origin (kSecAttrGeneric) is written and read only in KeychainSecret;
#   - the account writes and deletes the daily key only through SkyStudioKey.writes (generation-checked); the runner never does;
#   - the voice standing-grant migration only behind the legacy-origin check (CONNECT0 R6): never for Connect or a new paste;
#   - the launch retries a delete Disconnect could not do (deadKeyPending) before its first keychain look;
#   - nothing Connect keeps goes into UserDefaults (the verifier lives in memory and the candidate item only).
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
CONNECT_SERVICES="Sources/SrtFlow/SkyStudio/SkyStudioConnectServices.swift"
others="$(code_files_with 'NSWorkspace\.shared\.open' | grep -E 'SkyStudioConnect' | grep -v "^${CONNECT_SERVICES}\$" || true)"
[ -z "${others}" ] && grep -qF 'open: { NSWorkspace.shared.open($0) },' "${CONNECT_SERVICES}" \
  || fail "the browser opens only through services.open (NSWorkspace once, in the production services): ${others}"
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
others="$(code_files_with 'SkyStudioConnectInstall\.proof\(' | grep -v "^${CONNECT_SERVICES}\$" || true)"
[ -z "${others}" ] || fail "the install proof is read outside the production services: $(tr '\n' ' ' <<<"${others}")"
grep -qF 'await secret.add($0, access: $1)' "${CONNECT_INSTALL}" && ! grep -qF 'replace: { await secret.add' "${CONNECT_INSTALL}" \
  || fail "${CONNECT_INSTALL}: a new proof is made with add (never an update): the first writer wins"
CANDIDATE="Sources/SrtFlow/SkyStudio/SkyStudioConnectCandidate.swift"
WRITES="Sources/SrtFlow/SkyStudio/SkyStudioKeyWrites.swift"
others="$(code_files_with '"connect-candidate"|SkyStudioConnectCandidateItem\.(secret|cache)' | grep -v "^${CANDIDATE}\$" \
  | grep -v "^${WRITES}\$" | grep -v "^${ACCOUNT}\$" || true)"
[ -z "${others}" ] || fail "the candidate item is used outside its file (and the promote): $(tr '\n' ' ' <<<"${others}")"
others="$(code_files_with 'SkyStudioKey\.secret\.(save|delete|remove|promote)\(' | grep -v "^${WRITES}\$" || true)"
[ -z "${others}" ] || fail "the daily key is written outside SkyStudioKey.writes (generation-checked): $(tr '\n' ' ' <<<"${others}")"
! grep -qE 'SkyStudioKey\.(writes|secret)' "${CONNECT_RUNNER}" || fail "${CONNECT_RUNNER}: the runner never writes the daily key (the account promotes)"
others="$(code_files_with 'kSecAttrGeneric' | grep -v "^${KEYCHAIN}\$" || true)"
[ -z "${others}" ] || fail "the key's origin (kSecAttrGeneric) is touched outside KeychainSecret: $(tr '\n' ' ' <<<"${others}")"

# 4. The voice standing-grant migration only for a legacy key; nothing Connect keeps in UserDefaults.
for file in "${CONNECT_API}" "${CONNECT_FLOW}" "${CONNECT_RUNNER}" "${CONNECT_INSTALL}" "${CONNECT_ROWS}" "${CANDIDATE}" "${CONNECT_SERVICES}"; do
  ! grep -qF 'migrateIfNeeded' "${file}" || fail "${file}: Connect never calls SkyStudioVoiceStanding.migrateIfNeeded (CONNECT0 R6)"
  stripped="$(sed 's,//.*,,' "${file}")"
  ! grep -qE 'UserDefaults|defaults\.set\(' <<<"${stripped}" || fail "${file}: nothing Connect keeps goes into UserDefaults (the verifier and the key never)"
done
python3 - "${ACCOUNT}" <<'PY' || fail "${ACCOUNT}: the launch retries a delete Disconnect could not do before its first keychain look"
import sys
from pathlib import Path
start = Path(sys.argv[1]).read_text().split("    func start() {", 1)[1].split("\n    }\n", 1)[0]
assert start.index("await retryDeadKeyDelete()") < start.index("await prepareKeychain()")
PY
python3 - "${ACCOUNT}" <<'PY' || fail "${ACCOUNT}: migrateIfNeeded runs only behind the legacy-origin check (CONNECT0 R6), once"
import sys
from pathlib import Path
source = Path(sys.argv[1]).read_text()
assert source.count("migrateIfNeeded(") == 1, "one call"
gate = source.split("private func migrateIfLegacy(", 1)[1].split("\n    }\n", 1)[0]
assert gate.index("SkyStudioKey.cache.storedOrigin() == .legacy") < gate.index("migrateIfNeeded(")
assert "promote(" not in gate
PY
