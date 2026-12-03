# 2026-12-03 Test apps used the user's saved styles, Sky Studio copies, versions and caches

## Symptom

On 2026-12-02 the real-client smoke's measurement app (`com.srtflow.SrtFlow.measure.skystudiosmoke`, SMK580) answered
`recipes` with the user's own saved styles and "this Mac's copy from 2026-11-28". So it read the user's real
`~/Library/Application Support/SrtFlow/Recipes` and `…/SrtFlow/SkyStudioContent`. The user's `SkyStudioContent` held only
`manifest.json`: whatever style texts had been copied there before were gone. They are copies Sky Studio serves again, so
nothing needed restoring. The user's `Versions` folder also held seven `Review <hash>` project folders. `Review.skycut` is
the measurement harness's fixture project.

## Root cause

1. **The stores ignored which app was running.** Ten stores built their folder as Application Support or Caches plus a fixed
   `SrtFlow/<name>`: Recipes, SkyStudioContent, Versions, Updates, AudioLibrary, Voices/Kokoro-82M-CoreML, StillClips,
   AlphaSources, OptimizedMedia and Transcripts. An eleventh, the preview's base movies, used `Caches/SrtFlowPreview`.
   The release and the beta share these on purpose (MCP plan item 41). Nobody kept test apps out: smoke, measurement,
   check, render and dev apps used the same folders. The launchers gave a test identity its own defaults, keychain item
   and `Application Support/<bundle id>` folder, but the App only used that folder for the MCP socket, the
   screen-recording journal and the receipts.
2. **Several paths deleted or wrote there without anyone asking:**
   - Every `.skystudiosmoke` start installs the fake key through `SkyStudioAccount.installKey`. Its `replaceStored(nil)`
     calls `SkyStudioStyleLibrary.licenceChanged(hasKey: true, entitled: false)`, which runs `removeTexts()` in the
     user's folder. The fake `/me` has no `features.recipes`, so the first answer removes the texts again.
   - Any other bundled identity has no keychain item (`<bundle id>.skystudio`). A full App started under it (the in-process
     smoke's `com.srtflow.SrtFlowDev`) reads `.missing` at launch, then `forget()` → `removeAll()`: the whole shared
     `SkyStudioContent` folder goes.
   - `scripts/check-voice-recovery.sh` runs real App objects as `com.srtflow.SrtFlow.voicerecoverycheck.run<pid>`. Its
     official-recovery group calls `SkyStudioAccount.refresh()` with a fixture key against the fake `/me` (`me-pro-v1.json`,
     no `recipes`). That ran `removeTexts()` in the user's folder on every local run of the check. Traced in the code; not
     re-run before the fix, which would have been the bug.
   - A fake `/me` with `recipes` would have written the fake server's style texts into the user's folder.
   - Test apps saved project versions into the user's `Versions` folder: AI rounds in the measurement app's `Review`
     project, most likely. A test app's first version also ran the once-per-run sweep that deletes other projects' versions
     older than 60 days there. `save_recipe` in a test app would have saved into the user's `Recipes`.
   - Test apps ran the cache cleanups on the user's caches:
     - at launch, `StillCacheSweep` and OptimizedMedia's expiry of chunks unused for 30 days;
     - when a chunk was committed or the limit changed, OptimizedMedia's LRU;
     - after a transcript was saved, the transcript cap (`TranscriptSidecarStore.save`).
     Check binaries wrote their conversions into the user's `StillClips`, `AlphaSources` and `SrtFlowPreview`; the still clip
     check says so: 「真缓存目录：用完删掉自己转的那几份」. A test app built from a branch that bumps a cache version can
     sweep the user's whole cache.
3. **A missing bundle id meant the release.** The performance and playback benches run the raw `SrtFlow` binary, which has
   no bundle id. The journal's store and the two receipt stores fell back to `com.srtflow.SrtFlow`. A bench's main window
   runs the launch recovery on the release's journal. If the user was recording at that moment, the recovery could probe
   the unfinished file, find it unusable and delete the release's temporary recording files.
4. **Why it looked handled:** the measurement launcher deleted `Application Support/<bundle id>` at `stop`. Versions, the
   voice model and optimized media had environment overrides. Each store's comment ("the release and the beta share it") was true for
   the two real apps. Nothing checked which identity a store resolved to. The lost texts are copies served again, so their
   loss was invisible.

## Fix

- `Sources/SrtFlowCore/AppDataFolder.swift`: one rule, an allowlist of two.
  - The release and the beta get the paths they always used, byte for byte.
  - Every other identity keeps the same names under `Application Support/<bundle id>/` and `Caches/<bundle id>/`.
  - An odd id, a case variant of the release's or the beta's id, or no bundle id at all gets a scratch folder in the
    process's temporary directory.
  - Each app's own folder (`own`: the journal, the receipts) comes from the same place.
  - The eleven stores, the journal and both receipt stores take their folder from it. `SRTFLOW_VERSIONS_ROOT`,
    `SRTFLOW_VOICES_DIR`, the smoke and bench versions folder and `OptimizedMediaStore.rootOverride` still win.
- When macOS gives no Application Support or Caches folder, the release and the beta do exactly what each store did at
  `99fd007e` (`Store.withoutSystemFolder`): StillClips and OptimizedMedia use the temporary directory, AlphaSources makes
  no copy, the updater uses the home's `Library/Application Support`, and the rest stop as they did (`[0]`). A test app
  then uses its scratch folder, never a folder the release would.
- The two rules for check, render and smoke scripts (fix rounds 1 to 3: Codex CXT1 to CXT3, Gemini GEMT1 and GEMT2). Both
  live once in `scripts/test-app-cleanup.sh`, and `checks/test-app-cleanup.sh` pins them:
  1. **A run deletes, overwrites or stops only its own things.**
     - It writes only in a folder it made: a fresh `mktemp -d`; a folder claimed with an exclusive `mkdir`
       (`test_claim_folder`: the copy tools' destinations, the measurement master, each measured task's folder); or a
       session folder these scripts made and marked (`test_session_folder`: a smoke session's folder, a measurement label).
       An existing folder is refused. A path with a `.` or `..` part is refused before anything is made, and so is a
       measurement `--label` that is not a plain name (round 3). The in-process smoke puts each run's results in a new
       folder next to its steps file.
     - A test identity's data goes only through `remove_test_app_folders`: Application Support, Caches, HTTPStorages and
       saved state of an ASCII reverse-DNS `com.srtflow.…` id, never the release's or the beta's in any letter case. A check
       app's preferences go only through `delete_test_defaults_now`, which checks every domain itself and reads an entry
       point's list one line at a time (round 3). Nothing else in `scripts/` or `checks/` (shell, Python
       or Swift) deletes under a Library folder: only those two function bodies are exempt, not their files.
     - The id the run assigned decides: `remove_test_app <bundle> <id>` and `test_app_cleanup_on_exit <bundle> <root> <id>`
       take it. A bundle's plist never decides; a stale bundle naming another id keeps that id's data.
     - It stops only its own processes: by a pid it recorded and checked against the command line, or by its executable's
       path in a folder of its own, matched as plain text (`stop_test_app`; in Swift `literalProcessPattern` after `--`).
       Raw, a folder named like `a|.|b` matched every process, the user's SkyCut included. A measurement runner stops its
       session only once its own start succeeded: one refused before it stops no session (round 3).
     - The smoke launchers and the fixture maker check their identity (that rule plus `.skystudiosmoke`) before the first
       stop, keychain, preferences or file call, and refuse anything else with exit 2.
     - A sweep of the class (round 2) put every other target named by input on the same rule:
       - the render scripts, the two benchmarks and the MCP client claim their output folder;
       - the in-process smoke writes each run's results to a new folder, and opens a project only from a `copy-project.sh`
         copy (its `open` and `projectWindow` steps too, and a snapshot's name is a plain file name: round 3);
       - the logged-run wrapper and the measurement reports write only new files;
       - the Sky Studio drivers take only a session folder `run.sh` made, and start their helper with
         `smoke_session.mcp_env()`: every inherited `SRTFLOW_MCP_*` dropped, it talks only to the session's app (round 3),
         and none starts unless that app's plist names the session's smoke identity (round 4: no id meant the release's socket);
       - the web-motion check runs its own copy of the helper;
       - a check deletes an output folder the App picks only inside its own folder.
  2. **Two runs never share an identity.**
     - A launcher whose id no other process needs takes a new one per run, `<base>.run<pid>` (`test_app_run_id`): the
       check and render apps, the probes, the signing fixture. What a killed run left goes at the next run of the same
       check, once its script is gone and nothing has written it for 10 minutes.
     - A launcher whose id other processes need holds it (`test_identity_hold`). These are the two smokes, whose drivers find
       the app by `SKYSTUDIO_SMOKE_BUNDLE` or `MEASURE_BUNDLE`, and the in-process smoke, always `com.srtflow.SrtFlowDev`.
       - The holds live in macOS's per-user temporary folder (`getconf DARWIN_USER_TEMP_DIR`), whatever `TMPDIR` a
         terminal has.
       - A start is refused, touching nothing, while another run holds the id, or while an app with that id runs that no
         run holds (one started by hand). The in-process smoke checks again just before its launch.
       - A run deletes the identity's data, keychain item and preferences only while it holds the id and no other app with
         it runs (`test_identity_mine`).
     - So saved window state can stay in the one deletion: no two runs share an identity.
  - The E2E apps run with a fixture home and a pid in their id, so their cleanup deletes only the fixture root.
- No smoke needs the voice model or the music cache, so nothing is cloned from the user's folders.
- Not changed, listed for later: the stall log (`~/Library/Logs/SrtFlow`, appended to and rotated by any app), and the AI
  channel's socket and provider marker of a process without a bundle id (`AIBridgeLocation`, and `AppConnection` in the
  helper: the release's). Also the keychain service of such a process. It is the release's, and only read silently; no
  automated run writes it.
- The rule: [product name](../architecture/product-name.md) §3 item 7. Test apps: [installed copies on the developer
  Mac](../build/build-and-packaging.md#installed-copies-on-the-developer-mac).

## Verification

- `swift run SrtFlowCoreChecks` (`AppDataFolderChecks`, pure, against a made-up home):
  - For the release and the beta, each store's path is written out and equals what the store built before.
  - 13 other bundle ids get their own folders.
  - 21 odd, case-variant or missing ids get the scratch folder.
  - Nothing of theirs is in, or above, the user's shared folders, or in the release's own folder.
  - The check process itself (no bundle id) resolves into its temporary directory.
- Reverse check, only that binary run while the helper was sabotaged:
  - The helper gave every identity the shared folders: 792 failures.
  - The release got a folder of its own: 44 failures.
  - Restored byte for byte (`shasum`): all pass.
- `checks/test-defaults-cleanup.sh`, on a fake home:
  - Section 4: `remove_test_app` deletes a check app's and a smoke app's folders. It keeps the release's, the beta's,
    `com.srtflow.srtflow`'s and the shared `SrtFlow` folder.
  - Section 5: only the helper looks up Application Support / Caches, and only three places fall back to the release's
    identity.
  - Each part went red when sabotaged: a store looking up Application Support itself, the cleanup keeping the folders, the
    id filter comparing with letter case (a case-variant id then deleted the release's folder on the fake home), and a
    new fallback to the release's id. `checks/product-name.sh` went red on the store sabotage too.
- Real runs with the fix (2026-12-03, the user's SkyCut open the whole time). The user's folders were listed read-only (`stat`
  of names, sizes and times) before, between and after. These were the ten store folders, `Caches/SrtFlowPreview`, the
  release's and the beta's own folders, and the names of every test identity's folder. Nothing changed.
  - Eleven local checks ran first, among them `voice-recovery`, `project-versions`, `sky-studio`, `still-clip-encode`,
    `preview-composition` and `mcp`. The voice recovery check app's own two folders were made and then deleted with it.
    The unbundled check binaries wrote into a `SkyCut unbundled <pid>` folder in their temporary directory.
  - The Sky Studio smoke ran `run.sh 0` as `com.srtflow.SrtFlow.b84.skystudiosmoke`, then `zero.py`, then a driver on
    `scripts/gui-smoke/mcpclient.py`.
    - `recipes` listed only the five presets, from the app's own `Recipes` folder. Sky Studio "could not be reached and this
      Mac has no copy": SMK580 had seen the user's copy from 2026-11-28 here.
    - `save_recipe` wrote into that own folder.
    - Copies planted in the app's own `SkyStudioContent`: a restart installed the fake key and asked `/me` once, without
      `recipes`. Only `manifest.json` was left.
  - The measurement app (`smoke-env.sh`) ran as `com.srtflow.SrtFlow.b84m.skystudiosmoke`.
    - `recipes` listed only the presets.
    - The AI round's end saved `v1 after AI round` into the app's own `Versions`.
  - Every `stop`, after three failed driver runs too, left neither folder of its identity.
- Fix round 2 (the two rules, 2026-12-03). Each guard went red when its rule was sabotaged, 42 sabotages in all; each ran
  against a fake home, with every machine-level command faked, or as a pure scan. With the fix in place:
  - A second Sky Studio smoke session with the same identity in another folder was refused at start; its `stop` kept the
    first session's data, and the first went on answering.
  - A second measurement session was refused while the first ran.
  - A second in-process smoke with another `TMPDIR` was refused while the first held `com.srtflow.SrtFlowDev`. The first
    left its results in a new folder of its own, and none of the identity's data.
  - `check-project-versions.sh` ran under a per-run id.
  - The user's folders, listed read-only before and after, were unchanged.
- Fix round 3 (2026-12-03, the five highest-value findings of CXT3 and GEMT2). Each new case went red when its fix was
  sabotaged, 14 sabotages in all (`checks/test-app-cleanup.sh` scans, `SmokeLauncherCases.py`, `copy-project-guard.sh`,
  `test-defaults-cleanup.sh` on a fake home). With the fix in place:
  - In-process steps that `open` or `projectWindow` a saved project outside a copy were refused, the project's `sha256`
    unchanged; a snapshot named `../escape` was refused, the file it named unchanged; a run that opened a copy passed.
  - A Sky Studio session's settings driver, with `SRTFLOW_MCP_SOCKET`, `_APP` and `_PROVIDERS` inherited and pointing
    nowhere, talked to the session's app and read its identity's preferences. The old environment followed the socket.
  - Both measurement runners, refused (an existing folder, a `../` label) while a session ran: the session still answered.
  - The user's folders, listed read-only before and after, were unchanged.

## Lessons

- A cleanup deletes what its run assigned, never what it finds on disk: a stale plist, a pid file or a fixed id shared
  with a run still going. An id or folder that comes from the environment is validated before the first delete, and a
  folder name is never a pattern.
- Close a class with one rule in one place and a scan that finds every instance, in each language the scripts use. Round
  1 fixed the launchers the review named and missed the copy tools, a Swift `pkill`, a check binary's own deletion and the
  fixed ids two runs share; round 2 found them by scanning for the class, not the instance.
- Isolating a test identity's defaults, keychain and support folder is not isolation when the App never uses that
  identity for its paths. Put identity in the one place that resolves paths, with an allowlist of the real apps, so that
  forgetting an environment variable fails closed.
- No bundle id is not the release. Every `?? "com.srtflow.SrtFlow"` that builds a path is a way into the user's data.
- When one store is found leaking, sweep the class: every store, every launcher, every process that runs the App's code,
  and the identity fallbacks.
- Reading the code of a check that runs real App objects shows its side effects better than its own comments do.
- Check where the action happens, not only where a run starts: a steps file names a project, an inherited variable names
  an app, a list names a domain. Round 3's findings all came in through such a second route.
- The rule: [product name](../architecture/product-name.md) §3 item 7.
