# The Neural Engine: SkyCut never waits on macOS's compile service, shows it, and lets the person restart it

> Long-term constraints since 2026-12-19 (block 2's part N). The plan and the user's decisions:
> [Neural Engine plan](../plans/2026-12-18-neural-engine-status.md); what was measured:
> [the probes](../reports/2026-12-19-neural-engine-probes.md); the case: [Vision hangs behind Neural Engine
> compiles](../bugfixes/2026-12-18-vision-hangs-behind-neural-engine-compiles.md).

## 1. Facts this rests on

- macOS compiles networks for the Neural Engine in `ANECompilerService` (root, on demand, one compile at a time). It is **one
  queue for every app**: SkyCut can read that it is busy, never for whom. Episodes that keep it busy for hours come most days on the
  user's Mac (in the logs of 12-18, macOS's own background work); restarting it is relief, never a cure.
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
   entry says `picture: not read`, apart from the ones Vision didn't check, never dropped and never described as black. **"Nothing
   there" needs every frame asked for, read and checked**; no share of them is enough, and with one missing the answer says how many
   frames it is from. So text_scan says that no text stays on screen, or that the subtitles are clear of it, only with all of them
   described, else how many were and why not the rest, beside the text and the collisions it did find (collisions only from half of
   them on); black bars' "none" names the frames it is from unless all were read, and with under half read they can't be told (no
   crop either); inspect_video lists the sampled pictures it read and says how many of how many, unless its scan looked at every
   frame; a compact batch answer keeps a subject that carries `vision_coverage`. Subject focus uses the frames it got, else the centre, and says why (the Neural Engine busy,
   Vision's own error, frames that couldn't be read); listen describe keeps SkyCut's traits and says `labels` / `words` checked,
   checked for some windows, or `not_checked: why`; a Kokoro line fails with a retryable error and lands nothing. Vision's
   errors are returned, never swallowed by `try?`. `AIFrameSampler.Read` and `AIFrameComposer` return what they couldn't read
   beside what they could; a composed picture is waited for at most 15 s, because over media it can't read macOS's image
   generator may never answer ([the case](../bugfixes/2026-12-19-looks-drop-unread-frames.md)). A clip the composition couldn't put in
   (`VideoEditCompositionBuilder.Built.leftOut`) is missing from the preview, whatever shows there instead: bright footage under it
   hides that as well as black does. So a timeline look (`clips_without_picture`) and inspect_video (a limitation, so
   `coverage_complete` is false) name it whenever it should be in a sampled moment, without guessing why it failed, and inspect_video
   reports no black picture over it. A file macOS can't open is "not read", never one with no picture, no shots or sound only.
5. **Nothing held while waiting**: every look, shots included, lets its project's line go once it has read the project; listen
   describe's job ends and frees the mix lane; its words read their sound on two lines of their own (`MediaReadQueue.words`,
   never `analysis`), and a step given up on is cancelled and keeps only its line until it returns (`BoundedReply`); the
   request below runs on no line.
6. **The state is SkyCut's own** (`NeuralEngineState`, `NeuralEngineLedger`): normal, slow (late under 10 minutes), stuck
   (late 10 minutes or more with the same service instance busy, at least half a core, in 7 of the last 10 readings a minute
   apart) or unknown (as long, without that proof). Only attempts of the current instance count (one begun with none running
   belongs to the first seen after); recovery only by a current-instance success; errors and time never recover, and stuck,
   once proven, stays through the service's idle gaps until that success or a replacement. A stop by the person's restart
   retires the instance at once, before another one runs: its attempts are stale, and a reading or lookup that still names it is an
   old one. **A replacement or a stop ends the wait, not the doubt**: the kinds late on an instance when it was replaced (by itself
   too), and the ones late or still out when the person's restart is seen to have ended it, are unproven until an attempt **of that
   kind** succeeds on what runs since. A voice line never shows that pictures are recognised again, nor Vision that sounds are; whatever
   the restart does next takes nothing back. Until then nothing waits (the state is normal) but SkyCut doesn't say that it works: its
   line and get_status (`skycut.unproven`) name them, for as long as it takes (a restart's "checking" ends with the last of them),
   and it says to reopen SkyCut when a kind has no slot left. A restart nobody waited for has nothing to prove. Looks at the service (a reading, an attempt's start, the click on Restart…) count in the order they were taken, not the one
   they arrive in: an older one that names another instance changes nothing. How long the service has been busy is its current
   stretch of busy readings, never the CPU time of its whole life; over three minutes without a reading that gave its CPU time end
   the stretch (nobody measured them), and the first one after says neither busy nor idle; its busy minutes never change the state
   alone.
7. **Reading the service** (`NeuralEngineService`, the only place its path is written): every pid's path, the kernel's record
   (root, start time), `/bin/ps` for its CPU time and start line, as the user, with a deadline; every 60 s on a utility queue
   and only while SkyCut has something late, a stopped instance is still ending or the service's line shows (Settings, the pill's
   popover), and once right after a restart (`NeuralEngineMonitor`). **While that line shows and can't say busy or idle yet, a quick
   reading every 5 s decides it**: two looks at least 3 s apart, so "Checking…" lasts seconds, not the minute that looked broken in
   0.18.86; seen busy that way it says "Busy", with no length. Quick readings are for that line (and whether Restart… shows) alone,
   kept apart (`NeuralEngineState.glance`): stuck, how long the service has been busy and which instance runs rest on the readings
   a minute apart, as item 6 says. The lookup an attempt starts with is remembered for 5 s; every fresh scan replaces it and
   a confirmed stop drops it. A look-up that failed (no answer from the kernel, a list of pids with no room to spare, an output that
   came in part) says nothing: never "not running", never "gone"; what was known stays. **A scan can miss a process, so the instance
   SkyCut knows is gone only once the kernel says so of that very instance** (its pid and start): before a scan's "none", or another
   one (macOS allows two at once), counts, and before a restart says that it had ended. While it runs it stays the answer; when it
   can't be looked up, the scan was none, and the restart's outcome is "couldn't confirm it". Nothing is read at launch.
8. **One report** (`NeuralEngineStatusReport`) for the Settings row, the pill, get_status's and get_settings' `neural_engine`
   (`NeuralEngineStatusJSON.current()`, read like `motion_rendering`: never a probe or a job).
9. **The restart** (`NeuralEngineRestart`, the only file with administrator rights in SkyCut, and the only one that makes an
   AppleScript in SkyCut's process): the click asks macOS for an administrator's permission to **stop** the service; macOS starts
   it again when it needs it. Its one way in takes a click value only `NeuralEngineRestartButton`'s two buttons make, never a tool;
   the real runner is private to the App's one restart. At every click it looks the service up afresh, then calls a constant
   AppleScript (`do shell script … with administrator privileges`, with SkyCut's own prompt) through `NSAppleScript` **in
   SkyCut's own process**, so that macOS's dialog names SkyCut: a child `/usr/bin/osascript` had it titled "osascript" (0.18.86,
   the user's first try). The pid, the start line and the prompt are the values of a handler call; nothing ever becomes source.
   The script, as root, checks the pid still runs as root with the same start line (65), that its executable is the service's (66)
   and, as its last step in the same shell, the start line again, then `kill -9` (67). Another process can't have taken the pid
   between that last check and the kill: the kernel hands pids out in order, so reusing one within those milliseconds would need
   about 100,000 process starts. No `pkill`, `killall` or launchd target; no privileged helper, no new entitlement.
   - **A thread of its own**, since the main one would freeze with the dialog. The
     [AppleScript 10.6 release notes](https://developer.apple.com/library/archive/releasenotes/AppleScript/RN-AppleScript/RN-10_6/RN-10_6.html)
     call AppleScript thread-safe and name `NSAppleScript`; StandardAdditions declares `do shell script` so (`sysoexec` in its
     `Info.plist`). The older Threading Programming Guide still lists `NSAppleScript` as main-thread only, so a check calls a
     harmless script off the main thread while that one is stuck, and gets its answer. **No other AppleScript is ever made in
     SkyCut's process** (the guard), and only one restart runs at a time: two scripts made at the same moment on two threads were
     mixed up, one thread running the other's, or failed (-1751); made half a second apart, the second waited for the first
     ([probes](../reports/2026-12-19-neural-engine-probes.md) section 6). Finder's selection is asked for through a child
     `osascript`, which is another process.
   - **The wait for the password is the person's.** SkyCut can't take macOS's dialog away, so it has no Cancel for it (the dialog
     has its own, -128) and sets it no end. SkyCut isn't told when the dialog comes up or goes, nor whether macOS asks at all (the
     five minutes below), and a request also takes the look before it and the few seconds after it. So from the click to the outcome
     both places say one line that is true in each phase, "Restart request in progress…" (`in_progress` in get_status); the AI's words
     name the password only as a condition ("if macOS asks for…"). Nothing of SkyCut's waits for the dialog,
     **quitting least of all**: nothing is told, ended or waited for, and the thread and its request go with the process. Certain:
     a quit with a script under way takes a moment (pinned by a check). Not documented: what becomes of the dialog. Apple's
     published authd source tells the dialog's agent to go once the process that asked is gone (`main.c`,
     `connection_destroy_agents`; `agent.c`), so a Force Quit or a crash should take it away too; only the manual test shows it. A
     root script that has already started (the password was accepted) finishes on its own, after its checks as ever.
   - **The five minutes.** Once a script was allowed, macOS doesn't ask for that one again for five minutes, and asks for "a
     different script, or a modified version of the same one"
     ([TN2065](https://developer.apple.com/library/archive/technotes/tn2065/_index.html)); the permission now lives in SkyCut's
     process. So each click makes a script of its own and lets go of it. That macOS takes the next one for another script, and asks
     again, is known **only by test**, not by documentation: on macOS 26.7.3 it keeps the permission by the script's id, and an id
     comes back only after 256 other scripts ([probes](../reports/2026-12-19-neural-engine-probes.md) section 6). If it ever doesn't
     ask, the same constant script runs, on the person's click, on a target looked up for that click; nothing else can: no other
     AppleScript is made in SkyCut's process, and macOS shares that permission with no other program (`system.privilege.admin`:
     `shared` false).
   - **Hardened: nothing of SkyCut's environment reaches the root script.** macOS starts a shell for it with SkyCut's environment,
     which any program of the same user can write to before SkyCut starts (`launchctl setenv`). A plain `/bin/sh` takes options and
     functions from there: run as this user, a trace ran the command in `PS4`, and a function named `[` took the root script past
     its checks. macOS's root start is expected to ignore both: its launcher (`Security.framework/authtrampoline`, read in its code
     on 26.7.3) starts the shell in bash's privileged mode (`_BASH_IMPLICIT_DASH_PEE=-p`), in which a shell of this user took
     neither; that is undocumented, and wasn't tested as root. The script doesn't rely on it: `SHELLOPTS` is taken out of SkyCut's
     environment before the call, and that first shell's only command hands over to one with an empty environment, which runs the
     root script: `exec /usr/bin/env -i /bin/sh -c …` (no function takes the place of `exec` or of an absolute path; tried).
     [The case](../bugfixes/2026-12-19-neural-engine-dialog-names-osascript.md).
   - **No sentence promises a restart**, in the two places, the password dialog, get_status, the answers to the AI or its guide:
     they say what the click does (above), and of an earlier click only the recorded outcome. A word of restarting stands only in
     the button's name (Restart…, kept for what people look for), in the names the AI uses, and in "Restart request in progress…",
     "Restart cancelled" and "it had already ended or restarted". The guard reads every sentence of the Neural Engine's folder and every other that names it, in the
     three languages, for the words "restart", "reinici…", "重新启动" and "重启": another way of promising it is for the reader.
   - **The outcome says only what is proven**: AppleScript's number for the error (the root script's exit status, or macOS's own),
     as far as a look at the instance afterwards bears it out. It ended well: stopped once the instance is gone, within 5 s; still
     there, "still ending"; can't be looked up, "can't tell" (`restart.state: cannot_tell`). 65 from one that still runs, or that
     can't be looked up, is "couldn't confirm it". 67 is the script's own word that its kill didn't go through: "couldn't stop it",
     unless the instance is gone, then "can't tell". Any other error doesn't say whether the stop was sent, so the instance gets the
     same 5 s: "couldn't stop it" only if it is seen to run on, "can't tell" if it is gone or can't be looked up. An instance that
     can't be looked up is neither gone nor still there. A process that is ending, though still listed, doesn't count as running.
   - The children this part still starts are `/bin/ps` (item 7): `NeuralEngineChild`, the only file here that starts or kills a
     process, ends each at its deadline (SIGTERM, a second later SIGKILL, to that child only) and waits for its output at most a
     second more.
10. **The AI only asks** (decision 4): `set_settings restart_neural_engine=true`, alone or refused, on no line, only while
    slow, stuck or unknown, shows the pill and answers `waiting_for_user`; the same in both permission modes; never a
    confirm_token, never a restart. Its answer follows the report the buttons are drawn from: it sends the person to Restart…
    only while the service runs; says that there is nothing to stop only once a look has found none running (before the first look
    came back: that SkyCut hasn't looked yet, and to read get_status again in a few seconds); and asks for nothing once they have
    clicked.
11. **What the person sees**: Apple's name (神经网络引擎, Neural Engine), never `ANECompilerService`, osascript's text or an API
    name; two lines kept apart, by the same names wherever they show (`NeuralEngineWords.skyCutName`, `serviceName`): SkyCut's
    recognition and voices, and the macOS service shared by all apps. **No sentence calls that service's work macOS's own**, in the
    three languages, the AI's answers or its guide: it may be macOS's or another app's (the guard reads them for the ways it was
    said before; another way of saying it is for the reader). The pill only while
    stuck or after the AI asked, passive, staying through a restart started from it and its outcome until
    every kind that had waited has succeeded since, or until **ten minutes after the last thing waited** (SkyCut's work, or the
    restart itself), by a timer of its own that looks once; not while a restart runs or an attempt still holds a slot. What is
    unproven stays in Settings and get_status. Later hides the pill until stuck starts again or the AI asks, and either brings it
    back after it went by itself too; Restart… as soon as a reading found the service running; nothing opens by itself; presented
    views with `.appLanguage()`, instant help, body counters.

Pinned by `scripts/check-neural-engine.sh` (the rules, NeuralWork, the bug's two reverse tests, recovery after a stop or a
replacement, frames that can't be read, the service's line within seconds, the children's ends, the restart against a recorder and
its script's call with harmless scripts, the request through the router) and `checks/neural-engine-wiring.sh` (the adapters,
administrator rights, the one script and its call, the click, the one source of an instance, the report, nothing at launch, the
words and whose work they say it is).

## 3. Manual regression list (before each release, a Developer-ID hardened build on this Mac)

1. **Restart… on a running service**: macOS's dialog is titled **SkyCut, with SkyCut's icon**, says SkyCut's own sentence and names
   no process. Its Cancel: "Restart cancelled", the same pid. Quit SkyCut with the dialog up: SkyCut goes at once, and the dialog
   with it; the same with Force Quit (if the dialog stays, note it and cancel it there: item 9). Click, leave the dialog up for over
   ten minutes, then the password: stopped, then working again after the next look. **A second click within five minutes of a
   password**: note whether macOS asks again (expected). A second click while the dialog is up does nothing. A standard account is
   asked for an administrator.
2. **A look waiting on the service at the kill** answers within its budget; note whether its attempt ever returns (if not, it
   keeps a slot until SkyCut quits).
3. **During a real episode**: a fresh build's first look answers within 15 s with its coverage; the pill only after ten
   minutes of waiting; the AI's request shows the pill and nothing else, in both modes; the three languages.

## 4. Limits

- A look can still wait on a drive that stopped answering: opening a file, its plain frames and putting the timeline's composition
  together have no bound of their own (Vision, composed pictures and listen's words do), and a shot scan that stalls there keeps the
  one line scans have.
- A clip whose file now ends inside the part it uses is put in as far as the file goes: past that the preview is black, and so are
  the look's picture and an inspect_video finding there.
- While macOS's password dialog is up, and the script after it runs, SkyCut can neither take it away nor start another restart: one
  that never came back would keep "Restart request in progress…" until SkyCut is reopened. What becomes of the dialog when SkyCut ends
  isn't documented (item 9).
- A scan that misses a service SkyCut has never seen says "not running": there is no known instance to ask for. And macOS allows
  several instances at once (never seen in the logs): SkyCut reads, and the click stops, the one it knows until that ends.
