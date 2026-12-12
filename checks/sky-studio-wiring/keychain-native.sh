# One part of checks/sky-studio-wiring.sh (sourced; uses its KEYCHAIN, code_files_with, count and fail): the macOS keychain's native
# calls (Codex on PR #604, the guard finding and finding 6, 2026-12-12) — only in Sources/SrtFlow/KeychainNative.swift (so a check's
# lock or stand-in sits at one boundary: checks/keychain-unreachable-from-checks.sh); KeychainSecret reaches them only through its
# layer (the lock a check took always wins); every native call runs inside withInteraction, which turns the process's interaction
# off for `.silent`, puts it back after, and counts an interactive call in KeychainDialogs while it runs.
NATIVE="Sources/SrtFlow/KeychainNative.swift"
others="$(code_files_with 'SecItem(Add|Update|Delete|CopyMatching)\(|SecKeychain(Set|Get)UserInteractionAllowed\(' | grep -v "^${NATIVE}\$" || true)"
[ -z "${others}" ] || fail "原生钥匙串读写只能在 KeychainNative（KeychainSecret 的执行器经它调用）：${others}"
[ "$(count 'layer.' "${KEYCHAIN}")" -ge 6 ] && ! grep -qE 'Sec(Item|Keychain)[A-Za-z]+\(' "${KEYCHAIN}" \
  || fail "${KEYCHAIN}: every native call goes through its layer (KeychainNative: the real keychain, or a check's lock / stand-in)"
grep -qF 'let changed = layer.setInteractionAllowed(access == .interactive)' "${KEYCHAIN}" \
  && grep -qF 'let (saved, original) = layer.interactionAllowed()' "${KEYCHAIN}" \
  && grep -qF 'let restored = layer.setInteractionAllowed(original)' "${KEYCHAIN}" \
  && grep -qF 'SecKeychainGetUserInteractionAllowed(&allowed)' "${NATIVE}" \
  && grep -qF 'setInteractionAllowed: { SecKeychainSetUserInteractionAllowed($0) })' "${NATIVE}" \
  || fail "静默读必须关闭进程交互、保存并恢复原状态，不能只靠查询标记"
python3 - "${KEYCHAIN}" <<'PY' || fail "${KEYCHAIN}: every native call runs inside withInteraction (deletes in the silent tier like writes)"
import re, sys
from pathlib import Path
source = Path(sys.argv[1]).read_text()
for call in ["layer.add(", "layer.update(", "layer.delete(", "layer.copyMatching("]:
    for at in [m.start() for m in re.finditer(re.escape(call), source)]:
        line = source[source.rfind("\n", 0, at):source.find("\n", at)]
        inside = "withInteraction(" in line or source.rfind("private func writeFields(", 0, at) > source.rfind("\n    }\n", 0, at)
        assert inside, call
PY
# The lock wins (Codex on PR #604 round 2, finding 7): the real keychain is private to KeychainNative, handed out only by layer(_:),
# never once a check process locked it (an explicit native: cannot select it), and never to a process without a bundle id (round 3,
# finding 6: the bare SwiftPM App a perf run starts); KeychainSecret's calls go through that rule.
grep -qF 'private static let system: KeychainNative = {' "${NATIVE}" \
  && grep -qF 'private var layer: KeychainNative { KeychainNative.layer(native) }' "${KEYCHAIN}" \
  && [ -z "$(code_files_with 'KeychainNative\.system' | grep -v "^${NATIVE}\$" || true)" ] \
  || fail "${NATIVE}: once a check locked the keychain nothing can select the real one (private system, layer(_:) answers the lock)"
python3 - "${NATIVE}" <<'PY' || fail "${NATIVE}: layer(_:) hands out the real keychain only by choice(own:locked:bundled:): a stand-in, else the lock, else the real one only for a process with a bundle id"
import sys
from pathlib import Path
source = Path(sys.argv[1]).read_text()
def body(name):
    return source.split(name, 1)[1].split("\n    }\n", 1)[0]
choice = body("    static func choice(own: KeychainNative?, locked: Bool, bundled: Bool) -> Choice {")
assert choice.index("if let own, !own.reachesKeychain { return .own }") < choice.index("if locked { return .locked }") \
    < choice.index("return bundled ? .system : .refused")
assert "private static let bundled = Bundle.main.bundleIdentifier != nil" in source
layer = body("    static func layer(_ own: KeychainNative?) -> KeychainNative {")
assert "switch choice(own: own, locked: locked != nil, bundled: bundled) {" in layer
assert "case .refused: return bundleless" in layer and "case .system: return system" in layer
assert source.count("return system") == 1 and "private static let bundleless = refusing(KeychainNativeCalls())" in source
PY
# Every interactive native call counts in KeychainDialogs while it runs (finding 8): account-dependent AI calls hear the keychain
# reason for as long as macOS's dialog may wait, whoever asked.
grep -qF 'let (status, result) = access == .interactive ? KeychainDialogs.during(call) : call()' "${KEYCHAIN}" \
  || fail "${KEYCHAIN}: every interactive native call is counted in KeychainDialogs while it runs"
