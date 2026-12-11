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
#   - nothing Connect keeps goes into UserDefaults (the verifier lives in memory and the candidate item only);
#   - cancel carries only a candidate (its own Bearer); the daily key goes only to Disconnect's key/revoke;
#   - AI calls see a Connect or Disconnect in progress as unsettled (aiReadiness via the runner's activity), Allow… pending as the
#     keychain reason; a promote or a delete waits for account work in the runner, never in the account (FREE1 round 5).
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
for route in connect/start connect/poll; do
  grep -qF "connectSend(\"${route}\", key: nil," "${CONNECT_API}" || fail "${CONNECT_API}: ${route} takes no key (key: nil, so no Authorization at all)"
done
# cancel: the candidate as its Bearer when SkyCut holds one (Sky Studio #293 round 2), nil before the poll delivered one; never the
# daily key: the daily key is read only for Disconnect's revoke.
grep -qF 'connectSend("connect/cancel", key: candidate,' "${CONNECT_API}" \
  || fail "${CONNECT_API}: connect/cancel sends the candidate it is given (its own Bearer) or nothing"
DISCONNECT="Sources/SrtFlow/SkyStudio/SkyStudioConnectDisconnect.swift"
others="$(code_files_with 'services\.readKey\(\)' | grep -v "^${DISCONNECT}\$" || true)"
[ -z "${others}" ] && [ "$(count 'services.readKey()' "${DISCONNECT}")" -eq 1 ] \
  && grep -qF 'if case .key(let key) = read { revoke = await services.api.revokeConnectKey(key) } else { revoke = .unreachable }' "${DISCONNECT}" \
  || fail "the daily key is read only by Disconnect (${DISCONNECT}), for its key/revoke and its mark (never sent with a cancel): ${others}"
# Disconnect's delete is bound to the key it began with: its generation read before the key, checked again after, passed to the
# delete (Codex on PR #604, finding 3).
python3 - "${DISCONNECT}" "${ACCOUNT}" <<'PY' || fail "Disconnect's delete is bound to the generation and the key it began with"
import sys
from pathlib import Path
disconnect, account = Path(sys.argv[1]).read_text(), Path(sys.argv[2]).read_text()
run = disconnect.split("    func run(", 1)[1].split("\n    }\n", 1)[0]
at = [run.index(n) for n in ["let generation = account.keyGeneration", "await services.readKey()",
                             "guard account.keyGeneration == generation else {", "await SkyStudioConnectDisconnect.settled(",
                             "account.removeStoredKey(expected: generation, mark: mark)"]]
assert at == sorted(at)
remove = account.split("func removeStoredKey(expected: Int, mark: String?)", 1)[1].split("\n    }\n", 1)[0]
assert "generation.expecting(expected)" in remove and "generation.current" not in remove
assert "case .stale:\n            return .superseded" in remove
PY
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
# 6. Review round 1 of PR #604 (Codex CXCONNECT1): only contract answers are terminal (a 2xx promotes only with `confirmed: true`,
#    a cancel's 200 is read by its status, a revoke counts only with `revoked: true`, a 5xx is never definite; anything else keeps
#    the candidate); exits
#    are recorded before acting, the candidate's intent write counts only when saved; the exits keep no key, verifier or request.
EXITS="Sources/SrtFlow/SkyStudio/SkyStudioConnectExits.swift"
grep -qF '?["confirmed"]?.boolValue == true ? .confirmed : .retry(after: nil)' "${CONNECT_API}" \
  && grep -qF 'return SkyStudioConnectFlow.cancel(answer: try? JSONValue.decode(data))' "${CONNECT_API}" \
  && grep -qF '?["revoked"]?.boolValue == true ? .revoked : .unreachable' "${CONNECT_API}" \
  && grep -qF 'case .network, .uploadFailed, .badAnswer: return .retry(after: nil)' "${CONNECT_FLOW}" \
  && grep -qF "return refusal.status == 404 && refusal.code == Code.notFound ? .ended : .unreachable(after: retryAfter(refusal))" "${CONNECT_FLOW}" \
  && grep -qF 'case .server(let refusal) where refusal.status >= 500:' "${CONNECT_FLOW}" \
  && grep -qF 'if case .server(let refusal) = failure, refusal.status < 500 {' "${CONNECT_FLOW}" \
  || fail "Connect: only the contract's answers end a candidate (confirm, cancel, revoke): anything SkyCut can't tell keeps it"
python3 - "${CONNECT_RUNNER}" <<'PY' || fail "${CONNECT_RUNNER}: exits recorded before acting; the intent write counts only when saved"
import sys
from pathlib import Path
runner = Path(sys.argv[1]).read_text()
def body(name):
    return runner.split(name, 1)[1].split("\n    }\n", 1)[0]
set_intent = body("    private func setIntent(")
assert set_intent.index("services.exits.record(") < set_intent.index("startResolver()")
leftover = body("    private func resolveLeftover(")
assert leftover.index("services.exits.record(candidate.attempt, exit)") < leftover.index("await resolveOnce(candidate)")
assert "services.exits.record(SkyStudioConnectExits.anyAttempt, exit)" in leftover
resolve = body("    private func resolveOnce(")
assert "await services.candidate.write(candidate, .silent) == .saved" in resolve
assert "services.exits.record(candidate.attempt, .done)" in body("    private func promote(")
assert "resolveLeftover(exit: nil)" in body("    private func begin(") and "resolveLeftover(exit: .disconnect)" in body("    func disconnect(")
PY
! sed 's,//.*,,' "${EXITS}" | grep -qE 'codeVerifier|requestID|\.key\b|machineHash' \
  || fail "${EXITS}: the exits keep attempt ids and words only, never a key, a verifier or the request"
grep -qF 'if keychainDialogOpen { return .failed(.needsKeychainPermission) }' "${ACCOUNT}" \
  && grep -qF 'if access == .interactive { keychainDialogOpen = true } else { checking = true }' "${ACCOUNT}" \
  || fail "${ACCOUNT}: macOS's dialog waiting after Allow… is the keychain reason for AI calls, never account_checking"

# 5. AI calls see a Connect in progress (FREE1 round 5): the runner reports its activity whenever its phase or Disconnect changes,
#    and aiReadiness answers it after the account's own work in flight and before "no key = ready"; the browser wait stays in the
#    runner (the account is never `checking` for it), and a promote or delete waits for account work in the runner, not the account.
grep -qF '@Published private(set) var phase: Phase = .idle { didSet { reportActivity() } }' "${CONNECT_RUNNER}" \
  && grep -qF '@Published private(set) var disconnecting = false { didSet { reportActivity() } }' "${CONNECT_RUNNER}" \
  && [ "$(count 'account.connectActivity(' "${CONNECT_RUNNER}")" -eq 1 ] \
  || fail "${CONNECT_RUNNER}: the runner reports its activity to the account on every phase and Disconnect change"
python3 - "${ACCOUNT}" "${CONNECT_RUNNER}" <<'PY' || fail "aiReadiness: a Connect in progress is checking, Allow… pending the keychain reason; promote and delete wait in the runner"
import sys
from pathlib import Path
account, runner = Path(sys.argv[1]).read_text(), Path(sys.argv[2]).read_text()
readiness = account.split("    private func aiReadiness(_ license: SkyCutLicense) -> Readiness {", 1)[1].split("\n    }\n", 1)[0]
at = [readiness.index(n) for n in ["if launching != nil || checking || asking != nil || authorizingKeychain { return .checking }",
                                    "switch runnerActivity {", "case .connecting: return .checking",
                                    "case .needsPermission: return .failed(.needsKeychainPermission)",
                                    "guard hasKey, license.basis != .server else { return .ready }"]]
assert at == sorted(at)
for name in ["func promote(", "func removeStoredKey("]:
    body = account.split(name, 1)[1].split("\n    }\n", 1)[0]
    assert "isBusy" not in body and "sleep" not in body and "while " not in body
promote = runner.split("    private func promote(", 1)[1].split("\n    }\n", 1)[0]
assert promote.index("await SkyStudioConnectDisconnect.settled(") < promote.index("account.promote(")
PY
python3 - "${ACCOUNT}" <<'PY' || fail "${ACCOUNT}: the launch retries a delete Disconnect could not do before its first keychain look, bound to the generation read before the key"
import sys
from pathlib import Path
source = Path(sys.argv[1]).read_text()
start = source.split("    func start() {", 1)[1].split("\n    }\n", 1)[0]
assert start.index("await retryDeadKeyDelete()") < start.index("await prepareKeychain()")
retry = source.split("    func retryDeadKeyDelete() async {", 1)[1].split("\n    }\n", 1)[0]
assert retry.index("let began = generation.current") < retry.index("storedKeyForDeadKeyCheck()")
assert "writes.remove(generation.expecting(began), .silent)" in retry and "generation.current)" not in retry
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
