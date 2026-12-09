# 2026-12-10 Xcode 27.2's SwiftPM switched to swiftbuild: compiled checks lost their modules, a bare build left stale products

## Symptom

On 2026-12-09 at about 22:40, task MARK1 ran `scripts/check-local.sh mcp` on the developer Mac and it failed before any
MCP check, in `scripts/check-mcp.sh` → `scripts/export-tool-vocabulary.sh`:

```console
scripts/tool-vocabulary/main.swift:2: error: no such module 'SrtFlowMCPKit'
```

Every check that compiles against `$BUILD_DIR/Modules` (52 scripts) or links `$BUILD_DIR/<Target>.build/*.o` (33) fails
the same way on that Mac. CI stayed green: #593's runs on 12-09. MARK1 got through with a `swift` wrapper first in PATH
that added `--build-system native` to `swift build`; the wrapper was never in the repository.

## Root cause

1. **The toolchain changed under the scripts.** Xcode 27.2 (27B52) was installed on 2026-12-08 and is the Mac's only
   Xcode. Its Swift 6.4.2 SwiftPM builds with swiftbuild by default: `swift build --help` reads "--build-system …
   (default: swiftbuild)", with `native` marked "(deprecated)". No environment variable picks the build system
   (`SWIFTPM_BUILD_SYSTEM`, `SWIFT_BUILD_SYSTEM` and `SWIFTPM_DEFAULT_BUILD_SYSTEM` changed nothing).
2. **swiftbuild writes another layout.** `swift build --arch arm64 --show-bin-path` answers `.build/out/Products/Debug`:
   one `<Target>.swiftmodule` and one `<Target>.o` per library target, directly in it, with no `Modules/` folder and no
   `<Target>.build/` folders. With `--build-system native` the same command answers `.build/arm64-apple-macosx/debug`,
   the layout every compiled check is written against (`-I "$BUILD_DIR/Modules"`, `"$BUILD_DIR"/SrtFlowCore.build/*.o`,
   `@"$BUILD_DIR/SrtFlow.product/Objects.LinkFileList"`).
3. **A bare build leaves the native folder's products as they were.** A smoke or check that reads
   `.build/arm64-apple-macosx/debug` after a bare `swift build` on Xcode 27 gets the code of the last native build. That
   is the Rosetta trap of the build doc 「架构坑」 in a new form, and the GUI smoke guide told testers to run a bare
   `swift build --arch arm64` before assembling a test app from that folder.
4. **The release build switched too, without a sign.** `scripts/build-app.sh` built `-c release` with the default build
   system and copied the executable, the resource bundle and the helpers from wherever `--show-bin-path` pointed, a
   layout nobody had tested for packaging or signing. No release or Beta build was made on the Mac until this fix.
5. **CI couldn't see it.** The macos-26 runners have Xcode 26.6 (Swift 6.3.3), where native is still the default. CI
   would fail the same way the day the runner image moves to Xcode 27.

## Fix

The user's choice (2026-12-10, B116 option A): pin the native build system everywhere, CI included, instead of teaching
the scripts swiftbuild's layout (option B).

- **`scripts/swiftpm.sh`** (new, sourced): `swiftpm build|run|test|package …` runs `swift <command> --build-system
  native …`. It refuses a caller's own `--build-system` (SwiftPM takes the last one given) and an unknown command, and it
  uses only `"$@"`, which bash 3.2 allows empty under `set -u` (an empty array it calls unbound).
- **133 SwiftPM calls in 63 scripts go through it**: every compiled check, `check-all.sh`'s plain build and
  SrtFlowCoreChecks, `check-local.sh core`, `scripts/build-app.sh`, the smokes, the renders and the vocabulary export.
  Every `--show-bin-path` query is included, since a build and its bin path must name the same folder.
  `scripts/build-beta-app.sh` builds nothing (it copies `dist/SkyCut.app`). The GUI smoke guide, the timeline zoom
  regression steps and the build doc's commands now say `swift build --build-system native --arch arm64`.
- **`.github/workflows/checks.yml`** "Build app": `swift build --build-system native --arch arm64`.
- **Guards that recognised the old text learned the helper's form.** `checks/check-all-shards.sh` treats the plain
  `swiftpm build` line and `swiftpm build … --product SrtFlow` as full-App checks: `origin/main`'s version read the
  converted scripts as 12 full-App checks instead of 14 and stayed green with the App build moved to shard 5.
  `checks/no-swallowed-build-output.sh` also refuses `swiftpm build|run|test … >/dev/null`.
- **The rule's guard**: `checks/native-local-checks.sh` section 5 (its AGENTS.md line unchanged; details in the check
  catalog). `checks/native-local-checks/swiftpm-calls.py` finds every SwiftPM call in `scripts/`, `checks/` and
  `.github/workflows/` that neither goes through `swiftpm` nor carries the flag. It runs its own red and green cases
  first (`swiftpm-cases.py`), and `swiftpm-probe.sh` runs the helper against a fake `swift` under `/bin/bash` 3.2.
- **The long-term rule**: [coding standards](../architecture/coding-standards.md) section 6, rule 5, and the build doc's
  "SwiftPM's build system" ([build and packaging](../build/build-and-packaging.md)): why, how to build by hand, the
  deprecation warning, and what to do when a toolchain drops `native`.

## Verification

- **The stale products, on a scratch package** (Swift 6.4.2): built native, changed the source, built bare. The bare
  build's bin path was `.build/out/Products/Debug`, whose binary printed the new value; the one in
  `.build/arm64-apple-macosx/debug` still printed the old value.
- **Local runs on the developer Mac without any wrapper** (`which -a swift`: `/usr/bin/swift` only), a fresh worktree:
  - the cold native debug build: 114 s;
  - `scripts/check-local.sh mcp project-file video-fade web-motion sky-studio ci-build-cache dmg`: all scan guards
    (143 s) and the seven checks green. `mcp`: 138 s, 12,335 MCP checks, the vocabulary export that failed first
    included. `project-file`: 14 s. `video-fade`: 36 s. `web-motion`: 52 s, 166 passed. `sky-studio`: 62 s, 9,259 plus
    32 checks. `ci-build-cache`: 10 s, 0 rebuilt after the content-derived file times, 4 without them. `dmg`: 26 s;
  - `python3 checks/MCP/SmokeClientChecks.py` (the smoke launchers with a fake `swift`): 16 tests OK.
- **The guard, reverse validated.** Each of these turned `checks/native-local-checks.sh` red at the right file and line,
  and it was green again once the file was restored:
  - one script's call put back to `swift build`;
  - the workflow's "Build app" without the flag;
  - a temporary Python file running `subprocess.run(["swift", "build", …])` (green with the flag);
  - the helper without `--build-system native` (red four ways: the pinned line, the self-test, the scan, the probe);
  - a script that no longer sources the helper;
  - the helper given `--build-system swiftbuild`.

  Run over an export of `origin/main` from before the fix, the scanner reported exactly the 133 script calls and the
  workflow line, and nothing else.
- **The adapted guards, reverse validated.** `checks/no-swallowed-build-output.sh` is red on a temporary script with
  `swiftpm build … >/dev/null`. `checks/check-all-shards.sh` is red on a copy of `check-all.sh` with the plain App build
  in shard 5, where `origin/main`'s version stays green.
- **The release build, through the real `scripts/build-app.sh`**, compared with the installed SkyCut 0.18.80 (built
  2026-12-05 against the macOS 26.5 SDK, before Xcode 27.2 arrived, so native; read only). The Mac has the Developer
  ID in its keychain, so `SKYCUT_ALLOW_ADHOC=1` alone would still have signed with it and notarized. Stubs first in
  PATH therefore made it a build for oneself: `security` listed no identity, and `codesign` with an identity,
  `notarytool`, `stapler` and `spctl` were refused; none was asked for.
  - The cold native `-c release` compile took 250.6 s. `--show-bin-path` gave `.build/arm64-apple-macosx/release`, and the
    whole script finished in 268 s: ad-hoc signature with the hardened runtime verified, notarization skipped, DMG built.
  - The two bundles have the same file tree, except the installed copy's stapled ticket (`Contents/CodeResources`). The
    same four arm64 Mach-O files, the same rpaths (`/usr/lib/swift`, `@loader_path`, the toolchain's back-deploy
    folder), the same 30 files in `Contents/Resources`, the same Info.plist apart from the version, and the same two
    entitlements with the hardened runtime.
  - The executables differ only in the SDK version (26.5 → 27.2) and, in the main executable, one more weak library
    from the new SDK (`/usr/lib/swift/libswiftCompression.dylib`): toolchain changes, not build-system ones.
  - `scripts/check-dmg.sh` on that DMG passed. The bundle was then unregistered from LaunchServices and deleted, with the
    DMG; nothing was installed.
- **SrtFlowCoreChecks through `swiftpm run`**: 5,169 checks passed. `swift run --build-system native` printed no
  deprecation warning; `swift build` and `swift package` print one per call.
- **CI** (Xcode 26.6, Swift 6.3.3) runs all of `check-all.sh` with the flag on this fix's pull request; the run's
  numbers are recorded there.

## Lessons

1. **A toolchain upgrade can move the build without failing it.** The products still appear, just in another folder,
   and the old ones stay where the scripts look. Pin what the scripts depend on (here the build system), and ask for the
   bin path the same way as the build.
2. **A layout written into scripts is a dependency on the build system**, not only on the code: `Modules/`,
   `<Target>.build/*.o` and `Objects.LinkFileList` exist only in the native layout.
3. **Changing a command's text narrows every guard that greps for the old text.** `check-all-shards.sh` stayed green
   while losing two full-App checks. After a mechanical rewrite, run each guard that names the old text against the
   converted tree, and against a mutation the rewrite should still catch.
4. **CI and the developer Mac don't share a toolchain.** A green CI run doesn't prove the local checks work, and a local
   failure right after an Xcode update is the toolchain's until shown otherwise.
5. **A deprecated option buys time.** `native` "will be removed in a future release"; the build doc lists what moving to
   swiftbuild's layout takes, so that day starts from a list, not from a red run.
6. **On the developer Mac, `SKYCUT_ALLOW_ADHOC=1` alone is no test build.** The opt-out only applies where no
   Developer ID of the team is found ([signing](../architecture/code-signing-and-permissions.md)); this Mac has the
   pinned one, so `build-app.sh` signs with it and submits to Apple. Testing the release path there takes stubs in
   front of `security`, `codesign`, `xcrun notarytool` / `stapler` and `spctl`, as above.
