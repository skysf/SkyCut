# One part of checks/sky-studio-wiring.sh (sourced; uses its KEYCHAIN, code_files_with, count and fail): the macOS keychain's native
# calls (Codex on PR #604, the guard finding and finding 6, 2026-12-12) — only in Sources/SrtFlow/KeychainNative.swift (so a check's
# lock or stand-in sits at one boundary: checks/keychain-unreachable-from-checks.sh); KeychainSecret reaches them only through its
# layer; the silent read and every write and delete run inside withInteraction, which turns the process's interaction off for
# `.silent` and puts it back after (a promote's candidate delete inside the same window).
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
python3 - "${KEYCHAIN}" <<'PY' || fail "${KEYCHAIN}: every write and delete runs inside withInteraction (deletes in the silent tier like writes)"
import re, sys
from pathlib import Path
source = Path(sys.argv[1]).read_text()
for call in ["layer.add(", "layer.update(", "layer.delete(", "layer.copyMatching("]:
    for at in [m.start() for m in re.finditer(re.escape(call), source)]:
        before = source[:at]
        window = before.rfind("withInteraction(")
        fn = max(before.rfind("private func writeFields("), -1)
        assert window != -1 or fn != -1, call
assert "candidate.layer.delete(candidate.baseQuery)" in source.split("func promote(", 1)[1].split("\n    }\n", 1)[0]
PY
