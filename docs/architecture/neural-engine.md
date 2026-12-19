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
   job's stop flag). The deadline and the cancellation are read themselves, not only through their timers: before queued work
   starts, right before it runs on its thread, and when it returns, so expired or cancelled work never runs and what comes back
   late is no answer (a voice line past its deadline writes nothing). Only the work's return frees its slot.
3. **Slots**: at most two attempts within their deadline and four outstanding in all (late and stale ones included), per kind
   Vision 2, the classifier 1, Kokoro 1. A kind with a late attempt still running starts no new one, queued ones included (late
   by the ledger's clock, or the moment its caller waited out the soft deadline); a kind whose slots are all held past their
   deadline answers at once; queued work is dropped unstarted at its deadline. Nothing resets a count. An attempt's instance
   lives in one place, the ledger: NeuralWork keeps its id and asks which attempts hold their slots and nothing else
   (`slotHolders`): those of an instance since replaced or stopped (also one begun with none running and bound to it later),
   those older than a success of their kind, and those begun before a look at the service that found none running, with none seen
   since (there is nothing they could wait for; the state still counts them; one begun after that look may be what wakes the
   service, and blocks as usual). New work starts beside such an attempt while a slot is free. "Quit and
   reopen SkyCut" only when attempts like these that never returned hold every slot of a kind (with no service running, only
   once they are ten minutes late: before, they may just be slow).
4. **Answers with coverage, never silence**: every look says per frame what Vision found or `not checked` and why, and
   `vision_coverage`, whose `of` counts the frames **asked for**: one whose picture SkyCut couldn't read is in `not_read` and its
   entry says `picture: not read`, apart from the ones Vision didn't check, never dropped and never described as black. Nothing
   is concluded from frames that weren't read or described: with under half of them described, text_scan says neither that no
   text stays on screen nor that subtitles are clear of it; under half of the sampled frames read, black bars can't be told
   (no "none", no crop); inspect_video names unread pictures as a limitation; a compact batch answer keeps a subject that
   carries `vision_coverage`. Subject focus uses the frames it got, else the centre, and says why (the Neural Engine busy,
   Vision's own error, frames that couldn't be read); listen describe keeps SkyCut's traits and says `labels` / `words` checked,
   checked for some windows, or `not_checked: why`; a Kokoro line fails with a retryable error and lands nothing. Vision's
   errors are returned, never swallowed by `try?`. `AIFrameSampler.Read` and `AIFrameComposer` return what they couldn't read
   beside what they could; a composed picture is waited for at most 15 s, because over media it can't read macOS's image
   generator never answers ([the case](../bugfixes/2026-12-19-looks-drop-unread-frames.md)). A clip whose file can't be opened at
   all plays as nothing in the preview: a timeline look names it (`clips_without_picture`) and inspect_video reports no black
   picture over it. A file macOS can't open is "not read", never one with no picture, no shots or sound only.
5. **Nothing held while waiting**: every look, shots included, lets its project's line go once it has read the project; listen
   describe's job ends and frees the mix lane; its words read their sound on two lines of their own (`MediaReadQueue.words`,
   never `analysis`), and a step given up on is cancelled and keeps only its line until it returns (`BoundedReply`); the
   request below runs on no line.
6. **The state is SkyCut's own** (`NeuralEngineState`, `NeuralEngineLedger`): normal, slow (late under 10 minutes), stuck
   (late 10 minutes or more with the same service instance busy, at least half a core, in 7 of the last 10 readings a minute
   apart) or unknown (as long, without that proof). Only attempts of the current instance count (one begun with none running
   belongs to the first seen after); recovery only by a current-instance success; errors and time never recover, and stuck,
   once proven, stays through the service's idle gaps until that success or a replacement. A stop by the person's restart
   retires the instance at once, before another one runs: its attempts are stale, a reading or lookup that still names it is an
   old one, and "checking" ends only at the success of an attempt begun after it, of a kind that had waited for the service or
   was on its way to it (Vision or the classifier shows that the service serves SkyCut again, a voice line only itself; a second
   restart adds to what is unproven). Until then nothing waits (the state is normal) but SkyCut doesn't say that it works: its
   line says "Checking…", as it says to reopen SkyCut when a kind has no slot left. A restart nobody waited for has nothing to
   prove. Looks at the service (a reading, an attempt's start, the click on Restart…) count in the order they were taken, not the one
   they arrive in: an older one that names another instance changes nothing. How long the service has been busy is its current
   stretch of busy readings, never the CPU time of its whole life; a pause of over three minutes in the readings ends the
   stretch, and the first reading after it says neither busy nor idle; its busy minutes never change the state alone.
7. **Reading the service** (`NeuralEngineService`, the only place its path is written): every pid's path, the kernel's record
   (root, start time), `/bin/ps` for its CPU time and start line, as the user, with a deadline; every 60 s on a utility queue
   and only while SkyCut has something late, a stopped instance is still ending or Settings shows the row, and once right after
   a restart (`NeuralEngineMonitor`). The lookup an attempt starts with is remembered for 5 s; every fresh scan replaces it and
   a confirmed stop drops it. Nothing is read at launch.
8. **One report** (`NeuralEngineStatusReport`) for the Settings row, the pill, get_status's and get_settings' `neural_engine`
   (`NeuralEngineStatusJSON.current()`, read like `motion_rendering`: never a probe or a job).
9. **The restart** (`NeuralEngineRestart`, the only file with administrator rights in SkyCut): its one way in takes a click value
   only `NeuralEngineRestartButton`'s two buttons make, never a tool; the real runner is private to the App's one restart. A
   child `/usr/bin/osascript` runs a constant script with administrator privileges and SkyCut's own prompt; the script, as root,
   checks the pid still runs as root with the same start line (65), that its executable is the service's (66) and, as its last
   step in the same shell, the start line again, then `kill -9` (67). Another process can't have taken the pid between that
   last check and the kill: the kernel hands pids out in order, so reusing one within those milliseconds would need about
   100,000 process starts. No `pkill`, `killall` or launchd target; no privileged helper, no new entitlement.
   - **The child always ends** (`NeuralEngineChild`, the only file here that starts or kills a process): Cancel, quitting and ten
     minutes send it SIGTERM and, a second later, SIGKILL, to that child only; quitting waits for its end, at most 2 s; its
     output is read as it comes and waited for at most a second more, since the root script it started can keep the pipe open.
   - **The outcome says only what is proven.** osascript's own answer, when it gave one. After a child that gave none, "cancelled"
     only when none of this restart's root script runs any more (looked for in every process's arguments, waited for up to 5 s)
     and the same instance still does; else SkyCut says it can't tell whether it was stopped (`restart.state: cannot_tell`). A
     process that is ending, though still listed, doesn't count as running.
10. **The AI only asks** (decision 4): `set_settings restart_neural_engine=true`, alone or refused, on no line, only while
    slow, stuck or unknown, shows the pill and answers `waiting_for_user`; the same in both permission modes; never a
    confirm_token, never a restart. Its answer follows the report the buttons are drawn from: it sends the person to Restart…
    only while the service runs (else: nothing to restart now), and asks for nothing while a restart is already underway.
11. **What the person sees**: Apple's name (神经网络引擎, Neural Engine), never `ANECompilerService`, osascript's text or an API
    name; the pill only while stuck or after the AI asked, passive, staying through a restart started from it and its outcome
    until SkyCut's work has succeeded since; Later hides it until stuck starts again or the AI asks; Restart… as soon as a reading found the service running; nothing
    opens by itself; presented views with `.appLanguage()`, instant help, body counters.

Pinned by `scripts/check-neural-engine.sh` (the rules, NeuralWork, the bug's two reverse tests, recovery after a stop or a
replacement, frames that can't be read, the children's ends, the restart against a recorder, the request through the router) and
`checks/neural-engine-wiring.sh` (the adapters, administrator rights, the click, the one source of an instance, the report,
nothing at launch, the words).

## 3. Manual regression list (before each release, a Developer-ID hardened build on this Mac)

1. **Restart… on a running service**: the system dialog shows SkyCut's prompt and no process name (if it names osascript, run
   the same script with `NSAppleScript` off the main thread instead, plan 8.1); Cancel in the dialog stops nothing (same pid);
   SkyCut's Cancel ends the wait within a second and takes the dialog away ("Restart cancelled", same pid), and so does quitting
   SkyCut with the dialog up; a second click does nothing; with the password: stopped, then working again after the next look. A
   standard account is asked for an administrator.
2. **A look waiting on the service at the kill** answers within its budget; note whether its attempt ever returns (if not, it
   keeps a slot until SkyCut quits).
3. **During a real episode**: a fresh build's first look answers within 15 s with its coverage; the pill only after ten
   minutes of waiting; the AI's request shows the pill and nothing else, in both modes; the three languages.
