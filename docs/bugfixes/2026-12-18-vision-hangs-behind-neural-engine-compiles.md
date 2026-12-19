# 2026-12-18 Vision hangs behind the Neural Engine's compile service, and everything waiting behind it

## Symptom

On 12-18 the E2E stopped twice at `look shots=true` and the MCP suite hung at its Vision check, with nothing in SkyCut saying
why. macOS's `ANECompilerService` had been compiling for 17 hours; the user ended it with `sudo kill -9` at 18:40. While it ran,
a look that needed a Neural Engine compile waited minutes for it; the AI's later calls, "Fix these" and the banner's read waited
behind that look; a `listen describe=true` job could hold the one-at-a-time mix lane the same way.

## Root cause

1. **Vision and the sound classifier block their thread until the compile service gets to them**, and that service compiles
   one network at a time (plan 3.2–3.3: 2.8–5.4 minutes per big compile, SkyCut's requests waiting 227–260 s each).
2. **One waiting Vision request holds up every Vision request in the process**, whatever its kind or device, and the sound
   classifier with it (N1, run 2 and run 3: GPU / CPU placements and other kinds didn't answer within 30–60 s beside one
   waiting request; [the probes](../reports/2026-12-19-neural-engine-probes.md)).
3. **Nothing bounded the wait.** `AIVision.perform` ran on `MediaReadQueue.analysis` (two lines, 41 call sites: the classifier,
   motion caches, Sky Studio's digests, freeze frames, beats…) with no deadline and its errors swallowed by `try?`;
   `look shots=true` kept the project's line until it was done; subject focus ran inside an edit; listen describe ran the
   classifier on `analysis` inside a job on the mix lane, and its words step had no bound. So two hung Vision calls stopped
   every `analysis` job, a hung shots look stopped every call on its project, and a hung describe held the mix lane.
4. Kokoro (`.all`) shared `MediaReadQueue.voice` with Sky Studio's voice work, unbounded too (on this M1 its `.all` turned out
   to run on the GPU; on other Macs it may compile for the Neural Engine).

## Fix

- **NeuralWork** (`Sources/SrtFlow/NeuralEngine/NeuralWork.swift`) is the only place Vision, the classifier and Kokoro run: its
  own threads (Kokoro: one serial queue), each caller answered exactly once by the first of the work's return, its deadline
  (the kind's soft deadline or what is left of the operation's budget, `NeuralBudget`) and cancellation (the task's, or a
  job's stop flag); slots (two in time, four in all, per kind Vision 2, the classifier 1, Kokoro 1; only a return frees one;
  a kind with a late attempt running starts none). The ledger (`NeuralEngineLedger`, `NeuralEngineState`) records every
  attempt with the service's instance for the status (Neural Engine plan N2).
- **Answers with coverage.** Looks (timeline, file, files, shots) describe each frame or say `not checked` and why, with
  `vision_coverage`; text_scan counts only described frames and, unless all of them were, says neither "no text stays on screen"
  nor that subtitles are clear of text; subject
  focus uses the frames it got, else the centre, and says the Neural Engine was busy; listen describe keeps SkyCut's traits,
  bounds the classifier's whole call and the whole words step, and says `labels` / `words` checked or not; Kokoro fails a
  line with a retryable error and lands nothing.
- `look shots=true` lets go of the project's line once it has read its label, as text_scan does (`AILookShots`).
- Kokoro loads with `.cpuAndGPU` (N1: as fast, and it answered beside a waiting request).

## Verification

- `scripts/check-neural-engine.sh`: NeuralWork's replies and slots on a hand-fired timer; isolation: two Vision calls that
  never return hold only their own slots and a job on `analysis` still finishes; prompt replies: with Vision and the
  classifier never answering, a 12-frame look, a shots look, subject focus and listen describe answer within their budgets
  with coverage, and an edit queued behind the shots look finishes first. Reverse tests: Vision put back on `analysis` turns
  the isolation group red (the job never ran); NeuralWork's deadline taken out turns the prompt-reply group red (the calls
  never answered).
- `checks/neural-engine-wiring.sh` pins the adapters (only inside `NeuralWork.shared.run` of their kind, no task groups, no
  `MediaReadQueue`); `checks/MCP/router-wiring.sh` now requires shots to let go like the other looks.
- A 12-frame look before and after (ABBA, the 49fbc507 build against this branch): the report's section on N3.

The review of these commits (CXNE2) found the same class left in the fix itself, all red before it was fixed:
- NeuralWork kept its own copy of an attempt's instance, so one begun with no service running kept Vision off for good after
  the service was replaced; and a stop by the person's restart left the old attempts current until another instance ran, and
  counted an old attempt's late answer as recovery. Now only the ledger knows an attempt's instance, and a stop retires it.
- Looks at the service counted in the order they arrived. A reading takes a scan and a `ps`, so one from just before a
  replacement could be recorded after it and bring the old instance back, its hung attempts with it; a recovery check failed
  once in three runs and showed it. They count in the order they were taken now.
- Deadlines were kept only by their timers: expired queued work could still start, a late result still count. They are read
  themselves at each step.
- listen's words had a bound, but the step given up on went on, on `analysis`. It is cancelled, on lines of its own.
- The restart's child was asked to end (SIGTERM) and then waited for without a bound, and "cancelled" was said without proof.

## Lessons

- A bound on a wait is only half of it: what was given up on still holds something. Say what, cancel it, and keep it off what
  others need.
- Copying a fact that can change later (which instance an attempt waits on) makes a second truth: ask the one that is kept up.
- An observation has the time it was made, not the time it arrives. And a check that fails once in three runs is telling
  something: trace it before running it again.
- A framework call that waits on a system service has no upper bound of its own: give it one where it is called, and make
  sure nothing else (a queue, a line, a lane) is held while it waits.
- One hung request in Vision holds every other Vision request in the process; a second device or a second attempt is no way
  around it. Bound the caller, say what wasn't checked.
- The long-term rules: [the Neural Engine](../architecture/neural-engine.md); blocking reads in general:
  [blocking media reads](../architecture/blocking-media-reads.md).
