# Neural Engine probes (N1): what waits on a busy compile service, and the normal times

> 2026-12-19, block 2's part N, commit N1 of the [Neural Engine plan](../plans/2026-12-18-neural-engine-status.md) (section 10).
> This Mac: M1, 16 GB, macOS 26.7.3 (25G342). macOS's compile service (`ANECompilerService`, pid 36938, the same instance
> throughout) was in a live episode: 90–100 % of a core, 3 h 48 min old at the first run, its CPU time 144:48 → 170:41 in the
> 63 minutes these runs took (about 0.98 of a core). Nothing here signalled or restarted it. Probe code and raw output:
> [2026-12-19-neural-engine-probes/](2026-12-19-neural-engine-probes/) (paths scrubbed).

## 1. Verdicts

- **Vision on GPU / CPU: no.** Vision stays on its default devices. While one Vision request in a process waits for the
  service, every other Vision request in that process waits too, whatever its kind, revision or device (GPU or CPU for every
  stage it lists), and so does macOS's sound classifier (runs 2 and 3). A second attempt on GPU / CPU would hang beside the
  first. SkyCut's answer stays the plan's: deadlines, slots, partial answers with coverage (section 7).
- **Kokoro: `.cpuAndGPU`.** As fast as `.all` within the spread (ABBA, run 2), and it answered while a default request
  waited on the busy service in the same process (run 3). On this M1 `.all` doesn't use the Neural Engine either (no
  connection to it in the log, 1,067 Metal shader compiles), so the change costs nothing here and removes the dependency on
  Macs where `.all` would compile for the Neural Engine.
- **Budgets kept** (plan 7): each is at least three times the normal time measured (section 4). The classifier's soft
  deadline stays 180 s: its first run in a fresh binary could not be measured quiet (section 4).

## 2. What the runs showed (live episode)

**Run 1** (05:13, `VisionLiveProbe`, a fresh command-line binary): every request kind SkyCut sends (`AIVision.perform`: faces,
people, saliency, labels, text accurate with language detection and correction, text fast) answered at once with no device
chosen: 0.118, 0.027, 0.031, 0.017, 0.320, 0.015 s. None waited. The kernel log shows why: the compiled programs came from aned's
shared model cache (`ModelAssetsCache/com.apple.SHARED_SYSTEM_MODELS/…`), compiled earlier for a check binary named `mcpcheck`
([run1-kernel-log.txt](2026-12-19-neural-engine-probes/run1-kernel-log.txt)). Stages each kind lists (`supportedComputeStageDevices`):
one `main` stage with the Neural Engine, GPU and CPU for faces, people, labels and text accurate; `main` and `postProcessing`
for saliency; text fast lists only the CPU. On GPU (first / second run): 0.824 / 0.014, 0.017 / 0.018, 2.154 / 0.028,
0.027 / 0.027, 0.161 / 0.082, 0.010 / 0.011 s; on CPU: 0.043 / 0.025, 0.027 / 0.027, 0.083 / 0.048, 0.055 / 0.050,
0.163 / 0.085, 0.009 / 0.010 s. No default request waited, so nothing could be tested beside one.

**Run 2** (05:16–05:25, `VisionRevisionProbe`): the only light way to make a default request wait was an older revision whose
network this Mac had never compiled. Faces revision 1 waited 135 s, people revision 1 194 s, saliency revision 1 199 s (labels
and text revisions 1–2 answered at once). While each waited, in the same process: the same revision on GPU and on CPU, and
SkyCut's own revision with no device, did not answer within 60 s each. Faces revision 3, started 3 s before revision 1
returned, answered with it (3.2 s); requests started after it answered at once (people on GPU 1.56 s, on CPU 0.03 s). Kokoro (`KokoroLiveProbe`, the pack on this Mac, read only): `.all`
loaded in 2.48 s, its first 4.5 s line took 11.27 s (Metal shaders), then 0.35 s; `.cpuAndGPU` 1.72 s, 0.55 s, then 0.35 s.
ABBA in four blocks (A `.all`, B `.cpuAndGPU`): A 0.343–0.363 s, B 0.337–0.366 s; the spread (code-shots plan 12.2: the median
of the absolute differences between consecutive A runs where blocks meet and between consecutive B runs) 0.018 s; the median
matched difference B − A −0.001 s: not slower.

**Run 3** (05:27–05:38, `CrossLiveProbe`): hand pose (a kind SkyCut doesn't use) waited 636 s for its compile. Beside it, each of
SkyCut's six kinds with no device did not answer within 30 s; macOS's sound classifier (30 s of synthetic sound, a fresh binary)
did not answer within 200 s; Kokoro answered on both: `.all` load 2.75 s, lines 0.62 / 0.34 / 0.33 / 0.33 s; `.cpuAndGPU` load
1.38 s, lines 0.57 / 0.36 / 0.36 / 0.36 s.

## 3. Where this differs from the plan

- Plan 3.3 says compiled programs aren't shared between binaries. Today they were: a fresh binary found Vision's networks in
  the shared cache, so in this episode SkyCut's own looks would not have waited at all. What made 12-18's binaries compile
  again (the cache emptied, or a binary's first use before the cache held them) is not known; the plan's guarantee doesn't
  depend on it.
- Plan 4.2 says two hung Vision calls stop all of `analysis`. Worse: one Vision request waiting for a compile holds up every
  Vision request in the process, and the classifier with them. Per-kind slots can't keep Vision usable while one waits; they
  keep everything else (queues, lines, jobs) free, which is what the plan relies on.
- Plan 5 lists Kokoro as Neural Engine work. On this M1 Core ML runs it on the GPU even with `.all`.

## 4. Normal times for the budgets (`TimingHarness`, the 49fbc507 build)

Measured at 05:40–05:41 during the same episode, because the service never went quiet during this part. Vision's networks were
in the shared cache, so no request waited for the service, but it took about one core throughout: **not measured quiet**. Each
operation once to warm up, then three times; synthetic 1280 × 720 clips (24 two-second test patterns, and 15 s of testsrc2):

| Operation (whole call) | Seconds | Median | Budget |
| --- | --- | --- | --- |
| 12-frame timeline look | 4.381, 4.442, 4.381 | 4.38 | 60 s |
| `look shots=true`, 24 shots, scan cached (first call with the scan: 6.62) | 4.208, 4.100, 4.078 | 4.10 | 60 s |
| 24-frame `text_scan` | 1.557, 1.550, 1.543 | 1.55 | 60 s |
| Subject focus, 30 samples | 2.497, 2.498, 2.472 | 2.50 | 15 s |

The classifier's first run in a fresh binary (`ClassifierQuietProbe`, 06:30, 60 s of synthetic sound): the service was busy
again (90–97 %) by the time it ran, and setting the request up waited 151.1 s for its network to be compiled; the second and
third runs took 0.133 and 0.129 s (20 windows each). Unlike Vision's, the classifier's network was compiled for this binary,
not found in the shared cache, so a fresh SkyCut build's first listen describe waits for the service in an episode. Run 3's
first run did not answer within 200 s beside a waiting Vision request. **Not measured quiet**; the 180 s soft deadline stays
(the plan's floor, above the 151 s seen under load).

## 5. N3: a 12-frame look before and after (code-shots plan 12.2)

The 49fbc507 build (A) against this branch (B), `TimingHarness` in `look` mode (one warm-up, then three timed 12-frame timeline
looks; the median per run), runs in ABBA blocks, each capped at 150 s.

- **The bug, reproduced by the before build** (06:34, the service busy): A's first run hung in Vision (`_ANEClient doLoadModel`
  under `espresso_plan_build`, the stack in `before-look-hang-stack.txt`; an earlier run at 06:17 hung 6 minutes until stopped)
  and was stopped at the cap with no answer; B's runs beside it answered in 4.6 s with every frame described. Once the network
  was compiled both answered normally (`abba-first.jsonl`).
- **Four blocks, a thread per attempt** (06:42, `abba-look-threads.jsonl`): A median 4.494 s, B 4.526 s; matched differences
  B − A +0.021, +0.088, +0.047, +0.007 s, median +0.034 s; the spread 0.012 s. Over the bar.
- **Four blocks after switching NeuralWork to reused GCD threads** (06:50, `abba-look.jsonl`; another worker's E2E ran at the
  same time): A 4.461 s, B 4.512 s; matched differences +0.116, −0.001, +0.053, +0.009 s, median +0.031 s; the spread 0.072 s.
  Within the bar, but the difference didn't move: B is about 30 ms (0.7 %) slower per 12-frame look in both runs.
- Every B look described all 12 frames (`vision_coverage` 12 of 12).

## 6. The password dialog from SkyCut's own process (2026-12-19, for the switch to `NSAppleScript`)

macOS 26.7.3 (25G342), harmless scripts with no administrator's rights, called by the code the restart uses; no password dialog was
ever shown. Pinned by `checks/NeuralEngine/RestartScriptChecks.swift` and `RestartChecks.swift` unless marked "once".

| Question | What was seen |
| --- | --- |
| Off the main thread | A call came back with the main thread stuck; one whose script took 150 s too, past AppleScript's two-minute limit on events (once) |
| Two at once | Made at the same moment on two threads (4 runs): twice one thread ran the other's script, twice one failed at once with -1751. Made half a second apart (3 runs): one after the other, and both back only after the second. So SkyCut makes no other AppleScript in its process (once) |
| Values as values | 19 texts (quotes, backslashes, `$(…)`, AppleScript source, newlines, Chinese) came out byte for byte as the pid, the start line and the prompt; none ran anything |
| Errors | `exit 65` comes back as number 65; AppleScript's own cancel as -128 |
| Hardened runtime | The same call works in an ad-hoc signed binary with `--options runtime`, with and without SkyCut's entitlements (once) |
| Quitting under it | A process with such a script under way ended 0.04–0.05 s after `terminate` or `exit`; the script's shell went on by itself |
| Is the next script another one to macOS? | 300 scripts made and let go in turn had the ids 1 to 256 and then 1 again: an id comes back after 256 others (once, from AppleScript's own event log). StandardAdditions keeps the administrator's permission by that id (read in its code, not documented) |
| SkyCut's environment | A plain `/bin/sh` of this user: with `SHELLOPTS=xtrace` and a command in `PS4` it ran that command; with an exported function named `[`, the root script (on a `sleep` of the probe's) passed its checks and reached its kill. With `SHELLOPTS` out of the environment and `env -i`, neither |
| The shell macOS starts as root | Not tested as root. macOS's launcher (`Security.framework/authtrampoline`, read in its code) starts it with `_BASH_IMPLICIT_DASH_PEE=-p`; with that variable, `/bin/sh` of this user was in privileged mode (`p` in `$-`) and took neither the trace nor the function (once). So it is expected to ignore both |

What isn't known without the real dialog: its title and icon, whether it goes when SkyCut does, and whether a second click within
five minutes is asked for the password (the manual list, [the Neural Engine](../architecture/neural-engine.md) section 3).

## 7. Files

- `VisionLiveProbe.swift`, `VisionRevisionProbe.swift`, `KokoroLiveProbe.swift`, `CrossLiveProbe.swift`, `run-live.sh` (runs
  1–3; `run1-vision.jsonl`, `run1-kernel-log.txt`, `run2-vision-revisions.jsonl`, `run2-kokoro.jsonl`, `run3-cross.jsonl`,
  `service-readings.txt`); `ClassifierQuietProbe.swift` (the classifier's first run).
- `TimingHarness.swift`, `run-timing.sh` (section 4, and N3's look before / after: `abba-first.jsonl`,
  `abba-look-threads.jsonl`, `abba-look.jsonl`, `before-look-hang-stack.txt`).
