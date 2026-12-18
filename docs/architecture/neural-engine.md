# The Neural Engine: SkyCut never waits on macOS's compile service, shows it, and lets the person restart it

> Long-term constraints since 2026-12-19 (block 2's part N). The plan and the user's decisions:
> [Neural Engine plan](../plans/2026-12-18-neural-engine-status.md); what was measured:
> [the probes](../reports/2026-12-19-neural-engine-probes.md); the case: [Vision hangs behind Neural Engine
> compiles](../bugfixes/2026-12-18-vision-hangs-behind-neural-engine-compiles.md).

## 1. Facts this rests on

- macOS compiles networks for the Neural Engine in `ANECompilerService` (root, on demand, one compile at a time). Episodes
  where macOS's own background work keeps it busy for hours come most days on the user's Mac; restarting it is relief, never a
  cure.
- While one Vision request in a process waits for that service, **every** Vision request in the process waits, whatever its
  kind, revision or device (GPU or CPU for every stage), and macOS's sound classifier with them (N1, 2026-12-19). A second
  attempt on another device can't get around it.
- Vision's own networks come from aned's shared model cache once compiled; a fresh binary may then not wait at all. Nothing
  here relies on that.
- Kokoro loads with `.cpuAndGPU` (N1: as fast as `.all` on the M1, and it answered beside a waiting request); on that Mac
  `.all` ran on the GPU anyway.

## 2. Constraints

1. **Only NeuralWork runs Neural Engine work** (`Sources/SrtFlow/NeuralEngine/NeuralWork.swift`): Vision's requests
   (`AIVision`), the sound classifier (`AIListenSourceSound`'s adapter) and Kokoro (`KokoroVoiceSpeech`), each only inside
   `NeuralWork.shared.run` of its kind. Never on `MediaReadQueue` (two hung Vision calls stopped every `analysis` job), never in
   a task group (it waits for every child), never on the main actor.
2. **One reply, exactly once**: the first of the work's return, its deadline (the kind's soft deadline, Vision 15 s, the
   classifier 180 s, a Kokoro line 60 s, or what is left of the operation's budget, `NeuralBudget`: a look, look files, shots
   or text_scan 60 s, subject focus 15 s, listen's words 60 s, a Kokoro line 60 s), and cancellation (the caller's task, or a
   job's stop flag). Only the work's return frees its slot.
3. **Slots**: at most two attempts within their deadline and four outstanding in all (late and stale ones included), per kind
   Vision 2, the classifier 1, Kokoro 1. A kind with a late attempt still running starts no new one, queued ones included (late
   by the ledger's clock, or the moment its caller waited out the soft deadline); a kind whose slots are all held past their
   deadline answers at once; queued work is dropped unstarted at its deadline. Nothing resets a count. "Quit and reopen SkyCut"
   only when stale attempts (on an instance since replaced) that never returned hold every slot of a kind.
4. **Answers with coverage, never silence**: every look says per frame what Vision found or `not checked` and why, and
   `vision_coverage`; text_scan counts only described frames and, with under half described, concludes neither that no text
   stays on screen nor that subtitles are clear of it; subject focus uses the frames it got, else the centre, and says the
   Neural Engine was busy (or Vision's own error); listen describe keeps SkyCut's traits and says
   `labels` / `words` checked or `not_checked: why`; a Kokoro line fails with a retryable error and lands nothing. Vision's
   errors are returned, never swallowed by `try?`.
5. **Nothing held while waiting**: every look, shots included, lets its project's line go once it has read the project; listen
   describe's job ends and frees the mix lane; the request below runs on no line.
6. **The state is SkyCut's own** (`NeuralEngineState`, `NeuralEngineLedger`): normal, slow (late under 10 minutes), stuck
   (late 10 minutes or more with the same service instance busy, at least half a core, in 7 of the last 10 readings a minute
   apart) or unknown (as long, without that proof). Only attempts of the current instance count (one begun with none running
   belongs to the first seen after); recovery only by a current-instance success; errors and time never recover, and stuck,
   once proven, stays through the service's idle gaps until that success or a replacement. The service's busy minutes never
   change the state alone.
7. **Reading the service** (`NeuralEngineService`, the only place its path is written): every pid's path, the kernel's record
   (root, start time), `/bin/ps` for its CPU time and start line, as the user, with a deadline; every 60 s on a utility queue
   and only while SkyCut has something late or Settings shows the row (`NeuralEngineMonitor`). Nothing is read at launch.
8. **One report** (`NeuralEngineStatusReport`) for the Settings row, the pill, get_status's and get_settings' `neural_engine`
   (`NeuralEngineStatusJSON.current()`, read like `motion_rendering`: never a probe or a job).
9. **The restart** (`NeuralEngineRestart`, the only file with administrator rights in SkyCut): only from the two Restart…
   buttons through a click value only `NeuralEngineRestartButton` makes, never from a tool. A child `/usr/bin/osascript` runs a
   constant script with administrator privileges and SkyCut's own prompt; the script, as root, checks the pid still runs as
   root with the same start line (65), that its executable is the service's (66), then `kill -9` (67). Cancel, quitting and ten
   minutes end the child. No `pkill`, `killall` or launchd target; no privileged helper, no new entitlement.
10. **The AI only asks** (decision 4): `set_settings restart_neural_engine=true`, alone or refused, on no line, only while
    slow, stuck or unknown, shows the pill and answers `waiting_for_user`; the same in both permission modes; never a
    confirm_token, never a restart.
11. **What the person sees**: Apple's name (神经网络引擎, Neural Engine), never `ANECompilerService`, osascript's text or an API
    name; the pill only while stuck or after the AI asked, passive, staying through a restart started from it and its outcome,
    Later hides it until stuck starts again or the AI asks; Restart… as soon as a reading found the service running; nothing
    opens by itself; presented views with `.appLanguage()`, instant help, body counters.

Pinned by `scripts/check-neural-engine.sh` (the rules, NeuralWork, the bug's two reverse tests, the restart against a recorder,
the request through the router) and `checks/neural-engine-wiring.sh` (the adapters, administrator rights, the clicks, the
report, nothing at launch, the words).

## 3. Manual regression list (before each release, a Developer-ID hardened build on this Mac)

1. **Restart… on a running service**: the system dialog shows SkyCut's prompt and no process name (if it names osascript, run
   the same script with `NSAppleScript` off the main thread instead, plan 8.1); Cancel in the dialog stops nothing (same pid);
   SkyCut's Cancel ends the wait; a second click does nothing; with the password: stopped, then working again after the next
   look. A standard account is asked for an administrator.
2. **A look waiting on the service at the kill** answers within its budget; note whether its attempt ever returns (if not, it
   keeps a slot until SkyCut quits).
3. **During a real episode**: a fresh build's first look answers within 15 s with its coverage; the pill only after ten
   minutes of waiting; the AI's request shows the pill and nothing else, in both modes; the three languages.
