# The Neural Engine: SkyCut never waits on a busy compile service, shows it, and lets the person restart it

> Status (2026-12-18): plan, built as the last commits of block 2's PR ([code shots](2026-12-18-code-shots.md) section 14).
> Section 3 is this Mac's logs, section 4 the code at `d83620ac` (`file:line`); the rest is proposed. Nothing was reproduced or
> compiled for the Neural Engine while writing. Revised after Codex's one review (section 14); fresh verifiers checked it twice.

## 1. Why

On 12-18 the E2E stopped twice at `look shots=true` and the MCP suite hung at its Vision check, and nobody could tell why: macOS's
`ANECompilerService` (it compiles models for the Neural Engine; root, on demand) had been compiling for 17 hours until the user's
`sudo kill -9 13287` at 18:40. The user: 「我觉得是不是要在 skycut设置里为mac 电脑加一个神经网络的状况和刚刚那个强制重启呢？不然根本不知道 ANE卡住了」.

## 2. The user's decisions (2026-12-18)

1. A Neural Engine line and a forced restart in SkyCut's Settings, so a stuck Neural Engine can be seen.
2. The restart may use macOS's administrator password dialog, the first SkyCut has, only on the person's click (「同意」).
3. It is built as the last commits of block 2's PR (「可以」).
4. 「状态应该开放给 AI，重启我建议只开放「请求」」: the AI reads the state through get_status and may only **request** a
   restart: a quiet button appears, the result says `waiting_for_user`, and the password dialog opens only on the person's
   click, in every permission mode. The AI restarting it directly in full access is not chosen.
5. Standing: nothing pops up by itself (a quiet toolbar pill, as for updates); 神经网络引擎 (Apple's name); en, zh-Hans, es.

## 3. What happened (logs, not code)

From `log show`, `ps` and `/Library/Logs/DiagnosticReports/ANECompilerService_*.diag`; model paths are `<private>`.

1. **SkyCut started that instance, normally.** Step 0's `look` (22:23:50, three frames × five Vision requests) launched pid 13287
   at 22:23:51.4; it compiled four networks for the new scratch app (DRAM 31,952,312 / 349,876 / 20,826,552 / 12,836,408 bytes)
   by 22:23:55.3, then logged nothing until 00:19:27; the CPU monitor (50 % over 180 s) first caught it in a window from 01:20:15.
2. **macOS's background work kept it busy.** That report: on behalf of aned [7715], originated by [591] = `dasd` (the background
   scheduler); the kernel's Neural Engine log shows mediaanalysisd taking the programs. Until 18:40 it compiled one network with
   69 MB of weights 210 times, **one compile at a time** (none of 337 overlap), 2.8–5.4 min each, a second request often queued:
   about 13.5 h of compiling in 17 h 20 min, idle gaps up to 50 min ("20 hours at 100 %" was the process's age). Before: a
   disk-writes report for pid 87087 (12-11 18:23 → 12-12 12:25) puts 1,896 of 2,427 samples on mediaanalysisd's behalf; ten
   shorter bursts 12-12 to 12-17 came from dasd but one. **Most likely trigger: macOS's media analysis, not a SkyCut call.** Why
   one network was compiled 210 times is Apple's and can't be known without reproducing it.
3. **Why SkyCut hung: its compiles queued behind it.** The same four networks were compiled again whenever a new SkyCut test
   binary first used Vision (02:19, 04:19, 06:45, 08:20, 14:12, 15:03–15:26, 16:42; the kernel log names SrtFlow or `mcpcheck`):
   compiled programs aren't shared between binaries. Each waited for a big compile (request 15:03:45 → compile 15:08:05;
   15:10:34 → 15:14:57; 15:20:48 → 15:22:41; 16:10:09 → 16:15:33; 227 and 235 s at 18:00 and 18:03), then took 0.1–1.5 s. A
   first look needs four. Work compiled before (Chrome Helper, mediaanalysisd) ran on: only work needing a compile hung.
4. **The restart is relief, not a cure.** `killall`'s SIGTERM waited for the open compile ("Remaining transactions after
   SIGTERM: 3 … compileModelAt:…", 18:39:56–18:40:25); SIGKILL ended it. aned started pid 30926 at 18:48:56 for a SkyCut process
   and compiled its networks at once. At 19:22 the same 69 MB loop resumed there, originated by [993] = BiomeAgent; at 19:37 it
   was at 97 %. Nothing shows that a Mac restart ends it.
5. **B136, re-judged: not the Neural Engine.** Run r's 1,473 samples of the slow `inspect_video` (22:41) sit in `TruePeak`'s
   unspecialized debug-build SIMD under `MixMeasurement`, the service idle. B136 stands; run r supports "whole mix first".
6. **Reading a root process as the user** (probed): `proc_pidinfo` (task, BSD info) and `proc_pid_rusage` fail with EPERM (the
   kernel's same-user rule); `proc_pidpath`, `PROC_PIDT_SHORTBSDINFO` and `sysctl KERN_PROC_PID` work (2.3 ms to find it); setuid
   `/bin/ps` reads its CPU (about 3 ms). It is an XPC service of aned, uid 0, ppid 1:
   `/System/Library/PrivateFrameworks/AppleNeuralEngine.framework/XPCServices/ANECompilerService.xpc/Contents/MacOS/ANECompilerService`.

## 4. Facts from the code (`d83620ac`)

1. Vision lives in one place: `AIVision.perform`, five requests in one `handler.perform`, no compute device, errors swallowed by
   `try?` (`AIVision.swift:53-74`), on `MediaReadQueue.analysis` (`:48-50`), frame after frame: a look up to 12
   (`AILookTool.swift:29`), `look shots=true` 24 (`AILookShots.swift:18, 57-75`), text_scan 24 (`AILookText.swift:18, 42-44`),
   subject focus up to 30 (`AIPictureProbe.swift:36-47`).
2. `analysis` is two wide (`MediaReadQueue.swift:34`) with 41 call sites (the classifier, WebMotionCache's identity at
   `WebMotionCache.swift:51`, Sky Studio's digests and receipts, freeze frames, beats, Finder's osascript…), and `run` resumes only
   when the work returns (`:51-55`): **two hung Vision calls stop all of them.**
3. **A hung Vision call can hold a project or a session.** `look shots=true` keeps the project's line until done
   (`AILookTool.swift:20-21`, asserted at `checks/MCP/router-wiring.sh:209`), text_scan lets go after its label (`AILookText.swift:29-31`),
   a look at a `file` waits in the session's line (`AIProjectBinding.swift:42-43`), a look job frees its line only when its work
   returns (`AILookCall.swift:21, 84-85`), subject focus runs inside an edit (`AIClipTools.swift:203`); later calls, "Fix these"
   and the banner's read wait (`AIToolRouter.swift:138-143`); cancel_job only marks the job (`AILookCall.swift:136-146`).
4. `listen describe=` is a job on AIWorkQueue's one-at-a-time `.mix` lane (`AIListenSourceSound.swift:114-119`, `AIWorkQueue.swift:18-21`)
   waiting for the built-in classifier, in one closure with the traits on `analysis` (`:158-159`, pinned by
   `checks/MCP/listen-wiring.sh:209-210`; `analyze` and `completeAnalysis` can block, `SoundLabelScores.swift:40-60`, as Apple says
   of `analyze`), then for its words: locale, reservation, extraction, transcription, none bounded (`AIListenSourceWords.swift:14-34`).
   Its cancel only sets a stop flag (`AIWorkQueue.swift:116-124`).
5. Speech (transcribe, subtitles, listen's words, narration, language probes): SpeechAnalyzer, macOS 26 only
   (`SpeechTranscriptionService.swift:136-189`; `cancelCurrent` fires and forgets, `:221-227`); its model runs outside the app.
6. Kokoro loads with `computeUnits: .all` (`KokoroEngine.swift:33-34`, `KokoroVoiceSpeech.swift:129`) on the one-wide `voice`
   queue that Sky Studio's voice work shares (`MediaReadQueue.swift:40`); its engine box is lock-free because only that queue
   touches it (`KokoroVoiceSpeech.swift:124-125`); a line can render up to four more times (`KokoroSpeedCalibration.swift:16`);
   removing the pack unloads first (`KokoroVoicePack.swift:103`).
7. get_status: read-only, not serialized, `app_update` one line in it (`MCPProjectTools.swift:13-26`, `AIToolRouter.swift:420`,
   `AIProjectTools.swift:62`). set_settings: no project (`AIProjectBinding.swift:29`), so the session's line (`AIToolRouter.swift:127,
   426`); fields validated before any write; an action precedent, `clear_optimized_media_cache` (`MCPSettingsTools.swift:33`,
   `AISettingsTools.swift:18-60`); its card must say `needs_confirmation` and `confirm_token` (`GuidePilotChecks.swift:70`). An
   argument sets only round flags today (`undo round=true`, `AIToolRouter.swift:412-414`); `waiting_for_user` holds a note (`AIJobs.swift:216`).
8. The update pill subscribes only to `AppUpdater`, `.equatable()` in both toolbars (`AppUpdatePill.swift:14-40`,
   `VideoEditWorkbenchToolbar.swift:61`, `WorkbenchToolbar.swift:76`). `AIFinderSelection` runs `/usr/bin/osascript` as a child,
   50 s timeout, `terminate()` (`AIFinderSelection.swift:18, 111-113`). No administrator rights in Sources; two guards cover only
   their own files (`app-update-wiring.sh:146`, `check-move-to-applications.sh:82`). Entitlements: Apple events, audio input.

## 5. Who uses the Neural Engine, and what this block does

| Path | Runs | Device choice | This block |
| --- | --- | --- | --- |
| Vision (4.1) | in SkyCut; compiles per binary in the service | yes, per request and stage (`setComputeDevice(_:for:)`, macOS 14) | deadline, shared budget, partial answer with coverage (7) |
| Sound classifier (4.4) | in SkyCut (Core ML inside) | no (only a custom `init(mlModel:)`) | its whole call isolated, deadline, labels' coverage (7.4) |
| Kokoro (4.6) | in SkyCut | yes: `MLModelConfiguration.computeUnits` | on `NeuralWork` either way; N1 may pick `.cpuAndGPU` (7.5) |
| SpeechAnalyzer, Translation, macOS voices | system services | no | outside the diagnosis; listen's words bounded (7.4) |
| NaturalLanguage, shots, frame scans, inspect_video, WebKit | CPU / GPU | — | — |

**Always prefer GPU / CPU?** Kokoro: `.cpuAndGPU` if N1 shows a 5 s line as fast (within code shots 12.2's spread) and returning
while a default call waits on the busy service (N1 runs that during a live episode, as on 12-18 evening). Vision: not in this
block; a GPU / CPU path would first have to pass the same test with every stage's devices enumerated (11). The guarantee doesn't
need either: **no SkyCut call waits on the service** past its deadline, and nothing it holds (a queue, a lane, a line) stays held.

## 6. Detecting it

### 6.1 Two signals, both cheap
- **SkyCut's delay.** Each attempt registers its kind, its start on an uptime clock and the instance at its start (looked up then,
  2.3 ms, off the main actor; with none running, the first one seen). Soft deadlines: Vision 15 s a frame (four first compiles
  took 4 s, 3.1); the classifier from N1's first run in a fresh binary, at least 180 s (25–90 s before, minutes under load:
  [listening engine](../architecture/listening-engine.md)); a Kokoro line 60 s.
- **The service.** `NeuralEngineService.path` (defined once), found by `proc_listallpids` + `proc_pidpath`, uid 0; an instance is
  its pid and start time. Busy (≥ 0.5 of a core) only from the CPU delta of two readings of one instance ≥ 60 s apart. Readings
  run on a utility queue every 60 s, only while an attempt is late or Settings shows the line; get_status reads the last result.

### 6.2 States (pure: `NeuralEngineState`, fed attempts, uptime and readings)

| State | When |
| --- | --- |
| `normal` | nothing of SkyCut's past its soft deadline |
| `slow` | an attempt past its soft deadline, for less than 10 min |
| `stuck` | an attempt late for ≥ 10 min, and the same instance busy in ≥ 7 of the last 10 readings |
| `unknown` | an attempt late for ≥ 10 min, but the service isn't running, can't be read or isn't busy: the wait can't be pinned on it |

- Only attempts of the current instance count; stale ones (from before a replacement) only hold slots until they return.
- **Recovery needs proof**: a kind is back when a current-instance attempt succeeds, a late one included (its networks are
  compiled now); errors and timeouts never count. After a replacement the next call starts a fresh attempt.
- **Hysteresis**: nothing leaves slow or stuck on time alone, so nothing flaps across the gaps between big compiles. **Cold
  start**: normal, with no busy check before a first attempt, so nothing skipped can become a wait.
- SkyCut's delay and macOS's activity are reported apart (8.2, 8.3); the service's busy minutes never change the state alone.

## 7. Never waiting (`NeuralWork`)

`NeuralWork` (`Sources/SrtFlow/NeuralEngine/`) is the only place that runs Neural Engine work, on its own executor, outside
Swift's pool, `analysis` and `voice` ([blocking media reads](../architecture/blocking-media-reads.md)):
- **One reply, once.** The caller waits on a continuation resumed exactly once by the first of completion, its deadline (the
  kind's soft deadline or what is left of the operation's budget, whichever is sooner) and cancellation; the job's cancel now
  cancels its task, and `NeuralWork` also reads the job's stop flag. Not a task group, which waits for every child. The timer runs
  on its own queue, apart from the executor; framework setup and probes stay off the main actor.
- **Slots.** At most two attempts in time; at most four outstanding in all, late ones included, across instances, and per kind
  Vision 2, the classifier 1, Kokoro 1; only a return frees a slot, nothing resets a count. A kind with a late current-instance
  attempt starts no new ones; with no slot free for a kind its call answers at once; queued work is dropped unstarted at its deadline.
- **Budgets.** Each operation shares one: a look, look files, shots or text_scan 60 s; subject focus 15 s (inside an edit);
  listen's words 60 s; a Kokoro line 60 s; each at least three times N1's normal time. No frames go in after it or after cancellation.
- **Answers with coverage**, in the person's and the AI's terms:
  1. Looks (look, files, shots): the frames and SkyCut's own measures always; per frame Vision's `shows` / `subject` / `text` or
     "not checked" (late, or an error: the adapter returns Vision's error instead of `try?`), and `vision_coverage` {`described`,
     `of`, `why`}. Shots lets go of its line once it read its label, as text_scan does (router-wiring's assert changes).
  2. text_scan: denominators count only described frames; with under half described it draws no overlap conclusion and says why.
  3. Subject focus: the frames it got, else the centre, said in its `focus` line.
  4. listen describe: SkyCut's traits always (CPU, `analysis`); the classifier's whole call, buffers included, is one attempt; the
     whole words step (locale, reservation, extraction, transcription) is one reply with its budget, its abandoned task returning
     the reservation when it ends; `labels` and `words` each `checked` or `not_checked: <why>`. The job ends: `.mix` is free.
  5. Kokoro: on `NeuralWork` whatever N1 picks; one line at a time, load, renders and unload on one serial executor (the box
     stays lock-free); past the deadline a retryable error and nothing lands; removing the pack bumps a generation. No second engine.
  6. Speech and Translation run in system services; their waits can't be pinned on the Neural Engine: outside the diagnosis and
     unchanged, except listen's words (4).

## 8. Restarting it, MCP and UI

### 8.1 The restart (`NeuralEngineRestart`, the one file with administrator rights)
> **Switched, 2026-12-19, why**: on the signed, notarized 0.18.86 the dialog was titled "osascript" with the `exec` icon (manual
> item 1). So the same script S and values now go through `NSAppleScript` in SkyCut's process, on a thread of its own. With it
> SkyCut's Cancel, the ten-minute end and the child ended at quitting are gone (macOS's dialog has its own Cancel; nothing of SkyCut's
> waits for it). The bullets below are the first version; the rules in force: [the Neural Engine](../architecture/neural-engine.md)
> item 9.

- One app-wide operation, only from the two buttons through a click value only they make, never from a tool. While it runs both
  show "Waiting for the password…" and Cancel (it ends the child); quitting ends it too; after 10 minutes it ends itself.
- At the click: the instance (6.1) and its start line (`LC_ALL=C TZ=UTC /bin/ps -o lstart=`, trimmed); none: "not running".
- On its own serial queue the child `/usr/bin/osascript` runs `on run argv` / `do shell script "/bin/sh -c " & quoted form of S &
  " sh " & quoted form of (item 1 of argv) & " " & quoted form of (item 2 of argv) with prompt (item 3 of argv) with
  administrator privileges` / `end run`, with the pid, the start line and the localized prompt as arguments (`with prompt` is in
  StandardAdditions' dictionary). S, a constant with absolute paths, checks as root just before signaling: uid 0 and the same
  start line (else exit 65); the executable, the first `txt` file `/usr/sbin/lsof -a -p <pid> -d txt -Fn` lists, is the
  service's (else 66; `ps -o comm` shows argv[0], tested); then `/bin/kill -9` (else 67).
- Not `pkill -f -x`: it matches argument lists, and exits 1 both when nothing matched and when the kill failed (Apple's `pkill.c`:
  `exit(rv ? STATUS_MATCH : STATUS_NOMATCH)`). Not a launchd target: unproven (as the user `launchctl print pid/7715` is refused,
  and the label and domain S would need are unverified).
- Outcomes apart, in the person's words: stopped (exit 0 and the instance gone within 5 s; else "stop sent, still ending"),
  cancelled (-128), target gone or replaced (65: nothing stopped), not verified (66), failed (67, other). osascript's text goes
  only to the log and get_status's `restart.detail`. After stopped, "checking" until a current-instance attempt succeeds.
- Why a child: the authorization and its five-minute grace (TN2065) stay out of SkyCut, and it can be ended. If manual item 1
  finds the dialog naming osascript, N4 runs the same script with `NSAppleScript` off the main thread instead (the AppleScript
  10.6 notes call it thread-safe; StandardAdditions declares `do shell script` so), the grace then kept for that one script. No
  `AuthorizationExecuteWithPrivileges` (deprecated), no privileged helper (`SMAppService` needs a daemon and an approval), no new
  entitlement ([signing](../architecture/code-signing-and-permissions.md)). A standard account is asked for an administrator.
- What it does (3.4): drops the queue SkyCut waits in; the new instance compiles SkyCut's networks at once, and they stay compiled
  for this build; macOS may start its own work again. A stale attempt that never returns keeps its slot; with no slot left the
  popover says to quit and reopen SkyCut.

### 8.2 MCP
- **get_status `neural_engine`**, beside block 2's `motion_rendering`, read the same way (cached; never a probe or a job): `state`,
  `since`, `available` (whether this Mac has a Neural Engine at all: `MLComputeDevice.allComputeDevices`, read once off the main
  actor; not a health measure), `skycut` {`unavailable` abilities, `longest_wait_seconds`} and apart `service` {`running`,
  `busy_minutes`, `read_seconds_ago`}, `restart` {`state`, `at`, `detail`}, a `hint` in the App's language; else
  `{"state": "normal"}`. get_settings' general section: the same object from one `NeuralEngineStatusReport`.
- **The request** (decision 4): `set_settings restart_neural_engine=true`, only alone (with another field: refused, nothing
  written). The router checks that before choosing a line and then skips the session's line, where a look at a `file` can wait
  (4.3): the first argument that sets `serialized` (4.7). In slow, stuck or unknown it shows the pill and answers
  `waiting_for_user: "<what to tell the user>"` and a `next_step` (don't call again; get_status has the outcome); a repeat while
  one is pending gets the same answer; normal: refused with why. Both modes alike, no confirm_token.
- **Catalog**: one boolean, about 160 UTF-16 units ("true shows the user a Restart button for the Neural Engine; only their click
  restarts it."), measured together with block 2's additions. If short, set_settings' card moves its daily-limit clause into its
  guide topic; `needs_confirmation` and `confirm_token` stay (4.7). No limit rises; the schema stays under 4,500 bytes.
- **Guide**: get_status gains a section `neural_engine` (states, coverage, in stuck tell the user once and offer the request, never
  suggest Terminal commands); set_settings' topic names the field; `CatalogNames.swift`; [AI interface](../architecture/ai-control-mcp.md) item 73.

### 8.3 What the person sees
- **Settings › General**, under Software Update, "Neural Engine" (神经网络引擎), two lines apart: SkyCut's ("Normal", "Picture
  recognition unavailable for 12 min" (图片识别暂不可用), "Sound labels…", "SkyCut's voices…") and macOS's ("busy for 2 h");
  Restart… (重新启动…) while the service runs, then "Waiting for the password…" and Cancel, then the outcome; small print:
  "Restarting asks for an administrator's password; macOS may start its own work again."
- **The pill** (`NeuralEnginePill`, after the update pill in both toolbars): only in stuck or after the AI's request, passive in
  both permission modes; outlined, a warning icon, "Neural Engine"; never opens by itself. Its popover names what is unavailable
  and since when, and what a restart does; Later / Restart…. Later hides it until stuck starts again or the AI asks.
- Apple's names (es "Neural Engine"), never `ANECompilerService`, osascript's text or an API name; three string tables; nothing
  persisted. Views subscribe only to `NeuralEngineMonitor` (body counters, `.equatable()`, `.appLanguage()`, `instantHelp`).
  Pictures first: `scripts/render-neural-engine.sh <folder>` (not in check-all): every state, three languages, both themes.

## 9. Checks

| Where | Pins, without a stuck service |
| --- | --- |
| `scripts/check-neural-engine.sh` (new; check-all, the emptiest of shards 2–5) | on an injected uptime clock: one reply exactly once (completion, deadline = min(soft, budget left), cancellation, the stop flag), the timer firing with every slot blocked; slots (two in time, four in all, per-kind caps, across instances, never reset), two Vision attempts started together that both block, queued work dropped at its deadline, a kind without a slot answering at once; budgets and coverage, errors as "not checked"; states: 12-18 replayed with its gaps, one reading (busy unknown), attempts begun with no instance, recovery only by a current-instance success, stale completions; `ps` forms (`0:01.58`, `2882:32.40`, `37:56`, `09-05:50:02`, `lstart` under `TZ=UTC`); the restart runner against a recorder in place of osascript: the exact script and S, the arguments, each outcome (0, -128, 65, 66, 67, other), Cancel, quit and the 10-minute end, stopped vs still ending; the report; set_settings: alone or refused, coalesced, slow / stuck / unknown vs normal, both modes, off the line only alone |
| same: **the bug's regression guard**, two reverse tests | isolation: blocked Vision attempts holding their slots, and a job on `analysis` still finishes (Vision back on `analysis`: red); prompt replies: a look, a shots look, subject focus and listen describe answer within their budgets with coverage, and an edit queued behind the shots look finishes (the deadline removed: red) |
| `checks/neural-engine-wiring.sh` (new scan guard, the first app-wide pin on administrator rights) | Vision's `perform`, the classifier and `KokoroEngine.load` only in `NeuralWork`'s adapters, with no task group around them; the restart only from the two buttons; administrator rights only in `NeuralEngineRestart`; the path defined once; no check runs the real runner; one report for get_status and get_settings; no sampler at launch |
| existing | updated and re-verified: `router-wiring.sh:209` (shots lets go), `listen-wiring.sh:209-210, 226-227` (the split and the words), `tool-result-wiring.sh:62-63` (Kokoro's render lines kept), `SubjectChecks.swift:98` (says "Neural Engine busy" when Vision didn't answer), the swiftc source lists of `check-mcp.sh:508`, `check-mix-layers.sh:194`, `check-sound-labels.sh:25` (`check-script-source-lists.sh` enforces); unchanged and green: `GuidePilotChecks`, `check-look-jobs`, `check-mcp` (the combined catalog), localization coverage, preview-perf wiring, presented views' language, instant tooltips, `app-update-wiring`, `check-move-to-applications` |

**Manual regression list** (`docs/architecture/neural-engine.md`, before each release, a Developer-ID hardened build on this Mac):
1. (Failed on the name, 0.18.86: switched, 8.1; the list in force is in the architecture doc.) Restart… on a running service: the
   system dialog shows SkyCut's prompt and no process name (else 8.1's switch); Cancel in the
   dialog stops nothing (same pid); SkyCut's Cancel ends the wait; a second click does nothing; the password: stopped, then
   working again after the next look. A standard account is asked for an administrator.
2. A look waiting on the service at the kill answers within its budget; note whether its attempt ever returns (12.1).
3. During a real episode (most days, 3.2): a fresh build's first look answers within 15 s with its coverage; the pill only after
   ten minutes of waiting; the AI's request shows the pill and nothing else, in both modes; the three languages.

## 10. Commits at the end of block 2's PR

After code shots' commit 13; its commit 14 (the step-0 rerun and acceptance) moves to the end:
- **N1**: this plan (`docs/plans/2026-12-18-neural-engine-status.md`); with the service quiet, normal times for the budgets (12-frame
  look, 24 shots, 24-frame text_scan, 30-frame subject focus) and the classifier's first run in a fresh binary; in a live episode,
  a 5 s Kokoro line on `.cpuAndGPU` beside a waiting default call, and the same test for Vision: each request kind with its
  stages on GPU / CPU (every stage enumerated) beside a waiting default request (light; the user told before); value types,
  views, strings, `render-neural-engine.sh`; the pictures go to the user.
- **Vision on GPU / CPU, only if N1 proves it** (coordinator, 2026-12-18): the user was told SkyCut would switch to GPU / CPU when
  the service is busy. If every Vision request kind SkyCut uses returns on GPU / CPU while a default request waits, N3 adds that
  as the second attempt inside the same slots and budget (the answer says which device described the frames); if any kind
  doesn't, Vision stays default-only and the answer's coverage says what was skipped, as section 7 says. The report names which.
- **N2**: the monitor (`NeuralEngineState`, `NeuralEngineService`, the report), get_status and get_settings; their check groups.
- **N3**: `NeuralWork` with Vision, the classifier and Kokoro; shots letting go; listen's words bounded; coverage; guards and the two
  reverse tests; `docs/bugfixes/2026-12-18-vision-hangs-behind-neural-engine-compiles.md`; a look timed before / after (ABBA, 12.2).
- **N4**: the restart, the pill and the row on real data, the request and its routing, the guide, the catalog; manual items 1–2.
- **N5**: `docs/architecture/neural-engine.md` (constraints, manual list); blocking-media-reads, ai-control-mcp item 73, mcp-guide,
  workbench-and-settings, code-signing-and-permissions (the first admin prompt), checks catalog, must-read rows; index lines last.

In the code-shots plan: **8.4** `neural_engine` sits beside `motion_rendering`, read the same way, and the no-API-names rule
covers the service's name; **14** N1–N5 inserted, the rerun last, Codex reviewing commit by commit with fix rounds back to Codex
(a root kill); **15** section 9's rows and manual items join, and app-update-wiring and the move check "must stay green".

## 11. Not covered

- **The AI restarting it directly in full access** (design b): not chosen (decision 4).
- **Cut to keep the guarantee small** (section 14), unless N1 proves it (section 10): a GPU / CPU path for Vision; a second
  Kokoro engine; a busy check before first attempts; speech and translation in the
  diagnosis; a launchd kill target. Also out: device choice where Apple gives none; restarting aned or other services; stopping
  macOS's background work; telling Apple (the user's call; section 3 is the evidence).

## 12. Risks and unknowns

1. Whether a call blocked at the kill ever returns (manual item 2; if not, it keeps a slot until quit); whether `.cpuAndGPU`
   Kokoro returns while the service is busy (N1; if not, Kokoro stays `.all` with its deadline).
2. Recurrence is a fact (3.2, 3.4): episodes come most days; SkyCut's answer is not waiting (7), the restart is never a cure.
3. In an episode a new build gets partial answers until the service frees up or is restarted; a compiled installed build doesn't
   (3.3). Tight budgets only cut coverage; a later macOS moving the service: unknown, no button, deadlines hold; the hardened
   runtime changing 3.6's reads: not expected (uid-based), N2 reads from the signed build.

## 13. Questions for the user

1. The pictures (the row, the pill, the popover): shown with N1; without an answer the rendered proposal stands.

## 14. Review (Codex gpt-6.2-sol at xhigh, 2026-12-18, once; verdict revise first)

Each premise was checked in the code or Apple's documents first; a second fresh verifier then checked this revision against the
review and the code, and its points are in.
1. **Bound native work after a timeout.** Confirmed (4.2; a task group waits for every child). Changed 7: one reply, deadline =
   min(soft, budget left), an independent timer, total and per-kind caps, queued work expiring; Vision's GPU / CPU path cut (11).
2. **Verify the target after authorization.** Confirmed (`pkill.c`). Changed 8.1: root-side uid, start line and executable checks
   before `kill -9 <pid>`, failing closed; outcomes apart; stop and recovery confirmed; Cancel, quit, 10 minutes; no launchd target.
3. **Bound the whole operation.** Confirmed (4.1, 4.3). Changed 7: shared budgets, no frames after expiry or cancellation,
   coverage; shots lets go like text_scan (9).
4. **Sound description after classifier loss.** Confirmed (4.4). Changed 7.4: traits first, the whole classifier call and the whole
   words step bounded, cancellation reaching the task, coverage per part; speech and translation out of the diagnosis (6, 11).
5. **Cold start and recovery evidence.** Confirmed. Changed 6: same-instance deltas, uptime deadlines, attempts tied to their
   instance, recovery by a current-instance success, stale ones only holding slots, no pre-attempt check; delay and activity apart.
6. **Device selection and coverage.** Moot for devices (Vision's GPU / CPU path cut, 11); added: Vision's errors returned instead
   of `try?`, text_scan's denominators and no-conclusion rule, N1's 24-frame scan (7.2, 10).
7. **Kokoro's fallback contract.** Confirmed (4.6). Changed 7.5: on `NeuralWork` whatever N1 picks (`.cpuAndGPU` only if it returns
   beside a waiting default call), one line at a time, a retryable error, nothing landing, serialized unload, a generation.
8. **The request contract.** Confirmed (4.7); two Vision attempts can start together and both hang, so per-kind caps replace the
   earlier claim. Changed 8.2–8.3, 9: alone or refused before routing, off the line, coalesced, wording kept, two reverse tests.
