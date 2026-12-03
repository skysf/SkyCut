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
- Deleting a test identity's data (fix round 1, Codex CXT1):
  - `remove_test_app <bundle> <id>` (`scripts/test-app-cleanup.sh`) deletes the bundle, then the data folders
    (Application Support, Caches, saved state) and a check app's preferences of `<id>`, the identity the run assigned.
    A bundle there that names another id is removed, but that id's data stays: a stale bundle in a reused staging folder
    never decides whose data goes.
  - Only `test_app_cleanup_on_exit` takes the id from a plist: that of the bundle the run built in its own `mktemp -d`
    root.
  - `remove_test_app_folders` is the only code in `scripts/` and `checks/` that deletes under those Library folders.
    It refuses anything but ASCII reverse-DNS `com.srtflow.…` ids, and the release's and the beta's in any letter case.
  - Both smoke launchers check their identity with that rule plus the `.skystudiosmoke` suffix before the first stop,
    keychain, preferences or file call, and refuse anything else with exit 2: an id with `/` or `..`, non-ASCII, the
    release, none, or set but empty.
  - Test apps are stopped by their executable's path matched as plain text (`stop_test_app`, `test_app_literal`). A folder
    name in a `pkill -f` pattern was regex syntax: a name holding a lone `|` matched every process, the user's SkyCut
    included.
  - The E2E apps run with a fixture home, so their cleanup deletes only the fixture root.
  - Every in-process smoke run is `com.srtflow.SrtFlowDev`, so one run's end would delete the identity's folders under
    another still running. A second run is refused while one holds the lock (`shlock`) or a SrtFlowDev runs. Smaller than
    an id per run, which would break `defaults write com.srtflow.SrtFlowDev …` and leave a preferences file per run.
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

## Lessons

- A cleanup deletes what its run assigned, never what it finds on disk: a stale plist, a pid file or a fixed id shared
  with a run still going. An id or folder that comes from the environment is validated before the first delete, and a
  folder name is never a pattern.
- Isolating a test identity's defaults, keychain and support folder is not isolation when the App never uses that
  identity for its paths. Put identity in the one place that resolves paths, with an allowlist of the real apps, so that
  forgetting an environment variable fails closed.
- No bundle id is not the release. Every `?? "com.srtflow.SrtFlow"` that builds a path is a way into the user's data.
- When one store is found leaking, sweep the class: every store, every launcher, every process that runs the App's code,
  and the identity fallbacks.
- Reading the code of a check that runs real App objects shows its side effects better than its own comments do.
- The rule: [product name](../architecture/product-name.md) §3 item 7.
