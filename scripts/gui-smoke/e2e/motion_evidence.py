"""What a web-motion render must prove in the E2E scenarios: the renderer's six checks, each named once and passed (WebMotionCheckName;
docs/architecture/web-motion-renderer.md). Fewer, unnamed, doubled or unpassed ones are missing evidence, and fail (Codex CXSHOTS5 B9)."""

CHECKS = ("loads", "frame_entry", "same_twice", "no_blank_frames", "no_page_errors", "no_timeout")


def passed_every_check(result):
    checks = result.get("checks") or []
    passed = [str(check.get("name")) for check in checks if check.get("passed") is True]
    assert len(checks) == len(CHECKS) and sorted(passed) == sorted(CHECKS), f"Expected {CHECKS}, each once and passed: {checks}"
