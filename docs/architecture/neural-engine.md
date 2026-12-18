# The Neural Engine: SkyCut never waits on macOS's compile service, shows it, and lets the person restart it

> Long-term constraints since 2026-12-19 (block 2's part N). The plan and the user's decisions:
> [Neural Engine plan](../plans/2026-12-18-neural-engine-status.md); what was measured:
> [the probes](../reports/2026-12-19-neural-engine-probes.md); the case: [Vision hangs behind Neural Engine
> compiles](../bugfixes/2026-12-18-vision-hangs-behind-neural-engine-compiles.md).

## Manual regression list (before each release, a Developer-ID hardened build on this Mac)

The constraints this list guards come with the next commit; the restart's rules are in the plan's section 8.1 meanwhile.

1. **Restart… on a running service**: the system dialog shows SkyCut's prompt and no process name (if it names osascript, run
   the same script with `NSAppleScript` off the main thread instead, plan 8.1); Cancel in the dialog stops nothing (same pid);
   SkyCut's Cancel ends the wait; a second click does nothing; with the password: stopped, then working again after the next
   look. A standard account is asked for an administrator.
2. **A look waiting on the service at the kill** answers within its budget; note whether its attempt ever returns (if not, it
   keeps a slot until SkyCut quits).
3. **During a real episode**: a fresh build's first look answers within 15 s with its coverage; the pill only after ten
   minutes of waiting; the AI's request shows the pill and nothing else, in both modes; the three languages.
