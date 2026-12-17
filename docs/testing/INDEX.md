# Testing docs (docs/testing/)

One line per doc: a link and what it covers.

- [构建与检查入口](checks.md) — Every check in one line: what it covers, whether `check-all.sh` runs it, which need a graphical session; where a new check goes.
- [检查细目](check-catalog.md) — What each check verifies in detail: its cases, the files they live in, graphical or device needs, how to recognise its known flakes.
- [Code review rounds](code-review.md) — Who writes and who reviews, review rounds by risk, real smokes, fix-round caps, and what each round records.
- [GUI 冒烟流程](gui-smoke-testing.md) — Smoke tests in real windows: building the test app, its hooks, driving it without taking the mouse or the front, MCP and real-client smokes, and the traps met so far.
- [主线程卡顿日志](main-thread-stalls.md) — The main-thread heartbeat watchdog: how it works, how to read its stall log, and its limits.
