# 检查细目：每项检查具体验什么

> 2026-11-13 从 AGENTS.md 的「构建与检查入口」搬来。那一节现在每个脚本只留一行（哪个脚本、管什么、在不在
> `check-all.sh` 里、要不要图形会话）；这里是细目：每项检查验哪些情形、用例放在哪个文件、哪些要图形会话或真设备、偶发怎么认。
> Since 2026-12-17 that one-line list is its own file, [构建与检查入口](checks.md), no longer a section of AGENTS.md.
>
> **新加或改了一项检查**：在[构建与检查入口](checks.md)补 / 改一行，细节写在这里（或写进对应架构文档的「守卫 / 回归」一节，再从这里链过去）。
> 分组只以 `scripts/check-all.sh` 为准，下面提到的组号是写下那一条时的位置。条目的顺序是当时往 AGENTS.md 里加的顺序，没有重排；
> 找某个脚本直接搜它的名字。

- `scripts/check-e2e.sh` requires a macOS graphical session like the CI runner's. It launches the built SkyCut executable and its real
  MCP helper with a per-run bundle identity, temporary media, and the repository's Pro response fixture served on loopback.
  The fake key lives in memory. The export flow creates and edits a project through MCP, checks frame-level layer gains and
  limiter reduction, compares `get_job`'s decoded true peak against an independent ffmpeg measurement, and exercises failure
  on a real unwritable directory followed by success with a taken output name. Run locally with `scripts/check-local.sh e2e`.
  The reference cut combines a two-frame source cut and intentional review, an audio crossfade, music accents and made effects
  aligned to picture, ducking and voice-band EQ, transparent ProRes and PNG, the native frame-reveal title, a rendered web
  motion (no question in the default request-approval mode, an older client's `confirm_token` ignored) and a burned subtitle.
  It waits for the cut-bearing source scan before asserting the `add_clips` reminder.
  It checks a ripple with subtitle linkage, portrait canvas reframe, project save and reopen,
  Save As name collision, and single-step restore of a saved AI round. Its color patches, decoded audio, subtitle bounds and
  canonical timeline are pinned in `scripts/gui-smoke/e2e/reference_golden.json`. The delivered AAC also has an independent
  960 Hz attenuation check against the original narration, using 100 Hz and 4 kHz to account for common gain. The timeline
  keeps stable clip names and link-group order across runs. `/bin/bash scripts/check-e2e.sh --update-goldens` runs both
  workflows and prints the locations of a candidate JSON and unified diff in a fresh `/tmp/skycut-golden.*` directory.
  Review the diff with the same ffmpeg as CI before manually promoting a candidate to the committed baseline.
  The last step, project focus (`scripts/gui-smoke/e2e/project_focus.py`), takes the front and the keyboard, so it runs
  only on a GitHub-hosted runner: `scripts/check-e2e.sh` sets `SRTFLOW_E2E_TAKE_FOCUS=1`, the launcher passes it on and
  the driver runs the step only with `CI`, `GITHUB_ACTIONS` and `RUNNER_ENVIRONMENT=github-hosted` (local `act` and
  self-hosted runners set the first two too: Codex CXFOCUS1R2 finding 1). Elsewhere the suite prints that it skipped it;
  there a missing `MCP project focus:` line is red.
  In the real App, through the real helper and router: `set_view` with focus=true and mode=background, and without
  project, are refused; then the reference project (a background project) is focused. The helper's hand-off goes through a
  wrapper (`SRTFLOW_MCP_OPEN`): Launch Services never finds an app under /tmp by bundle id (measured 2026-12-11; `open -b`
  failed so in CI runs 2 and 3 while the step passed), so the wrapper opens the staged App by its path, only while
  `lsappinfo` lists it as running (never a second instance), refuses anything else, and logs what the helper asked and
  what `open` answered (a `started` line before `open`, the result after). The runner decides whether macOS grants the front (its macOS 26 kept an app named Accessibility in
  front and declined SkyCut's own request on 2026-12-11), so the step checks SkyCut's answer against Launch Services
  (`lsappinfo front`, independent of SkyCut): `focused` only with the staged App in front and the project as
  `frontmost_project_id`, else `another_app_in_front` naming the same app Launch Services names and exactly one hand-off
  that `open` carried out (exit 0, the staged App's id); get_status's `frontmost` agrees, the project has its own window
  and is the `editing_target` (`judge`). The line says whether macOS granted or declined and shows the hand-off.
  `checks/E2E/Harness.py` (local, nothing launched or opened) feeds `judge` and the parses canned answers (CI run 3's
  failed hand-off is red, and so is a hand-off that started and never wrote its result, whatever the final focus: Codex
  CXFOCUS1R2 finding 5), runs the wrapper only along paths that open nothing (an id not running: 97; another app: 98),
  and runs each layer's gate on four runners (a shell with the switch inherited, CI flags without `RUNNER_ENVIRONMENT`,
  `self-hosted`, `github-hosted`; only the last turns it on): `check-e2e.sh`'s own gate block in `/bin/bash`,
  `launch.isolated_environment`, `project_focus.focus_enabled` (Codex CXFOCUS1 finding 8, CXFOCUS1R2 finding 1).

- `scripts/check-e2e-gui.sh` hosts production views in AppKit windows and injects events into those specific windows.
  It checks a folder returned by the fixture panel and a typed path after the fixture reports failure, a version restored and undone,
  a new native preset and its inspector rows, and a web template card placed on the timeline and re-rendered in the inspector.
  It also takes the timeline down with no event loop running: a project window sent to the background, a window whose root
  is the timeline, then the project window closed with its close button. Each hosting view must be released (about 0.3 s
  after the close, from an autorelease pool), the timeline's scroll geometry unregistered, and nothing published by it
  meanwhile (`checks/E2EGUI/TimelineTeardown.swift`). The suite must print `GUI E2E: every case ran`: its main loop is the
  Swift runtime's, which exits with status 0 once the main run loop is stopped, and AppKit's nested loop in `performClick:`
  does that when a close has to save first, so the case saves the project before its close-button close.
  It locates controls from its own window pixels using AppKit and on-device Vision. The row and its icon-only button
  must be found in the same drawing. The 20 s control window covers the 15 s export destination probe and scheduling.
  Re-render uses the helper's frame-based deadline plus teardown and commit time. The system service, external volumes,
  pointer gestures and visual fit still have real-machine checks in the [GUI smoke procedure](gui-smoke-testing.md).

- Both E2E suites launch from a clean environment under `scripts/gui-smoke/e2e/launch.py`. The App, MCP helper,
  renderer, preferences, assets, socket and provider marker use the staged identity and scratch root. The launcher
  makes the real home read-only for the run and checks for leaked per-bundle state after it exits. The GUI renderer
  uses the staged helper. MCP polls each fixture job for up to 120 s, covering the 18-frame renderer's 96 s plus the
  App backstop and teardown. A timeout prints the last job or GUI operation, the App output and window information.
  Suite output streams live, so a CI job cancelled mid-suite still shows the last phase.
  One 300 s watchdog bounds each suite's execution after build, within the existing CI shard timeout (measured on
  GitHub's runners, 2026-12-12/13: the MCP suite 94–115 s, the GUI suite 24–45 s; the edit receipt's part adds about 6 s).
  `checks/E2E/Harness.py` also probes late jobs and deadline diagnostics, live output, scratch-only writes,
  candidate updates and what the code-shots scenario takes as evidence (below).

- `checks/test-app-cleanup.sh` scans test app staging scripts for an exit trap and exercises the shared cleanup on success
  and failure. See [installed copies](../build/build-and-packaging.md#installed-copies-on-the-developer-mac).
  Since 2026-12-03 (B84 fix rounds 1 to 3) also the two rules of `scripts/test-app-cleanup.sh`
  ([installed copies](../build/build-and-packaging.md#installed-copies-on-the-developer-mac)):
  - Rule 1, a run touches only its own things:
    - every `remove_test_app` names the identity its run assigned;
    - `test_app_cleanup_on_exit` gets a bundle built straight in a `"$(mktemp -d)"` root and the id from `test_app_run_id`;
    - only the library reads a bundle's plist id;
    - only the bodies of `remove_test_app_folders` and `delete_test_defaults_now` delete under a Library folder, in any
      shell, Python or Swift file of `scripts/` and `checks/`, tracked or not (`checks/test-app-cleanup/deletions.py`).
      It reads shell continuations, path-prefixed `rm` and names assigned a Library path. Its `--self-test` holds the
      reverse pair: the same deletion in a launcher and in another function of the shared script is reported;
    - only `stop_test_app` runs `pkill`, a `pgrep` with an `f` flag goes through `test_app_literal`, a Swift `pkill`
      takes `--` and `literalProcessPattern`, Python runs neither, and nothing runs `killall`;
    - every output folder or file named by input is claimed new (the renders, both benchmarks, the copy tools, the
      measurement runners and reports, the MCP client, the logged-run wrapper, the listening dump, the region-framing
      evidence);
    - the in-process smoke opens only a project in a `copy-project.sh` copy, its `open` and `projectWindow` steps too
      (`madeCopy` in `SmokeDriver.swift`), and a snapshot's name is a plain file name;
    - no smoke driver reads `SKYSTUDIO_SMOKE_DIR` itself: it goes through `smoke_session.folder()`. Every Sky Studio
      driver starts its helper with `smoke_session.mcp_env()` and names no fixed identity (`smoke_session.bundle()`);
    - the listening dump and the region-framing evidence refuse a `.` or `..` part.
  - Rule 2, two runs never share an identity: every launcher that stages an app takes a `$$` id, an id from
    `test_app_run_id`, or holds its id with `test_identity_hold`.
  - The helpers:
    - the exit hook refuses a bundle outside its root, an empty or `/` root, a `..`, a nested path and a non-test id;
    - `test_app_literal` matches odd paths as plain text;
    - `stop_test_app ""` does nothing;
    - `test_lock` takes over a lock whose process is gone, or one left half made, and never one whose process runs. It is
      not `shlock`: on macOS that never takes over a lock whose process is gone;
    - the holds live in `getconf DARWIN_USER_TEMP_DIR`. They take a free id, refuse one whose holder or app runs, take
      over from a run that is gone, and release only for their holder.

  `python3 checks/MCP/SmokeClientChecks.py` also runs `checks/MCP/SmokeLauncherCases.py`: both smoke launchers and the fixture
  maker with `rm`, `security`, `defaults`, `pkill`, `getconf`, `lsappinfo`, `swift` and `open` faked.
  - Each launcher's `stop` deletes exactly its pid files and its identity's Application Support, Caches, HTTPStorages and
    saved state, with one keychain and one preferences call. Its one stop pattern, in a folder named `clean|.|up`, matches
    its app and not the user's SkyCut.
  - A second session of an identity another session holds, or one whose app runs outside the scripts, is refused at
    start with no calls. Its `stop` deletes nothing of the identity.
  - A folder these scripts did not make is refused, and so is a second command of a session while one runs.
  - An invalid identity gets exit 2 and none of those calls from both launchers and the fixture maker: empty, `/`, `..`,
    non-ASCII, the release or the beta, no suffix.
  - The fixture maker writes only a new folder of a session that holds its identity: an existing folder, also one reached
    through `..`, stays as it was.
  - A path with a `.` or `..` part makes nothing (`test_claim_folder`, `test_session_folder`): no folder on its way, none
    inside a folder that exists.
  - Both measurement runners, copied with a `smoke-env.sh` that only logs, refused before their own start (an existing
    folder, a `--label` that is not a plain name) never run it, and make nothing.
  - `smoke_session.mcp_env()` drops inherited `SRTFLOW_MCP_SOCKET`, `_APP` and `_PROVIDERS`, and a driver stops before any
    helper starts when the session's app names no id, the release's, the beta's or another id, or the identity is the release.

- `checks/test-defaults-cleanup.sh` keeps checks' preferences out of the login home: no Swift check (in `checks/` or
  `scripts/`) opens a UserDefaults suite by name or calls `CFPreferencesSet…`; each `ScratchDefaults` is removed in its file;
  every app a `scripts/check-*.sh` or `scripts/render-*.sh` stages has a check app's bundle id (E2E's sandboxed apps excepted),
  so `remove_test_app` deletes its domain; `check-all.sh` and `check-local.sh` collect and remove those domains and
  `check-all.sh` compares the home on CI. On a fake home (the wait recorded, not taken) it removes a check app's plist after
  the wait, alone or collected, never the real apps', and the comparison reports only new SkyCut-looking names.
  Case: [checks left preference files in the home](../bugfixes/2026-11-19-check-defaults-leftovers.md).
  Since 2026-12-03 also the test apps' data folders. On the fake home, `remove_test_app <bundle> <id>` deletes the
  `Application Support/<id>`, `Caches/<id>`, `HTTPStorages/<id>` and saved state of the id its run assigned (a check app, a
  smoke app).
  - A stale bundle naming a live smoke identity keeps that identity's data.
  - An empty id (a fixture home) deletes nothing.
  - The release's, the beta's (also named in other letter case) and the shared `SrtFlow` folders stay.
  - Through `test_app_cleanup_on_exit`, the id the run passed goes with its preferences and the root; a plist naming
    another id decides nothing.
  - `test_app_run_id` gives `<base>.run<pid>` and clears only a finished run's leftovers of the same base: a live run's,
    a recent one's (written in the last 10 minutes), a non-run name's and another check's stay.
  - An inherited `SRTFLOW_TEST_DEFAULTS_LIST` that is not an entry point's `skycut-test-defaults.XXXXXX` is ignored:
    nothing is appended to it, and it is never deleted.
  - `delete_test_defaults_now` checks every domain itself: the release's and the beta's, named directly or in an entry
    point's list, stay, and a list line with two ids is one bad name, never split.
  - The id filters (`test_app_folders_ok`, `test_smoke_identity_ok`) take and refuse lists of ids.

  Only `Sources/SrtFlowCore/AppDataFolder.swift` looks up Application Support, Caches or Library, in `Sources`, `checks` and
  `scripts`; the stall log's lookup is the one exception. No path into them is built elsewhere in `Sources`, except Claude
  Desktop's own folder and the AI channel's per-id socket and marker. Only the AI channel's two ends and the keychain service
  fall back to the release's identity. Case: [test apps used the user's data](../bugfixes/2026-12-03-test-apps-used-the-users-data.md).

- Web-motion renderer: `scripts/check-web-motion.sh` builds the helper, compiles SkyCut's side with `checks/WebMotion/` and renders real pages
  (needs a logged-in session for WebKit, as on CI; about a minute; `SRTFLOW_WEB_MOTION_CHECKS=pure,clock,normal,alpha,format,scale,secure,gpu,methods,moments,parts,hostile,reach,memory,load-memory`
  runs some groups): the page clock driven directly in a WKWebView, normal pages and identical renders, alpha values and fast = public,
  which movie a page becomes (opaque HEVC with every frame whole, see-through ProRes 4444 with alpha from the first frame, also when it turns
  see-through late; 10-bit colours against exact arithmetic; an HEVC encoder that isn't there, fails or hangs),
  views given Retina, 1x or mixed backing scales (`SRTFLOW_WEB_MOTION_TEST_SCALES`) drawing the same frames and a scale
  that cannot be given refusing the render ([case](../bugfixes/2026-12-05-web-motion-mixed-display-scales.md)),
  hostile pages and a request out of bounds (refused by the helper itself, never a crash), a local listener that must see nothing, files and permissions, memory kills and the two backstops, the main-thread heartbeat.
  `checks/web-motion-wiring.sh` pins packaging / signing order and the locks in the source. Contract, test-only variables and the reverse
  verification: [web-motion renderer](../architecture/web-motion-renderer.md) sections 13–14.
  `load-memory` uses fixed 32 MiB load/ready buffers and real kernel samples, one-event PID retry and process-birth/receipt guards.
  For a focused check on the shared Mac, select `pure,normal,alpha,load-memory`; the existing `memory` group's frame hog remains
  enabled in full CI. Its budget has been 320 MB since 2026-11-20
  ([case](../bugfixes/2026-11-20-web-motion-hog-budget-at-its-edge.md)): with 600 MB a runner could stall below it. It still
  goes red if the budget is ignored, SkyCut never kills, or the WebKit processes are left uncounted (each tried).
  Code shots (2026-12-19, [code shots](../architecture/code-shots.md)) add five groups. `secure`: the calibration run's proof of
  the secure origin under the production lock (that URL first and once, a second navigation refused, a secure context, nothing
  added but the GPU, cookies and storage refused), a missing switch (`SRTFLOW_WEB_MOTION_TEST_MISSING_SWITCH`) and a broken proof
  (`…_TEST_BREAK_SECURE`) failing by name while WebGL2's measurement stands, a measurement that comes back missing
  (`…_TEST_MEASURE=surface|storage`) proving nothing, the reach and hostile pages at that origin. `gpu`: the OffscreenCanvas
  pattern on every frame, frame 0 included, also with every GPU queue's completion made 300 ms late (`…_TEST_GPU=pending`), a
  visible WebGPU canvas a page error, every frame drawn twice and two renders identical, alpha. `methods`: the tag, the choice and
  `MOTION_RENDER.method` per method, untagged pages, a method the tag doesn't name refused, injected lost device / out of memory /
  lost WebGL context (`…_TEST_GPU=lost|oom|webgl`) as capability failures with kind and why and the next method after teardown, a
  page that loses its own context a page error, a failed attempt's moments kept, WebGPU switched off
  (`…_TEST_NO_WEBGPU=1`, macOS 15 simulated) leaving WebGL2. `moments`: reading and snapping, a function of the parameters, none,
  two renders equal, malformed declarations failing `frame_entry` when asked and read as none otherwise, disagreeing instances
  failing `same_twice`, the still-picture warning. `parts`: frames 8–15 of a 24-frame shot drawn with a new page over an HEVC movie
  (the kept samples compared by the check itself, retimed, one description, seams, moments), progress while it joins, refusals (a
  seam that differs, a see-through range into HEVC, encodes tagged BT.601 (`…_TEST_COLOUR=601`), a replaced base, one moment
  name twice, four earlier pages), recovery giving the same frames, encodes and moments, and with alpha two overlapping ranges
  whose recovery reproduces every boundary and mark. `bars`: a page taller than its frame and one that scrolls its window draw what
  they draw with their bars switched off in CSS, opaque, as this Mac is set and under a helper told to always show them (red without
  the pin). `secure` takes each thing the helper's gate asks for from a proven calibration alone (the proof, WebGPU, the macOS build,
  WebKit, the Mac): each refused in the gate's words, and red with that condition gone. The two pages that try to
  reach the network say that their script ran through every attempt (their moments), red for one that stopped early; a third, whose picture
  is blocked while it loads, is rejected with that for the AI. Ten checks of `gpu` and nine of `methods` draw with WebGPU:
  without an adapter they fail, unless `SRTFLOW_WEB_MOTION_EXPECT_NO_GPU=1` says the runner has none (then the count is printed; any other
  reason, or WebGL2 not drawing, is red); CI sets it (2026-12-19). `checks/web-motion-wiring.sh` sections 4, 7, 10 and 11 pin who reads it, the
  one secure origin, the GPU rules and the queue await, pairs published and carried in order, and joins only in the helper, by
  proven passthrough.
  Reverse verification: [web-motion renderer](../architecture/web-motion-renderer.md) section 13.

- Web-motion placement: `scripts/check-motion-placement.sh` links real App objects in an isolated bundle and uses its own helper,
  defaults and temporary project. Small synthetic pages exercise checked upper-track placement, local hit alignment, the shared native/web
  library, parameter-only same-clip replacement, preserved trims/speed/effects, one-step undo/redo, canonical/version/font fingerprints,
  new pages rendering without a question in both permission modes (an older client's `confirm_token` ignored), verbatim page
  failures without timeline mutation, missing-cache recovery,
  portable font/system warnings, over-long durations / frame rates (AI calls, a reopened project) refused before any job, and
  same-fingerprint renders that keep the cached movie (reuse, a failed install, another system identity, a Save As mid-install),
  and recovery asking the drive off the main thread (`RecoveryOffMain`: a drive slow for its first answers, no question on the main
  thread, main-thread gaps under 0.5 s, the movie back without undo), and `set_motion`'s `format` (kept with the clip, its template and the
  project file until `auto`; what the answer says). `checks/MCP/motion-wiring.sh` and `approval-wiring.sh` are sourced by `check-mcp` scans-only; the former
  pins the production router, that no web-motion file asks or reads the permission mode, jobs, document guards, undo, export
  readiness and discovery. Contract: [web motion](../architecture/web-motion-renderer.md#15-stored-motion-and-the-ai-call-mcp-74-2026-11-17).
  The `cleanup` group (2026-12-13) makes small films from motions rendered once: what Clean Up deletes and keeps (a shared folder with the box off and
  on, a hidden clip, a newer format, a plain use elsewhere, a hand edit's hands-off ranges (no use), files that aren't SkyCut's, what changed
  while the question was open), the marks (reopen, rebuild, Save As, a failed delete), the refusals, the silent clean-up at close and after a
  quit, and the AI's side. The `again` group is
  Render Again, with the same films: each movie once, stop and go on, a failing page, no room, today's movie after an undo, who goes first.
  Contract: section 17 of the same document.
  Code shots (2026-12-19, [code shots](../architecture/code-shots.md)): the `cache` group pins a movie and its receipt as a
  pair (`ReceiptPairs`: binding, six distinct names, Save As carrying and first-use hashing, changed bytes, nothing published over a
  valid pair, a crash between movie and receipt, a Save As while rendering; `ReceiptPairRaces`: Codex CXSHOTS3 B1–B3, each red
  without its fix). `shots` (`ShotsParts`, `ShotsTies`, `ShotsAI`, `ShotsMethods`, `ShotsUI`), `shots-whole` (`ShotsWhole`) and
  `shots-repair` (`ShotsRepair`), 144 checks together on 2026-12-19:
  a render records its moments; part of a shot drawn over its movie keeps the rest byte for byte and records
  its recipe, earlier page and base, under a key of its own, one undo step back and forth; a call that only moves the shot keeps the
  composite, an explicit whole render drops the recipe and says so; a deleted composite drawn again from its recipe, drawn the same, without an undo step; an unreadable
  recipe left missing with the reason; the part render's refusals with their reasons, changing nothing; a text tied to a moment
  following a re-render in the same undo step, staying with Linkage off, untied by a hand move, a copy untied; set_motion `range`
  answered with what it drew and kept, a refused range's reason and next step, `ties` as one undo step and its refusals, add_clips
  `follow` tied on the moment (its refusals; a file with no hit landing its start); a shot drawn in parts on the clipboard as
  version 2; the ladder with WebGPU simulated away (the best method recorded with what it wanted and why, the method in the key, an
  injected lost WebGL context stepping down to 2D in a new run, recovery never upgrading, a recorded cause said again only for the very
  step it was recorded for: red with the cause reused for another page's methods). `ShotsWhole` (Codex CXSHOTS4, each red without its
  fix): set_motion with only its `clip_id` draws a movie from before code shots once and binds it, after which its range works;
  `unchanged` only for a movie taken as it was; a range in its V1 slot; a Save As during a range commits nothing; a cached result that
  read malformed moments as none never taken for a call that asked; refusals with a reason and a next step. Where
  WebGL2 doesn't draw, the step-down checks are red.
  Nine groups (core placement, the cache and saved versions, the official templates, the movie formats, the clean-up, Render Again and code
  shots' three) run in mandatory separate processes, each capped at 360 seconds; any failure fails the script. Why so many, and 360:
  GitHub's runners take three to six times an M1's time, and one can be half as slow again as the next. The core group, then with the
  cache's checks in it, took 148 to 222 s in three runs and was stopped at 240 s in a fourth (2026-12-18); code shots in one group took
  324 s. Split, the longest (the cache) took 166 s on a quick runner and 29 s on an M1: keep a group under 40 s on an M1. The official group also checks every default twice, independent parameter pixels, portrait output, bundled
  preview receipts, persistence/reuse and mounted labels across language changes. All groups retain job/keep-awake cleanup checks.

- Code shots' other checks (2026-12-19, [code shots](../architecture/code-shots.md) section 9; the edit receipt's and the UI's
  checks have entries of their own). `swift run --arch arm64 SrtFlowSharedChecks`: the moment, moment-time, recipe and method
  groups (names and bounds, `hit` refused, snapping, agreement between instances and attempts, the no-change warning, a composite's moments; half-open pieces through trims,
  speed and splits; overlaying a range, the caps, seam frames, encode plans with lead-ins, a recipe whose sources are out of range
  named instead of built on; the meta tag with comments, scripts and styles skipped). `swift run --arch arm64 SrtFlowCoreChecks`
  (`MomentTieChecks`): `MomentTies`' anchors, upkeep, follow plan, before 0:00 and voice over voice, and a tied line split at, before
  and after its anchor. `scripts/check-project-file.sh` groups 56–57 (`MotionParts.swift`): the v43 gate for a recipe, earlier
  pages, moments, a method and a tie on each of the five kinds, none for a shot drawn whole or nothing tied, keys only when
  present, round trips, an older file (drawn whole, moments unknown) and a newer one refused, a damaged recipe kept as one that
  can't be joined, a damaged tie read as none, both halves of a split keeping the recipe. `scripts/check-voiceover-sync.sh`
  (`momentsFollow`): a code shot the mapping moves takes its tied whoosh along in the same commit, `linkage.followed` lists it and
  the note says so (red with rule 14 off or the old wording). `scripts/check-mcp.sh`: set_motion's documented fields with `range`
  and `ties` (`GuidePilotChecks`), the new result names and reason codes known to the guide's checks (`CatalogNames.swift`), the
  catalog within 100,000 (99,908 on 2026-12-19) and each schema within 4,500 bytes, edit_clip and generate_media aside
  (set_motion 2,348, add_clips 2,538). Reverse verification of the AI's parameters: without `range` passed on, follow's tie or the
  code-shot exclusion, 4 checks red; of rule 14: [linkage](../architecture/timeline-linkage.md) section 五; of the helper's groups:
  [web-motion renderer](../architecture/web-motion-renderer.md) section 13.

- Code shots in the edit receipt and in what the person sees (2026-12-19; contracts: [the edit receipt](../architecture/edit-receipt.md)
  22, [code shots](../architecture/code-shots.md) sections 6–7). `SrtFlowSharedChecks` `ReceiptMomentChecks` (with the code shots'
  receipts in `RowChecks`' rule that a row's group is where the counts count it; 797 checks in all on 2026-12-19): moments moved,
  new, gone and trimmed out, a split that changes nothing, a shot drawn again never unchanged, a simpler drawing, a part render
  narrowed only on the clip's own movie, tied items followed and explained, off their moment with each why and never twice, near
  moments with a V1 cut, a merged line and a tie's followers, no section without code shots, the summary and counts, 200 shots ×
  24 moments, 500 ties and 2,000 items in well under 0.5 s; eleven rules taken out, each red. `ReceiptMomentProofChecks` (Codex
  CXSHOTS5): each claim against the state that proves it — ties made, removed, changed, and handed on by a split or its undo; a split
  undone, a shot pasted elsewhere, two copies of a page; a new clip that plays another movie of the page, a run half drawn again; a
  still item tied again, a line made this round; a picture put on V1, a muted sound; half a frame on each side; a V1 cut whose clip was
  split; the page's hit. `ReceiptMomentLineageChecks` (the fresh review): a tie made on a piece the round split off; tied material cut
  and pasted, put back whole or untied on a split's other piece, never gone; a handed-on tie's history in followed and off_moment, a
  split's left piece tied again; copies of one effect put in again, pasted with their shot or without it, deleted beside another copy's
  split, and each thing that says which copy is which on its own; a moment kept at its time on the film; a part render beside a dissolve
  and past the clip's own edges; a copy put in another's place. `ReceiptMomentRoundsChecks`: 480 seeded random rounds (splits put
  back, trims, cuts moved, cuts and pastes, deletes, ticks put in again, ties, re-renders with Linkage on and off; of every four
  films one a list whose items are closer together than their effect is long, drawn again in another order, and one with untied
  effects of another file added, dragged and deleted among tied ones that stay or shift together; one shot, sounds only) on a film
  whose truth is known: a narration's ties, `followed` and `near_moment` exactly as they were, an effect's copies never with more
  ties lost than were (nor one whose very tie came back) and none standing for two, everything claimed true of the state it names;
  since CXSHOTS8 also every moment moved from where to where, what followed by how much, what is off its moment and by how much, a
  clip that followed in no move and in no change but to the track it landed on, nothing else said of the tracks when only the page
  changed, and no change on a track said to have none; a file nothing is tied to never reads worse than without the ties (what
  meets another clip lands as the App lands it; 96,000 more in a release build on 2026-12-19). It leaves out: why something is
  off, the spots' and rows' words, lines and translations, pictures, more than one shot. `ReceiptMomentRunChecks` (Codex
  CXSHOTS8): the section beside the rest of the receipt — followers that cross, two alike or two different, put in again too,
  beside one that stays, one really moved, one deleted, one louder, two that speak, four that land on each other's tracks, one
  back where it was on another track, and one that stays, or moves with its moment, while untied twins come, go and move around
  it; a moment taken out of half a shot, before the cut or with it; the tied counted apart from the lines that went along. Every
  finding's check red on the code before it, each of 81 rules red when taken out.
  `GoldenReceiptChecks`: three receipts without code shots, byte for byte as block 1's module printed them, and a fourth that
  differs only in whose change a file swapped beside a dissolve is. `scripts/check-edit-receipt.sh` (311 checks) `ShotChecks`:
  the adapter's snapshot from real records, a re-render settled by `TimelineSettlement` with Linkage on and off (through the
  analysis with the frozen switch), drawn again on another system (a recovered composite too), a part render's kept frames
  proven by both movies' real receipts (read only; a recovery, an unproven join, a movie replaced on either side, a clip from
  before code shots: the whole shot), add_clips follow
  near 0:00 on a named audio track, merged tied lines; `ShotTieChecks`: ties set as set_motion sets them, on a muted clip too, the
  page's hit, the timeline's own splits and their undo, a tied picture on V1, an upscaled one, what moves with a tied line or
  narration; the field tables of the motion record, its recipe, provenance, method and moments, and of a tie; six rules taken out, then
  fourteen more (18 checks), each red; `ShotCostChecks`: what code shots cost a round, as counted work and sizes, never as time (each page
  named once for each timeline a receipt looks at, under the name it always had; looks through the clips and lists of them made by a change
  with and without ties; the size of a clip), each red with its cause put back (seven ways). `scripts/check-motion-placement.sh`
  `shots` (`ShotsUI`): a block's ticks and seams and a tied item's head from its own
  records through a trim and a speed change, the inspector's moments, earlier spans and recorded cause, a failed render said as a
  kind; the ladder recording its cause's kind (six rules taken out, each red). `scripts/check-localization-coverage.sh`: no key or
  value of any string table names WebGPU or WebGL (`RenderingNames.swift`; red with either put in). `scripts/check-e2e.sh`
  (`code_shots.py`): the scenario in [code shots](../architecture/code-shots.md) section 9, through the real MCP helper. Every render
  must pass the six checks by name (`motion_evidence.py`, the reference cut's motion too), and one undo must bring back the moment, the
  movie drawn in parts with its recipe (read from the project file), the effect and its tie. `checks/E2E/CodeShotsScenario.py` (run by
  `Harness.py` before the suite, nothing launched) plays the scenario against a scripted film: with evidence absent, short, doubled,
  unnamed or unpassed, or an undo that leaves any of those behind, it must fail (nine of these passed before Codex CXSHOTS5 B9).
  `scripts/render-code-shots.sh <folder>` draws the pictures from stored records (graphical session; **not in `check-all.sh`**).

- 官网样式表的先后（构建按共用关系分块，覆盖规则不许排在基础规则前面）：`website/tests/css-cascade.test.mjs`（源码级）和 `npm run check:seo`（按每个构建出来的页面实际加载的样式块核对），都在 CI 的网站那一步里。

- 官网的小字（手机上不小于 12 px、演示区对比度、标题层级、首屏不随字体挪动、演示打字时对话窗不变高）：`website/tests/legibility.test.mjs` 在 CI 的网站那一步里；浏览器里量的那一半 `npx -y -p playwright@1.65.0 node scripts/check-legibility-browsers.mjs` 是手动的（无头、只在 Mac 上，**不在 `check-all.sh` 里**），见 [SkyCut 官网](../architecture/skycut-website.md)「小字读得清」。

- 官网首屏的静图与浏览器检查（在 `website/`）：改了场景外观后 `npm run build:hero-still` 重烤（无头 Chromium + Pillow），`tests/hero-scene.test.mjs` 的指纹钉着「改了没重烤」；浏览器级的手动检查 `npx -y -p playwright@1.65.0 node scripts/check-hero-browsers.mjs`（三个内核 36 格（含首屏几栏的版面哨兵）+ 版面框 + 18 项回退行为，全程无头、只在 Mac 上、Playwright 不是依赖，**不在 `check-all.sh` 里**），见 [SkyCut 官网](../architecture/skycut-website.md)「首屏的质感与渐进增强」。

- 导出阶段计时与快速审阅：`scripts/check-export-profile.sh`（真实任务/排队/取消、PNG 仅解码一次，以及真实短进程退出/双管道/错误/取消的回归），合同见 [导出设置](../architecture/export-settings.md)与[子进程退出](../architecture/blocking-media-reads.md)，实测见 [2026-11-02 导出耗时与快速审阅](../reports/2026-11-02-export-profile-review.md)。
  `RememberedSettingsChecks` (2026-12-13): the run starts with the settings 0.18.84 left behind; a film is exported with x264 `medium` (read in the delivered
  file: x264 writes its options into it), a `slow` remembered under the old default moves once, every other choice stays, Compress and Burn In keep `slow`.
  AI editing on every plan and the account check (2026-12-11, `PlanChecks` with `PlanLaunchChecks`, `PlanHeldChecks`, `PlanExportChecks`, `PlanExportLineChecks`, `PlanExportQueueChecks`, `PlanStateChecks` and the fakes in `PlanSkyStudio.swift`, first in the binary; rewritten for PR #603 review round 3, when the account waits were deleted): the fakes go in first (a `URLProtocol` on a loopback address that counts every request, with `/models` and `/quote` answering so a quote let through really succeeds; a keychain read with no key or the fake key). Every tool goes through `AIToolRouter.handle` with a helper that stopped waiting and reaches `execute` under no key, Pro, a trial, the free plan and the Mac limit; with an answer that ran out the cloud calls answer `account_checking` (each asks `/me` again in the background), with a refused key the real reason (nothing asks again within the backoff); without a key upscale_clip, change_voice and generate_media answer their own missing-key error at the check (in visible mode: no round, the editor's first show unclaimed) and nothing reaches the network. At the launch (its keychain read held) and at Allow (`/me` held), set_text, skycut_guide, get_status (`skycut_plan.checking`, `retry_after` 2) and get_settings (the plan checking, `api_key_configured` null, the other sections answered) answer at once, and twelve cloud calls (a Sky Studio voiceover, upscale_clip and change_voice on the main window's project in visible mode, generate_media quote_only, list_voices, list / get / manage_characters, manage_voices, craft_cards, save_recipe, set_settings ai_access_mode changing the mode) answer `account_checking` within 2 s with zero requests, no claim, no round and no window, while set_settings re-sending the current mode (alone, with another theme, with a lower daily limit) goes through and writes them; a video export answers it before its claim, a sound-only export is delivered as sound, a voice download reaches `execute`; the launch finding no key sends nothing, `/me` included; once Pro has answered, list_voices and get_character answer and the same generate_media quote reaches `/models` and `/quote` (8 credits, nothing to `/jobs`). Exports, for export_video and quick_review: waiting in a router's line held for the project, a video turned sound-only while the account is checked is delivered as sound, sound-only turned to video answers `account_checking` before the claim with no file, free → Pro and Pro → free give the logo of the licence when it starts; queued behind another export, free → Pro and Pro → free say the watermark is decided when it starts and the file follows the licence then, the project turned sound-only keeps the video snapshot (the free logo), turned to video with the account checked at the start keeps the sound snapshot; the account checked when the encode starts fails the job (`failed`, `account_checking`, `retry_after` 2), writes no file, keeps the user's same-name file byte for byte and frees the reserved "… 2" name for the next export; with the encode queue free (the destination's look held) the call itself answers `account_checking`; a Pro answer running out while the encode starts (an observer of the exporter's `owner` holds it past `valid_until`) leaves the job on the one licence result it took at its start: no logo, no note. The logo is read in the delivered files' pixels (red and green above 100 on the blue source at 1.8 s). A job keeps the note it started with when Pro lands before its delivery (held by `ExportDelivery.beforeMoveForChecks`). States: a refused key answers its reason for a cloud call and a video export with no request, while a sound-only export goes on; Sky Studio unreachable with a Pro answer in force keeps Pro; an answer that ran out answers `account_checking` at once and asks `/me` once; an answer already run out when it arrives, three calls in a row: one ask, then the failure's reason twice with no new request (the backoff), never `account_checking` again; get_job with a Character receipt answers `account_checking` while the account is checked and restores nothing (another job id answers as before), then restores without a POST (receipts in the run's folder: `SkyStudioCharacterJobs.directoryForChecks`); a Stop and a replaced main-window project refuse with main's sentences, nothing asked or changed, a paid voiceover included. The account writes nothing under the login home: its defaults are a `ScratchDefaults` suite, its providers marker is in the run's folder (`SkyStudioAccount.sharedDefaults` / `sharedProviderMarker`) and the shared URL cache is memory-only in the run's folder, all set first in `main`; no `Caches/<run id>` appears. No keychain, no network. Reverse checks (round 5, each restored and green after): the router's check removed: 16 red (the no-key pass and both paid tools, which met the missing main window after 10 s with a round started and the first show claimed; the launch and Allow cloud calls ran, sending `GET /models`, `POST /quote`, `GET /voices` and `GET /characters/…` while the account was being checked and claiming the main window's project; the Allow video export started; the refused key, the answer that ran out and the expired / refused passes); the in-flight states ignored in `aiReadiness`: 19 red (the launch's get_status / get_settings said the plan and the key, its cloud calls ran and its keychain read went `.slow`; every export case that holds the account went on, wrote files and moved the names on; get_job restored while checking); export_video's snapshot check removed: both presets' sound → video case, the Allow video export and the refused key's export each started a job before refusing; the Stop rule removed: the Stop check's edit landed and a round started; get_job's receipt check removed: the receipt was restored while checking; the plan JSON ignoring the state: get_status / get_settings at the launch and at Allow said the plan; no background ask for an answer that ran out: no `/me`, never ready again, the expired pass asked nothing; the encode-start check removed: both presets wrote `… 2.mp4` while the account was being checked and the next export got `… 3.mp4`, and the free-queue call went on; the name not freed on that path: exactly the three "its name was freed" checks red. Thirteen guard mutations of `ai-for-everyone.sh` / `sky-studio-wiring.sh` (the account named or awaited in the router, the check after routing or removed, the snapshot claiming, `prepareForAI` back, `AIAccountStep` async, list_voices out of the class, download_voices checked, the encode-start check after the exporter, get_job checking before the receipt, an unstarted account checked, `stopQuietSeconds` a `var`, get_status not from `planJSONForAI`): each red. Round 4 of review (each restored and green after): the exporter asking the licence again instead of the job's one result: both presets' run-out case delivered the logo with a watermark note; an answer already run out stored as an answer: `account_checking` again instead of the failure; set_settings checked for any mode: the current mode sent again answered `account_checking`; seven guard mutations (the exporter ignoring the job's licence, the licence not handed in, the note or the job's second look from the account, the licence moment reading the clock twice, the expired answer stored, set_settings checked for any mode): each red.
  Since 2026-11-18 also the export folder window and destination (`FolderChooserChecks`, renamed `FileChooserChecks` on 2026-11-19, `DestinationChecks`): a fake folder window (answers, cancelled, empty at once, never appears, vanishes, stays stuck + Close It, the force-quit record), a fake drive that never answers or is read-only, the per-drive cap, real folders and typed paths, and one real export whose delivery is held 1.2 s off the main thread; the rules are in [导出设置](../architecture/export-settings.md) §8.
  Since 2026-11-19 also every other macOS open / save window (`FileWindowsChecks`, [system file windows](../architecture/system-file-windows.md)): the shared windows with fake panels and a recording helper (an answer arrives, a cancel is not a failure, a window that never comes offers the fallback with the main thread free; since 2026-11-27 nothing next to a window the person takes long over (a pick cancelled after 1.2 s, a window up 1.5 s), and Close It next to the open window only when a second request comes while it is on screen, which cancels it and offers the fallback; one window in the whole app across the shared windows and the export panel's own chooser, with two fake panels both ways (review CXC2); Try Again, one window at a time, the force-quit record) and `TypedPath` for typed and dropped answers. `checks/file-io-off-main-wiring.sh` keeps the strip on that path: `.showStrip(` once, from `offerToCloseOpenWindow`; `start` and the export row's two buttons ask for it while any window is open; `choose` builds nothing then; no sleep or timer in `SystemFileWindows`.
  What a save's answer may replace (`SaveAnswerChecks`, since 2026-11-19): a file that is there when macOS's own window answers, never a free name (a file saved there after the answer keeps its bytes) and nothing when the drive doesn't answer the look; the helper's answers never ([system file windows](../architecture/system-file-windows.md) rule 9).
  Since 2026-11-19 also the AI's export folders (`AIExportFolderChecks`): `export_video` / `export_subtitles` make a missing folder, number taken names, and refuse a fake stuck or read-only drive or a `chmod 555` folder with the export panel's sentence before any job, at the deadline, with the main thread free.
  Since 2026-11-19 also one name per export (`ExportTargetChecks`): two projects' `export_video` / `export_subtitles` into one folder, held at a barrier inside the listing, get two names and each file reads back as its own; a stale listing never lets either tool replace a file (the export moves on and says so) ([export settings](../architecture/export-settings.md) §5 item 6; `ExclusivePlacement` itself is in `SrtFlowCoreChecks`).
  Since 2026-11-19 also the export panel's write target (`PanelTargetChecks`): a folder taken while Export is pressed, with its check and the old folder's back in the reverse order, ends in the question about the new folder's file, which stays until Replace; Replace writes exactly it; an export nobody was asked about never replaces a file that appears during it ([export settings](../architecture/export-settings.md) §5 item 7).
  Its subtitle files (`SubtitlePanelChecks`, since 2026-11-19), through the button's work (`SubtitleFilesWrite`: `request`, then the question's `replace`): Replace replaces only the files the question named; a VTT made while the question about the SRT is open, or a file a stale listing missed, keeps its bytes and is said ([export settings](../architecture/export-settings.md) §5 item 7).
  Since 2026-11-19 also Compress / Burn In (`EncodeQueueChecks`, real encodes): two inputs with one file name get two names and read back as their own, a new output folder names them apart, a file that appears at a planned name is kept and the encode moves on (also through `compress_videos` and its `get_job`), and a failed, cancelled or quit job leaves the file at its name alone and nothing of its own; the rules are in [导出设置](../architecture/export-settings.md) §5 item 8.
  Their names and folders off the main thread (`EncodeOffMainChecks`, since the same day): a taken name is passed once the folder's names are back (adding, another output folder), a fake drive that never answers leaves adding immediate and the main thread free, `compress_videos` names past a taken file before answering and refuses a stuck or read-only folder with the panel's sentence, nothing queued and no job ([case](../bugfixes/2026-11-19-drive-checks-on-main-thread.md)).
  The files the AI encode tools are given (`EncodeInputsOffMainChecks`, since the same day; a recording fake drive): `compress_videos` and `burn_subtitles` look at them through the probe, `burn_subtitles` reads a slow subtitle file and `convert_subtitles` reads a slow one and writes the new one there, never on the main thread (longest main-thread gap under 0.5 s), and a file on a drive that never answers, or a read that never comes back, is refused at the deadline ([case](../bugfixes/2026-11-19-ai-encode-inputs-on-main-thread.md)).
  Unsaved Burn In subtitle edits (`SubtitleEditsChecks`, since 2026-11-28): the page's own calls (`BurnInSubtitleEdits`) on a real queue and real files, with the production alert's buttons pressed by title. A row's ✕, Clear Finished and another subtitle file (or the same one again) ask Save / Don't Save / Cancel; Cancel keeps, Don't Save lets go, Save writes first, a failed Save asks again with the reason; nothing is asked without edits; an edit typed while a Save is written is asked about again; a finished row edited after its Don't Save stays; a later choice for the same video wins; no question inside a Swift task; the open standalone file opened again keeps its edits; review CXM1: a Save still being written past its deadline is asked Keep Waiting / Cancel only (never Don't Save), nothing is read over the edits and the landing marks the row by the drive, a file being written is read into a video only after its write landed, a time still being typed is asked about at ✕; review CXM2: two Saves with the text put back stay unsaved and ✕ asks, an unedited subtitle still being written makes ✕ ask, a time typed while ✕'s Save is written is asked about, a failure after Cancel is shown next time and cleared by a later Save from the panel ([export settings](../architecture/export-settings.md) §9, [case](../bugfixes/2026-11-28-burn-in-subtitle-edits-dropped-unasked.md)). The editor's Export As (`SubtitleExportChecks`, the same day): through the panel's `exportAs` / `save` with a save window answered late and the real "Replace?" and "Could Not Save" buttons pressed by title, Replace or a late window writes only the subtitle pressed for, unedited; another subtitle in its place, an edit or its video gone writes nothing and says so in an app-level alert; the preview moving to another row still exports the standalone file; another format onto its own file leaves it unsaved; no alert, Replace included, inside a Swift task ([system file windows](../architecture/system-file-windows.md) rules 9 and 10, [case](../bugfixes/2026-11-28-subtitle-replace-writes-another-subtitle.md)). `checks/file-io-off-main-wiring.sh` pins the page's ✕, Clear Finished and attach, Quit's settle and take-over, the alerts' run-loop timer, Keep Waiting while writing, the time-cell draft and the panel's two buttons.
  ffmpeg never outlives SkyCut (`QuitStopChecks`, `OrphanSelectionChecks`, `OrphanSweepChecks`, since 2026-12-05; [blocking media reads](../architecture/blocking-media-reads.md) "ffmpeg never outlives SkyCut", [case](../bugfixes/2026-12-05-ffmpeg-outlives-skycut.md)): the quit stop on processes the check starts (SIGTERM, SIGKILL for one that ignores it, an `FFmpegProcess` run ending cancelled, nothing admitted once quitting), the held files that go (a private file, a `SrtFlow-…` temporary folder, a claim still the job's) and the decoys that stay (a sibling, a folder outside the temporary directory, a link, a folder held as a file, a replaced claim, a released hold), a real export stopped mid-encode with its workspace gone and nothing in the export folder, and `EncodeQueueChecks`' Compress quit through the same stop; the launch sweep's choice on made-up records, and real orphans the check makes with a stand-in ffmpeg (`FakeFFmpeg.c`, compiled into the check app's own Helpers and copied into made-up bundles): as a test identity only its own bundle's (TERM, KILL), with the release's scope another SkyCut bundle's too, never another app's, a loose ffmpeg or a live child, and a reused pid gets no signal. Nothing on the Mac but the check's own processes is listed or signalled. `checks/file-io-off-main-wiring.sh` pins the quit and launch hooks, every ffmpeg job's admission and held files, the known list of files that start a process, the one listing of every process (the launch sweep) and the one signal site after the read; `checks/app-update-wiring.sh` keeps the install after the ffmpeg stop.

- 公开制作状态：`scripts/check-film-production.sh` / `checks/film-production-wiring.sh`（真实模型的图 / CAS、绑定与审查失效、实际转场 / 画布 / 混音、原生帧角色、目录换 Key；完整工具 / undo / 后台媒体另经 MCP 验收），合同见[官方原创短片](../architecture/official-film.md)。

- 听声音的引擎第 2、3 步的纯计算（ESTOI、拿掉谁涨多少、20–150 Hz 另报、原声的九个特征和描述词）：`scripts/check-listening.sh`（只编 `Sources/SrtFlow/Listening/` 和 `checks/Listening/`，不要 ffmpeg、不要 App）。论文该有的性质（同一信号 = 1、整体增益不变、加噪随信噪比单调、134 Hz 以下看不见）、地基（任意长度的 DFT 对定义式、整段 FFT 截断的重采样）、六种合成的原声各自的描述词；和研究时的 numpy 版逐数对账（同一份合成输入，容差 1e-9，实测最大 2.6e-11）：输入用 `--dump <目录>` 写出来，对照值在 `checks/Listening/PythonReference.swift`，改了信号要重算。合同、对账的办法和反向验证见 [听声音的引擎](../architecture/listening-engine.md)第六、八节。 Since 2026-11-17 also the voice check's verdict table (`VoiceClarity`) and line split (`VoiceLines`); the real `listen voice=…` path is `scripts/check-mix-layers.sh` group 3 (synthetic voice, noise and music: lines, verdicts, main masker and its kind, V tracks refused, `auto`, two voices); group 3b covers the grey hint boundaries, excluded main maskers, separate counts and detached camera provenance. `listen describe=true` (a clip's own sound in words): group 4 of the same script checks the report (windows, traits, labels kept, words, timeline seconds); the real classifier runs in `scripts/check-sound-labels.sh` (one window per 3 s, every label's own score; its own script with a fixed binary path because CoreML compiles the model per new binary). MCP sample checks also audit one bounded retained-sample read, stereo averaging and actual sound edges; wiring guards require installed-only speech reservation and cancellation after words.

- 引擎启动探测：`scripts/check-engine-probe.sh`（合成短命令的超时、双输出上限、退出码、文件描述符、退出回收窗口、候选去重和单次定位；不读取媒体或调用云端），合同见[阻塞的媒体读取](../architecture/blocking-media-reads.md)「引擎启动探测」。

- Voice selection budget: `scripts/check-mix-layers.sh` → `Voice.swift` tests 11/12/13 voice tracks with zero/one/many
  other tracks through auto and explicit selection, complete audible-track partitioning and valid voice-clip layer references.
  Rule: [the listening engine](../architecture/listening-engine.md).
- 成片 MCP 疑点检查：`scripts/check-video-inspection.sh`（独立合成工程、真实混音/画面/字幕与试听，不编辑工程）；合同见 [成片疑点检查](../architecture/finished-video-inspection.md)，实测见 [2026-11-02 成片检查](../reports/2026-11-02-video-inspection.md)。
  同一个脚本还现做两条合成片，查「切在说话上」只拿人声判（`SpeechRuleChecks`）、夹帧提醒和成片逐帧扫（`FrameSignalChecks` 纯值、`StrayFrameChecks` 真文件真工具：
  add_clips / edit_clip 的 `source_cuts`、四种逐帧疑点、`source_cut`、成片比工程旧的 `attention`），每次打印 `MEASURED` 两行（合成片上刀和别的帧的差距）；
  门槛和反向验证见 [夹帧提醒与成片逐帧扫](../architecture/stray-frames.md)。
  Second-tier sound checks (2026-11-18): `SoundTierRuleChecks` tests the rules on controlled numbers (every cover of a cut jump,
  the place above 200 Hz, music accents, picture cuts, linger counting and belonging, the swell, listen's verdicts as entries,
  `sounds` and roles, the stem split) and `SoundTierChecks` the real job on synthetic sound (jump, linger, masked line, swell,
  marks, the fixed timeline); `SRTFLOW_INSPECTION_CASE=sound` runs only them. The two-voices hand-over case is in
  `scripts/check-mix-layers.sh` group 3. Rules and reverse controls: [finished-video inspection](../architecture/finished-video-inspection.md).
  `DeliveryEdgeChecks` (2026-11-19, review CXR2) adds one short real job for a one-frame head and tail at 60 fps, and checks
  picture cuts under a transparent or fading upper clip and the linger cap inside a range through the production preparation;
  `SRTFLOW_INSPECTION_CASE=edges` runs only these.
  MCP-40's remaining rows and saved sound roles (2026-11-19): `MusicRowRuleChecks` (music dropping out, late, no score, the no-music
  hint, hard music edges, abrupt sounds, the 0.1 s cells, `sounds` over a saved role over provenance, each on both sides of its line)
  and `MusicRowChecks` (the real `AIDeliverySound.prepare` on synthetic sound with saved roles); `SoundTierChecks`' jobs also report
  late music and a bed stopping hard. `SRTFLOW_INSPECTION_CASE=music` runs the first two; saved roles in the project file are
  `scripts/check-project-file.sh` group 52 (v39, the key only when saved, an unknown value read as nothing saved, split, separated sound,
  a role-only change taking the audio-mix path). `edit_clip sound_role`: `scripts/check-mcp.sh` → `SoundRoleToolChecks` (reading,
  save / auto, summary, refusals, the vocabulary = `ClipSoundRole` + auto); `MusicRowChecks` saves its roles through the real edit_clip.
  No music where the film's style expects it (2026-11-20): `StyleMusicChecks` (which recorded styles expect music, the suspect
  `audio_music_missing`, the App's answer from its presets, one real job: the suspect, then marked intentional through the tool) runs
  in the full run and with `SRTFLOW_INSPECTION_CASE=music`; the presets' `music:` header is `scripts/check-mcp.sh` → `RecipeChecks`,
  the manifest's `expects_music` `scripts/check-sky-studio.sh` → `StyleContentChecks`.

- A project's own file written off the main thread (2026-11-19): `scripts/check-project-saves.sh` (real App objects in an isolated bundle, temporary projects, shard 1; a fake drive that holds each write until the check lets it go, never longer than 3 s, or fails): the autosave with the main thread free, flush / ⌘S answering "not responding" at the deadline and landing later, an edit during a write keeping the project dirty, saves coalesced while one is held, a failing drive refused, a moved project file followed, switching away / Save As / the AI's save_project with a stuck drive, `closesAtOnce`, and Quit (a quiet wait, one question when asked twice, Don't Quit / Quit Anyway / a write ending while asking). `checks/file-io-off-main-wiring.sh` pins that production code never calls the blocking saves. Rules and reverse verification: [project file](../architecture/video-edit-project-file.md) §5, [case](../bugfixes/2026-11-19-project-save-blocks-on-slow-drive.md).
- What an empty project is (2026-11-27): `scripts/check-project-file.sh` group 54 (`EmptyProject.swift`: each kind of content alone — ruler markers with or without a note, review reasons and a pinned Sky Studio style version included — is not empty; each setting alone, and a preset's style record, is; files holding only ruler markers or only review reasons read back not empty) and `scripts/check-project-saves.sh` (`UntitledContentChecks`: an untitled project with only a ruler marker and its note does not close at once and is asked about on closing, New Project and Quit; Cancel and a save that fails keep it, Discard lets it go; one left with only a review reason or a pinned version is asked about by New Project). Rule: [project file](../architecture/video-edit-project-file.md) §5 "What an empty project is".
- Unsaved Burn In subtitles at Quit (2026-11-28): `scripts/check-project-saves.sh` (`SubtitleQuitChecks`: a video's subtitle and the standalone file with unsaved edits keep Quit from quitting at once; Cancel stays and tells Restart and Update; Don't Save goes on with nothing written; a Save whose drive does not answer within Quit's grace asks Keep Waiting / Cancel only, and its late landing still marks it saved; Save writes first; a page ✕ whose Save is still being written when Quit comes gets one question and one Cancel, and the page's action stands down; a time still being typed is written first by `quitsAtOnce` and by `prepareAll` alone; the questions come from a run-loop turn). Rule: [export settings](../architecture/export-settings.md) §9, [case](../bugfixes/2026-11-28-burn-in-subtitle-edits-dropped-unasked.md).
- Saved project versions around AI rounds (2026-11-17): `scripts/check-project-versions.sh` (real App objects in an isolated bundle, temporary projects / media / versions root, shard 1) and `checks/project-versions-wiring.sh` (scan); what each verifies and the reverse verification are in [saved project versions](../architecture/project-versions.md) section 9. `scripts/render-project-versions.sh <folder>` draws the Versions sheet, the AI banner's version line and the round's receipt (six states, a contact sheet per language and theme) off screen (graphical session; **not in `check-all.sh`**; without Screen Recording permission set `SRTFLOW_RENDER_DRAW_FALLBACK=1`).

- 构建与打包的 Rosetta / arm64 要求、常用命令、打包和验收（含 DMG Retina 背景 / Finder 布局）、公开下载发布（含 0.18.59–0.18.66 的签名包与下载回读记录）：
  [docs/build/build-and-packaging.md](../build/build-and-packaging.md)。
- 音频库素材的制备与上传（音乐：选曲 → 规格化 → manifest → R2；音效：手写目录 → 峰值归一 + 落点 → manifest → R2）：
  [docs/build/audio-library-pipeline.md](../build/audio-library-pipeline.md)。
  脚本在 `scripts/audio-library/`，**不在 `check-all.sh` 里**（它制备素材，不是检查）。
- 本机配音模型（Kokoro）的整理与上传（钉版本的来源 → 整理 + 清单 → R2，密钥放仓库外）：
  [docs/build/voice-model-pipeline.md](../build/voice-model-pipeline.md)。脚本在 `scripts/voice-models/`，R2 签名只有 `scripts/r2.py` 一份，
  **不在 `check-all.sh` 里**。
- 全部自动检查：`scripts/check-all.sh`。CI 在每个 PR 上运行同一入口：
  `.github/workflows/checks.yml`，按 `--shard N --of 5` 分到 5 台免费的 macOS runner 上并行跑，
  由一个叫 `check-all` 的汇总 job 给结论（分组、组数校验、汇总 job 为什么不能被跳过，见
  [构建与打包「CI」一节](../build/build-and-packaging.md)）。A new check goes in a `shard`: one that links the full App
  in shards 1–3 (they build it; shard 1 is the light graphical shard), any other in the emptiest of shards 2–5. Docs
  never name a check's shard (only check-all.sh says).
- 核心库：`swift run --arch arm64 SrtFlowCoreChecks`（含字幕折行的文字规矩 `SubtitleRowBreakChecks`：中日文的词在哪、能在哪儿断、断在哪好；含逐词高亮：词对到去完标点的字上、此刻亮哪个、跟着编辑走、按词切段、ASS 标签，`SubtitleWordChecks`）。
  Since 2026-12-03 also where each app keeps its data (`AppDataFolderChecks`, [product name](../architecture/product-name.md) §3 item 7). It is pure, against a made-up home. The release's and the beta's paths are written out and equal what each store built before, also when macOS gives no Caches or no Application Support folder: the temporary directory, the home's Library, no folder or stopping, as at 99fd007e. A test app then uses its scratch folder. Smoke, measurement, E2E, check, render, dev and probe ids get their own folders. Odd, case-variant and missing ids get the scratch folder. None of them reaches the user's shared folders or the release's own; this check process itself (no bundle id) resolves into its temporary directory.
  Since 2026-11-19 also how a new file takes its name (`ExclusivePlacementChecks`, [export settings](../architecture/export-settings.md) §5 item 9): real folders with each install step forced in turn (exclusive rename, hard link, `O_EXCL` copy) and a real exFAT disk image the check makes and attaches (it fails, not skips, when `hdiutil` can't): a name taken before or while the file is written keeps its bytes, an empty file at the name survives a failed write, a set takes back what it took and moves on whole, a series counts on from its number, nothing private is left. The subtitle export planner's checks moved to `SubtitleExportPlannerChecks.swift`.
- 生成的字幕长什么样（去标点、断句、一行多长、显示时间、几段素材同时有字只留一条，用例是用户工程里真实转写出来的句子）：
  `SrtFlowCoreChecks` 的 `SubtitlePunctuationChecks` / `SubtitleSegmentationChecks` / `SubtitleSourceOverlapChecks`；
  藏起来的段不转写、「只用选中的片段」在 `scripts/check-project-file.sh`（`HiddenItems.swift`、`SubtitleSources.swift`）+ 接线扫描 `checks/project-file-wiring.sh`；
  几行（默认单行、两行的折行点）在 `SubtitleSegmentationChecks` 的 `checkTwoLineBreaks`，行数跟着工程走在 `scripts/check-project-file.sh` 第 46 组
  （`SubtitleMaxLines.swift`）、AI 的 `max_lines` 在 `scripts/check-mcp.sh` 的 `SubtitleLinesChecks`、接线同样在 `checks/project-file-wiring.sh`。
- 工程存盘与素材重链接、选择模型（点选互斥 / 框选混选）、轨道块标记：
  `scripts/check-project-file.sh`；这批合同**有没有被生产代码调用**的接线扫描（隐藏清单、调色 / 盖一块 / 形状 / 文字读 `rendered*`、
  字幕生成的可听快照等）单独成 `checks/project-file-wiring.sh`：秒级、不编译、进 check-all，**搬代码 / 改名之后先在本地跑它**
  （原来接在上一个脚本末尾的编译后面，本地跑不到，[PR #84 首跑 CI](../bugfixes/2026-09-29-pr84-first-ci-run-wiring-guard-in-moved-code.md) 才红）。
- 播放头与悬停 peek 状态机，以及播放头的慢读法 `PacedPlayhead`（只跟「放置」、播放中不跟、停下追上一次、
  不认悬停），还有「回到开头」（Return / Home）只由 `goToStart` 请时间线滚回最左、普通 seek 不许，
  以及卸片之后晚到的时间回调不许把播放头写回旧位置（真播放器、ffmpeg 现做的带声音素材），还有播到头由声音主时钟自己收尾（播放头正好钉在总长上、不再往后走）、在尽头不 seek 直接 `play()` 不开播、旧的「播到头」通知晚到时已经回退重播的新一轮照样播（真播放器 + 2 秒的短素材），and the user's Play at the end replays from 0 and stops on the total length again (UI-2)：
  `scripts/check-player-clock.sh`。
- 不许同步问播放器要时间（`currentTime()`，会被播放器的锁堵住主线程）、AVKit 的 Now Playing 必须关着、电平条读时钟外推的
  `estimatedTime`：`checks/player-time-no-sync-read.sh`；外推的算术在 `scripts/check-player-clock.sh` 第 12 组。
- 音频引擎的等价自检（同一条时间线：引擎离线渲染 vs 纯 Swift 的 oracle 混音器（`checks/AudioEngine/Oracle.swift`：ffmpeg 解码 + 逐采样乘增益表），逐 10 ms 窗口比 RMS ≤ 0.15 dB、帧数正好、零欠载；电平表的槽、场景、变速；**换配置之后按新的几何出声**（第 13 组 `Replace.swift`：按 A 建引擎、`replace(B)`、渲 = 直接按 B 建，B 是挪一段 / 裁头 / 裁尾 / 变速 / 换文件；只改音量仍是同一个结构、走快路径）；**引擎不是一直开着的**（`Idle.swift` / `IdleEngine.swift`：规矩、照规矩停 / 起（假引擎 + 自己拨的钟 + 真计时器）、停过再起播放头一帧不跳、播着停图位置不跳、没有声音不起图、后台起图没起来不空转（注一个起不来的图），手动渲染、无需声卡；`IdleHandoff.swift`：后台正好从 starting 交接到 running 的那一下图照样算开着、管空闲的不撤计时器（`didReadState` 把那一下原样造出来，外加真并发的旁证）；`Presence.swift`：用户在不在从启动就看、只往后走、指针移出不算; since 2026-11-27 the tracking areas' owner answers AppKit's `mouseEntered:` / `mouseExited:` and, told them as AppKit does, notes the user on entry and nothing on exit））：
  `scripts/check-audio-engine.sh`（第 4 组，要 ffmpeg 造素材）；开发机另有三个真声卡的模式（全程静音，CI 的虚拟机没有声卡）：`--realtime-recovery`（被系统停掉再恢复、不跳出去）、`--realtime-idle`（空闲停图、冷着开播第一拍就是起点的声音、先动一下再按不用等、没有声音的时间线播着图不开；加 `--silent-only` 只跑送数字静音的那几段）、`--measure-idle [停多少秒] [几轮]`（量停过之后第一次播放多等多久，只打印）。接线：`checks/audio-engine-idle-wiring.sh`（扫描守卫：引擎交给管空闲的、换工程 / 时间线空了收引擎、2 分钟、用户回来在后台起（四样信号齐全、启动就看、移出不算、只往后走）、要出声时当场起不让播放头空走、在播的锚点待钉和「报过时间没有」的内存序、主时钟自己收尾且不听「播到头」通知、日志不在主线程上写、起不来不空转、一个判断只读一次图的状态; section 11, since 2026-11-27, over every Swift file under `Sources`: a tracking area's callback that isn't an `override` carries AppKit's selector, `@objc(mouseEntered:)`, among the attributes right before it; whole declarations, which may wrap, comments and string literals not counted (`checks/Shared/swift-code.pl`); a scan that fails or skips a file is red）。
- 优化媒体：判据是纯函数（长 GOP 且按这台机器的解码速度才转）、关键帧间隔扫采样表量得出、解码速度量得出、真转一块
  （0.5 秒内必有关键帧、没有 B 帧、帧数 / 尺寸 / 时长 / 旋转对、首尾帧和源一样、不带声音、最后一块到源结尾、能取消）、变帧率的源
  （静止期一帧撑住、整块都在静止期里也盖住整块、块头先出一帧、块尾到源结尾、29.97 的格子）、缓存按身份认、超上限丢最久没用的、过期删、
  上限从设置读（默认 10 GB 十进制、低于下限按下限、几档）、过期的天数、清空之后什么都不剩且还能再落块：`scripts/check-optimized-media.sh`
  （第 2 组；素材 AVAssetWriter 现写，不依赖 ffmpeg）。**按块换源**（段跨几块插几段、时间账不动、画面同原片、块没齐 / 没了退回原片、
  变速 / 上层轨 / 4K 减半、先转播放头附近的）在 `scripts/check-preview-composition.sh` 第 0d 组；接线（换源只在预览重建、成片 / 预渲染 /
  AI 看永远原片、停着才换、切工程作废、菜单不读工程、性能台架量原片；清空之后紧跟 reset + 重建、缓存目录和上限的键只经 Store、
  改上限立刻 enforce、启动时在 proxy 队列上过期、转不了的只在菜单里标不写提示条）：`checks/optimized-media-wiring.sh`（扫描守卫）。
- 主线程心跳看门狗（主线程没卡不误报、卡过阈值记时长 / context / 栈、日志文件、stop 之后不记），以及挂起主线程抓栈期间
  抓栈线程一次都不分配 / 释放内存（第 6 组：`malloc_logger` 钩子逐次数，确定性）、主线程不停分配时连续抓栈不卡死（第 7 组）、a stall still going on is in the log before it lands (group 5b)：
  `scripts/check-main-thread-watchdog.sh`；日志在哪、怎么读见 [主线程卡顿日志](../testing/main-thread-stalls.md)。
- 预览合成真取帧，以及素材缓存命中时合成逐帧一样、同一路径换了文件或原地改写过必须重开，
  还有往合成轨上接素材只从末尾接、合成完正好和时间线一样长（多一格视频合成就无效 → 黑屏），
  以及切片表按格子铺、首尾相接（接缝差 0.2 毫秒、画面比配乐早收 0.3 毫秒都不许空出一格），主轨接缝的零头那一格不黑，
  还有压黑 / 闪白逐帧对 xfade 的公式、闪白露出白底、带关键帧的段推移真滑动（`TransitionLook.swift`）：
  `scripts/check-preview-composition.sh`。
- 录屏产物画面轨盖到 T1（尾部不黑）：`scripts/check-screen-recording-writer.sh`。
- 上层视频轨动画段 fill + matte：`scripts/check-export-alpha-compositing.sh`。
- 入场/出场动画的两条管线对账（预览取帧 vs 真导出抽帧）：`scripts/check-clip-animation.sh`。
- Rise / pop / zoom keep a picture that fills the frame covering, turned and keyframed ones too (2026-11-18):
  `scripts/check-preview-composition.sh` → `EntranceCover.swift` (unturned growth equals the old 1 + 2 × offset; nine filling pictures ×
  three motions × two intensities, in and out, cover the canvas and their resting place at every 1/120 s frame; the variant follows
  the first / last frame; real frames of turned clips keep every edge pixel covered, and the probe sees a clip that does not fill);
  preview against export for a turned rise on V1 and a turned pop on V2 (fill + matte): `scripts/check-clip-animation.sh` →
  `TurnedEntrances.swift`. Rule: [入场 / 出场动画](../architecture/clip-animation.md).
- 上层视频轨铺满 + 画面渐变的真产物（真跑导出再抽帧），以及上层轨藏起来的段不进成片、透明 PNG 的透明处露出下面那一层
  （预览、静态的成片、带关键帧的成片）、上层轨带缓动的关键帧 matte 和画面按同一条曲线走、带透明的视频按文件里的预乘 / 直通标记叠
  （`AlphaVideo.swift`：AVFoundation 现做的 ProRes 4444 / HEVC 带透明，四条带压在红底上，预览和成片各和参考比；HEVC 带透明、硬件编码
  在做不出来的机器上打 `SKIP` 明说没跑）, and the preview not waiting for a straight source's premultiplied copy (`AlphaVideoNoWait.swift`:
  on a cold cache the preview build neither makes nor waits for the copy and draws the original at once; `missingAlphaCopies` names
  the source; with the copy the preview matches the reference; the exact build — export prerender, AI look — still waits), and a
  crossFade between two stills centred on the cut with their keyframes kept (`StillCrossfade.swift`: the plan, preview and export a
  quarter in and out for H.264 stills both ways, keyed H.264 and shared-frame ProRes stills), and a 1.042-second dissolve on
  1.5-second shots with handles (`LongCrossfade.swift`: actual preview/export brightness and unchanged total length)：`scripts/check-video-fade.sh`。
- 检查器的 live 绑定只准接滑块和 scrub（离散控件没有结束信号，快照会挂着把
  下一次改动抹掉）：`checks/inspector-live-binding-wiring.sh`。
- 画面文字：渲染图与成片**逐点重合**（同一个渲染函数是这套东西的全部前提），
  以及动画的「模型给多少、成片就是多少」、预览上的可点范围、老虎机首帧 / 末帧就是起止值，
  还有主字体里没有的字（✨、汉字）用回退字体画（和直接用那款字体画的墨迹重合），以及带动画的字切成的几段在接缝上每一帧正好贴一层（几段拼接的主轨 +
  起点不在帧格子上，`SeamFrames.swift`）, and every exported frame of moving text and shapes being the frame for its own
  time — none repeated, late or missing (wiping titles and a wiping shape, starts on and off the grid, a still square
  starting on the grid, over cuts and crossfades, at 24 / 30 / 60 fps, each frame's lit width against the renderer at that
  frame's time; plus the `FrameGrid` rule at 24 / 25 / 30 / 60 fps; `MovingFrames.swift`, group 20)：
  `scripts/check-text-render.sh`。
- 形状：预览那个画法（`ShapePreviewDrawing`，离屏渲一张）和导出那张（`ShapePNGRenderer`）逐像素重合（白色形状铺黑底：最亮的一点、墨迹外框、
  重合度、平均差；五种形状 × 描边 / 实心 × 不动 / 画到一半 / 擦除 / 缩放 / 半透明，「画了 0」两边都空），以及入场 / 出场动画真跑导出抽帧
  （入场画到一半、中间一整圈、出场淡到一半、段外没有、只逐帧渲动画那两截）：`scripts/check-shape-render.sh`（第 5 组）；
  纯值的一半（求值、笔顺、存盘、v31）在 `scripts/check-project-file.sh` 第 44 组。
- 预览上的字幕和烧出来的一样大（预览那个视图离屏渲一张、照导出那条路真烧一帧比字的外框：几种字体、字体里没有的字按回退的那一款（Helvetica 里的中文本机走苹方、CI 没下载苹方就两边换冬青黑体；韩文）、默认样式的粗体、逐词高亮放大），以及回退到系统私有字体时换内置字体的规矩，还有**在哪儿折行**（`WrapChecks`：25 种放不进一行的句子 —— 两行 / 三行 / 五行、中英混排、很长的单词、布局覆盖、9:16、左 / 右对齐、逐词高亮放大、两个空格、带换行、没有空格的中文、带标点的中文、中英文连着写、带空格的韩文 —— 预览离屏渲 vs 真烧按墨迹切成几行比每一行的左右沿，预览每行的宽还要等于 `SubtitleLineWrap` 算的；外加折行的规矩本身：100 号五行的每一行是哪几个字、中文在词和词之间折两行摊匀、L16 测试工程那几句在 56 / 72 / 96 号 × 0.4–1 个画面宽下词和「5分钟」都不拆（名字 72 号以内不拆）、句中的空格是首选的断点、逗号 / 开括号 / 长音不落在行首 / 行尾、日文在假名和汉字之间折（只纯算：假名的回退字体在没下载苹方的机器上预览比成片宽 2.5%，另案）、韩文只在空格处、超长单词照旧溢出、行首行尾的空格不算、亮着的词放大那一行变宽，以及烧录的 ASS 是 WrapStyle 2、折行点写成 `\N`、亮着的词换算到新的字里），还有字幕在预览和成片里摆的**位置**（底部 / 居中 / 顶部 × 一两行 × 英文 / 混排 × 五种字体，上下沿差 ≤ 3 px：libass 的行框用 win 量度、预览用 hhea；**行距** 1.4 / 1.25 的两行样本，烧录垫的空行和预览多出的间距量出来要一样）、字幕**阴影**真画出来的像素（中灰底上白字，预览和成片各量右下多出来的暗处：偏多少、最黑的一点有多黑，透明度写反、哪一边没画都会红），以及字幕字体清单的 cmap 体检（手造的坏 format 12 子表判不安全、装了圆体的机器上它不进清单）：`scripts/check-subtitle-burn-size.sh`；ASS 里点名字体和逐词高亮一起写在 `SrtFlowCoreChecks` 的 `SubtitleWordChecks`。
- `.contentShape` 不许写在 `.offset` / `.rotationEffect` / `.scaleEffect` 之后（几何效果只挪画面、
  不挪布局框，可点范围会留在原位）：`checks/hit-shape-before-offset.sh`。
- `PreferenceKey.reduce` 不许写成 `value = nextValue()`（兄弟节点的默认值会把量出来的尺寸盖成零）：
  `checks/preference-reduce-keeps-value.sh`。
- 放进 `List` 的视图里 body 带 `Section` 的，构造处不许套 `.equatable()`（EquatableView 在 List 里只算一行，整节只剩标题）：
  `checks/list-section-not-equatable.sh`。
- 滤镜调色：LUT 数学（强度那条等式）、层号规则，以及**预览与成片逐像素比对**
  （配方 ↔ CoreImage ↔ 真跑 ffmpeg），以及纯黑不抬（十款的纯黑那一格、CoreImage 渲纯黑、真导出里黑底素材和空档盖了褪色胶片还是纯黑）：`scripts/check-filters.sh`。
- 滤镜挂到播放器上这段接线（拍窗口数像素）：`scripts/check-filter-preview-attach.sh`。
  **要图形会话，故意不在 `check-all.sh` 里**，改 `VideoEditFilterPreview.swift`
  时按 [GUI 冒烟流程](../testing/gui-smoke-testing.md) 跑。
- 盖一块（模糊 / 马赛克）在成片里真的盖了（真跑生产导出再抽帧：只改那一块、块外和基线一致、外接框就是那块、高斯剖面贴着理想的阶跃响应、马赛克格子边长对且从左上角起算、只在那一段时间里盖、形状压在它上面不被糊、调色在它前面、藏起来的不导出、不算总长）：`scripts/check-cover-export.sh`（`check-all.sh` 第 5 组）。
- 导出水印真的叠上了、只在该在的地方（纯值：logo 的路径、PNG 白字带阴影 70%、跳的表不连续同一处、四角 / 正中多大放哪、分段表达式逐时刻求值一致且平衡；真导出开着 / 不开各导一遍抽帧比：每一段落在表上那一处、4 秒边界上正好换、盖满画面的形状上面照样有、不加时参数里没有水印、缩到 480p 之后还在那一角）：`scripts/check-export-watermark.sh`（`check-all.sh` 第 5 组）；加不加只问 `WatermarkPolicy`（纯值里验：授权要加 / 测试开关才加、要加却读不出 logo 抛错）、导出器拿授权问且读不出 logo 不导、每一处问它都传授权、只有导出器调 `plan()`、叠在烧字幕之后缩小之前：`checks/export-watermark-wiring.sh`（第 1 组）。
- 预览上的盖一块真的盖上了（生产的 `CoverHostView` 放进真窗口、拍屏数像素：块里糊成混色块外还是硬的、改动的行正好是块的上下沿、调色带上了、马赛克格线从块的左上角起算、两块同时盖、撤掉之后回到参照；since 2026-11-20 the hover view against the editing picture: grade and covers alike, nothing while hidden）：`scripts/check-cover-preview-attach.sh`。**要图形会话，故意不在 `check-all.sh` 里**，改 `VideoEditCoverPreview.swift` / `VideoEditCoverFilters.swift` 时按 [GUI 冒烟流程](../testing/gui-smoke-testing.md) 跑。
- 声音渐入渐出、音量曲线与推子的真实包络（预览 = 引擎离线渲、导出 = 真跑 ffmpeg 两条管线），电平表（挂着表离线渲，
  对账轨道表 / 总表 / 红灯），以及过 0 dBFS 的混音过真峰值限幅器（没过顶逐采样原样、过顶一个采样不超上限、稳态正弦不削成方波、
  尖峰时刻不变、总长不变）、整段响度按 BS.1770 且和 ffmpeg 的 `ebur128` 一致、成片响度和混音一致（第 10 组）；true peak (group 10c, since 2026-11-17:
  the BS.1770 meter on sines to 20 kHz at every phase, the limiter holding hard signals at −1 dBTP, a crest between samples pulled down; the f32's and the
  delivered file's true peaks in 10b)：`scripts/check-audio-fade.sh`（带看门狗：渲混音卡住
  4 分钟就判红，并说出卡在哪一组；CI 上第 7b 组「2 倍速曲线 · 导出」差 1–2 dB 偶发，认法见
  [推子与电平表](../architecture/audio-mixer.md)「已知的偶发」）。
- 按层量混在一起之后的声音（listen mix=true 的地基）：现造的 WAV 当 oracle —— 四个频段各一个正弦（24 / 30 / 60 fps：那一段的电平 = 整体、别的段低 40 dB 以上、四段加起来 = 整体）、脉冲（峰值到采样、最响的帧到帧）、0.56 秒的音效（loudest_at 到帧、clip_id 的问法）、EBU Tech 3341 的 −23 / −33 dBFS 正弦（瞬时 / 短时 / 整体响度）；
  整条时间线的峰值、过线、压得最深、整体响度和 `ExportAudioMixdown.render` 逐位一样（有 / 没有声音场景各一条）；每层逐采样相加 = 混音；只量 29–44、43–49 秒 = 整段里那几帧，过线标在 31.0 / 40.5 秒；单声道人声的电平 = 素材 RMS + 增益 = 真导出（ffmpeg）的成片；listen 的计划（层的写法、越界给合法建议、逐帧的数放得下才给）和结果：
  `scripts/check-mix-layers.sh`（要 ffmpeg；接线扫描在 `checks/MCP/listen-wiring.sh` 的 mix 那一节）。合同和反向验证见 [成片的声音](../architecture/export-audio-mixdown.md)第五节。
  Since 2026-11-17 its peaks are true peaks, and get_job's sound fields (`ExportAudioReport`: the delivered `audio_peak_dbtp`, the limiter's work under its own names) are checked there too.
- 波形数据（多级峰值、原始采样块）逐采样对账，以及**很多文件同时读**必须全部读完、
  不许把线程池堵死（看门狗判红）：`scripts/check-waveform.sh`。
- 成片的声音只有一条管线（导出图里不许出现声音滤镜，混音是预览那个音频引擎按同一份 `AudioEngineConfig`
  离线渲出来的）：`checks/export-audio-single-pipeline.sh`。
- 读采样的阻塞循环（`copyNextSampleBuffer`）不许写在 async 函数里（会占住 Swift 并发
  线程池的线程，文件一多整档 QoS 死锁）：`checks/blocking-media-reads.sh`；同一条还钉着白名单上那个例外（`AudioWindowReader.extract`）
  只许字幕生成调，别处走 `QueuedAudioWindow`（读取在 `MediaReadQueue` 上）。
- 生产导出帧率与分辨率（真跑导出：数帧、读成片尺寸 —— 只降不升、按短边、像素是方的）：
  `scripts/check-export-frame-rate.sh`；禁止写死帧率扫描：
  `checks/no-hardcoded-fps.sh`。
  `LayerWindowChecks` also checks every frame of ordinary / fill + matte upper video, blur, mosaic and grades at
  24 / 30 / 60 fps over cuts and crossfades, with native-preview moving-edge comparisons, timeline look's real generator,
  exact/fractional native requests and preview/AI stack windows;
  the contract and reverse verification are in [project frame rate](../architecture/project-frame-rate.md) constraint 7.
  `checks/project-file-wiring.sh` pins preview/AI cover and grade selection to the tested `FrameGrid.contains` rule,
  and timeline look's video to the shared project-frame quantization and native request policy.
- 关键帧的缓动（每种曲线的值、linear 逐位一致、set / clipped / stretched / remapped 保曲线、存盘按需写键 + 老文件 + v27 / v32、冲过头时宽高留下限和最低不透明度放宽、切片按帧 / 线性一片不多 / 400 片上限）：
  `scripts/check-project-file.sh` 第 39 组；AI 的 `set_keyframes easing`（默认 easeInOut、词表对账、读回来带曲线）在 `scripts/check-mcp.sh`；缓动的缩放真合成
  （片数 = 帧数、四分之一处的面积按曲线）在 `scripts/check-preview-composition.sh`。
- 定格时间线变换（含在最后一帧里定格时不到一帧的右半不留）：`scripts/check-freeze-frame.sh`；the right piece after the hold keeps no link
  group (`LinkChecks.swift`), and deleting the hold with ripple or the tail moves / deletes only V1 from that point on (`scripts/check-mcp.sh`
  `FreezeRippleChecks`, which also covers `RippleLinkPartners`); a J cut's sound that the AI's ripple or cut_to_beat pushes before 0:00
  loses its head, stays in sync and is listed in the reply's `trimmed_heads` (`RippleHeadTrimChecks`).
- Opening a project saved before the freeze fix takes the freeze tail out of its clip's link group: `scripts/check-project-file.sh` group 49
  (`OldFreezeTails.swift`, a literal old project file through the production `load`, plus the rule's controls: a split left in place, a
  nudged sound, a recording's mic, another speed all stay linked).
- 按钮提示与快捷键单一来源、提示的根在 `.appLanguage()` 外面裁成气泡的形状（气泡的形状只写一处）：`checks/instant-tooltip-wiring.sh`。
- 检查器里的菜单 Picker 不许锁死宽度（锁了会把整列撑宽、右边被裁）：`checks/inspector-fits-width.sh`。
- 字幕编辑期间全局快捷键让路（⌫ 不删正在编辑的 cue）：
  `checks/subtitle-editing-wiring.sh`。
- 界面文案在 en 原文表和每一张译文表都配齐（表按 `Resources/*.lproj/` 现场找，`InfoPlist.strings` 一并对账）、无重复键、占位符一致：
  `scripts/check-localization-coverage.sh`。
- 提示面板的真实落点（摆好之后不许自己变）、浅 / 深（系统深色 + 森林色时仍是浅色面板）和气泡外面四个角透明（森林色不许露出一圈直角方框）：`scripts/check-instant-tooltip-panel.sh`。
  **要图形会话，故意不在 `check-all.sh` 里**（无图形会话会假红），改
  `InstantTooltip.swift` 时按 [GUI 冒烟流程](../testing/gui-smoke-testing.md) 跑。
- 切主题、系统切深浅色之后，开着的主窗口（SwiftUI 场景）、工程窗口、录屏控制条、sheet、popover、提示面板的窗框、SwiftUI 读到的浅 / 深、画出来的底色都和新主题一致（森林色永远浅，经典色跟系统）：`scripts/check-theme-switch.sh`。**要图形会话，故意不在 `check-all.sh` 里**，改主题的浅 / 深、呈现根、自建窗口的外观时按 [GUI 冒烟流程](../testing/gui-smoke-testing.md) 跑；写法（不交 nil、只有一处 `.preferredColorScheme`、不设 `NSApp.appearance`）由 `checks/app-theme-wiring.sh` 在 check-all 里钉着。
- On / off, current and selected at a glance (2026-11-27, [界面主题](../architecture/app-themes.md) "On / off at a glance"):
  `scripts/check-app-theme.sh` → `checks/AppTheme/StateRuleChecks.swift` measures the palette's own values (CIEDE2000 ≥ 20 for
  a mark, ≥ 10 for an area, text contrast ≥ 3): Forest's toggles, the on chip on the window colour (the workbench), the
  current line and its index, a selected row and a row that is both; Classic's teal toggles against the label colour and half
  of it, the current line, its index and the selected row's fill in system light and dark (default blue accent); the old
  Forest toggles (#123F32 / #19221D, no chip) and the old current line must fail; every Classic state colour equals what it
  was. Review FBG1: a toggle's chip itself is required; over the video on #FFFFFF and #000000 (casing and line, contrast ≥ 3);
  the selected cap's chip and a dark shape's inner line on dark content. `checks/AppTheme/StateViewChecks.swift`: #9 … #9999,
  current or not, both themes (one line, fits, every row's column equally wide; short lists keep 24 / 30 pt), and the
  VoiceOver tree of two Forest toggles (named toggle buttons with values, no image or switch, the chip's frame).
  `checks/app-theme-wiring.sh`: no `.toggleStyle(.button)` or `ButtonToggleStyle()` outside `StateMarks.swift` (one
  allowlisted bordered Loop), `toggleAccent` only as `.stateToggle`'s Classic tint, the macOS accent in any spelling only in
  `AppThemePalette` (every target; allowlist: `ScreenRecordingRegionPanel`), no hand-made accent / text toggle, the audited
  controls on the shared looks, the shared looks on the measured palette names, the VoiceOver names, the casings, the
  cap's chip, the shape's inner line, and no accessibility representation or counted body in `StateMarks.swift`.
- 时间线缩放的锚点（横向钉指针那一刻、工具栏钉播放头 / 视口正中、纵向按行认的那一处），以及播放跟随
  （开关关着到哪都不推、开着只在边上推、推到 15%）和剪辑页记住的开关（五个默认值、没记过 / 记坏了读默认值、脚本驱动时永远默认值）：
  `scripts/check-timeline-zoom.sh`；接线（不许 hitTest 找滚动视图、唯一缩放入口、⌥ / ⌘↓⌘↑ 纵向）在
  `checks/timeline-drag-wiring.sh` 的缩放一节（`checks/timeline-drag-wiring/zoom.sh`），记住的开关 / 播放跟随的接线
  （默认值的字面量、只从 `EditorToggles` 读写、工具栏四个开关在小视图里、播放头竖线里推横向滚动正好两处）在
  `checks/timeline-drag-wiring/toggles.sh`。
- 时间线吸附、框选命中与生产落点，以及点一下播放头落到哪（全局夹紧、点块不出这一块：`TimelineSeek`），还有**联动**（压在主轨块上的东西跟着
  它的画面走：删 / 换位 / 切删 / 裁头 / 变速 / 定格 / 粘贴的同素材新段不算 / 撞上让开 / 拖动计划的名单，第 1f 组 `checks/TimelineSnap/Linkage.swift`；
  同 id 换了素材（upscale 换源、edit_clip 换文件）什么都不挪，第 1i 组 `LinkageSwap.swift`；画面自己分出去的声音（J / L 切）跟着那段画面走、
  挪到 0 之前的裁头，第 1j 组 `LinkagePartner.swift`；subtitles sitting on a sound off V1 (narration) follow that sound, not the picture, and ride a V1 drag
  only with it — a new source range on a screen recording keeps them; typed subtitles over a silent picture follow it like text — group 1k `LinkageVoiceCues.swift`; a merged translation goes by all its originals' speech, head or tail trims alike — group 1l `LinkageMergedTranslation.swift`; what is tied to a code shot's moment follows it (rule 14, 2026-12-19: a re-render, a move, speed and a trim of the shot; a split re-pointing ties and a narration's lines; the switch off and on again; before 0:00 and voice over voice, a presenter on V1 included; upkeep through a hand move, a volume edit and a deleted shot; V1 ripples and drags leaving tied items to their moment; a shot on V1 leading; ties that can't stay; a tied line and its translation; the half-open split of a tied clip; 2,000 items with 500 ties and 200 shots within 0.5 s, 120 drag steps over 400 generated lines within 0.75 s) — group 1n `LinkageMoments.swift`）：
  `scripts/check-timeline-snap.sh`；拖动/框选接线扫描：`checks/timeline-drag-wiring.sh`（拆在 `checks/timeline-drag-wiring/` 下的几节一起
  `source` 进来，含「拖动会话不进时间线的 @State」`drag-box.sh`、联动的接线 `linkage.sh`：`perform` / `liveApply` 收尾调 `TimelineLinkage.follow`、
  只有 ⌫ / delete_items / cut_speech 传 `deletesContent: true`、三个拖动计划带上压着的东西；since 2026-12-19 also `settle`'s and `settleLive`'s order (the magnet, the ties' bookkeeping outside the switch, then linkage), rule 14 run only from `TimelineLinkage`, and owned items skipped by V1's rules and the V1 drag；the teardown `teardown.sh`: the auto-scroll heartbeat stops and `dismantleNSView` lets go through `detach`, which publishes nothing）。
- 冒烟拷工程的脚本不许整夹拷「下载」「桌面」「文稿」、家目录、根目录，太大的文件夹也不拷（真跑脚本、假的家目录）：`checks/copy-project-guard.sh`。
  Since 2026-12-03 also: an existing destination, named or reached through `..`, is refused with its files unchanged; a copy
  that stops half way leaves no `Edit.srtflowproj` and no mark; a finished one carries the mark the in-process smoke needs.
  A destination with a `..` part makes nothing: no folder on its way, none inside an existing folder.
- **进程内 GUI 冒烟**（人在用这台机器时也能跑：不动鼠标、不抢前台，按步骤表点 / 拖 / 滚 / 按键，
  结果里带选择、各段位置和每个视图重算了几次）：`scripts/gui-smoke/in-process/run.sh <步骤.json> [工程拷贝]`。
  **要图形会话，不在 `check-all.sh` 里**；格式与坑见 [GUI 冒烟流程](../testing/gui-smoke-testing.md)「四之六」。
- **真客户端实测**（真 Claude Code / Codex 跑八个任务：每轮 SkyCut 常驻多少 token、整份预先加载多少、找工具花多少、选没选对、规矩守没守）：
  `scripts/gui-smoke/client-measure/`（`compare.py` 和上一次对照、按方案 6.4 判）。用用户自己的额度、**每次开跑前问用户**（2026-11-10 用户同意方案剩下的两次 Claude Code 实测直接跑），隔离的测试身份 + 假 Sky Studio，**不在 `check-all.sh` 里**；见 [GUI 冒烟流程](../testing/gui-smoke-testing.md)「四之十」。
- 实测证据（`docs/reports/*.json`）和实测脚本自带的数据（`scripts/gui-smoke/client-measure/*.json`）里没有本机的绝对路径（临时目录的名字里带着账户名）：`checks/report-evidence-no-local-paths.sh`。
- **扮成 AI 客户端驱动测试版**（MCP 冒烟：起 App 包里的 `skycut-mcp`，照 JSON 调用表发工具调用，`look` 的图存成 jpg）：
  `scripts/gui-smoke/mcp-client/client.py`。要装好的测试版、素材复制到 scratchpad，见 [GUI 冒烟流程](../testing/gui-smoke-testing.md)「四之七」。
- 跨 App 的文件拖放重放（自带拖源，Finder 不吃合成事件）：
  `scripts/gui-smoke/external-file-drag/replay.sh`。**要图形会话，故意不在
  `check-all.sh` 里**，按 [GUI 冒烟流程](../testing/gui-smoke-testing.md) 跑。
- SwiftUI 落点路由探针（每格一种 `.onDrop` 组合，回调全记日志；改时间线的落点结构
  之前先在这儿测）：`scripts/gui-smoke/drop-routing-probe/probe.sh`。同样要图形会话、
  不在 `check-all.sh` 里。
- 从 Finder 拖文件进轨道的落点（撞上就抬一轨、多文件接龙、隐藏轨跳过、落地后
  主轨仍按时间排序）：`scripts/check-media-import.sh`；接线扫描（含「整条时间线
  只许一个 `.onDrop`」）在 `checks/timeline-drag-wiring.sh` 里。
- AI 接口（MCP）：给 AI 的文字按客户端怎么读（总说明 ≤ 1,200 字、每个工具的名片 ≤ 450、参数说明 ≤ 120 且写范围、参数定义 ≤ 4,500 字节（例外 edit_clip、generate_media）、前 512 字自成一体且点到 skycut_guide、只用英文，`CatalogTextChecks`；全清单 ≤ 100,000，`CatalogBudget`）、说明书 `skycut_guide`（清单里第一个、只有它预先加载、名片 ≤ 450、每个工具一个同名主题、地图把每个工具列成一项、五个通用主题（rules / conventions / paid / workflows / errors）、一次 ≤ 6,000 且长的分节、写错的回地图 + 猜的、报错指到说明书、手写的文字只提真有的名字、只用英文、App 照答，`GuideChecks`；fields 写全每个参数的可选值 / 类型并集 / anyOf / 条数 / 长度、例子过参数定义、related 是真主题、不含凭据，`GuideContentChecks`；迁移过的工具名片上写按性质的固定说法、迁移前的原文还在、fields 自动切节不丢行，`GuidePilotChecks`；和 recipes 同一行 Policy 在 `checks/MCP/router-wiring.sh`；不等授权在 `GateChecks` + `checks/sky-studio-wiring.sh`）、小程序说的协议（老一代握手 / 新一代每个请求自带版本，真起小程序、假 App 接调用，几百 KB 的图原样穿过通道）、AI 改时间线的规则、客户端配置的增删、词表和 App 类型对账、打包把小程序装进 Helpers 且先签它，
  新东西默认放哪（点名的文件夹 → 工程的家 → 下载，没有「影片」；AI 改了没存过的工程马上存）、窗口只在一轮开始时摆到前面，
  以及 AI 的手和眼：铺满时窗的四角正好落在画布四角（各种比例 × 焦点）、去黑边、对准主体（真让 Vision 认一张图、框不许上下反）、
  look 的拼图和文字描述、listen 的电平 / 静音段 / 曲线，总说明里「不用外部工具改素材」那一句；现有功能铺满的纯值规则
  （剪辑的其余设置、轨道推子、关键帧、形状、复制一份、音乐库的署名句、压缩 / 烧录的参数与起名），以及压缩 / 烧录的条目
  自带设置、不替用户开跑（扫描）；配音的音量（峰值超过满幅的一句真写成 .m4a 读回来不削波、两种声音只经一处写文件）；什么时候问（会回 `needs_confirmation` 的只有四处：删文件、读别处的文件、Sky Studio 花积分和声音库、改设置；读过的文件夹记住、撞名加编号，扫描）、记住哪里、
  「连接」时写进 Claude Code / Codex 的放行配置、工具清单总长度的上限；第 4 块的镜头切点与翻页、跟拍（窗的两边落在画布两边、
  只跟人、换镜头跳过去）；第 5 块的剪辑风格（配方卡的格式、合并与查找、存一套 / 删一套，**卡里提到的工具名、参数名、选项值都存在**，卡里的字号写明画幅、9:16 的上限用生产的排版真排得下；卡里讲生成素材、花积分的话对着现行合同查，`RecipeContractChecks`（2026-11-13）：generate_media 只写成条件句、清单不按 Key 过滤时条件里不提 Key，共用规矩讲到 `quote_only` / `needs_confirmation` / `confirm_token` / `daily_budget_exceeded`、没有一句把每日预算（含 spending cap / ceiling / quota 这类说法）和确认码写在一起（嵌套的列表项带着父项的话、段落后面的列表带着那一段算句，切法和词表在 `RecipeTextScan.swift`、自带坏话和合规的例子），讲生成素材的句子不写死档位，不提 fal / `cost_usd`；花钱的工具钉在 `recipePaidTools`，说明书 `paid` 主题「Which tools.」那一句和地图「Paid」那一行认出来的都要正好是它，卡里叫 AI 用到的共用规矩里都有一条说它花积分；讲 `add_voiceover` 花积分的那一条讲到建声音那一步（`voice_enroll`、`already_building`、跟着 `next_step`）；`needs_confirmation` 不写成某一个原因、留着「照结果的 question 问」那句总的、「SkyCut 会问」不说满；反向验证见[案例](../bugfixes/2026-11-13-recipe-rules-teach-budget-bypass.md)和它的「后续」「后续二」; since 2026-11-19 each shared rule keeps naming its job's tool in its section (`toolRouteChecks`: `listen voice=`, `describe=true`, `voice_band_db`, `source_cuts`, `strongest_accents`, `inspect_video`…) and no built-in `recipes` answer passes 36,000 characters (`answerSizeChecks`, Claude Code's 10,000-token warning); since 2026-12-02 (MCP-41) the shared rules keep only the pointers to `topic=paid` and add_voiceover's `paid_confirmation` and the general `needs_confirmation` line, and the steps are pinned where they now live (`RecipePaidGuideChecks`: how each tool gives its price, checked against which schemas have `quote_only`, who waits for a reply, the draft, the repeat reminder and question, the hard limit, add_voiceover's first answer and reserved-now credits, the two `quote_only` results' stop after a price-only question); the budget scans also run on those guide texts, let a token through only when its own clause gives it to `set_settings` after the user's yes, and catch splitting or shrinking a request unless a negation governs that verb; `toolRouteChecks` also pins the tier 2 and 3 rules' tools and which seconds each `listen` call gives, names matched whole (`loudness_lufs` and `audio_loudness_lufs` apart); since 2026-12-03 (fix round 4) `RecipePaidRetryChecks` checks the class of paid texts an AI follows on its own: every text that submits with `quote_token` names `idempotency_key` and none leaves it out, a paid parameter or card that says something asks first or returns `needs_confirmation` says which mode, no voice step that did not happen claims a call asks without the standing voice consent's exception or offers a call to learn the price, no text promises a quote before a tool that prices as it starts, with the App's sources read without comments (`SwiftSourceText`, the quote-result count too, comments inside interpolations included); round 5 adds: a refused character / price change / not_found keeps main's step (no new request), MiniMax-exists receipts name no paid reading, a film retry that prepares again saves the production plan before quoting, upscale_clip's card says it cannot be priced without starting it, a lost design keeps its order (both failure paths), no guide text sends the AI to narrate with a preset）、
  set_text 补的零件（字距、动画时长、强调、数字滚动）和实心形状、add_voiceover（挑声音、语速表、标记 → 词、配音的字幕不覆盖已有的）、
  字幕的 style（只改工程自己的样式、给了位置收掉拖框的布局、逐词高亮的开关和倍数、烧录用不了的字体报错、烧录一批自带的样式）、
  扫画面里的字（字幕带、固定的字、满屏的字互不混，字幕带的框不被贴在字幕上面的幻灯片标题拉大、被画面底边切掉的字不算字幕行、字幕稀疏而幻灯片字多时仍选字幕，没人字多按字对准）；**合成音效**（16 个预设的结构自检：峰值 / 响度 / 落点 / 末尾 / 确定性 / 同参数同文件名 / 频谱走向、`sound_effect` 条目怎么读、落点怎么算开头、词表对账；扫描：写文件只经 `AIAudioFileWriter`、渲染在 `MediaReadQueue.analysis` 上）：
  `scripts/check-mcp.sh`；**录屏**（参数怎么读、窗口 / 屏幕 / 麦克风怎么挑、区域的比例换成点、词表和 `RegionAspectRatio` 对账，`ScreenRecordingToolChecks`）也在这里；**几个工程、几个会话**（小程序记一组工程、真起小程序验子代理各带各的 `project`、每个工具碰不碰 / 收不收 `project`，`ProjectBindingChecks`；落在哪 / 归谁 / 什么时候拒、5 分钟放手、到顶列出能关的，`ProjectTargetingChecks`）也在这里；**App 卡住的时候**（什么时候放弃、怎么说、放弃了的不做，真起小程序接卡死 / 忙的假 App，`HangChecks`）也在这里；**画面多大**（导出报成片的宽高帧率、look 报文件本身的尺寸，`VideoSizeChecks`）也在这里；**导出字幕文件**（写哪几条轨、`<名字>.<语言>.srt`、撞名整组加编号从不覆盖，`SubtitleFileChecks`）也在这里；**一次查完 V1 的剪辑点**（listen cuts=true：每一段的头尾都是剪辑点、挨着的合成一个、跨转场带 transition、开着缝的各报各的，在它声音的源时间轴上判、建议换回这一段自己的源时间，`CutCheckChecks`；since 2026-11-19 speech needs evidence like inspect_video's (on_sound / file_edge / speech_unchecked, `checkCutSpeechEvidence`)；**判的输入和 cut_speech 同一份**（`AISpeechHearing`：整个文件的电平、门限、词），L16 原片真量的电平上两边判得一样、建议就是 cut_speech 的落点，`SpeechHearingChecks`）也在这里；**参数名按说明核对**（说明上没有的名字整个调用不做、里层也查、每个工具说明上的全部名字都过，`ArgumentCheckChecks`；核对在路由排队之前，`checks/MCP/router-wiring.sh`）也在这里。
- set_view `focus` and get_status's front (2026-12-11; rule: [open projects](../architecture/open-projects.md) "Focus"):
  `scripts/check-mcp.sh` → `ProjectFocusChecks`: the answer for each thing SkyCut can see after asking for the front (focused,
  and every reason in its order with its plain sentence, `frontmost_project_id` null while another app is in front), when
  set_view's arguments are judged before the router resolves the project (an unknown mode, a focus that is not a yes / no,
  focus with mode=background or without project are refused; `isFocus`), when the wait stops (focused, a recording, still
  not active after 0.75 s, 2 s), the review's cases (Codex CXFOCUS1: another project's window in the target's place is not
  focus; a sheet or panel holding the keyboard is not focus and is named; another Space wins over the keyboard and over
  not visible; CXFOCUS1R2: the main window's presence, minimized counting as there and a closed window AppKit still lists
  as gone; the string reader on whole numbers beyond Int, `1e20` reading "1e+20" instead of trapping while every other
  value reads as before, so `mode: 1e20` is refused cleanly), get_status's `frontmost` (active, behind another app, hidden,
  no key window) and `editing_target` (used, taken over, refused, closed meanwhile), the helper's decision
  (`MCPFocusHandoff.wants`: only set_view with focus=true answered `another_app_in_front`, a note before it, not an error)
  and which `open` it may run (a test App behind `SRTFLOW_MCP_SOCKET` never gets `/usr/bin/open`), then the real helper
  against a fake App and a fake `open` that logs its arguments: declined → `open -b com.srtflow.SrtFlow` once and the same
  call once more, the second answer returned; declined twice → still one hand-off, two calls; a recording, a focused answer,
  set_view without focus and another tool → no hand-off; the card, the parameter and the guide's `focus` / `front` sections.
  `checks/MCP/focus-wiring.sh` (sourced, so in `--scans-only`): only `AIProjectFocus` and `AITranslationReadiness` among the
  AI files ask for the front (never `activate(ignoringOtherApps:)`), `ProjectFront` only reads, the router judges set_view
  before `switch sessions.target(` and resolves a focus request with `claims: !showsOnly` and no stamp, a recording check
  right before every move in `focus()` and in the wait, the main window only by `AIEditorPresenter.isMainWindow`, `Task.sleep`
  and no blocking wait, set_view / get_status wiring, the helper's single hand-off with `open -b` from `openTool`. Through
  the real router: `scripts/check-look-jobs.sh` → `FocusRoutingChecks` (entry below). The real App, windows and activation:
  `scripts/check-e2e.sh`, CI only (entry at the top).
- 声音怎么过一刀（`set_transition` 的 `sound`）：`scripts/check-mcp.sh` 的 `CutSoundChecks` / `CutSoundLevelChecks` —— 七种过法的时间、渐变、轨道、增益逐项断言，场景含余料不够（整个不做、报最多几帧）、两边是同一素材、切点在转场上、另一头有转场、磁吸开着、联动开着、上层轨、几刀一起、参数核对、词表对账、默认帧数、结果的样子；提交包在 step 里（`checks/MCP/router-wiring.sh`）; the 2026-11-16 decisions in `CutSoundDecisionChecks` (equal-power crossfades within 0.5 dB of flat, the bed raised before any side is lowered, gain brings the louder side down)。规矩见 [声音怎么过一刀](../architecture/cut-sound.md)。
- 动效预设（set_text 的 `motion_preset`；在 `scripts/check-mcp.sh` 的 `MotionPresetChecks` 和它编译之前的扫描）：三套各自的几块、时间和动画，框按墨迹框住、竖屏按短边、换一套字不变、`hit_at` 整套挪、标题动了别的跟着走、粘贴自成一组、存盘往返；界面上改字的两个入口都经 `MotionPresetGroups.update`、粘贴换新组号（扫描）。规矩见 [动效预设](../architecture/motion-presets.md)。
- Times in every tool: `scripts/check-parameter-limits.sh` → `TimeBoundChecks` / `TimeBoundCatalog`. The catalog walk: every number
  in every tool's parameters (batch tools through their single tool's) is a time listed in `MCPTimeArguments` or named as not a
  time, and every listed path exists. The calls: each listed time gets 10^20, the largest finite number, -1, 86,400.5 and "nan" /
  "inf" / "-infinity" / "1e300" through `MCPArgumentCheck` and the real `AIToolRouter.routeValidated` on a background project:
  `invalid_parameter` naming the path (with `batch` / `index` in a list), 0–86,400, a suggestion, the guide pointer; no edit, no
  undo step, no job, no file. 0, 86,400 and "12.5" pass; a seek and a text at 86,400 s still work; `edit_limits.time` is reported.
  Tools that would start work or read a key without the bound get a missing file or unknown id, so a run without the bound fails
  early instead. `TimeBoundEdgeChecks` (same day): a timeline run past the day by a title at 86,400 s can be sought to its end,
  looked at and edited inside, and refuses a time past its end with that end as the maximum; relative keyframe fractions a hair
  outside 0–1 land on the clip's edges and ones outside −0.001–1.001 are refused with that range. Rule:
  [MCP edit parameters](../architecture/mcp-edit-parameters.md).
- Black-bar removal: `scripts/check-parameter-limits.sh` → `BlackBarAppChecks` exercises thin asymmetric bars, the source window
  changed by the same call, actual timeline look after removal, conservative mixed-shot voting, fill-only notices and one undo;
  `scripts/check-mcp.sh` checks bounded pixel-edge padding. Rule: [Preview transforms](../architecture/preview-free-transform.md).
- Explicit black endings and compact batch replies: `scripts/check-parameter-limits.sh` → `EditingFeedbackChecks` runs actual
  tools, one undo, atomic rejection, 76 edits below 2,000 JSON characters, final-value notices, and rendered preview/export black
  endings including black-only video. `scripts/check-project-file.sh` → `ProjectDurationChecks` covers v37 persistence and
  selected-export isolation; `scripts/check-mcp.sh` covers projection, schemas and production wiring.
- Generated duration notices: `scripts/check-sky-studio.sh` → `GenerationDurationChecks` compares requested and server-reported
  lengths with a strict 1-second warning threshold, unknown values and refresh clearing. `checks/sky-studio-wiring.sh` requires
  the notice on completion and original-job refresh. No network, credits or media changes are involved.
- Music length and video sound (MCP-18 / MCP-9 / MCP-42): `scripts/check-sky-studio.sh` → `MusicLengthChecks` and `VideoSoundChecks`
  read Sky Studio's own catalog records (`Fixtures/models-music-video-2026-11-19.json`): each music model's `length`, the first
  model in the server's order that takes the ask, steps and defaults, refusals in plain words, flat-priced lengths not beyond the
  draft, `audio_mode` none only where listed, the `audio` block and note in get_job; request bodies go through `SkyStudioStub`.
  `checks/sky-studio-wiring/generation-length-sound.sh` pins the wiring. Rule: [Sky Studio jobs](../architecture/sky-studio-jobs.md).
- Uploads to Sky Studio's storage (2026-11-23): `scripts/check-sky-studio.sh` runs real transfers against a local 127.0.0.1 server
  (`UploadServer.swift`, no proxy, no real network).
  - `UploadRetryChecks`: one or two drops (or a reset) after the body, then success at the same signed address (pauses 1 s, 2 s;
    progress back to 0); three drops end as interrupted (`upload_network`) after three PUTs; the pure rules and words.
  - `UploadAnswerChecks`: a 403, and a 403 whose body was reset or stalled into a timeout, each refused after one PUT; a 403 whose
    head came without its body is refused (status unread); a 307 / 308 is refused with no second PUT; `/uploads` answering 413, a 200
    without an address or Sky Studio's own refusal is declined (the refusal kept; a 413 or `upload_too_large` is too large); a 200
    whose body broke is success after one PUT; a TLS failure on the PUT ends as could not connect; a cancel and a stop during the
    pause; renewal near expiry, unknown expiry and a skewed clock; one or two broken renewals (`upload_attempts` counts PUTs); a
    renewal whose certificate is not trusted ends the upload.
  - The same script runs `scripts/debug-hook-probe.sh` on its build without DEBUG (must pass) and on a debug build (must be
    refused). It also runs the debug-only hook's checks, compiled with `-D DEBUG` (`checks/UploadFault/main.swift`: a cut try arrives
    with at most its part, three cuts end as interrupted, a drop that failed before the body leaves nothing spinning, garbage values
    drop nothing).
  - `checks/sky-studio-wiring/upload-retry.sh` pins the single PUT, the answer read first, each job's wiring, the hook's `#if DEBUG`
    fence and the probe calls.
  - Rule: [Sky Studio jobs](../architecture/sky-studio-jobs.md).
- Downloads of paid results (2026-11-24, narrowed 2026-11-25, rounds 4 and 5 2026-11-26 after the reviews of PR #554): `scripts/check-sky-studio.sh` →
  `DownloadRetryChecks` and `DownloadEdgeChecks`, real GETs against the same local server (results served with an ETag and Range
  support).
  - One drop mid-body is resumed (Range, If-Range; every GET asks for identity bytes; progress never goes back; the file
    byte-identical); without validators the next GET starts again; three drops end as interrupted (`download_network`) after three
    GETs, with nothing left, and a later download gets the identical file.
  - Only whole results: a short 206 is thrown away (never 100% before the whole result); three gzip 206s for the second half, and
    three decoding to exactly their total (`bytes 29-52/53`), end `download_incomplete` and leave the file at the destination
    untouched; a whole gzip 200 takes the next free name beside it, and one the network broke is followed by a GET without a Range;
    three empty 200s end `download_incomplete`; each followed by the whole answer is the whole result. A folder at the name and a
    case-only variant are left whole (the next number); a folder SkyCut may not write, before the GET and once the result is whole,
    ends `download_not_saved` (the real write errors). `ImageResultChecks`: a PNG header alone is thrown away, the next GET's image
    saved. `ExclusivePlacementChecks` (`core`): `placeOwned` and `discard` by identity. A folder that takes the partial's path between
    two GETs is left with its contents; removing a private file removes only a regular file.
  - Answers: a 403 whose body stalls (status held back) goes to the job's fresh address at once; a 500 whose body stalls is one GET
    when the job gives the same address or none, two when the fresh one stalls too, never three; a redirect counts as a GET; a 403
    renewed once to a fresh address that works; a 404 without renewal, a 404 whose body broke, the same address again, a second
    refusal and a 500 end refused; a TLS failure ends as could not connect; a stop mid-body, during the pause or during the second GET
    stops promptly and says the GETs it sent.
  - `HeldDownloadChecks`: the key is part of a request's identity (trimmed; the key SkyCut made filled in); only that key's cached answer (or
    an official key's) reaches the held job, which stays held while it downloads again; the same key with other arguments is refused
    and another key is a new request.
  - The download hook's checks run in the `-D DEBUG` binary (`checks/UploadFault/DownloadFaultChecks.swift`: one cut resumes, three
    end as interrupted, a body whole before the cut is still dropped, an HTTP answer stands, nothing spins); the probe's refusal of the
    debug build must name both hooks.
  - `scripts/check-voice-recovery.sh` (real App objects, fake Sky Studios): `PaidToolEntryChecks` goes through generate_media and
    upscale_clip with POSTs counted (the returned key after the row was dismissed downloads the held file with no POST; key-less and
    another key are each one new POST; 9:16 after 16:9 is a new job asking for 9:16; a spaced key sent back as the receipt gives it is
    the same job; a file where the output folder should be, or a folder SkyCut may not write, holds the result as
    `download_not_saved`, and the job's own key saves it once the folder is fixed; project B's upscale of A's held source is B's own
    job; an upscale saved while its bill is under review keeps 75 reserved until get_job reads it final, 72). The run checks:
    `GenerationDownloadChecks` (held through a failed Download again, nothing started twice, the key path, a stop, empty answers, PNG
    headers held until the image is saved, a folder at the name left whole, a missing SRT), `VoiceChangeDownloadChecks` (the same change and Chinese after English are new paid jobs; the held row's Download
    again lands its files; a stop; an expired address; a bill under review kept until get_job reads it final),
    `VoiceChangeOwnFilesChecks` (cancelling a new change while the held one's Download again lands leaves the held one's files on the
    timeline; another process's file at the voice's name is never replaced or deleted; a voice called like the background lands as its
    own file; a stop during the background says both GETs, never deletes a file that replaced its voice, and deletes only a voice it
    placed that nothing uses), `OfficialFilmRunChecks` (a real official film generation held after three drops: its next step says
    a key-less film call is refused; one stopped before it was sent posts nothing, gives its reservation back and asks for a new
    quote, seam review and key); `VoiceoverDownloadChecks` also: a batch file that does not decode is downloaded again on resume,
    a batch recovered while its bill is under review keeps its unknown amount; `VoiceChangeDownloadChecks`: Download again keeps a
    settled bill in the receipt; every paid job these download checks start gives its job slot back (Main), `UpscaleJobDownloadChecks` (books at
    72 of 75 from each charge field alone and from the re-read; 75 kept while the bill is under review; Cancel while downloading
    again), `VoiceoverDownloadChecks` (the row's recovery, never twice after a resume, a stop keeps the button),
    `OfficialRecoveryDownloadChecks` (through generate_media with film arguments and the operation's key: held through a 503 while
    reading the job, then saved by that key, nothing quoted or submitted).
  - `scripts/check-upscale.sh` → `DownloadChecks`: the charge (72 of 75 reserved, top-level or billing alone) is handed over before any
    download, and only once the bill is final; three drops hold the upscale; Download again saves it with no new upload or job; a
    stop holds it.
  - `checks/sky-studio-wiring/download-retry.sh` pins the single GET in the loop, identity bytes, the answer read first, the held-back
    rule, the wholeness check, placement only through ExclusivePlacement (nothing at the name replaced or removed), the image check
    before the name, `renew:` on every paid download, holding until the result came down (an output folder that cannot be made too),
    the key in a request's identity as read, final bills only (upscale, voice change, refreshed by get_job), a voice change's files
    given up by identity, no lookup of a held job by parameters and no Download again on the tools or inspector, the rows, the
    hook's fence and the probe. Rule: [Sky Studio jobs](../architecture/sky-studio-jobs.md).
- Identical paid requests in a row (2026-11-26, backlog B47 / B51): `scripts/check-sky-studio.sh` → `RepeatGuardChecks` (counting per
  project + tool, only what started counts, other tools and projects do not break a run, a different request starts one, the 5th
  asks and a yes covers only its run; the line and notes; identities: the canvas aspect, language, voice, options, model, prompt,
  a character's revision, a source range, files by their bytes (a copy is the same, a changed file is not), never the key or price
  cap, large files by samples; the gate: the 5th asks in full access and as one question with the draft reason in ask mode, a
  draft-only token refused, the daily limit first, the lone question, design under a standing grant and its yes approving the run,
  what a yes covers in each question: a once approval or a fee in ask mode still asked for each identical request, a project
  approval or a standing grant not).
  `scripts/check-voice-recovery.sh` → `RepeatRequestChecks` / `RepeatPanelChecks` (the tool entries with POSTs counted: generate_media
  2nd–4th lines, the 5th asking before any POST, the same question when unanswered, the token, the 6th / 7th, an earlier job's key,
  another project, 9:16 then 16:9, ask mode; upscale_clip's one merged question; add_voiceover's 5th asking before any reservation
  or POST and its token starting it; change_voice's own question, another language or voice; panels never counted; the panels'
  Download again for their own clip after a failed download, not for another project, and not once a later upscale of the clip
  landed).
  `checks/sky-studio-wiring/repeat-requests.sh` (sourced from download-retry.sh) pins where each tool counts, asks and adds the line,
  that only the gate approves, that nothing on the panels' path counts, and how the panels find a held job.
- Reference-image fitting: `scripts/check-sky-studio.sh` → `ReferenceFitChecks` (which records allow fitting, also on Sky
  Studio's own records; the strictest limits of a chain, each limit met exactly / one over / one under, refusals naming the
  limit, the exact copy size inside the aspect range, the chain, the reference check, the refusal listing each model's limit,
  the AI's note) and `ReferenceImageFitChecks` (real ImageIO files: bytes, size, JPEG / PNG and alpha, upright orientation,
  Display P3 kept, a 16:1 PNG over its byte limit stays 16:1 at the largest size that fits, a file rewritten after the quote
  measured again, never upscaled, the copy removed, the PUT to the fake Sky Studio carries the fitted bytes),
  `ReferenceTotalChecks` (a total for all the images, pure: every chain model bounding the copy, the exact 512 px floor, sharing
  by real sizes over synthetic images: full size first and the largest first, then sizes to the common cap, held at the floor,
  a set that cannot be met; the refusals' next steps and the guide's clause) and `ReferenceTotalImageChecks` (real files: a JPEG
  step that spares the PNG beside it, a PNG written again at full size, an image held at exactly 512 × 438, an unmet set, a
  fallback without `fit_images`, a file replaced after the check still uploaded as checked).
  `checks/sky-studio-wiring/reference-fit.sh` pins the upload path (the whole set prepared first from snapshots, the total
  shared with real copies), the measurement from the snapshot, both tools' chain target and refusal list, the official
  identity, the task row's localized words (the official preparation and a `/jobs` refusal too) and that SkyCut writes no
  limit number.
  Rule: [Reference-image fitting](../architecture/reference-image-fitting.md).
- SkyCut's daily limit and Sky Studio's balance, as refusals (2026-11-24, MSG1; review round 2026-11-25):
  - `scripts/check-sky-studio.sh`:
    - `DailyLimitChecks`: the numbers; the reset as the ledger's next day (also America/Santiago's skipped midnight); the suggested
      limit's steps, float noise and highest limit; every field and option; waiting only when a whole day covers the request;
      option (a)'s question and token (the exact raise passes once with no second question, in full access too, and another value
      is asked); `budgetBlocked` / `decide` from a real store; the path and both panel lines, with the reset time, from every real
      string table.
    - `BalanceRefusalChecks`: the refusal in request and job errors, before admission or not (a 402 with a job id and pending billing
      queries the original job); the account, the numbers only when sent, the recharge address fallback, the retry; the line and its
      path in every table; a refused price check names no order or bill.
    - `SpendChecks`: one moment per reservation across midnight; a refund after the time zone changed goes back to the day key it was
      booked on.
    - `LimitTokenChecks` (2026-11-26): a raise's token void after the limit went to 2,000 and back to 1,000; a used or unknown
      token replayed with `theme=classic` writes nothing and says to repeat without it; with a mode change it asks.
    - `SettleChecks` (2026-11-26): a settlement in Tokyo on the booking's day key; a keyless refund or settlement only into a day the
      ledger proves (Shanghai midnight: none; noon: that day); a settlement writes the ledger once. Each case runs on three clocks,
      passed to the settlement too: the fixed sample, today, and 120 days ago. The 40-day clean-up never deletes the sample (CXM4).
    - `ReferenceTotalChecks`: the actual totals.
  - `scripts/check-voice-recovery.sh`:
    - `VoiceChangeBalanceChecks`: change_voice into a plain 402 and into one with pending billing, with real App objects; get_job then
      GETs the original job and settles by its billing;
    - `VoiceChangeSettleChecks` (2026-11-26): a polled 402 queries the original job; a 402 GET with a final bill of 6.5 settles at
      6.5; no final bill keeps the 9 and reports no charge (done, or get_job on the original job); a result without its background
      keeps the 9 until get_job reads the bill; after a 402 GET with a bill, get_job's `spent_today_credits` is read after settling;
    - the voiceover's budget stop: its options, the numbers read at the refusal, its own resume;
    - the mid-voiceover fee over the limit, with both ways (`FallbackFeeChecks`).
  - `checks/sky-studio-wiring/daily-limit.sh` pins:
    - one builder for each refusal and option (a)'s advance question;
    - the panels' note and its in-place popover, and the sheets leaving the race to the note;
    - the voiceover's refusal-time numbers and the six paid jobs;
    - no constant accepted flag (the voice change's is its job id), the voice change settling only by a final bill and reading a
      refusal's bill, the booking's day key and the one-write settlement, and no day worked out from a reservation's date.
  - Rule: [Sky Studio jobs](../architecture/sky-studio-jobs.md) section 11.
- Picture transitions: `scripts/check-mcp.sh` → `TransitionReportChecks` preserves 1.042 seconds when both handles suffice,
  reports shortening limits and reasons, and preserves legacy overlapping seams; `scripts/check-video-fade.sh` checks the
  rendered brightness and total length in both pipelines (`LongCrossfade.swift`). Rule: [Transitions](../architecture/transition-handles.md).
- Automatic canvas changes with linkage: `scripts/check-parameter-limits.sh` → `CanvasLinkageChecks` calls the real `perform`
  when deleting the first V1 clip and rippling a portrait clip; text, shape and framed V2 movement, deleted-host cleanup,
  linkage counts, preserved geometry, magnet/linkage on and off, and one-step undo/redo. `checks/MCP/canvas-wiring.sh` pins
  magnet → linkage → reframe. Rule: [linkage](../architecture/timeline-linkage.md).
- A canvas change keeps every clip's shape: `scripts/check-mcp.sh` → `CanvasReframeChecks` (the walkthrough's 9:16 fill on 16:9 is not
  stretched and keeps x / y / scale, switching back restores it exactly, a corner picture, size keyframes, an auto canvas, the
  set_canvas reply's `reframed` / `no_longer_fill`); texts and shapes keep their pixels and proportions against the short side, come
  back on the way back, and the reply lists them in `reframed` / `off_frame` (`CanvasOverlayChecks`); `CanvasPresetChecks` covers all three native presets on landscape/portrait and auto 4K/720p
  round trips, snug wraps, typing afterwards, manual widths, clamping and width-only replies; wiring in
  `checks/MCP/canvas-wiring.sh`. Rule: [预览自由变换](../architecture/preview-free-transform.md).
- Does the picture cover the frame (`fills_frame`, `fill_scale`, `fills_except`, look's `uncovered`): `scripts/check-mcp.sh` → `PictureCoverageChecks`
  (the geometry against an independent pixel-centre bitmap over 1,092 turns / sizes / offsets) and `ClipCoverageChecks` (the walkthrough's
  turn and drift, flips, crop, keys, a spring's dip, look with V2 / hidden / transparent / gap / wipe / transition / rise); wiring in
  `checks/MCP/coverage-wiring.sh`; real preview frames against the same geometry in `scripts/check-preview-composition.sh`
  (`RotatedPictures.swift`). Rule: [预览自由变换](../architecture/preview-free-transform.md).
- add_clips tracks and made sound effects (2026-11-17): `scripts/check-mcp.sh` → `TrackLandingChecks` (an audio clip on a taken or
  hidden named track opens another new track, never one with content; 13 crowded new_audio clips; A1–A7 in one call in any order,
  no gaps; video lifts noted; the `track` adjustment), `SoundEffectChecks` (every preset renders at 0.05–0.3 s, a trap ends the
  self-test; every file ≥ max(duration, 0.1 s) and placeable, also with `hit_at` 0; `audibleEnd`), `ParameterLimitChecks`
  (`sound_effect.volume_db` in range is no adjustment, dB noise cleaned, the limit never rounded). On real App objects
  `scripts/check-parameter-limits.sh` → `checks/ParameterLimits/AddClipsChecks.swift` (the same through `addClips`: files, probe,
  one undo, a planted version-1 click not reused, a failed call leaving no files; the trap scenario runs last). Rules:
  [AI interface (MCP)](../architecture/ai-control-mcp.md) section 4 items 2 and 43, [synthesized sound effects](../architecture/sound-effect-synth.md).
- 文件 listen 的显式区间（`listen` 给文件 + `source_in` / `source_out`；在 `scripts/check-mcp.sh` 里，本机现造一小时的稀疏 WAV，不用用户的素材）：
  读得对不对、有没有界在 `ListenRangeChecks` —— **数的是被测的那一次文件 listen**（`ListenReadTally`，账 `MediaReadAudit` 绑在这次调用上）：恰好起一个 reader、
  它自己的 `timeRange` 就是请求的那一窗、这次调用起的 reader 原生一共交出的帧数不超过这一窗、一次都没向 `WaveformStore` 要整文件波形、没起节拍的读取；
  多出来的读取一登记，这次调用当场停掉、判红；没给区间的短文件 listen 记到一次节拍读取（证明登记点是活的）；since 2026-11-17 it is one bounded reader from 0 and no
  whole-file waveform (a direct waveform request proves that registration point alive). listen's true peak and loudest frame (an 80 s clip's hit to the frame, a 12 kHz
  crest between samples, a clip's gains and speed, window edges): `ListenPeakChecks`.
  怎么结束在 `ListenReadEndChecks`：截止时间早就过了的不排队不开读；排队中的超时 / 取消先等 `queued` 探针（没排上队就结束的那一轮放长四倍重来），
  没人恢复调用方就等满 40 秒判红；读到一半的先等 `started`、读取体停住，等 `stopRequested` 再往下读。reader 在哪个队列收尾在 `ListenReaderLifecycleChecks`。
  期限（40 秒、整组 300 秒）只拦卡死。规矩见 [阻塞的媒体读取](../architecture/blocking-media-reads.md)「回归」，
  反向验证见[案例](../bugfixes/2026-11-13-listen-range-checks-timed-out-under-load.md)和它的「后续」。
- AI 录屏的接线（扫描守卫）：AI 起的录制不开系统选择窗口、设置页 / 残缺框只给手动的会话、不覆盖、不写手动的偏好、入轨包 `AIUndoGrouping.step`、
  录制中不把 SrtFlow 摆到前面、丢弃先问且进废纸篓、授权一次运行只请求一次、浮窗在左下角、录制中换工程 / 改帧率先挡、result notices off screen while a take is
  captured (section 16)：`checks/screen-recording-ai-wiring.sh`。The notice itself is laid out at every state of a take by `scripts/check-screen-recording-feedback.sh`
  (`checks/ScreenRecordingFeedback/NoticeVisibility.swift`).
  The recording's commit, with real files and the real journal store (`RecordingCommitChecks`, since 2026-11-19): a file that appears at a free name or at the
  sidecar's name after the intent was journaled keeps its bytes, the file takes the next name and the journal names it; a confirmed commit replaces
  ([recording lifecycle](../architecture/screen-recording-lifecycle.md) "文件覆盖与命名" item 5).
- Sky Studio 账号与授权（收费方案第 5 刀；no AI gate since 2026-12-11）：`scripts/check-sky-studio.sh`（`check-all` 第 2 组，不碰网络、不碰钥匙串）：Key 的整理与钥匙串那一条的名字、机器号钉死一组值（盐改了就红）、`/me` 照合同里的样例读（带毫秒的日期、读得宽、少了必须的不算回答）、假 URLSession 上的请求（地址、四个头）和三种失败、环境变量只能指到本机、此刻的授权（没有 Key / 没问到过 / 过期按免费版、钟差、往回拨）与什么时候再问、what the licence decides (`GateChecks`, rewritten 2026-12-11: the watermark rule on by default and its testing switch unable to turn it off, the watermark per licence, `skycut_plan` under every licence × problem with no `ai_tools` and no gate wording, how to get Pro kept out of `next_step` on a plain free plan, the export's watermark note, Sky Studio's styles and craft cards needing SkyCut Pro and never "a trial")；接线（地址只在 `SkyStudioAPI`、硬件 UUID 只在 `SkyStudioMachine`、后台不弹钥匙串框、设置和启动接上了、no licence gate and the class of AI paths that settle the licence themselves in `checks/sky-studio-wiring/ai-for-everyone.sh`、导出面板挂着「会带水印」那一行、`export_video` 和 `get_status` 说授权、交任务和取消只经 `SkyStudioJobRun`、认证头只在 `SkyStudioAPI.request()` 写一次）：`checks/sky-studio-wiring.sh`（扫描守卫）。同一个脚本还管**第 6 刀的任务**（`JobChecks` / `JobRunChecks`：`/models`、`/quote`、`/jobs` 发什么读什么、取消的两种结果、`/uploads` 之后 PUT 只带服务器给的头不带 Key、下载成品；`SkyStudioJobRun` 满了等着用同一个 idempotency_key 再交、照 `poll_after_seconds` 问、断网几次不算、停的时候排队中退钱 / 开始了取消不了且接着查到底）和 **generate_media 送 Sky Studio 的那一份**（`GenerationChecks`：种类的词表和 `SkyStudioGeneration` 对账、每种的默认值（目录没给取值时的兜底）、用不上的参数说一句不送、请求体、问句和状态行上的记号、离谁最近的画幅、成品的扩展名）；接线第 9 条钉着生成的把关在建任务之前、Key 不弹框、状态行和 get_job 的阶段与 `skystudio_job_id`。
- 云端媒体：`scripts/check-sky-studio.sh` 验证现行接口 / 任务 / 报价 / 积分 / 配音，`VoiceSlotChecks` 验按池领槽（两个池对上服务器的名单、先来先得、对着假服务器数同时开着的单、429 看 `pool`）；`scripts/check-cloud-media.sh` 验证共用每日账与阶段；`checks/no-legacy-generation.sh` 禁止旧 fal 客户端 / Key / 设置 / 模型和网络路径回来。
  `scripts/check-voice-recovery.sh`（第 1 组）链接真实 App 对象：回任务号之前整段报价一次、每批同一个 `params.plan`、额度 / 服务器拒都在花钱之前停、服务器不答退本机（`StartChecks.swift`）；字幕时间（`TimingChecks.swift`，声音 PR 5：普通旁白合批、字幕是稿子的字、转写不了的预设整段 eleven-v4 / 别的按字数估、转写模型在第一批之前装、装不上再报价）；几批同时交、后交的先回仍照原来的顺序落地、中途换备用之后的批带备用的选择、`fallback_needs_one_time` 之后只补没做成的（`ConcurrencyChecks.swift`，声音 PR 4）；第二批云端成功而本地失败后只恢复已有音频、只补第三批（照记录的选择再报价）、字幕 / 片段不重复、原子入轨撤销与未知单不重放；付过钱的声音不卡死（`PaidAudioChecks.swift`，2026-11-10 审查：繁体稿合批而转写写成简体、长句两片 24 kHz / 44.1 kHz、转写不了的 Mac 上 eleven-v4 的 `words` 用不了按字数估句界、`get_job` 运行中和失败后带 `voice.note`），纯值的一半在 `scripts/check-sky-studio.sh` 的 `VoiceSplitChecks`。
  `scripts/check-sky-studio.sh` 的 `VoicePickChecks` 对着目录快照认声音（默认 gemini:Charon、角色只认 voice_roles、英式男声、本机退档按性别）。
  声音库（声音 PR 6）和全部权限下的长期授权（声音 PR 7）：`scripts/check-sky-studio.sh` 的 `VoiceLibraryToolChecks`（列出来的、令牌绑的身份、`SkyStudioJobGate` 的授权 / 一次性费用 / 删除在 `.ask` / `.standing` / `.once` 下、错误的话）、`VoiceStandingNoticeChecks`（打开全部权限时那段说明：价目照目录快照、授权那句和 Sky Studio 的一字不差）、
  `scripts/check-voice-recovery.sh` 的 `LibraryChecks`（真 App 对象：建声音先问授权、删除按模式、设计、用声音库的声音配旁白的一次性费用、声音库用不了不退本机）与 `FallbackFeeChecks`（旁白中途备用要先建 MiniMax 版：get_job 问价、普通 resume 留着这一笔、`skip_one_time` 照原来的模型重试、令牌按报价记账起 `voice_enroll` 再 `generate_missing` 读完）与 `StandingChecks`（全部权限 + 长期授权什么都不问、没有就问一次并补记、Sky Studio 拒了再问、set_settings 记 / 撤、升级补记）、
  `checks/sky-studio-wiring/voice-library.sh`（`checks/sky-studio-wiring.sh` 第 11 节 source 进来：`consent: true` / `standing_grant` 只在放行之后造、长期授权只经 `SkyStudioVoiceStanding`、改模式的地方都告诉它、`/voices` 路径只在一处、没有服务商 id 的样子）。
  `scripts/check-mcp.sh` 的 `ProviderChecks` / `SkyStudioVoiceChecks` 验证清单、旧标记兼容、参数名、本机选声、词时间（克隆参考录音的 WAV 见下一条）；`SkyStudioVoiceChecks` 还查 add_voiceover 的名片必含 / 说明书必含，名片上限、固定说法、参数说明和主题的分节和试点的五个一起在 `GuidePilotChecks`，会问就收 `confirm_token` 在 `ArgumentCheckChecks`；`scripts/check-keychain.sh` 是本机真实钥匙串回归，不在 CI 里。
  免费端到端在 `scripts/gui-smoke/sky-studio/`，见 [GUI 冒烟流程](../testing/gui-smoke-testing.md)四之八；共享客户端在 `scripts/gui-smoke/mcpclient.py`，断线 / 坏协议必须显式失败。
- 声音库的收费单只下一次、账只记一次（2026-11-11 审查之后）：`scripts/check-voice-recovery.sh` 的 `LibraryOrderChecks`（真 App 对象 + 会排队 / 去重 / 改价 / 退款、
  实扣不等于上限的假 Sky Studio：设计连按只下一单、同一份再起回开着的那一单、账按实收、`price_changed` 带新价和下一步、MiniMax 版在建时再调跟着那一单、
  授权那句升版本用新文案再问、临时文件夹只清一天以前的、`QueuedAudioWindow` 出 16 kHz 且能取消; a design whose answer was lost keeps its order and says not to design it again）、`FallbackFeeChecks.repricedChecks`（建的那一单没受理：问题还在、
  记下新价）、`LibraryUIChecks.outdatedStatementChecks`、`PaidAudioChecks.neverMatchesChecks`（每次都切不开的批第二次按字数估）、
  `LibraryRestartChecks`（跨一次重启：旧进程的任务停在下一次问之前、新进程只看盘上的；建 MiniMax 版在建时重启再调不问不记、跟着那一单，
  两单设计重启后读到 Key 就接着跟、按实收 / 退回，交的回答丢了再点头时并成一笔，实收落在预留那一天）；
  `checks/sky-studio-wiring.sh` 第 13 节（拆在 `checks/sky-studio-wiring/voice-library-orders.sh`）。规矩见 [声音库](../architecture/voice-library.md)第十节。
  这项检查每次运行用自己的 bundle id（`…voicerecoverycheck.run<pid>`），几个会话同时跑不共用 UserDefaults。
- 声音库的界面（声音 PR 8）：`scripts/check-sky-studio.sh` 的 `VoiceLibraryUIChecks`（纯值：选择器三组的顺序和预设名单、按这一排的语言取性别 / 样音、说明按界面语言挑、「新建」为什么还灰着、服务器的错误是哪一种）、
  `scripts/check-voice-recovery.sh` 的 `LibraryUIChecks`（真 App 对象 + 假 Sky Studio：Store 的几种样子 / 改名 / 删除再发一次 / 临时链接 / 「声音库变了」，新建声音没勾授权什么都不传、勾了和 `manage_voices` 同一个 key、人声不够当场说、语言预选，设计先问价、按下去过每日硬预算、改字报价作废，录音机，界面上的话）、
  `checks/sky-studio-wiring.sh` 第 12 节（拆在 `checks/sky-studio-wiring/voice-library-ui.sh`：`consent: true` 在对话框里只许勾过之后造、建 / 加 / 删只从一个文件发、设计先过额度再起任务、界面不用确认码、视图不读工程）、
  `checks/project-file-wiring.sh`（语言检测的候选和裁决钉在 `SpokenLanguageProbe`）；出图 `scripts/render-voice-library.sh <输出目录>`（三种界面语言各一套 PNG，**要图形会话、不在 `check-all.sh` 里**，见 [GUI 冒烟流程](../testing/gui-smoke-testing.md)第五节）。规矩见 [声音库](../architecture/voice-library.md)第九节。
- 变声（声音 PR 9）：`scripts/check-voice-recovery.sh` 的 `VoiceChangeChecks`（真 App 对象 + 假 Sky Studio `VoiceChangeHTTP`：落地的规则、先报价后上传的单声道 WAV、一次 `voice_convert`、`target_language` 什么时候带、收费之前停下来的几种、一步撤销 / 重做、这一段没了 / 工程换了只留文件、没做成退回、结果不明不重交、面板背后的那一份; `VoiceChangeDirectChecks`: the direct change (`skip_separation` in the quote and the job, one new track, one undo) and `separation_failed` (nothing lands, only the separation on the books, the localized line, the panel's direct retry)）、`scripts/check-mcp.sh` 的 `SkyStudioVoiceChecks`（名片、说明书、地图）、`checks/sky-studio-wiring.sh` 第 14 节（拆在 `checks/sky-studio-wiring/voice-change.sh`：两个入口同一条路、先过预算再起任务、不用确认码、落地一次 perform、块只写目标、面板不读工程）、`checks/MCP/router-wiring.sh`（落地那一下包在 `AIUndoGrouping.step` 里）；免费冒烟 `scripts/gui-smoke/sky-studio/voice_change.py`、出图 `scripts/render-voice-library.sh` 的第 9、10 张（**都要图形会话或起测试 App、不在 `check-all.sh` 里**）。规矩见 [声音库](../architecture/voice-library.md)第十一节。
- `manage_voices` 的 `language` 可选（2026-11-11）：`scripts/check-voice-recovery.sh` 的 `LibraryLanguageChecks`（真 App 对象，识别换成假的：不给时识别一次、问句和结果写识别成了什么、照原样带令牌再调建成；识别不出来回 `language_undetected` 和「带上 language 再调」、什么都不传；给了照给的、识别一次都不叫；`add_reference` 同一条路）、
  `scripts/check-mcp.sh` 的 `SkyStudioVoiceChecks`（只有 `action` 必给、参数说明和 `create` 一节照可选写、有一个例子不带 `language`）、
  `checks/sky-studio-wiring/voice-library-ui.sh` 末尾一段（识别只有 `SpokenLanguageProbe` ← `VoiceSampleLanguage` 一份、只许对话框和 `manage_voices` 用；工具里不许再当必填、识别在做参考录音之后问授权之前）。规矩见 [声音库](../architecture/voice-library.md)第八节第 3 条。
- 克隆的参考录音：`scripts/check-mcp.sh` 的 `VoiceReferenceChecks`（挑段的纯值规则、门限 0.0056 的合同、坏采样记 0，和照规矩直写的穷举对账）与 `VoiceReferenceFileChecks`（现写 44.1 kHz / 48 kHz 立体声 / AAC / 32 位浮点素材真走 `VoiceReferenceSample.prepare`，把写出来的 WAV 按字节读回来；含贴着门限的样本、浮点刚过门限而量化后不够的样本、带 NaN / ±Inf 的样本），扫描守卫 `checks/MCP/voice-reference-wiring.sh`（门限单独写死、不借 `AIVoiceLevel`）。真 App 对象上的那几条（克隆只传一次、人声不够在报价之前拒）随 `clone_from` 在声音 PR 3 删了，建声音的真 App 检查跟声音 PR 6 加。规矩见 [声音库](../architecture/voice-library.md)。
- 视频 upscale：`scripts/check-upscale.sh`（`check-all` 第 2 组，要 ffmpeg 造带声音的素材，不碰网络）：范围（三选一、余料、对齐、夹住、一次最长 30 秒放不下先少留余料）、
  Sky Studio 的档位（`/models` 读成 `UpscaleTier`、能升到哪几档、上限、送不送得了）、起名落盘、封回原声的参数、真裁一段、流水线对着假 Sky Studio 走全程（裁 → 探 → `/uploads` + PUT →
  `/jobs` → 等 → 下载 → 封声 → 落盘记实收的积分；整个 mp4 直接上传、排队中停下替它取消、被拒没有文件）；接线在 `checks/sky-studio-wiring.sh` 第 8 条。
- 时间线复制 / 剪切 / 粘贴：拿什么、换新身份（除了 id 每个字段照抄）、粘到哪（撞上往上抬、几组保住上下关系、
  声音各找一条、链接组换新号、文字 / 滤镜 / 字幕句各自的行规矩），外加分割不丢字段、分割后链接组一对还是一对：
  `scripts/check-timeline-clipboard.sh`；接线（编辑菜单三项、右键菜单、落点鼠标优先含 Finder 文件、标尺不算轨道、
  剪贴板只有一套且不写纯文本）：`checks/timeline-clipboard-wiring.sh`。
- 静帧真实编码，图只解一次、缩一次（数 ffmpeg 报的解码次数；多出来那 119 帧的耗时和同一次运行里产物尺寸的小图比、上限 2.5 倍或多 0.25 秒，规则自检钉着 CI 慢 runner 的数、1.2 倍抖动不红、6 倍退化红），以及透明的图（哪张算用到了透明、预乘的 ProRes 4444 + 灰度遮罩的真产物、按图挑缓存名、老缓存不再认）, and a transparent still being one encoded frame shared by 120 samples (`SharedFrame.swift`: identical ffmpeg frames to writing
  every frame under export-style trims and identical AVFoundation decode, one frame big, layouts the rewrite does not know refused and
  left untouched, six factory conversions at once), and the launch rewrite of old every-frame stills (`CacheSweep.swift`: ffmpeg's three
  chunk layouts become one frame that decodes the same; other names, a matte, a subfolder, a link out, differing frames, a cut-off
  file stay byte for byte; a second sweep does nothing)：`scripts/check-still-clip-encode.sh`。
- 翻译配对预检与接线：`scripts/check-translation-preflight.sh`。
- 音频库清单：解析的宽容边界（不认识的字段忍、单条坏数据跳过、**版本号更高整份
  拒绝**）与双语搜索（中英都能命中同一个 tag、多词是「与」），以及音效清单的 `title_zh` / `hit` / `owned` 不署名 / 按中文标题搜：
  `scripts/check-audio-library.sh`。
- 音效目录（`scripts/audio-library/sfx-catalog.tsv`：id 连号永不改、来源唯一、中英标题、tag 都在词表里、来源方）：
  `checks/sfx-catalog.sh`。
- 压缩 / 烧录记住的设置和字幕样式在队列创建时读回来（不挂在页面的 `onAppear` 上），剪辑页和 AI 的字幕样式都经
  `subtitleStyle(appWide:)`（工程自己的样式优先）：`checks/encode-settings-memory.sh`。
- 构建日志不得被吞：`checks/no-swallowed-build-output.sh`。Since 2026-12-10 also `swiftpm build|run|test … >/dev/null`, the
  helper's form (`scripts/swiftpm.sh`); red on a temporary script with it, green once removed.
- CI 的 `.build` 缓存：key 和 restore-keys 带检出目录（`github.workspace`，仓库改名 / 换目录后不捡旧目录编的缓存）、工具链指纹和提交;
  one full-App cache for every shard (`-app-`, never the shard number; the first restore key is the key without the
  commit, any other one a prefix for the same checkout and toolchain), restore and save separate with the same key,
  saved on main only by the shard with the dedicated App build in the step right after it, file times set from content
  before compiling (`scripts/ci-stable-mtimes.py`): `checks/ci-build-cache-key.sh`；
  按内容设的时间比上次编译早时照样重编（不拿旧目标文件测新代码）、新 checkout 放回 `.build` 重编 0 样，在小包上真走一遍：`scripts/check-ci-build-cache.sh`。
- CI 的「只改了文档」快速通道（`scripts/ci-docs-only.sh` 判：只有 `docs/` 和根目录三份说明才算，改名算删旧加新；是就只跑扫描守卫）
  只在真的只改了文档时走、每一步重活都看判断的结论、触发条件里不许有 paths（必需的 check-all 会永远等不到结论）：`checks/ci-docs-only.sh`。
  Since 2026-11-20 it also runs its cases again with `GITHUB_REF=refs/heads/main` (a push, the slot's dispatch), so a
  case that inherits the run's GitHub variables fails on every run, not only on main
  ([case](../bugfixes/2026-11-20-ci-docs-only-check-red-on-main.md); red with the old `classify_repo`).
  Since 2026-12-10 it also pins `--code-id` (the code marker's id) to the same whitelist: a commit changing one path keeps
  its parent's code id exactly when the classifier calls that change docs-only (docs, the root files, `AGENTS.md.orig`,
  `xdocs/`, scripts, workflows, `Package.swift`, a quoted non-ASCII doc), a mode change or a move into `docs/` changes
  it, main's run gets an id rather than the main-run `false`, and a missing commit prints nothing. Red with the filter
  removed, with a whitelist of its own, or with the mode after the main-run answer. Every case also runs with
  `core.quotePath=false` and `=true` (set through git's environment for that run only), and every git call that lists
  paths in `scripts/ci-docs-only.sh` and `scripts/ci-verified-tree.sh` must pin `-c core.quotePath=true`: red with the
  classifier's `git diff` unpinned, even when written to dodge that scan.
- 合并之后 main 上那一轮「树已经验过就不再跑检查」（`scripts/ci-verified-tree.sh` 判：认的不是 `verified-tree-<树>` 这个 artifact，是上传它的那一轮的记录）
  只在真的验过时走：判断本身的用例（临时仓库里真的合并提交 + 假的 `gh`，每个用例只改一个事实：不是 push、开关关了、不是合并提交、没有 / 过期的记号、
  接口出错、别的头提交、fork、别的 workflow、不是 pull_request、没跑完、红了 / 取消了、别的仓库、超过 24 小时）、跑检查的每一步都写成 `verified != 'true'`、
  备缓存的几步只在第 1 组做、编 App 不看它、判断那一步紧跟「只改了文档？」、记号只在 PR 那一轮的汇总 job 最后留、token 有 `actions: read`：
  `checks/ci-verified-tree.sh`。规矩和上线后看的数在[构建与打包](../build/build-and-packaging.md)「CI」一节。
  The same guard pins the workflow's `concurrency` block word for word: PR runs keyed by PR number, pushes to main by `github.ref`
  (a new merge cancels the older main runs), a re-run (`run_attempt` > 1) by its commit, `cancel-in-progress: true`, no job-level block.
  It also constructs a docs-only merge after concurrent code lands: both push gates must return false, even with a
  matching scan-only PR marker, when no green full run tested the code it inherits. Docs-only PRs keep the fast path;
  code merges keep full-PR exact-tree reuse.
  Since 2026-12-10 (docs-only merges short with a code marker; `checks/ci-verified-tree/docs-merges.sh`): real histories
  whose runs leave the markers checks.yml leaves. Full for the 2026-11-17 gap (a code merge on a moved main, its main
  run cancelled), a chain on such a code merge whose docs merge's full main run was cancelled or red, docs scanned on
  another tree (main moved by code or by another docs merge), a workflows PR merged by hand on a moved main or a batch
  (landed whole or stopped after its first member) whose main run was cancelled or red, and a code merge with a code
  marker but no exact-tree marker; short for the common case, a chain, a slot test on the current main, once a full
  main run passed, and for a merge adding `docs/中.md` (a quoted path, so code: its exact tree is enough) under
  `core.quotePath=false` and `=true`. The code marker's run one fact at a time: red, cancelled, running, another
  workflow, repository or head repository, a fork, another head, expired, older than 7 days (30 hours counts), a
  batch's test, `merge-slot/pr-7-draft` or `merge-slot/pr-` (digits alone after the prefix), a dispatch off the slot, a
  push off main, the listing or the run unreadable. The writer (`checks/ci-verified-tree/code-marker.sh`,
  `scripts/ci-verified-code.sh`) on job records: an id only when every shard's 「Run checks」 succeeded in the attempt
  (a re-run's copied jobs included), none for a fast lane, a short main run, one shard alone, a missing, doubled,
  out-of-range or failed shard, another shard's step, no step, a batch, `pr-7-draft` or `pr-`, a dispatch elsewhere or
  an unreadable record; and the summary job's code-marker steps after the gate, the file naming the producing run and
  attempt, the API step and both uploads limited to a minute with continue-on-error. Reverse verification: removing
  the code proof turns the 2026-11-17 case red, as does the script from before that fix; main's script from before
  12-10 turns the short cases red; each of 17 other mutations of the decision, the writer and the workflow turned it
  red, and in fix round 1 (2026-12-10) so did unpinning its `git diff`, a prefix-only slot match in either script,
  each missing or longer step limit, and a file without the attempt.
  Since 2026-11-20 (the merge slot): the slot's dispatch on main counts as a main run in both gates (never docs-only);
  a slot test run's marker counts only when its head commit has exactly the merge's parents, and not from a dispatch
  on another branch, a red run, a commit that can't be read, another head or another main; the summary job leaves
  markers for pull requests and the slot's test runs. Reverse verification: each of those turned red when broken.
  Since 2026-11-26 a batch's test run (its commit's parents: main, then several heads) never counts, so main runs in
  full after a batch; red when the parents are compared only at both ends.
- The merge slot (2026-11-20): `python3 checks/MergeSlot/MergeSlotChecks.py` runs `scripts/merge-slot.py` against an
  in-memory GitHub (`checks/MergeSlot/FakeGitHub.py`, no network). It merges only after a green run on the exact tree:
  the PR's own run while main hasn't moved, else its own test on `merge-slot/pr-<N>`, a green re-run of it, or a green
  test whose marker upload failed. One test at a time, oldest label first. Red, cancelled, a conflict, a red head, a
  draft, a fork or three refusals send the PR back with a comment; a pending head waits while the next goes. A human
  merge, a new head, a last-second main move, or GitHub's own test merge staying on the old main (2026-11-20,
  [case](../bugfixes/2026-11-20-merge-slot-waits-for-stale-test-merge.md)) means testing main + head again, never merging; a PR
  changing `.github/workflows/` leaves at once with the by-hand path, since the token can't write those files
  ([case](../bugfixes/2026-11-20-merge-slot-cannot-write-workflow-files.md)); closed PRs'
  test branches are swept. It also pins `merge-slot.yml` (triggers, one waiting job-level slot, permissions, main's
  script only) and `checks.yml` (takes the slot's dispatches, skips every shard on other refs). Reverse verification:
  24 mutations of the script each turned it red. Rules: [build doc "Merge slot"](../build/build-and-packaging.md).
  - One PR under test at a time (2026-11-20, [case](../bugfixes/2026-11-20-merge-slot-tested-two-prs-at-once.md)):
    slot tests last 12 polls (longer than the ten-minute window) and can be listed late. An older PR turning green
    during a younger one's test, the workflow's next job arriving mid-test, and two tests left running by an older slot
    never overlap, and the PR tested first merges first. Red with the slot from before the fix and with each of five
    mutations of `holder()` / `serve` (run with `PYTHONDONTWRITEBYTECODE=1`: an in-place mutation of the same size can
    otherwise run a stale `__pycache__`).
  - Batches (2026-11-26, `checks/MergeSlot/BatchCases.py`, `scripts/merge-slot-batch.py`): two ready PRs are tested in
    one run on a commit whose parents are main and their heads in label order, both merge in that order, main ends on
    the tested tree and `checks.yml` runs on main once; one ready PR, or one next to a PR whose check is still running,
    is tested alone as before; at most four in a batch (six ready: four, then two). A PR that conflicts only with the
    one before it waits without a comment and is sent back once it conflicts with main; one that conflicts with main
    alone is sent back at once; partners with a red or running check don't join. A red batch tests each member alone
    from the oldest (four runs for three PRs), sends back only the culprit, the workflow's next job carries that on,
    and its branch goes once the members are done. Any member pushed, unlabeled, closed or made a draft, or main moved
    by a hand merge, mid-run: the run is cancelled, nothing merges from it, and the next test waits until it has
    stopped. The next job carries on mid-run (the batch branch isn't swept), mid-merge (finishing the merged member
    the stopped job left without its comment), or with a batch built but never dispatched; a green batch run a day old
    merges nothing; GitHub's own failure is re-run in place; a run past three hours is cancelled and its members tested
    alone. A PR whose own test holds the slot and must be redone is never batched.
  - Landing a batch (2026-11-26, `checks/MergeSlot/BatchLandingCases.py`): all or nothing. A member pushed, unlabeled
    (the lead too), made a draft, retargeted, closed, merged by hand or with its `check-all` re-run red, or main moved,
    after the green run and before the first merge: nothing merges from that run and the rest is tested again; a
    member merged by hand on a moved main isn't taken for the batch's own merge. The rare path: #2 pushed or closed
    between two merges, a head pushed in the second before its merge (the pinned head is refused), a hand merge
    between two merges or in the second before one, or a third refusal after a merge stop the batch there; each member
    left out is told why, and `checks.yml` runs on main once, after the part that landed. A refused merge waits a poll and merges on the next try; only refusals a
    poll apart count; the third sends the member back, and before any merge nothing lands. `checks.yml` runs on main
    once per batch: not during a refusal wait, not again in the next job. A job that stopped after the last merge is
    finished off though nothing is labeled any more: main's run, the member's comment and branch, the batch branch.
  - Every scenario checks that no two tests overlap; that each landed tree was tested by a green run or belongs to a
    batch that landed from it to its end (part of a batch only in the scenarios that inject the rare path, and then each
    member left out was told why); and that `checks.yml` ran on main once after each landing, never between a batch's
    merges or before any merge. The last-second hand merge, which lands an untested tree (the known window), checks its
    comments and main's run itself. Reverse verification: 46 mutations each turned it red (build doc "Merge slot");
    `checks/ci-verified-tree.sh` also turns red when a batch run's marker would make main's run short.
  - Since 2026-11-20 the same check runs `checks/MergeSlot/InfraRerunCases.py`: the verdict of `scripts/ci-infra-rerun.py`
    on runs whose jobs are built from checks.yml's own step names and GitHub's own messages (`FakeJobs.py`). Re-run: a
    shard or check-all that never got a runner, a runner lost or shut down during a setup step that was the last to
    start. Never re-run, alone or next to those: a failed check, App build or benchmark, a runner lost during a check,
    the App build, the docs-only scan guards or the perf ratchet, a timeout inside a check or in setup, a setup step
    that failed by itself or was cut off while the job went on, a newer push, a person, a failed step's message next
    to GitHub's, a job without any message or with only "The operation was canceled.", check-all failing at the
    website step, a fork, a moved branch, a newer run on the branch, a third attempt. Late events and two re-runners
    racing re-run once. The slot re-runs such a head run or its own test run instead of sending the PR back, merges
    after the green re-run, and sends the PR back after two re-runs, on a check's failure (never re-run) or when GitHub
    refuses the re-run. Pins: `SETUP_STEPS` name steps of checks.yml, in its order, whose commands run no check;
    `rerun-infra.yml`'s trigger, `if:`, permissions, main-only checkout and arguments. Reverse verification: 25
    mutations of the verdict, the slot, `rerun-infra.yml` and checks.yml each turned it red. Rules: [build doc
    "CI"](../build/build-and-packaging.md).
  - Since 2026-12-05 (B97, [case](../bugfixes/2026-12-05-merge-slot-label-runs-blocked.md)) the same check runs
    `checks/MergeSlot/WaitScriptCases.py`: `scripts/merge-slot-wait.sh` under `/bin/bash` against a fake `gh`
    (`FakeGh.py`, its `--jq` through the real `jq`; the check fails without `jq`), only the fake and the system folders
    on `PATH`. With no run of the slot active it dispatches `merge-slot.yml` on main once, at the second poll; a run
    active at the second poll that ends before the third makes the third dispatch; a queued, in_progress, waiting,
    pending or requested run anywhere in the list stops it; the first poll, a failed run list, a failed `pr view` and
    an unlabeled PR never dispatch; a failed dispatch isn't tried again in that call; exits 0, 1 (with the slot's
    comment), 2 and 3 stay. `merge-slot.yml`: `pull_request` with `types: [labeled]` only, its `if`, and
    `pull_request_target` nowhere in the file, comments included. Red with main's workflow and wait script (11
    failures) and with each of 16 mutations (build doc "Merge slot").
- `checks/` 顶层的每一条扫描守卫都在 `scripts/check-all.sh` 里（CI 只跑 check-all 列着的；check-guards 按通配符跑，漏进 check-all 的本地照样绿）;
  every run_check command exactly once; every `scripts/check-*.sh` named by check-all or a workflow step, or listed
  in the guard as deliberately local (graphical session, real keychain), and every `*Checks` executable and
  `checks/*/*Checks.py` named by check-all; full-App checks (the plain build, scripts that link
  `SrtFlow.product/Objects.LinkFileList`) only in shards 1–3; the playback start benchmark and the preview perf
  ratchet once each, after the dedicated App build in its shard: `checks/check-all-shards.sh`. Reverse verification
  (2026-11-20): a duplicated line, a dropped script / `SrtFlowCoreChecks` / `SmokeClientChecks.py`, a full-App check
  in shard 4, the plain build in shard 5, a graphical step removed or moved to shard 2, no or two App build steps and
  an orphan script each turn it red. The same guard pins `continue-on-error: true` on every `actions/upload-artifact`
  step: an upload is a diagnostic ([case](../bugfixes/2026-11-20-ci-artifact-upload-fails-green-shard.md); red on the
  workflow before the fix, on either shard upload or the marker upload without it, and on a new upload without it).
  Since 2026-12-10 the plain build and the `--product SrtFlow` builds count in the helper's form too (`swiftpm build`):
  `origin/main`'s guard read the converted scripts as 12 full-App checks instead of 14 and stayed green with the plain
  build moved to shard 5; this one is red there.
- 「连接」AI 客户端时第一次改配置前存的备份，一建出来就和原文件同样的权限（只有 `AIClientConfigWrite` 写 `.skycut-backup`、`AIClientSetup` 经过它）：
  `checks/client-config-backup.sh`；行为（600 的备份还是 600、照原文件不一律 600、链接按目标算、再改不动备份）在 `scripts/check-mcp.sh` 的 `ConfigBackupChecks`。
- Connect AI's Doubao Work tile (2026-12-05, [case](../bugfixes/2026-12-05-doubao-verified-without-its-connector.md)):
  `scripts/check-mcp.sh` → `ClientSetupChecks` (seven tiles; either Doubao app, by bundle id or name, shows the one tile;
  only Doubao's `McpHelperWorker` in either app attests, never `AgentInfraService`, `file_utils_host`, the app's other
  executables, shells, interpreters or a worker outside Doubao; only a successful `get_status` with a Doubao host verifies,
  no name a client gives itself; a real Doubao host survives the session stamp and the bridge's encode / decode; "Copy
  program path" quotes a path with a space) and `ProtocolChecks` (the real helper, run by a client named "doubao", "Doubao
  Work" or "豆包", forwards no host); the scan in `checks/MCP/router-wiring.sh` pins that only the router verifies, only
  through `request.host`, and that the helper's host comes only from `MCPLocalClient.doubaoHost`. Reverse verification
  (2026-12-05): four sabotages, each red (the scan; 6, 3 and 10 checks); a stamp that drops the host turns the round trip
  red.
- DMG 安装引导的接线 / 模板：`checks/dmg-packaging.sh`；真实组装、挂载和 Retina 背景：`scripts/check-dmg.sh`。
  The background check also requires the drag hint's icon copies to show ink, without pinning the icon's colours (a
  blank icon, transparent or cut off early, is red). Without a path, `check-dmg.sh` runs a copy of the builder with no icon
  source, an unreadable one and a cut-off one: each must stop it, naming `packaging/icon-source-1024.png`.
- User and release builds signed with the pinned Developer ID, the hardened runtime and notarization only through
  `scripts/signing/` (since 2026-11-26): `checks/release-signing.sh` and its sections in `checks/release-signing/`. It scans the
  build scripts' order (profile check before the compile; app signed and notarized before the DMG; DMG signed, then
  notarized; the Beta signed, then notarized), the one signing command with `--options runtime`, the timestamped identity
  only when `signing_mode` says developer-id, entitlements only on the app, the pin (one SHA-1), the team and the notary
  profile name, notarytool only with the keychain profile (never a password), staple, `stapler validate` and Gatekeeper's
  verdict. It feeds `signing_mode_from` listings (pinned valid → developer-id; expired pin, another certificate of the team →
  refused with the right advice; other teams only or nothing → ad-hoc), checks `packaging/SkyCut.entitlements` against
  Info.plist's usage descriptions (no `com.apple.security.cs.*` exception). Steps are matched as whole lines (commented out
  or made conditional is red) and every failure branch must end the run. With stub `security`, `xcrun` and `codesign` it
  runs the real scripts: they refuse a failing `security`, an expired pin, no Developer ID without `SKYCUT_ALLOW_ADHOC=1`,
  an unusable notary profile and another leaf certificate; with the opt-out `sign-app.sh` signs a fixture app ad-hoc
  (runtime on all four pieces, entitlements on the app only, stray code refused). The older sections stay:
  录自定义区域请求授权之前先删钉着旧签名的记录、`tccutil` 只在一处、文案不再叫人「关掉再打开」. Reverse verification (48
  sabotages after the FBS1 review, each red): [the Developer ID report](../reports/2026-11-26-developer-id-signing.md).
- Moving SkyCut from the installer disk into Applications (2026-11-26): `scripts/check-move-to-applications.sh`.
  - **Scans**: the offer first in `applicationDidFinishLaunching` and the AI channel only after it; the launch performing the
    flow's decisions (the live running probe before asking and in the mover, Not Now carrying on, `NSApp.terminate` only
    where the end says the launch stops); the AI helper's launches marked `SRTFLOW_AI_LAUNCH=1`, the name the rule reads;
    Connect AI and both setup copies refusing from the disk; the eject waiting for the process and never using `-force`;
    no administrator rights.
  - **The rule**: 26 cases (disk image and translocated paths ask; `/Applications`, `~/Applications`, `dist/`, `.build`,
    `/tmp`, temporary folders, other bundle identifiers, an AI-started launch, `SRTFLOW_*` and `CI` never do), plus Connect
    AI's `runsFromInstallerDisk`.
  - **`MoveToApplicationsFlow`'s decisions**: a running app there gets the running alert, not the question; Not Now carries
    on; only the image SkyCut ran from the top of is ejected; a launch that quits never carries on.
  - **The alerts' buttons**, built for real: Return moves, Escape answers Not Now / OK, the running alert's one Quit.
  - **`AppBundleMover`** against scratch folders with ad-hoc signed fixture bundles. An empty destination: in place,
    `codesign --verify --deep --strict` and the original's requirement pass, no quarantine left. A stopped app of that
    name goes to a scratch Trash, and another build fails the requirement. Each of these leaves the old app in place (in
    the Trash only when it couldn't be put back) and no staging folder:
    - a running app, before the copy or started during it;
    - an unwritable folder;
    - an unreadable file that breaks the copy off;
    - a tampered original, or a copy of another build;
    - a Trash that refuses;
    - a failed install, with and without putting the old app back.
  - **`RunningBundleProbe`** on real processes (copies of `/bin/sleep`): only a helper running is not open, and the move
    goes ahead over it with the live probe (the helper still running); the app's `Contents/MacOS/` executable running is
    open, by any letter case, until it exits, and the move is refused; a sibling folder's app doesn't count.
  - **`InstallerDisk`** on real scratch images: compressed read-only ones, HFS+ like the installer and APFS, are found with
    their mount point and whole disk; a writable one and a folder are not. The eject waits for the given process, then the
    whole image is gone (polled in `hdiutil info`: the volume goes first).
  - **Reverse verification** (2026-11-26): every sabotage of round 1 and round 2 is red; a missing zh-Hans or en string
    turns `scripts/check-localization-coverage.sh` red. Counts and runs: the PR. Off-screen images:
    `scripts/render-move-to-applications.sh <folder>` (graphical session, **not in `check-all.sh`**). Rules:
    [build and packaging](../build/build-and-packaging.md) «Installing from the DMG».
- 产品名与代码名（看得见的叫 SkyCut；bundle id、UTType、数据文件夹、钥匙串、AI 通道这些身份沿用 SrtFlow，改了就丢用户的授权、设置和数据）：
  `checks/product-name.sh`。
- 工程不再是单例（全仓没有 `VideoEditProject.shared`、工程只由 `OpenProjects` 建、撤销不退到键窗口、工程代号全 App 一个计数、
  退出问每个工程、录屏落回开录的工程）：`checks/open-projects-wiring.sh`。
- 代码文件的行数上限（超过 600 行就红，老文件只许降不许涨，变短了用 `--update` 改小基线）：
  `checks/source-file-size.sh`。
- shell 脚本里裸 `$VAR` 不许紧跟中文 / 全角标点（bash 会把首字节吃进变量名，
  `set -u` 下当场退出）：`checks/shell-var-boundary.sh`。
- 开着 pipefail 的 shell 脚本里，管道末端不许用 `grep -q`（命中就退出，上游吃 SIGPIPE，
  整条管道判失败 → 时灵时不灵的假红；查变量用 `<<<`，查管道用 `grep -c … >/dev/null`）：
  `checks/shell-pipe-grep-q.sh`. Since 2026-12-03 also a `grep` with a path (`/usr/bin/grep`); a `||` is not a pipe.
- `"$(…)"` 里不许再套带 `{…,…}` 的双引号字符串（CI 的 /bin/bash 3.2 会把它花括号展开、拆成几个词；放在 `[ ]` 里就是 too many arguments、
  `if` 走 else，守卫永远不红 —— 先赋给变量再比较）：`checks/shell-brace-in-nested-quotes.sh`。
- Every shell script parses, and no `${…}` word holds a lone apostrophe: `checks/shell-syntax.sh` (2026-11-27,
  [coding standards](../architecture/coding-standards.md) section 6). The files: every `.sh` file and every file whose first
  line is a bash or sh shebang that `git ls-files` lists (tracked, plus new files not yet added, minus ignored ones); none
  found is red. Each must pass `/bin/bash -n` (bash 3.2, which parses inside `$( … )` only when it runs: a blind spot). No
  non-comment line may hold a lone apostrophe in the word of `${name:-…}`, `:=`, `:?` or `:+` (with or without the colon):
  bash opens a single quote there even inside double quotes, and with two of them the script parses and is wrong. One
  inside a nested `"…"`, escaped or paired in the same expansion passes. Reverse verification (2026-11-27): one apostrophe
  put back into `scripts/write-update-feed.sh`, and main's original, are red on both rules; two such messages on adjacent
  lines, which `bash -n` accepts, are red on the apostrophe rule alone; a file without `.sh` whose `#!/usr/bin/env bash`
  script has an unclosed `if` is red, a python3 one next to it isn't parsed; legitimate forms stay green
  ([case](../bugfixes/2026-11-27-feed-writer-apostrophe-never-parsed.md)).
- 每个 sheet / popover 的内容、每个自建的 `NSHostingView` 都必须套 `.appLanguage()`（SwiftUI
  不把应用内语言带进 sheet / popover）：`checks/presented-views-app-language.sh`。
- 代码里每个 `UTType(exportedAs:)` 都必须在 `packaging/Info.plist` 里声明（没声明的
  类型系统认不出，拖放会被静默拒绝）：`checks/exported-types-declared.sh`。
- 预览性能 ratchet（起真 App 按固定场景数「做了多少件活」，只许降不许涨）：
  `scripts/check-preview-perf.sh`。**CI 独有**：第 1 组里单独一步，要图形会话，**不在
  `check-all.sh` 里**；check-all 只跑它的比对规则自检（`--self-test`）。偶尔会误报退步
  （CI 虚拟机上的已知干扰），认法和处理见架构文档「已知的偶发误报」。每个视图、
  `updateNSView`、Canvas 都接了计数：`checks/preview-perf-wiring.sh`；新写视图漏了计数，
  跑 `checks/preview-perf-wiring.sh --fix` 自动补上。同一个守卫还钉着**时间线上的块不许
  读工程的属性、必须 `Equatable` 且构造处套 `.equatable()`**，以及**订阅播放器时钟的只许是名单里跟着播放头动的
  小视图**（根视图、时间线本体、检查器、素材库、字幕列表都持有不订阅）。
  Since 2026-11-20 each scenario ends with a hover phase (`PreviewBenchHover`, 8 stops on the hover player). Its memory is
  gated as `<scenario>.hover.peakMB`, approved by the user; its counts are reported only.
- `scripts/check-playback-start.sh` uses the real editor, a fresh project and a 4K long-GOP source to measure first sound,
  first motion and sync at onset and one second later, and the longest picture stall and worst skew over the first two
  seconds; scenarios include a rebuilt item, Play right after a click, a resume, Play while hovering and right after a
  hover (`peek-play` / `peek-end-play`: the hover runs on its own player, so no preroll and the common budgets since
  2026-11-20), a click while playing (`play-seek`, since 2026-11-20) and the start after the idle stop. The graphical CI step gates timing and
  one-time preview work; off the hosted runner every launch of every scenario must keep the picture in step (`strict`).
  Local knobs (not used by the gate): `SRTFLOW_PLAYBACK_START_ONLY` / `_REPEAT` run some scenarios repeatedly in one
  launch, `_IDLE_SECONDS` lengthens the idle stop (20 s reproduced the idle start's failures that 2 s hid).
  Hosted budgets come from 25 runs: a slow host's first five launches may fail, the eight with confirmation must pass
  (`test_compare.py` pins the slowest healthy run and the recorded failures). Each scenario is staged from a settled
  pause (since 2026-11-20); a staging timeout names the player's state.
  `checks/playback-start-wiring.sh` checks the Play path and the workflow connection, and that Play never starts the
  sound ahead of a placed, primed picture nor re-seeks the picture under running sound; `scripts/check-player-clock.sh`
  (`SyncedStartChecks.swift`) checks pause, resume and a new item on a real AVPlayer, (`HoverChecks.swift`) that a hover
  on its own player leaves the editing picture placed and Play during or after it starts at once, (`LandingChecks.swift`) the
  start on an output that is not rendering, a click and a drag while playing and drift corrections without a native
  jump, and (`AudioTimelineChecks.swift`) that the benchmark reads the sound across a sliver between audio blocks.
  [Playback start](../architecture/playback-start.md).
- AI 起的导出 / 转写 / 翻译排队（四个入口都经 `AIWorkQueue`、不再回「已经在做」、取消先从队里拿、`get_job` 报 `queued` / `queue_position`）：
  `checks/ai-work-queue-wiring.sh`（扫描守卫）。
- AI 在干活时不让 App Nap 降速、领和还成对（活动断言只在 `AIKeepAwake` 和录屏开关、路由领了紧跟 `defer` 还、任务 `start` 领 `finish` 还）：`checks/ai-keep-awake.sh`（扫描守卫）；计数、重复还、兜底还、真走一次工具调用和任务都还回来在 `scripts/check-voice-recovery.sh` 的 `KeepAwakeChecks`。
- 全部扫描守卫一条命令：`scripts/check-guards.sh`（跑 `checks/*.sh` 每一条，再加 `scripts/check-mcp.sh --scans-only` —— check-mcp 编译之前那一段扫描、连同它 source 进来的 `checks/MCP/*-wiring.sh`，以前只在 CI 上跑得到；推之前必跑；`check-all.sh` 照样逐条跑它们，`checks/check-all-shards.sh` 钉着两边对得上）。
- 本地推之前那一步：`scripts/check-local.sh <相关的检查>`（扫描守卫 + 点名的几项；完整的一遍交给 CI）。本地跑检查的三个入口
  （check-local / check-guards / check-all）在 Rosetta 下会换成原生 arm64 的 `/bin/bash` 重跑自己（`scripts/native-arch.sh`）、
  起检查用 `/bin/bash` 不用 PATH 上的 bash：`checks/native-local-checks.sh`（装了 Rosetta 就真起一个 x86_64 的探针看它换没换成原生）。
  Since 2026-12-10 the same guard pins SwiftPM's build system (section 5; [build doc](../build/build-and-packaging.md)
  "SwiftPM's build system"). `scripts/swiftpm.sh` must still run `swift "${command}" --build-system native "$@"`.
  `checks/native-local-checks/swiftpm-calls.py` reads every file `git ls-files` lists (untracked ones too) in `scripts/`,
  `checks/` and `.github/workflows/`. Every SwiftPM call there either goes through `swiftpm` (its file sources
  `scripts/swiftpm.sh` before the first call, and it gets no `--build-system`) or carries `--build-system native` in its
  own command; another build system is red. In shell code (scripts, workflow `run:` blocks, strings run by `bash -c` /
  `eval`) a call is the driver by name or by path anywhere a word starts (after `xcrun`, `env`, `run_check "…"`, in
  `$( … )`, backticks, continuation lines), a variable named for swift with a literal subcommand, the driver with a quoted
  or variable subcommand, `swift package`, and the `swift-build` / `swift-run` / `swift-test` / `swift-package` tools.
  Text in quotes is a message or a pattern and comments don't count. Python, Swift and heredoc bodies go line by line:
  argument lists such as `["swift", "build"]`, shell strings, and a driver path (`"/usr/bin/swift"`, which needs the flag
  somewhere in its file). The scanner runs its own cases first (`swiftpm-cases.py`: each form red on the right line, each
  mention and pinned form green). `swiftpm-probe.sh` then runs the helper against a fake `swift` under `/bin/bash` 3.2 with
  `set -euo pipefail`: what swift receives, a clean stdout, swift's status, and refusals of a caller's `--build-system` and
  of an unknown command. Reverse validation (2026-12-10) went red for each of these, then green once restored: one
  script's call without the helper, the workflow's "Build app" line without the flag, a temporary Python spawn, the
  helper without the flag, a script that no longer sources it, and the helper given `--build-system swiftbuild`. On
  `origin/main` before the fix the scanner reported exactly the 133 script calls and the workflow line, nothing else.
  Since the first review (2026-12-10, [case](../bugfixes/2026-12-10-swiftpm-default-build-system.md) follow-up), three
  more rules apply (the first two to Python, Swift and heredoc lines too):
  - a direct call carries exactly one `--build-system` and it is `native` (`--build-system X` and `--build-system=X`
    alike), since SwiftPM takes the last;
  - a call carries at most one `--target` and one `--product`, since SwiftPM builds only the last;
  - a shell script asks for the bin path (`--show-bin-path`) only after a build earlier in the same script.

  Reverse validation: each case below went red at its line, and green once restored. Two `--target`s back in
  `scripts/check-upscale.sh`; the Sky Studio smoke and `smoke-env.sh assemble` without their builds; the in-process
  smoke with its build after the bin path; the workflow's build line with a later `--build-system swiftbuild`, and with
  `--build-system=swiftbuild`.
- AGENTS.md 和它指向的索引（Bug 案例索引 `docs/bugfixes/INDEX.md`；since 2026-12-17 also each folder's `INDEX.md`, `docs/must-read.md`
  and `docs/testing/checks.md`）必须是全的、每条一行、只有规定的几种写法，整份读的几份不许再长回去 —— `checks/docs-index-drift.sh`
  （主文件只串起来；名单和数字、逐行认写法、链接对着磁盘、每个代号的那句话、自测和场景分在 `checks/docs-index-drift/` 下，都不单独跑）：
  - **The layout of 2026-12-17** (the user: AGENTS.md is only a table of contents; [文档索引怎么写](../architecture/doc-indexes.md)
    section 2). Every doc outside `docs/bugfixes/` is an entry of its own folder's `INDEX.md` (`docs/<folder>/<…>.md` in
    `docs/<folder>/INDEX.md`, subfolders included), once in all the index files together (`[dup_entry]`: a doc listed in its
    `INDEX.md` and again in AGENTS.md is named at AGENTS.md's line), and a folder's `INDEX.md` lists only its own folder's docs
    (`[foreign_entry]`). A doc only linked from AGENTS.md, the must-read table or another doc is `[unindexed]`, and so are the
    docs of a folder with no `INDEX.md` (the message says to create one). Every `docs/<folder>/INDEX.md` and every doc
    directly in `docs/` is linked from AGENTS.md (`[no_index_link]`). The folder `INDEX.md` files follow the old index
    sections' rules (entries of at most 400 bytes, tables allowed, at most 5 lines besides entries counting the title, no
    link to a case: `[stray_case]`). `docs/must-read.md` and `docs/testing/checks.md` (`FREE_FILES`) follow the free sections'
    whitelist with no per-line limit and must exist (`[missing]`). Dead links are checked in all nine index files, each
    link resolved from its own file's folder. AGENTS.md, the must-read table and the checks have fixed caps (13,000,
    47,000 and 23,000 bytes: `[size]`, `SIZE_CAPS` in `config.sh` with the reasons); a capped file that is missing is
    `[missing]` rather than skipped (no scenario: with today's config every capped file is also one of the required ones).
    AGENTS.md's 「Bug 修复案例索引」 section went, and its rules with it (`[pointer_shape]`, `[pointer_missing]`);
    `--self-test --against` went too (the single-file guard of 2026-11-13 cannot read this layout).
    Reverse verification (2026-12-17, `/bin/bash`): each rule taken out of a copy of the guard, and the self-test run
    against the copy, went red on the scenarios that hold it, and only those: the foreign-folder entry (1 scenario); the
    duplicate check (5: within one `INDEX.md`, AGENTS.md against `INDEX.md`, twice in AGENTS.md, a table row twice);
    counting any AGENTS.md link as an index line again (2); `[no_index_link]` (5: the case index, a new folder's `INDEX.md`,
    a folder's `INDEX.md`, the must-read table, a doc directly in `docs/`); not scanning `FREE_FILES` (7: the fences of
    D6R-12, CRLF in the must-read table, entries moved into the checks and under the table); not reporting a missing
    `FREE_FILES` index (2, exit 2 instead of red); `[stray_case]` outside the case index (5); counting only two scanned
    files as "not empty" (1); resolving links from the root again (48, the baseline among them); reading a folder's
    `INDEX.md` as a free file (81); not enforcing the caps (5: each file one byte over, a new doc, a new case). With the guard
    restored, all 238 pass.
  - **The fix round after Codex's review** (2026-12-17, report CXSLIM1;
    [case](../bugfixes/2026-12-17-index-guard-hidden-table-cells.md)). Every table in every index file gets the index
    tables' shape: the delimiter right after the header with as many cells, rows with exactly as many cells ending in a
    pipe, no pipe in inline code or in a link (`[cell_link]`), a blank line or a heading after the rows. GitHub splits at
    every pipe and drops a row's extra cells. The must-read table's linkage row had lost its first cell on 2026-11-17 and
    is restored. In an index, the delimiter counts as one of the five non-entry lines. One entry registry covers every
    kind of index, so TEMPLATE.md listed in AGENTS.md as well is `[dup_entry]`. AGENTS.md's index sections list only the
    root's files (`[root_only]`), and every root file but AGENTS.md must be listed there. Each `FREE_FILES` index must
    hold its list (`[empty_list]`). The self-test fails when a scenario group runs none. 262 scenarios. Reverse verification:
    each rule was taken out of a copy of the guard, and its scenarios went red, only those. Row width in free tables (4),
    `[cell_link]` in free tables' rows (2) and header (1), in index tables' rows (1) and header (1), the free delimiter
    check (2), the line after a free table (1),
    the delimiter counting as a non-entry line (1), the one registry (1), `[root_only]` (2), the root files' entries (2),
    the must-read rows (2), the check lines (2). An emptied `scenarios-order.sh` passed without the group check (211
    scenarios, green) and fails with it. On a copy of the real tree with the linkage row's old text, the guard is red at
    that row.
  - **白名单**（2026-11-13 起；since 2026-12-17 in every index file）：两份索引里只许出现规定的几种写法，别的一律红、并说出是哪一行；每条报错开头带一个「[代号]」。
    整份文件：链接只有 `[字](相对路径.md)`（可带 `#锚点`）一种，方括号只许用在这种链接里，行内代码只许一对反引号、不跨行；
    代码围栏、行内代码以外的 `<` / 反斜杠 / `$` / HTML 实体、控制字符、看不见的字符、开头的 front matter、不接在列表项后面的缩进行都红；
    不设单条上限的小节里，列表项不许以链接开头（索引条目挪进去就不受每条的上限了）。
    许写什么、不许写什么、为什么，见 [文档索引怎么写](../architecture/doc-indexes.md)第六节。
  - `docs/bugfixes/` 下每一份（`INDEX.md` 自己除外）都要在 `docs/bugfixes/INDEX.md` 里**当条目**列着；`docs/` 下其余每一份、连同 `docs/bugfixes/INDEX.md`，
    都要能从 AGENTS.md 的链接找到 (until 2026-12-17; now each in its folder's `INDEX.md`, see the layout above)。只读 AGENTS.md 的代理打不开索引外的文档，所以漏一行等于那份文档不存在。漏索引、死链、算上限用同一份清单：
    `docs/` 下名字只有字母、数字、`.` `_` `-` 的普通 `.md` 文件（叫 `xxx.md` 的文件夹不算文档；符号链接、`.MD`、名字带空格或括号的红）；
    `docs/bugfixes/` 下只放 `YYYY-MM-DD-<slug>.md`、`TEMPLATE.md`、`INDEX.md`。
    No doc on that list and no `.md` file at the root is empty (only whitespace counts): an emptied doc still opens, so its index
    line and the dead-link check stayed green when a script emptied one (PR #555, 2026-11-25; `[empty_doc]`, three self-test cases).
  - 两份都没有死链（大小写也要一字不差）；`INDEX.md` 里的链接按它所在的文件夹解析（同文件夹写 `xxx.md`，别的文件夹写 `../architecture/xxx.md`）。
    AGENTS.md 的「Bug 修复案例索引」一节只留指路的话 (the section went on 2026-12-17)（每行 ≤ 400 字节、≤ 5 行，只许普通的一行或 `- ` 开头的一行）；这一节和 AGENTS.md 的索引小节里，
    任何指向 `docs/bugfixes/` 下案例的链接都红（`INDEX.md`、`TEMPLATE.md` 除外），不管前面是什么记号（开工早的会话还会照旧规矩往那里补一行）。
  - 索引小节（AGENTS.md 的规划与实施报告索引、架构与长期约束索引、根目录文档 —— 这三节的标题也在守卫的名单里，以后新加的「## 」小节也算；
    since 2026-12-17 the first two are `docs/plans/INDEX.md`, `docs/reports/INDEX.md` and `docs/architecture/INDEX.md`, with the same rules；
    整份 `docs/bugfixes/INDEX.md`）里，一条索引只有一种写法：顶格的 `- [标题](路径.md) — 一句话`，一条正好一个链接；AGENTS.md 的索引小节另许成形的表格
    （表头 + 紧跟的分隔行、列数一样，每行正好一个链接），`INDEX.md` 是纯列表。别的列表记号（`+`、`*`、`1.`）、缩进的行、`>` 引用、分隔线、
    不成表格的竖线行、接在条目或表格后面的行都红；同一份文档在 AGENTS.md 的索引小节里只当一次条目。
    这些小节里每一行（列表行、表格行、开头的说明、小标题）不超过 400 字节（链接 + 一句话），条目以外的行（说明、小标题、表头）每节最多 5 行。
    唯一入口约定、开始任务前、全局规则、文档目录职责、按修改范围选必读文档、构建与检查入口是守卫名单里不设单条上限的小节 (since 2026-12-17
    the last two are the `FREE_FILES` and「Where to look」joined the list)：必读表和检查入口
    **有意只受整份上限**（一行要带检索线索和几份链接，设每行上限只会逼人删检索词）；改了这些小节的标题要同步改守卫的名单，不然守卫先说找不到它。
    写法和收成一句话时不能丢的东西见 [文档索引怎么写](../architecture/doc-indexes.md)。
  - (Until 2026-12-17; since then the fixed caps above.) AGENTS.md 整份不超过 71,000 + 250 × `docs/bugfixes/` 以外的文档数 字节（只数普通文件：叫 `xxx.md` 的文件夹、符号链接不算）。
    2026-11-13 之前每条索引都带一大段摘要，AGENTS.md 有 339 KB，每个会话一开就读约 14.7 万 token；那天收成每条一行（400 份文档、153 KB）。
    同一天又把 Bug 案例的索引搬去 `docs/bugfixes/INDEX.md`（AGENTS.md 100 KB），案例不再往 AGENTS.md 里加一行，所以文档数只数 `docs/bugfixes/` 以外的；
    基数里留了约 5 KB 余量，给新案例在必读表里加的链接（怎么算的写在 `checks/docs-index-drift/config.sh` 的注释里）。
    超了不抬上限，只有两种收法：把摘要挪进它指向的文档（或这份细目）；或者撤掉必读表里的旧案例链接，但**只许撤这一种** ——
    同一行链着的架构文档已经写了那条规矩，并且那份架构文档里链着这份案例，案例本身照旧留在 `docs/bugfixes/INDEX.md`（用户 2026-11-13 定）。
    反向验证（2026-11-13）：往必读表里加 6 KB 的一行 → 红（整份超上限）；
    给一条索引接上一段摘要 → 红（那一行超 400 字节）；恢复后绿。
    搬出 Bug 案例索引那次（2026-11-13，`/bin/bash` 跑）逐道又验了一遍，每道都红、报的是对的那一句：从 `INDEX.md` 删一条；往 `INDEX.md` 加一条死链；
    `INDEX.md` 里照老写法写 `docs/bugfixes/xxx.md`；去掉 AGENTS.md 里指向 `INDEX.md` 的两处链接；`INDEX.md` 一条 401 字节（正好 400 是绿的）；
    AGENTS.md 比上限多 1 字节（正好等于上限是绿的）；新加一份架构文档不进 AGENTS.md（只列进 `INDEX.md` 也不算）；
    AGENTS.md 那一节加回一条案例；`INDEX.md` 整份删掉。恢复后绿，文件和改坏之前逐字节相同。
    复审之后改成按小节逐行认条目那次（2026-11-13，`/bin/bash` 跑，[案例](../bugfixes/2026-11-13-index-entry-limit-bypassed.md)）：36 个探针各跑一遍改之前和改之后的守卫，
    复审里原来是绿的四种绕法（`+ [` 列表、缩进的 `- [`、短索引加缩进续段、表格行加长）在 AGENTS.md 的列表索引小节和 `INDEX.md` 里都红了（每行都不到 400 字节的版本也红），
    表格行加长在规划与报告索引里红、在必读表里照旧绿（只受整份上限）；400 / 401 字节、整份上限的边界照旧；`* [`、`1. [`、不缩进的续行、夹在中间的一段话、
    紧跟列表条目的表格行、说明超过 5 行、Bug 一节的 `+ [` 条目、改了名单里的标题都红。恢复后绿，两份文件和改坏之前逐字节相同。
  - `docs/bugfixes/INDEX.md` 整份按文件名里日期后面那一段的字母序排（不看日期；`LC_ALL=C` 的字节序，从小到大；这一段相同的再按日期；模板那一行留在最上面），
    一份案例只列一次；条目的链接只写同文件夹的文件名、文字以文件名里的日期开头，说明里不许链案例。放错了说出是哪一条、该排在谁上面；
    同一种问题最多列 5 处、再说一共还有几处。为什么这么排、重放的数字见 [文档索引怎么写](../architecture/doc-indexes.md)第五节。
    上一版（同一天上午，PR #413）是按文件名从大到小排，当时的反向验证：新案例加在模板下面、同一天的两条对调、整份恢复成排序之前的老顺序、
    同一份案例列两次 → 改之前绿、改之后红。
    这一版的反向验证（2026-11-13，`/bin/bash` 跑，在 AGENTS.md + `docs/` 的整份副本上）：新案例照老习惯加在模板下面、照上一版的规矩插（文件名从大到小）、
    两条对调、整份换回上一版的顺序 → 红，报出该排在谁上面；按新规矩插好 → 绿；同一份紧挨着又列一次（改过一句话）、在末尾又列一次 → 红，报出先列的是第几行。
    上一版的守卫在新顺序的副本上全红、在换回老顺序的那一份上绿（它查的是老顺序）。`git merge-file` 模拟两个 PR 各加一条同一天的案例：
    都加在模板下面 → 撞；照上一版的规矩（新的一天的头两条）→ 撞；照这一版 → 不撞，合出来的文件顺序还是对的；只有两条的那一段正好紧挨着时还撞。
  - **自测**：`checks/docs-index-drift.sh --self-test` 在一份最小副本上一个场景一个场景跑（一共几个以它跑完报的为准），每个场景改一处、跑一遍守卫，
    该红的要红在对的那个代号上、该绿的要绿；`scripts/check-all.sh` 里跟着守卫跑（约 20 秒，不编译）。场景分三份：链接怎么认
    （`scenarios-links.sh`）、条目和小节的形状（`scenarios-shapes.sh`）、顺序 / 重复 / 磁盘上的文件 / 整份大小（`scenarios-order.sh`）。
    来历：Codex 2026-11-13 实跑出的 4 类（带锚点的死链、引用式链接、`<a href>` 不查；注释和代码围栏里的路径算作有索引；表格里的条目不查顺序和重复、
    `./x.md` 当成另一份；行首一个 `|` 就算表格行；叫 `xxx.md` 的目录被说成没索引），加上写守卫的人当对手试出来的
    （缩进的代码块、反斜杠转义、空的或看不见的链接文字、HTML 实体、`$$` 公式、front matter、列表记号后面空五格、大小写不对的路径、任务框冒充条目…）。
    `--self-test --against <另一份守卫>` 拿老守卫跑同一批场景打表（写「改之前 / 改之后」用；removed 2026-12-17, see the layout above）。
    改成白名单那一轮（2026-11-13，PR #424）：改之前的守卫（上一版）在链接和形状两组的 147 个场景里有 83 个该红的退出 0、2 个该绿的红了（顺序那一组只对新顺序有意义，没拿它跑）；改之后当时的 190 个全对。
    整份副本上 Codex 的 9 个输入（L1–L4、T1–T3、S1–S2）改之前都退出 0、改之后都红；它报的两处误报（唯一的索引带 `#锚点`、`mkdir docs/fake.md`）改之后绿。
- Slow looks (2026-11-17, [case](../bugfixes/2026-11-17-look-hangs-and-dropped-calls.md)): `scripts/check-look-jobs.sh` (shard 1, real App objects, synthetic
  one-keyframe clips; `checks/LookJobs/`): `LineChecks.swift` — the router's lines (`AICallLines`): turns in joining order, a call in two lines
  waits for both, a read letting go from inside its call, positions and the holder, no letting go before the turn, `waitForLast`;
  `LookCallChecks.swift` — real 12-frame looks through `AILookCall` and get_job / cancel_job (`AIExportTools`): two sessions x two parallel looks
  all answered with their pictures (directly or through get_job, at the production 25 s), a look behind a held edit becomes a queued job
  (positions 1 and 2, `waiting_for`) and runs after it with its 12 frames and picture, cancelled while queued it never starts, another session
  cannot cancel it, cancelled while running it stops at its next frame, an edit behind a look gets its turn before the look's frames are done.
  A 240 s watchdog turns a look that never answers into a red run. The router's side (look through `AILookCall` before queue selection, the lines, each look letting go
  after its last read of the project, `shots=true` too since 2026-12-19) is the look section of `checks/MCP/router-wiring.sh`; the router through the real helper
  transport is the manual smoke `scripts/gui-smoke/sky-studio/look_jobs.py` ([GUI smoke](gui-smoke-testing.md) 四之八 7a).

- Clip listen sample gain: `scripts/check-parameter-limits.sh` → `ListenGainChecks` calls the real entry on synthetic PCM,
  checks a faded impulse, clip / track gain exactly once, raw file control, one bounded reader and unchanged project / undo.
  `scripts/check-mcp.sh` → `ListenSampleGainChecks` covers within-frame fades / fast curves, stereo, trim, speed and chunks.
- Music accents, stops and landing a hit (2026-11-18, MCP-43): `scripts/check-mcp.sh` → `MusicShapeChecks` (a synthetic piece with
  known kicks, a 2 s stop, the hit that ends it and an early end: every kick within a hop, the hit the strongest, nothing heard in
  the stop, the stop and the end, the same piece 30 dB quieter identical, a sound starting with its hit, 25 dB gaps not stops,
  silence, the report's window / mapping / cap / order, the placement rule); `scripts/check-parameter-limits.sh` →
  `MusicPlacementChecks` (an AAC piece through the real `listen` and `add_clips`: the strongest accent measured back on hit_at
  within a frame, `hit`, a moved source_in, refusals that change nothing, get_job's `music` equal to listen's answer);
  `checks/MCP/listen-wiring.sh` pins the generation run's measurement. `MusicAccents` is also the delivery checks' accent reading
  (`SoundTierRuleChecks`' thump every 0.5 s at 24 kHz, `SoundTierChecks`' covered-cuts job); `MusicShapeChecks` pins its frame and
  hop at five rates and a stretch of playing music without an accent at its start. Rules: [listening engine](../architecture/listening-engine.md) section 9.
- Batch cut gain: `scripts/check-mcp.sh` → `CutSoundBatchGainChecks` checks every final seam and total gain report, traversal
  order, separated curves / faders, silent components, volume-floor residuals and atomic refusal. `RecipeSoundChecks` checks
  the real recipes reply teaches raising the bed first and routes through the tool, alongside the existing planner controls.
- Ducking under speech (`set_track duck_others_db`, MCP-29): `scripts/check-mcp.sh` → `SpeechDuckChecks` (windows and merging;
  the dip on flat, sloped and bumped lines, 2× speed, the volume floor; calling again with the same / another depth / 0 and with
  a bump drawn after the duck; windows across a clip's start and end; a clip only the shallow start of a ramp reaches, set and
  never stacked; a clip inside a line; which clips dip; lines from pauses; the result; the schema's range);
  `scripts/check-parameter-limits.sh` → `SpeechDuckAppChecks` (real App objects: a narration file's lines from its waveform, the
  exported mix 10 dB down under a line, no empty undo step, one undo, refusals). Rules in
  [volume curve](../architecture/audio-volume-curve.md) section 5.
- A clip's voice-band cut (`edit_clip voice_band_db`, MCP-30): `scripts/check-audio-engine.sh` group 16 → `VoiceBand.swift` (the
  filter on steady sines: lows and highs kept, 1 kHz down by the depth, gain 1 flat, blocks = one run; the engine's offline render
  of a three-tone clip; a cut through `updateGains`, not structure), group 16b → `VoiceBandLive.swift` (the cut set on and back
  to 0 between continuous blocks: back at 0 the live mix is the export's sample for sample, no click either way);
  `scripts/check-project-file.sh` group 51 (cleaning, v38, round trip, split, separated sound, audio-only change);
  `scripts/check-mcp.sh` → `VoiceBandToolChecks`; `scripts/check-parameter-limits.sh` → `VoiceBandAppChecks` (edit_clip's real
  plan / apply, the export mixdown per tone, one undo). Rules in [sound scenes](../architecture/sound-scenes.md) section 5.
- A paused seek fills the new position before Play (2026-11-20): `scripts/check-audio-engine.sh` group 17 →
  `PausedSeek.swift` (manual rendering: play, pause, render a paused quantum, seek, render paused quanta, Play: the first
  quantum has data and sound from its first sample). [Audio engine](../architecture/audio-engine.md) 第三节.

- Project-switch waits in look: `scripts/check-look-jobs.sh` → `RouterSwitchChecks` uses the actual authorized router, queue
  selection, target and look tool with synthetic background projects. It checks implicit calls with / without a remembered
  stamp, queued status / holder / position, late target / Stop binding, distinct on-screen clips and get_job pictures,
  cancel_job / Stop, explicit-project / file controls, and real close_project queued behind an edit. The gate / transport
  remain manual; `checks/MCP/router-wiring.sh` requires the timer before every queue-selection await and authorization first.
- set_view focus through the real router (2026-12-11, Codex CXFOCUS1 finding 1): `scripts/check-look-jobs.sh` →
  `FocusRoutingChecks`. A session owns one background project, the user's project is nobody's: refused focus requests
  (mode=background, a focus that is not a yes / no, an unknown mode) and one that goes ahead (its window part a stand-in,
  `AIProjectFocus.perform`, so nothing moves on the Mac) leave the user's project unowned, the session's default where it
  was and the next `get_timeline {}` on the session's own project, and stamp nothing; another session's project is refused;
  a recording that starts after the first check (the `recording` seam) stops focus with no window attached. Codex
  CXFOCUS1R2: set_view with `mode: 1e20` or `-1e20` (another session's project, none, a focus) is refused, never a trap;
  the main window's project with its main window gone and an open action that never opens one (`reopenMainWindow`
  stand-in): a recording seen during the reopen wait stops focus at once (well within 1 s of the 3 s wait), one seen when
  the wait ends (`reopenWait` zero) answers `screen_recording`, not `no_window`; with no recording the answer is
  `no_window`.
- Sound under look's sheet (2026-11-18, MCP-66; [AI interface](../architecture/ai-control-mcp.md) section 4 item 12): `scripts/check-mcp.sh`
  → `checks/MCP/LookSoundChecks.swift`, pure: the window for frame times (room, clamps), the frames a window covers, pixel columns (mean
  level, highest peak, at least the frame under the middle), the summary (`loudest_at`, `peak_db`, each start once in time order, at most
  24 listed) and the drawing read back pixel by pixel (the level at √amplitude height, red above the ceiling, a blue start line, a dashed
  white #n line, close #n labels on a second line, the strip under a narrow sheet). Real path: `scripts/check-look-jobs.sh` →
  `LookSoundChecks` (a background project, a synthetic burst on A1 and a tone on A2, the engine's render: rows in order, the burst's frame
  loudest in both rows, the A2 start listed with its clip and track, the picture is the sheet plus the strip with tall level bars only at
  the burst, clip_id spans its clip, image=false gives numbers only, four refusals); `scripts/check-video-inspection.sh` checks that the
  evidence sheet carries the measured mix. Reverse (2026-11-18): passing no strip to `finish` from look turned 8 checks red, and from
  inspect_video the evidence-sheet check.
- Sky Studio content names (2026-11-19, MCP-62; [AI interface](../architecture/ai-control-mcp.md) section 4 item 32): `scripts/check-mcp.sh`
  runs `scripts/export-tool-vocabulary.sh` and `ToolVocabularyChecks` compares its file with the live catalog: exactly the format's
  keys, every tool once with `MCPArgumentCheck.acceptedSchema` and its aliases, `project`, the guide's topics and sections in order,
  `result_fields` = `catalogKnownNames`, a reader of the file (`ToolVocabulary`, the content gate's reader ported) accepts exactly this
  build's names, `skycut_version` = the VERSION given (null without), and the shared rules' size measured on the App's own recipes
  answer. `PublishedNamesChecks` checks every name in `checks/MCP/published-content-names.json` with the gate's rules
  (`PublishedNameEntry`), runs the rules on a made-up vocabulary (18 wrong entries caught with their reason, 21 right ones let
  through) and the snapshot's shape rules on made-up snapshots (prose, unknown keys and kinds refused). Reverse (2026-11-19): with
  a snapshot of that day's card drafts, renaming add_clips' `hit_at` turned the 22 entries that use it red; dropping a tool, the
  aliases or the trim from the exporter, the array step from the reader, or the option check each turned the checks red.
- Sky Studio's editing styles (`recipes`, SS-5): `scripts/check-sky-studio.sh` → `StyleContentChecks` (the manifest and a style with
  checksums, both routes on the fake server with If-None-Match / 304, the copies on this Mac, `features.recipes`, the refusal text) and
  `StyleLibraryChecks` (when the list is asked, offline copies, who may read, nothing kept when the licence ends mid-fetch, deleting
  on licence changes); `scripts/check-mcp.sh` → `RecipeSkyStudioChecks` (one list, no shadowing, `available` / `why`, the read answer
  and its split, `version`, `save_recipe` refusals, the Settings rows); wiring in `checks/sky-studio-wiring/styles.sh`. Rules:
  [Sky Studio account](../architecture/sky-studio-account.md), [AI control](../architecture/ai-control-mcp.md) item 32.
- Sky Studio's craft cards (`craft_cards`, SS5 plan 5.6): `scripts/check-sky-studio.sh` → `CardContentChecks` (the cards part and each
  page with checksums and identity, request shapes and padding, the card routes on the fake server, copies by kind / id / version,
  the refusal text) and `CardLibraryChecks` (readCard on every path: not entitled, nothing published, the three pages fetched and read
  again by ETag, unknown pages without asking, offline, 403 / 404 / 503, a text not the listed one, the licence ending mid-fetch,
  licence changes, a new rev; the craft_cards answer); `scripts/check-mcp.sh` → `RecipeSkyStudioChecks` (the recipes pointer only
  while cards are listed, the catalog entry); wiring in `checks/sky-studio-wiring/cards.sh`. Rules: the same two docs.
- One-click Connect Sky Studio (2026-12-11, plan `impl-briefs` CONNECT0 Revision 2; rules: [Sky Studio account](../architecture/sky-studio-account.md)
  "One-click Connect"): `scripts/check-sky-studio.sh` → `ConnectChecks` (the RFC 7636 vector, the Mac's name, the exact address and
  every refused variant, the wait's deadline / pace / offline line, the origin attribute, the smoke identity's URL file (only
  `.skystudiosmoke` with an absolute path; release, Beta and other ids open the browser; the file's JSON and mode); the five routes on
  the fake Sky Studio: method, address, headers, no key on start / poll, cancel with the candidate as its Bearer or no Authorization
  without one (every cancel answer both ways, `revoked` ending the connection), the candidate's or the key's own Bearer on confirm / revoke,
  10 s, no route following a 307), `ConnectRunnerChecks` (the runner with a fake account, candidate item and clock: candidate stored →
  confirmed → promoted in that order, every ending with or without a cancel, Cancel while waiting (no Authorization), a superseded
  attempt's late key never kept and cancelled as its Bearer, the candidate's write refused or asking, the deadline + grace, slow_down;
  the activity reported to the account — connecting from the click to the promote and during a Disconnect, needsPermission at
  Allow…, none after Cancel — and a promote and a delete that wait out account work in flight), `ConnectCandidateChecks` (every confirm
  answer, a 426 after a commit whose answer was lost — the cancel's answer promotes it, or it is kept until the cancel answers, never
  deleted on the 426 —, asked again with backoff and Not sure yet, Settings opening, Cancel while finishing, the promote's four answers,
  a candidate left at launch and at the next Connect click) and `ConnectInstallChecks` (Disconnect for every origin and answer and with a
  candidate — an unconfirmed revoke on its own line, both lines when the delete is refused too —, the install proof made once / raced /
  replaced only while it holds what was read / slow) and `ConnectLeftoverChecks` (review round 1 of PR #604: an unreadable leftover
  never overwritten by a new Connect, a Disconnect recorded before acting so a restart never re-attaches, a promoted attempt's leftover
  deleted after a restart and an offline Disconnect, an old Disconnect never deleting a key stored since, a confirm 2xx without
  `confirmed: true` keeping the candidate, a cancel's `revoked` ending the connection, an unconfirmed candidate revoke's own line
  remembered, the background resolver's request as connecting); review round 2 (Codex CXCONNECT1R2): `ConnectRaceChecks` (a paste over
  an unreadable leftover recorded and winning once readable, a promote never over a paste with nothing recorded, a later Disconnect
  winning over an earlier Cancel, done sticky after a Disconnect, one loop per attempt — the launch, Settings and Connect during a held
  confirm send one confirm; nothing starts during or after a held promote —, Disconnect waiting for a step of its own past a held
  confirm, its own promote's key never revoked, a promote's Allow… staying after Connect; review round 3, Codex CXCONNECT1R3: a paste
  written while Connect reads the daily key ending that attempt — nothing sent or opened, the paste kept — and one written before the
  click replaced by Connect; a resolved leftover refused silently deleted from the Connect click, refused there too: its line, nothing
  started, a paste still recorded, the next click asking again and starting), `ConnectKeychainChecks` (the real
  KeychainSecret on an in-memory keychain stand-in: a write or delete naming another content refused with no write call, a match
  acting, promote's baseline / own-key / other-candidate cases, the generation advanced inside the job — a job queued behind sees it
  —, silent tiers and KeychainDialogs counting only interactive calls, a KeychainSecret without a stand-in reaching only the lock;
  round 3: a delete naming the generation before a write refused though the item holds the same key, a paste's own step run in its
  job before the generation moves and only when written, `KeychainNative.choice` refusing the real keychain to a process without a
  bundle id),
  `ConnectMatrixChecks` (every exact pair of poll, confirm, cancel and revoke, and the unknown cases: no reply, another 2xx, a 3xx, a
  code with the wrong status, fields that disagree, a 5xx);
  `scripts/check-export-profile.sh` → `ConnectAccountChecks` (the real account and router, #603's account check: during the
  browser wait the account itself is not `checking` but aiReadiness is, so list_voices answers account_checking with retry_after 2
  and asks nothing, get_status says checking, an edit and skycut_guide answer; a candidate waiting for Allow… gives the keychain reason
  instead; after the promote list_voices goes through; the promote is one silent write with the attempt's generation, then a new
  generation and `/me`; the voice migration for a legacy key's silent and interactive reads only, never for a Connect key, its promote
  or a new paste; late `/me` and grant answers for an older generation dropped; a delete the keychain refuses takes the key out of
  daily use at once and is remembered for the next launch, a paste clears it; the dialog during an interactive promote (the account
  checking meanwhile) and during Allow…'s interactive read gives the keychain reason, and get_status the same; a Disconnect's delete
  naming the key it read leaves a key pasted since; the launch's retry names the marked key: a key stored since is never deleted nor
  kept out of use, the marked key still there goes) and `ConnectHandoverChecks` (review round 3: a paste refused, cancelled or invalid
  records nothing for Connect, a stored one once with the item already holding it; the same key re-pasted before the launch retry's
  delete or right after a paste's job is never deleted; Connect deletes an older Disconnect's key first — silent, then from the click —
  so the attempt records «absent» and a later retry can't make it stale; refused from the click too: nothing starts, the line, the
  key out of use, a paste still working); wiring in `checks/sky-studio-wiring/connect.sh`, `connect-structure.sh` (the
  content-checked jobs, the one resolver, the ordered intents, the matrix; round 3: Enter obeying Save Key, a paste recorded once
  written, begin's order) and `keychain-native.sh` (the lock wins, no real keychain without a bundle id, dialogs counted);
  `checks/keychain-unreachable-from-checks.sh` (every swiftc command's compile list read and resolved — a source list in a variable
  fails —, the lock as each entry's first executable statement, every entry built by a script, no check calling the keychain or
  building a `KeychainSecret` without its own stand-in).
  Pictures: `scripts/render-sky-studio-connect.sh <new folder>` (graphical session, not in `check-all.sh`): Settings → Sky Studio in
  every state, en / zh-Hans / es, from the real views driven through the runner against a loopback fake.
  Reverse checks (2026-12-11), one sabotage per run (on the real account two independent pairs: the legacy gate with the late
  `/me`, the refused delete with the late grant), restored from the commit after each: Authorization on start turned "start sends no key" (API
  and runner) and the wiring red; a redirect followed (delegate removed) turned the redirected poll / confirm / revoke and "no route
  followed a redirect" (10 requests for 5) and the wiring red; the browser opened before the address check turned "opened once, at
  exactly this request's address" and "never opened" for another address red; the candidate written into `api-key` turned
  `checks/product-name.sh` red; a promote before the confirm turned the order check and "promoted only when committed" red; a pasted key
  revoked on Disconnect turned the pasted / legacy / unreadable-origin rows red; the legacy gate removed turned the wiring red and, on
  the real account, "a Connect key's read never starts the migration"; a late `/me` adopted turned "dropped" red;
  a refused delete that left the key in use turned "out of daily use at once" red. The account's late-result check removed first
  stayed green: the fake held the grant answer on the one loading thread custom protocols share, so the generation moved on only
  after it; the fake now moves the generation on in a hook just before answering, and that sabotage alone turns "a legacy key's late
  grant answer … nothing more asked" red (a catalog read and a second grant request). The 426 fix (Codex on Sky Studio #293, finding
  1): the old handling put back (cancel, its answer ignored, the candidate deleted) turned all four lost-commit assertions red.
  After #603's redesign: cancel without the candidate's Bearer turned the API's four with-candidate cancels, the runner's late-key and
  refused-write cancels and the wiring red; the runner not reporting its activity turned the three activity checks and the wiring red;
  a promote that does not wait out account work turned "the promote waited it out" red; aiReadiness ignoring a Connect in progress
  turned the four Connect-wait checks on the real account (unsettled, account_checking, get_status checking, nothing sent) and the
  wiring red.
  Review round 1 of PR #604 (Codex CXCONNECT1, 2026-12-12), grouped sabotages each aimed at its own assertions: an unreadable
  leftover let through turned both read kinds red (a start, the item overwritten); a confirm 2xx taken as confirmed turned the three
  bodies and the runner's kept-candidate check red; a promote's candidate delete outside its window turned the tier order red; a
  save without its generation check turned "refused" and "no native call" red, the counting stand-in taking the one call (nothing
  reached the keychain); exits not recorded before acting turned the restart check and the wiring red; a promoted attempt not
  recorded turned "never promoted over the key pasted since" red; Disconnect on the current generation turned the bound-delete
  checks and the wiring red; the dead-key rule deleting any key turned "a key stored since" red; the launch's retry deleting with
  the generation current at the delete turned the real account's retry check and the wiring red; a 5xx read by its code alone
  turned the three server-error answers and the wiring red; an unconfirmed candidate revoke not
  recorded turned the paste-path check red; the dialog and the resolver's request not reported turned their activity checks red; on
  the real account, the delete on the current generation, the promote's and Allow…'s dialog flags each turned their check red; a
  check main without the lock and a KeychainSecret without its stand-in turned the keychain guard red.
  Review round 2 (Codex CXCONNECT1R2, 2026-12-12), grouped sabotages each aimed at its own assertions: a save without its content
  check turned "never over another candidate", "no write call" and "never overwrites the paste" red; the generation advanced outside
  the job turned "a job queued behind saw it" red; a Cancel preferred over a later Disconnect turned both latest-action checks red;
  any 2xx read as confirmed turned the matrix red; the unconfirmed line not recorded turned the three Disconnect rows red; a delete
  without its check, a promote without its baseline, dialogs not counted, done not sticky, cancel's disagreeing fields read and Allow…
  turned idle each turned their checks red; no own-promote branch, a paste recorded only for a known attempt, a loop per call, a
  revoke without `already`'s check and a poll's unknown reply ending the wait each turned theirs red; on the real account the dialog
  after `checking`, get_status's own problem and a retry that reads then deletes each turned theirs red. Two gaps found that way and
  closed: a wait answered by the step already on its way stayed green until a check held that confirm (now red), and a source list
  moved into a variable passed the scan until it refused any unresolved word (now red); the lock line commented out, a statement
  before it, `native: nil` elsewhere, the real keychain made visible or the lock no longer winning each turned their guard red.
- The film's editing style (`TimelineState.editingStyle`, v40, SS-5): `scripts/check-project-file.sh` group 53 (`EditingStyle.swift`: gate,
  key only with a record, round trips, a broken record dropped), `scripts/check-parameter-limits.sh` → `EditingStyleAppChecks` (a real
  edit_clip records it in the same undo step; another session, a user edit or a no-op records nothing; get_timeline reports it) and
  `RecipeSkyStudioChecks` (`newer_version`, recipes takes project). Rule: [project file](../architecture/video-edit-project-file.md).
- SkyCut updates itself (2026-11-27): `scripts/check-app-update.sh` (check-all) and `checks/app-update-wiring.sh` (scan guard).
  - **The feed** (`AppUpdateFeed`): a valid feed read field for field; unknown fields ignored; refused, each on its own: the
    schema (2, a string, a boolean, a fraction, missing), another bundle id, a version that isn't plain `x.y.z`, a build that
    isn't dotted digits, the minimum macOS, a DMG URL that is http, the redirect, another host, a `.zip`, with credentials,
    a fragment or loopback without the test hook, a size of 0, negative, over 1 GiB, a string or a fraction, a SHA-256 in
    capitals or of the wrong length, notes without English, empty, a line break, over 8 lines or 300 characters, and
    anything over 64 KB. Versions order by number (0.18.100 > 0.18.99); the same or an older version, or one needing a newer
    macOS, is never offered. The test hook: https anywhere or http on loopback; anything else falls back to production; the
    DMG may come from the hook's own origin only. Notes fall back by language, then to English. The staged record, the
    installed marker and the reopen record read back as written (a marker going backwards, relative paths, stale or future
    reopen records refused).
  - **Who updates** (`AppUpdateEligibility.decide`): 39 cases: the release app updates (an AI-started launch too, a folder
    that only starts like Downloads, another user's Downloads); the installer disk, a translocated download, Desktop,
    Documents, Downloads, iCloud Drive and `Library/CloudStorage` (any letter case, through the Data volume too), an
    unwritable folder or bundle, a
    volume without atomic swaps and staging on another volume only tell; a copy running from inside the Updates folder,
    SkyCut Beta, check bundles, ad-hoc or another team's signature, a local version, `dist/`, `.build`, `/tmp`, temporary
    folders, a bare executable, `CI` and `SRTFLOW_*` never check (unless the test hook is loopback).
  - **The state machine** (`AppUpdateState`): background checks and downloads show nothing and are never answered; a
    check the person started is answered (up to date, failed, found); auto install: download, Update, the same release
    changes nothing, a newer one replaces the staged copy, "up to date" removes a withdrawn one and every download; auto
    off: New Version, Download and Install, a failed asked download says so, a feed naming another DMG removes the old
    download (nothing downloads); the switch stops a background download and keeps a staged copy from installing by
    itself; can't update: never downloads, and no file effect at all, even "up to date" (another copy's DMG and staged copy
    stay; the menu's check is still answered); launch states (a staged copy, the marker, Updated going away once viewed);
    the popover's content; what a restart waits for, in order, and which cloud kinds don't hold it; the
    Settings status line (today, yesterday, a date, checking, failed, downloading, ready); Settings' check never answered
    with a window (the menu's check window: below).
  - **A pulled release** (U2): a copy an earlier run staged is neither shown nor installable until this launch's first check:
    the feed naming it confirms it (Update, nothing downloads; the menu's check at once), a check that can't reach the feed
    too (offline Macs still update), "up to date" removes it and the kept download, another release replaces it unseen;
    auto off: New Version once confirmed, asked for: ready; a copy that only tells holds none.
  - **get_status's `app_update`** (MCP-85, `AppUpdateStatusReport`): every state against JSON written out by hand (not known
    yet, each never-updates reason, a copy that only tells reports no switch, not checked, checking and failed ahead of the
    last result, up to date with its UTC time, downloading at 42 %, unknown, over 100 %, negative and NaN, ready with notes
    in en / zh-Hans / es and French falling back to English, a restart waiting, available with auto install off, an asked
    download that failed, each only-tells reason with its hint, just_updated for the whole launch, a newer release winning
    over it); notes only for ready / available / just_updated and only the documented keys in every case; the two
    vocabularies pinned; then through `AppUpdateState.apply` (an earlier run's staged copy unseen until confirmed, as on
    the pill; review FBG1 E1: an automatic download that failed stays `available` / `download_failed` with SkyCut's retry,
    also after a failed check, until a check finds nothing newer; a DMG the retry record holds back is `available` /
    `held_back`, after one failure and after three, while nothing downloads; E2: the hints quote the App's button names,
    zh-Hans sample). The guard's section 9: get_status's one line, and the report never reading the updater or acting.
  - **The check window** (UPD1, 2026-11-28; `CheckWindowChecks`, then the guard's section 10).
    - **Opening.** Only the menu's check opens it (`.openCheckWindow`), also when it joins the schedule's check and for a
      copy that only tells.
    - **Timing.** A quick answer (0.49 s) opens it straight on the answer; the grace tick after that changes nothing.
      Otherwise it opens checking after 0.5 s; an early tick asks again. An answer 0.1 s later is held until the checking
      state has shown 0.5 s, then replaces it in place. Try Again shows checking at once.
    - **Cancel.** It closes the window and stops the check (`[.stopCheck]`), but only when nothing else asked for it. A
      cancelled check is never a failed one; an earlier run's staged copy and the retry record stay as they were; a check
      the schedule shares goes on, unanswered; a download goes on. Review CXU1: Settings' check shared by the window's Try
      Again goes on after Cancel, Settings' still, and its found release starts downloading with no window answer.
    - **Closing.** The close button hides the window while the check goes on, and the answer never brings it back. Closing
      a download's window only closes it.
    - **Reopening.** The menu item brings it back on a running download, also after a hidden check's window; a late answer
      doesn't replace the download.
    - **What it draws, from the updater's state alone.** A found release's download from its first byte; progress 0.1,
      0.2905 and 1; staged; a restart waiting, then cancelled; an automatic download that didn't complete or was rejected;
      Download and Install and its failure; the switch turned off; a copy that only tells; a newer release followed; a
      withdrawn one, which is up to date, also with auto install off before any download and for a copy that only tells
      (review CXU1). Whole percents are floored and clamped. `PipelineChecks` reads the progress when each report comes
      and when the staging's verification runs. A fresh download's is at 1 by the verification. A kept download's is 1
      from the start of its check, the file still there, through the verification (review CXU2: it said «Downloading
      0%» while the whole file was hashed). A same-size damaged one says «Verifying…» while its old bytes are checked,
      then the new download rises to 1.
    - **The menu item.** Check; greyed Checking during any check; Downloading n %, also with a check running; Restart and
      Update, also with a check running; auto install off.
    - **A quit and the first place** (smoke SMK74). A quit in the grace period closes a window not yet shown: neither the
      grace tick nor the answer brings it up. The first place is the main window's top-right below its toolbar, 12 pt in;
      without a main window, the screen's top-right; clamped whole onto the visible screen (top-aligned when taller); never
      the middle.
    - **The guard's section 10** (code only, comments and strings blanked):
      - no `runModal` or `NSAlert` in the updater;
      - exactly one `RunLoop.main.perform` call each: `open()` right after `case .openCheckWindow`, `show(answer)` right
        after `case .answer`; exactly one `showDownload()`, the menu's download item;
      - the window and its content start no task or dispatch block and never reach a download, the network or the state
        machine;
      - `open()` goes through the flow, `showDownload` runs no check, the close button only hides, Cancel goes only
        through `cancelCheck`, the display comes from `updater.state`, and the timers are run-loop timers;
      - the menu item comes from `AppUpdateMenuEntry`, with its greyed and download titles;
      - `.stopCheck` cancels only the check's task, `cancelCheck` only sends `.checkCancelled`, a check joins the one in
        flight, and a cancelled check's task reports nothing;
      - it never takes the keyboard (review CXU1): `present()` only calls `orderFront`, and there is no
        `makeKeyAndOrderFront`, `makeKey`, `orderFrontRegardless` or `activate`; Escape is `perform(.dismiss)`;
      - every button is `secondaryButton` (`.instantHelp`) or `defaultButton` (Return and its key cap), Restart and Update
        a `defaultButton`; what's new is capped (`maxHeight: Self.notesMaxHeight`) and `AppUpdateNotes` scrolls past it;
      - a quit's first step is `closeForQuit()`, the first statement of `applicationShouldTerminate` and its only call;
        Restart and Update closes the window before `requestRestart()`; the first place comes from
        `AppUpdateCheckPlacement.origin` (SMK74).

      It replaces the 2026-11-27 pin on the answer alert (`AppUpdateAlerts.show`) and keeps that pin's rule
      ([system file windows](../architecture/system-file-windows.md) rule 10).
    - **Reverse verification (UPD1).** 25 sabotages, each red: 11 in the check (the menu's check opening no window, no
      grace period, a quick answer ignored, no minimum for the checking state, the menu not greyed, the download item
      without its percent, closing that stops the check, Cancel stopping the download or not the check, the progress not
      the updater's, reopening that shows nothing) and 14 in the guard (`open()` not from the run loop or bypassing the
      flow, the menu item enabled while checking, a second check while one runs, the close button cancelling, the window
      reaching `downloadTask`, a cancelled check reporting, the window drawing another state, reopening that starts a
      check, the answer inside a `Task` or through `DispatchQueue.main.async`, a modal alert or a `Task` in the window,
      a second `show` call).
      Round 2 (review CXU1): 9 more, each red. In the check: Cancel stopping a check Settings shares; a kept download
      reporting no progress; a withdrawn release still offered. In the guard: the first show taking the keyboard; a
      button without its tooltip; the notes not capped or not scrolling; Escape cancelling while checking; Restart and
      Update without Return. Round 3 (review CXU2): 3 more in the check, each red: the kept file's «Verifying…» report
      moved after staging, moved to just after the kept file's check, or removed. Round 4 (smoke SMK74): 6 more, each
      red. In the guard: Restart and Update leaving the window up; a quit leaving it up, or closing it only after the
      recording's question; the first place back in the middle. In the check: a window in its grace period coming up over
      the question; the placement rule back to the middle.
  - **The retry record** (U1, `AppUpdateRetryRecord`): a DMG that came down whole and failed its check or staging is
    counted and kept on disk, silently; automatic checks leave it alone for 24 hours (1 h and 23 h later: nothing; 25 h:
    fetched), never after three failures; Settings' and the menu's checks fetch it and their failures count; a download
    that didn't complete isn't counted; another DMG is fetched; a staged copy removes the record; the record read at launch
    still holds; a clock set back by more than a day doesn't hold it for ever; the pipeline's outcomes map to their events;
    the file reads back as written and refuses a wrong schema, an uppercase or missing SHA-256, 0, 1000, a boolean, a
    fraction or a string as the count, and a missing or textual date.
  - **Over loopback** (python3's http.server on 127.0.0.1, never the network): the feed (offer, up to date, 404, a 301 not
    followed, over 64 KB, malformed); the DMG (whole with progress to 100%; a wrong SHA-256, a size off by one either way, a
    404, a redirect and a cancelled download each leave no file; the first three came down but aren't the feed's DMG
    (`AppUpdateDMGMismatch`, counted), the others didn't come down; the download's own file removed through
    `AppUpdateFiles.remove`). The server records every request: at least 10 requests, no query string, nothing beyond
    Host, User-Agent (`SkyCut`), Accept (`*/*`), Accept-Language, Accept-Encoding, Connection, Cache-Control (`no-cache`)
    and Priority.
  - **The pipeline** (`AppUpdatePipeline`, U3): a release staged with its DMG kept; another release's download removed; the
    same release taken from its staged copy; a kept download staged without asking the server again (the server no longer
    has it); a kept download that no longer matches removed and downloaded again; a wrong SHA-256 and a failing staging
    rejected (counted), nothing kept; a missing DMG not downloaded (not counted). The verifier's steps
    (`AppUpdateVerifier.Steps`): a copy that passes everything else is refused by Gatekeeper alone when staging, Gatekeeper
    isn't asked at quit, the same copy passes once Gatekeeper accepts it; the running app moved away or its requirement
    unreadable is `AppUpdateRunningAppError`, a changed copy isn't.
  - **Staging from real images** (hdiutil, `-nobrowse`): the copy is the new app, intact, without quarantine, its record
    written, only the newest kept, the image detached; refused without touching the earlier staged copy: another version,
    another build, not newer, a failed signature, another bundle id, two apps. The production verifier refuses an ad-hoc
    copy (not notarized), Gatekeeper rejects it (when assessments are on), and `gatekeeperAccepts` reads spctl's lines.
    The staged copy lies under `staged.noindex/` where the installer takes it. A killed run's attached image is detached
    at the next launch; a `mount-…` link to a volume mounted elsewhere is removed itself, that volume stays mounted.
  - **The install** (`AppUpdateInstaller`, the production verifier with the fixtures' requirement) against scratch
    folders: the new app in place and intact, the old one in the scratch Trash only after the new one was in place, the
    marker 1.0.0 → 1.1.0, the record and the downloaded DMG gone; untouched and reported: nothing staged, not newer, a copy
    changed since it was verified (removed), another instance running (kept staged), a failing swap (kept), the running app
    moved away or its signature unreadable (kept for the next quit, nothing created at the destination), a staged copy on
    another volume (EXDEV). Only the stager's own copy (E1): a record naming an app in another folder, and a staged copy
    reached through a link, are refused and dropped, the app and folder they named untouched. No downgrade (E2): 1.2.0 or
    1.1.0 put at the destination while 1.0.0 runs stays, the staged 1.1.0 is dropped. A staged copy another SkyCut removed
    meanwhile: the swap fails, the old app whole.
  - **The launch** (`AppUpdateLaunchFiles`): a copy that only tells, SkyCut Beta and a copy inside the Updates folder read
    and change nothing there; a copy that installs reads the marker once, the staged and retry records, and cleans: only
    the app a swap replaced (older than the running one and its folder's version) goes to the Trash; an older staged copy,
    one no record names, an unfinished folder and a link are deleted (the link's target stays); the recorded newer copy
    stays; a newer release's DMG stays, the rest go; a record whose copy is gone is removed; a staged copy of the running
    version (installed by hand) is deleted, never trashed, and so is an app as old as the running one in a newer version's
    folder (only one older than both goes to the Trash); the bundle this process runs from, and the folder around it,
    are never touched. The relaunch shell (`AppUpdateRelaunch`, a recorder in place of `/usr/bin/open`): waits while the
    old process runs, then opens the path alone; a path that no longer holds an app is never opened.
  - **The Updates folder's own rules** (`AppUpdateFiles`, review FBU2): `Updates` itself a link to a home folder with
    Downloads, Documents, an old app, a staged copy, a record and a marker: the launch reads, deletes and trashes nothing
    there, nor does an up-to-date check or the cleanup itself; `makeFolders` refuses, `stagedCopy` refuses, `holds` is
    false, no record is written; a link above the folder works as before. A deletion that fails halfway (a folder inside
    that can't be emptied) leaves nothing at the path, what remains waits in `removing.noindex/` and the next launch's
    cleanup empties it; a deletion that succeeds leaves nothing anywhere. A staged copy started through
    `/System/Volumes/Data` is inside the folder and its cleanup never deletes it; only a firmlinked top folder loses the
    prefix. A sibling `UpdatesX` is outside.
  - **Killed swaps**: 24 times, a child process swapping the two bundles in a loop is killed with SIGKILL 1–40 ms after it
    started swapping; after every kill both paths hold a whole app that `codesign --verify --deep --strict` accepts.
  - **The feed writer** (`scripts/update-feed/FeedWriter.swift`) on fixture values: writes a release's feed and a loopback
    test feed with `--test-feed`; refuses another host, the redirect, a development version, a SHA-256 in capitals, a size of
    0, notes without Spanish or with an empty line, a loopback DMG in a release feed and a test feed address SkyCut refuses.
  - **The feed writer's shell wrapper** (`scripts/write-update-feed.sh`) on a scratch image that Gatekeeper refuses (no
    notarized DMG here): run from another folder with relative arguments, it gets as far as Gatekeeper and names the image
    by the caller's path, and leaves no work folder. Its mount and cleanup (`scripts/update-feed/mount.sh`) then attach the
    image in a folder reached through a link (as TMPDIR's `/var` is) and fail right after: `feed_mounted` sees the mount,
    nothing stays attached, no work folder stays. Reverse verification (2026-11-27): without the absolute paths the first
    case is red («no DMG at ../fixture.dmg»); with the old cleanup's path match all three mount assertions are red, and the
    check's own cleanup still detaches the image ([case](../bugfixes/2026-11-27-feed-writer-apostrophe-never-parsed.md)).
  - **The wiring guard**: one feed address and test-hook key; `renamex_np` / `RENAME_SWAP` in the app only in the installer,
    which moves nothing else onto the destination and keeps the default swap at quit; the updater started once in
    `startServices()`, the install last in `applicationWillTerminate`, the menu item after About, the Settings section, the
    pill between the AI badge and the cloud tasks and on the tools' toolbar; a cancelled quit cancelling the restart (the hook
    set before `NSApp.terminate`); staging and hashing a kept download on `AppUpdateWork`'s queue; no administrator
    rights; the release team equal to `scripts/signing/common.sh`; `SrtFlow.`-prefixed keys; the check's binary taking
    only a 127.0.0.1 server, only FlowChecks.swift and PipelineChecks.swift transferring. Deletion calls (`removeItem`,
    `unlink`, `rmdir`, `recycle`) only in `AppUpdateFiles.swift`, one of each kind there; the Trash only at the install and
    the launch cleanup, the installer taking only `stagedCopy`. The coordinator (FBU1 G1): the probe through `processes(inside:)` and never
    `processes(under:)`; the production verifier at quit (`atQuit: true`) and when staging (`atQuit: false`), no empty
    verifier anywhere; `decision == .updates` before an install; the launch reading the folder only through
    `AppUpdateLaunchFiles.take`, which returns at once unless `decision == .updates`; the pipeline's outcome sent to the
    state machine; file effects on the work queue; a copy inside the Updates folder told apart; `staged.noindex`; the
    relaunch shell for this pid with `/usr/bin/open`, never `-n`; the test hook line in Settings. And (FBU2 F5, F10): file
    effects only for a copy that installs; the schedule's check `.schedule` and the menu's and Settings' their own; the
    retry record read at launch; the real home folder in the facts; a minute, then 24 hours; a cancelled download
    reporting nothing; the staged record matched to the offer at quit.
  - **Reverse verification** (2026-11-27): a two-rename replace instead of the swap turns every kill red (the destination
    missing) and the cross-volume case; before their fixes, a download cancelled before it started and a failed re-stage of
    the same version were red; dropping the AI-launch exception and the withdrawal are red; 16 wiring sabotages are red.
    For the fixes before the first release (U1b, the bugfix case `2026-11-27-updater-gaps-before-first-release.md`): every
    new case above and each new guard line was red with its fix undone, FBU1's seven green sabotages included; in the
    second round, FBU2's F1, F3–F6, F8 fixes and its F10 table's green rows, each undone, turned a case or the guard red.
    Off-screen images: `scripts/render-app-updates.sh <folder>` (graphical session, **not in `check-all.sh`**). The live feed
    at release: `python3 scripts/check-release-download.py <dmg> --feed`. Rules: [App updates](../architecture/app-updates.md).

- `scripts/check-temporary-pointers.sh` (2026-12-10, B118): no pointer outlives the call it was made for. It fails (exit 1)
  when a serialized diagnostics file (`.dia`) of the current SwiftPM build holds the compiler's `TemporaryPointers` group.
  Only the current build counts (fix round 1): the Swift targets and sources come from `swift package describe`, so a removed
  target's or file's old `.dia` in `.build` is never read. Debug: the `.dia` of every current source and every generated
  one (resource accessors) that `<Target>.build/output-file-map.json` names; release (whole-module): `<Target>.dia` of every
  current target. A current one missing → no verdict, exit 2 (rebuild those files). Each `.dia` is rewritten only when its
  file compiles, so the verdict covers every product target after an incremental build too. Without an argument it builds
  the package (debug) and probes `.build`'s debug folder; with one it probes that bin folder.
  - The control runs first, every time: a two-file fixture package, built with the same toolchain and configuration in a
    clean SwiftPM environment (every `SWIFTPM_*` variable cleared: `SWIFTPM_BUILD_DIR` would send it into the build under
    test, and beats even `--scratch-path`), must come out with exactly `Dangling.swift` flagged twice (the `&x` paragraph
    settings) and `Kept.swift` (the `withUnsafeBytes` fix) clean, and with the flagged `.dia` removed, exit 2.
  - The cases (no argument: CI and check-local): a fixture with targets `Probe` (`Probe.swift` dangling, named like the
    module, so its debug `.dia` is `Probe.build/Probe.dia`; `Kept.swift`) and `Gone` (dangling). Flagged, then `Gone` and
    `Probe.swift` removed and rebuilt: the old `Gone.dia` and `Probe.dia` stay in `.build` and must not count (green); then
    `Kept.dia` removed: exit 2.
  - In `check-all.sh` shard 1 right after the full App build (Swift 6.3.3 on CI); `scripts/build-app.sh` runs it on the
    release build before packaging (pinned by `checks/release-signing.sh`). About 18 s without an argument, 4 s on a
    release folder.
  - Reverse verification: the old `VideoEditTextLayout.swift` turned it red (debug and release); the old file kept with its
    `.dia` removed: exit 2 (the first version passed it); a copy whose scan matched nothing stopped at the control; reading
    the module-named `.dia` in debug, or every folder and deleted files, failed the cases; not counting missing files failed
    the control; `UnsafeRawPointer(&x)` and an array passed as `UnsafePointer` in a scratch package were flagged; with
    `SWIFTPM_BUILD_DIR` set to the build under test it stays green and no fixture product lands there. Why not a compiler
    flag: [the case](../bugfixes/2026-12-10-text-layout-dangling-paragraph-pointers.md). Rules:
    [text overlays](../architecture/text-overlays.md).
- The Neural Engine (2026-12-19, [the Neural Engine](../architecture/neural-engine.md),
  [case](../bugfixes/2026-12-18-vision-hangs-behind-neural-engine-compiles.md)): `scripts/check-neural-engine.sh` (real App objects,
  no stuck service: injected clocks, a fake service, work that never answers; `checks/NeuralEngine/`, a 300 s watchdog).
  `StateChecks` — NeuralEngineState: cold start normal, slow past the soft deadline, stuck only with the same instance busy in
  7 of 10 readings a minute apart, unknown otherwise (busy too rarely, not running, unreadable, one reading), recovery only by a
  current-instance success (errors and time never), stuck through idle gaps until a success or a replacement, stale attempts
  after a replacement, attempts begun with no instance (bound to the first one seen after), 12-18 replayed with its compiles
  and its 50-minute gap, two looks a few seconds apart deciding the service's own line while the rules for stuck say the same with
  and without them (6 busy readings of 10 unknown, 7 stuck), `ps` time forms. `ServiceChecks` — the real lookup and `ps` reads on this
  Mac or the runner (read only; a reused pid is never the same instance; a child past its deadline ends). `ReportChecks` —
  `neural_engine` minimal in normal times, every field otherwise, the hint in the App's language and never naming the service,
  get_status and get_settings through the real tools with the same object, the two lines' names and the hints that name the service
  in the three languages. `MonitorChecks` — nothing read at launch or in
  normal times, readings only while late or while the service's line shows, which says busy or idle after a second look 5 s later
  (also on the real service with the App's own intervals), stuck and the pill, the pill through a restart the AI
  asked for and gone by its own timer ten minutes after the last thing waited (not while a restart runs or a slot is held), how long
  the service has been busy from its readings. `ServiceChecks` also — the remembered lookup, replaced by every
  fresh scan and dropped by a stop, the instance known before the answer while it runs, and none while it can't be looked up. `WorkChecks` — NeuralWork on a
  hand-fired timer: one reply exactly once (completion, deadline = min(soft deadline, budget left), cancellation, the job's stop
  flag), the slot held until the work returns, two in time and four in all across instances, per-kind caps, two Vision attempts
  that both hang, queued work dropped unstarted at its deadline, a waiting kind starting nothing (also right after its caller
  waited out the soft deadline, and queued work of it), no slot left only for stale work. `DeadlineChecks` — the clock and the stop
  flag moved without their timers: queued work past its deadline or cancelled never starts, nor work whose thread or service
  lookup came late, and a late or cancelled result is no success, for every kind. `RecoveryChecks` — after a replacement, or the
  person's restart (through the real NeuralEngineRestart with a recorder), an old attempt, also one begun with none running and
  bound to a since-replaced instance, blocks nothing while a slot is free, before a new instance runs too, and only a fresh
  attempt's success ends "checking" (until then SkyCut never says it works); the same for an attempt whose service ended by
  itself with none started since, and for one older than a success of its kind; a reading from before a replacement that
  arrives after it changes nothing; an instance replaced while the password dialog is up, or by itself, leaves picture recognition
  unproven until a picture is recognised, whatever a voice line or the restart's end says (named in Settings and get_status). The
  bug's regression guard:
  `IsolationChecks` (two Vision calls that never return through `AIVision.analyze` hold only their own slots; a job on
  `MediaReadQueue.analysis` still finishes; reverse test: Vision back on `analysis`, the job never ran) and `PromptReplyChecks`
  (with Vision and the classifier never answering, a 12-frame look, a shots look, subject focus and listen describe answer
  within their shortened budgets with `vision_coverage` / `coverage`, a text_scan concludes nothing, and an edit queued behind
  the shots look lands before it answers; each scenario from fresh capacity, with its own hung call seen to start;
  reverse test: NeuralWork's deadline taken out, the look and listen describe never answered). A step given up on is cancelled,
  and reads for listen's words that stall hold only `MediaReadQueue.words`. `UnreadFrameChecks` — a real file cut off after its
  first 6 s through text_scan, a timeline look, a file look, several files, subject focus, black bars, inspect_video and the shots
  entries: the moments asked for are counted, the unread ones named, nothing concluded from them ("no text stays on screen", "none"
  and "stay clear" only with every frame, else with how many; nothing about subtitles where there are none); a clip whose file is
  gone, or ends before its part, and a motion whose movie can't be opened, are named and their black is no finding; an export whose
  every frame was scanned leaves nothing unchecked for black; a clip left out above bright footage is named all the same; a file
  without its index isn't one without a picture. Apart from that
  file, a generator of the check's own that never answers, each time over a file not read before, so nothing depends on this Mac's
  decoder: it was asked, given up after the moment's time, and after three waits the other moments aren't asked for (reverse test:
  the bound taken out). `ChildChecks` — shells of its own: a child past its
  deadline is gone within its bound even when it ignores SIGTERM; an end macOS tells of late is waited for, one it never tells of
  holds nobody longer than that bound and isn't called an end; more output than a pipe holds comes through, and one that left a
  process holding its output doesn't hold its caller and isn't taken for the whole of it. `RestartChecks` — the restart
  against a recorder in place of its script: the pid, start line and prompt as its values, a fresh look at the service for each
  click, every outcome (well, -128, 65, 66, 67, other) with the instance gone, still there and impossible to look up, a stop that an
  error hides and that lands a moment later, in progress from the click to the outcome (before any dialog, and after it), stopped
  vs still ending and then ended, no service, a second click while one runs, a wait for the password on a thread of its own that nothing of SkyCut's
  ends (the real quit notification included), and a process of the check's that quits at once under a script that takes a minute; a
  look-up that failed is neither gone nor there, and a scan that misses the known instance is no answer. `RestartScriptChecks` — the
  exact AppleScript and root script (the start line its last check), compiled and never run; a harmless copy without rights, called by
  the same code: 19 hostile texts as each value come out byte for byte and run nothing, an answer off the main thread while that one
  is stuck, errors by their numbers, and a trace or functions planted in the environment (each shown to take over a plain shell)
  change nothing; the root script run as
  the user, with an empty environment, against this check's process, a missing pid and launchd fails closed with 65 or 66 before its
  kill. No check shows a password dialog. `RequestChecks` —
  set_settings restart_neural_engine=true through the real router: refused in normal times and with another field (nothing
  written), answered while a look holds the session's line, coalesced, both permission modes alike, Later, no word of a button
  that isn't there, nothing to stop only once a look has found it so, macOS's password only as a condition; no answer with a word of restarting beside the button's name; with nothing waiting, the refusal for every
  recorded outcome. Each group was
  reverse-verified when added (2026-12-19).
- `checks/neural-engine-wiring.sh` (scan guard): Vision's requests, the classifier and Kokoro's load only in their adapters,
  each inside `NeuralWork.shared.run` of its kind, never on `MediaReadQueue`, no task group; every look's budget and
  `vision_coverage`; listen's words one bounded reply; Kokoro on `.cpuAndGPU` and NeuralWork's voice queue; the service's
  path written once; every `neural_engine` answer from `NeuralEngineStatusJSON.current()`; nothing at launch; no string names
  the service or osascript; an attempt's instance only in the ledger; every look counting the frames it couldn't read, the
  composer's picture inside its bound, listen's words on their own lines; administrator rights only in `NeuralEngineRestart`,
  its one way in a click only the two buttons make (a `fileprivate` initializer; the checks' own click only in debug builds and
  never on the App's restart), its real runner private; an AppleScript made in SkyCut's process only there, one for each call, and only
  the constant outside debug builds (the checks' call refuses one that asks for rights), its shell with an empty environment; a
  thread of its own, no Cancel, nothing at quitting, nothing else reaching the App's restart; the monitor's quick readings kept from
  the rules; children started and killed only in
  `NeuralEngineChild`, an output an answer only as a whole, the known instance asked for itself before it counts as gone,
  the start line the root script's last check, no `pkill` / `killall` / launchd target; a quick reading read only by the service's
  line, which both places report and name alike; no sentence about it that speaks of restarting (the button's name and two outcomes
  aside) or calls the service's work macOS's own (the ways it was said before), in the three languages, the AI's answers and the
  guide; text_scan's "nothing there" only with every frame described; no check runs the
  real restart (checks inject a recorder). Reverse-verified on each rule it adds (2026-12-19).
