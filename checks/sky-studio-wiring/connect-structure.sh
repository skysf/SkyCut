#!/usr/bin/env bash
# One part of checks/sky-studio-wiring.sh, sourced by checks/sky-studio-wiring/connect.sh (shares fail / count / code_files_with and
# its file names): the structure review round 2 of PR #604 asked for (Codex CXCONNECT1R2), so the races of rounds 1 and 2 cannot
# come back by an ordinary edit:
#   1. every write and delete of a keychain item names the content it expects and is checked, done and the generation advanced in
#      the same executor job; only the user's paste writes over anything; promote is allowed only while the daily item still
#      holds what it held when the attempt began, which the candidate record carries; the candidate item is written only where
#      none is and deleted only while it holds what was read or written;
#   2. one resolver per attempt: only SkyStudioConnectResolver touches a candidate (stores, confirms, cancels, promotes, deletes),
#      its entry points only record, wake or wait, and a resolved attempt is recorded done and leaves the loop first;
#   3. one durable, ordered intent: Cancel and Disconnect are recorded before acting, a paste once it wrote (round 3, finding 1;
#      a paste and Disconnect for whatever is left too), numbered in one sequence, `done` sticky; the records keep no secret;
#   4. the answer matrix: every reply of confirm, cancel and revoke is read only by SkyStudioConnectMatrix, by exact status;
#   5. round 3: Enter obeys the Save Key button; a paste ends an attempt still starting; Connect resolves a leftover (a resolved
#      one with the click's interaction) and finishes an older Disconnect's delete before it records the daily item; a process
#      without a bundle id never reaches the keychain (keychain-native.sh).
# The behaviour: scripts/check-sky-studio.sh (ConnectKeychainChecks, ConnectRaceChecks, ConnectMatrixChecks) and
# scripts/check-export-profile.sh (ConnectAccountChecks).

RESOLVER="Sources/SrtFlow/SkyStudio/SkyStudioConnectResolver.swift"
INTENTS="Sources/SrtFlow/SkyStudio/SkyStudioConnectIntents.swift"
MATRIX="Sources/SrtFlow/SkyStudio/SkyStudioConnectMatrix.swift"
for file in "${RESOLVER}" "${INTENTS}" "${MATRIX}" "${CANDIDATE}" "${WRITES}"; do
  [ -f "${file}" ] || fail "can't find ${file}: renamed? update checks/sky-studio-wiring/connect-structure.sh (an empty scan is a false green)"
done

# 1. Content-checked keychain jobs.
python3 - "${KEYCHAIN}" <<'PY' || fail "${KEYCHAIN}: every write and delete checks the content it names, acts and advances the generation in one executor job"
import sys
from pathlib import Path
source = Path(sys.argv[1]).read_text()
def body(name):
    return source.split(name, 1)[1].split("\n    }\n", 1)[0]
save = body("    func save(_ value: String, origin: Origin?, access: Access, expecting: Content, advancing: KeychainGeneration? = nil,")
assert save.index("await KeychainSecretExecutor.run {") < save.index("refusal(expecting, access)") < save.index("writeFields(") \
    < save.index("written?()") < save.index("advancing?.bump()")
remove = body("    func remove(expecting: Content, access: Access = .silent, advancing: KeychainGeneration? = nil,")
assert remove.index("await KeychainSecretExecutor.run {") < remove.index("guard expecting != .anything else { return .stale }") \
    < remove.index("if let since, advancing?.current != since { return .stale }") \
    < remove.index("refusal(expecting, access)") < remove.index("layer.delete(baseQuery)") < remove.index("advancing?.bump()")
promote = body("    func promote(_ value: String, expecting: Content, removing candidate: KeychainSecret, candidateHolds: Content,")
assert promote.index("await KeychainSecretExecutor.run {") < promote.index("contentOnExecutor(access)") \
    < promote.index("guard found == expecting else { return .stale }") < promote.index("writeFields(value, origin: .connect)")
assert promote.count("candidate.goneOnExecutor(expecting: candidateHolds, access: access)") == 2
gone = body("    private func goneOnExecutor(expecting: Content, access: Access) -> Bool {")
assert gone.index("guard found == expecting else { return false }") < gone.index("layer.delete(baseQuery)")
PY
grep -qF 'save: { await SkyStudioKey.secret.save($0, origin: $1, access: $2, expecting: $3, advancing: SkyStudioKey.generation, written: $4) },' "${WRITES}" \
  && grep -qF 'candidateHolds: candidate, access: access, advancing: SkyStudioKey.generation)' "${WRITES}" \
  && grep -qF 'remove: { await SkyStudioKey.secret.remove(expecting: $0, access: $1, advancing: SkyStudioKey.generation, since: $2) },' "${WRITES}" \
  || fail "${WRITES}: the daily key's generation advances inside each write's and delete's own keychain job"
python3 - "${ACCOUNT}" <<'PY' || fail "${ACCOUNT}: no generation step between a keychain write and its check: the job advances it; only the paste writes over anything"
import sys
from pathlib import Path
source = Path(sys.argv[1]).read_text()
for name in ["    func promote(_ candidate: SkyStudioConnectCandidate", "    func removeStoredKey(", "    func removeDeadKey("]:
    assert "generation.bump()" not in source.split(name, 1)[1].split("\n    }\n", 1)[0], name
assert source.count(".anything") == 1 and "SkyStudioKey.writes.save(key, .paste, .interactive, .anything, {" in source
assert "promote(key, candidate.dailyBeforeContent, item, access)" in source
PY
others="$(code_files_with '\.anything\b' | grep -v "^${KEYCHAIN}\$" | grep -v "^${ACCOUNT}\$" | grep -v "^${CANDIDATE}\$" || true)"
[ -z "${others}" ] || fail "only the user's paste writes over whatever is stored (.anything): $(tr '\n' ' ' <<<"${others}")"
grep -qF 'let result = await secret.save(text, origin: nil, access: access, expecting: .absent)' "${CANDIDATE}" \
  && grep -qF 'let removed = await secret.remove(expecting: expecting, access: access)' "${CANDIDATE}" \
  && grep -qF 'case dailyBefore = "daily_before"' "${CANDIDATE}" \
  && ! grep -qE '\bintent\b' <<<"$(sed 's,//.*,,' "${CANDIDATE}")" \
  || fail "${CANDIDATE}: the candidate is written only where none is, deleted only by its content, carries daily_before and never an intent"

# 2. One resolver per attempt.
for file in "${CONNECT_RUNNER}" "${DISCONNECT}" "${CONNECT_ROWS}"; do
  ! grep -qE 'services\.candidate\.(store|delete)|account\.promote\(|connectConfirm\(' "${file}" \
    || fail "${file}: only SkyStudioConnectResolver stores, confirms, promotes or deletes a candidate"
done
python3 - "${RESOLVER}" <<'PY' || fail "${RESOLVER}: its entry points only record, wake or wait; one loop; done and out of the loop before anything else"
import re, sys
from pathlib import Path
source = Path(sys.argv[1]).read_text()
def body(name):
    return source.split(name, 1)[1].split("\n    }\n", 1)[0]
for name in ["    func take(", "    func settle(allowing: Bool = false)", "    func resume()", "    func kick()", "    func allow()",
             "    func allowReading()"]:
    entry = body(name)
    assert not re.search(r"account\.promote\(|services\.candidate\.(store|delete)\(|services\.api\.|await step\(", entry), name
assert "guard loop == nil, pending != nil else { return }" in body("    private func run()")
promote = body("    private func promote(_ current: Pending)")
assert promote.index('services.intents.record(attempt, .done)') < promote.index("pending = nil") < promote.index("events.connected()")
drop = body("    private func drop(")
assert drop.index("services.intents.record(attempt, .done)") < drop.index("await collect(current)")
collect = body("    private func collect(")
assert collect.index("let access: KeychainSecret.Access = allowed ? .interactive : .silent") < collect.index("allowed = false") \
    < collect.index("await services.candidate.delete(current.item, access)")
PY

# 3. One ordered intent, recorded before acting.
python3 - "${CONNECT_RUNNER}" "${INTENTS}" <<'PY' || fail "Cancel and Disconnect are recorded before acting, a paste once it wrote (for whatever is left too); one sequence; done sticky"
import sys
from pathlib import Path
runner, intents = Path(sys.argv[1]).read_text(), Path(sys.argv[2]).read_text()
def body(source, name):
    return source.split(name, 1)[1].split("\n    }\n", 1)[0]
cancel = body(runner, "    func cancel()")
assert cancel.index("services.intents.record(pending.candidate.attempt, .cancel)") < cancel.index("resolver.kick()")
disconnect = body(runner, "    func disconnect()")
assert disconnect.index("recordDisconnect()") < disconnect.index("Task {")
paste = body(runner, "    func pasteReplacedKey()")
assert paste.index("if phase == .starting {") < paste.index("counter += 1") < paste.index("phase = .idle") \
    < paste.index("recordDisconnect()") < paste.index("resolver.kick()")
record = body(runner, "    private func recordDisconnect()")
assert "\n        services.intents.record(SkyStudioConnectIntents.anyAttempt, .disconnect)" in record   # unconditionally
intent = body(intents, "    @MainActor func intent(for attempt: String) -> SkyStudioConnectIntent {")
assert intent.index("$0.kind == .done }) { return .done }") < intent.index("asked.max(by: { $0.seq < $1.seq })")
assert "record.seq > began" in intent
PY
! sed 's,//.*,,' "${INTENTS}" | grep -qE 'codeVerifier|requestID|\.key\b|machineHash' \
  || fail "${INTENTS}: the records keep attempt ids, words and numbers only, never a key, a verifier or the request"

# 4. The answer matrix, by exact status.
python3 - "${MATRIX}" <<'PY' || fail "${MATRIX}: confirm, cancel and revoke are definite only on the contract's exact (status, code / fields) pairs"
import sys
from pathlib import Path
source = Path(sys.argv[1]).read_text()
assert source.count("reply.object(200)") == 4
assert "body[\"confirmed\"]?.boolValue == true && (now || earlier) ? .confirmed : .retry(after: nil)" in source
assert "case (true, \"cancelled\"), (true, \"expired\"): return .cancelled" in source and "case (false, \"confirmed\"): return .confirmed" in source
assert "reply.error(410, Code.revoked)" in source and "reply.error(404, Code.notFound)" in source
assert "reply.error(409, Code.notConnectKey)" in source and "reply.error(401, SkyStudioServerError.invalidKey)" in source
assert "return .retry(after: nil)\n    }" in source and "return .unreachable(after: nil)\n    }" in source
PY
others="$(code_files_with 'SkyStudioConnectMatrix\.(confirm|cancel|revoke|poll)\(' | grep -v "^${CONNECT_API}\$" || true)"
[ -z "${others}" ] || fail "only SkyStudioConnectAPI reads a Connect reply (through the matrix): $(tr '\n' ' ' <<<"${others}")"

# 5. Round 3 (Codex CXCONNECT1R3, findings 1, 2, 4, 5).
python3 - "${CONNECT_ROWS}" "${CONNECT_RUNNER}" <<'PY' || fail "${CONNECT_ROWS}: Enter obeys the Save Key button and a paste is recorded only once written; Connect resolves a leftover (a resolved one with the click's interaction) and finishes an older Disconnect's delete before it records the daily item"
import sys
from pathlib import Path
rows, runner = Path(sys.argv[1]).read_text(), Path(sys.argv[2]).read_text()
def body(source, name):
    return source.split(name, 1)[1].split("\n    }\n", 1)[0]
assert ".onSubmit(saveKey)" in rows and ".disabled(!canSave)" in rows and rows.count("canSave") == 3
save = body(rows, "    private func saveKey() {")
assert save.lstrip().startswith("guard canSave else { return }")
assert "await account.saveKey(text, written: connect.pasteReplacedKey)" in save and "pasteReplacedKey()" not in rows
begin = body(runner, "    private func begin(_ current: Int) async {")
assert begin.index("var settled = await resolver.settle()") \
    < begin.index("if case .stuck = settled, resolver.holdsDone { settled = await resolver.settle(allowing: true) }") \
    < begin.index("var dead = await account.removeDeadKey(.silent)") \
    < begin.index("if dead == .failed(errSecInteractionNotAllowed) { dead = await account.removeDeadKey(.interactive) }") \
    < begin.index("case .failed(let status): return end(current, .removeRefused(status))") \
    < begin.index("var daily = await services.dailyContent(.silent)")
PY
