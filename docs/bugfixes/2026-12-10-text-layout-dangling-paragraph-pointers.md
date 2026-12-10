# 2026-12-10 Text layout handed CoreText two dangling pointers

## Symptom

Nothing visible yet. While pinning SwiftPM's build system (B116), the first builds with Xcode 27.2 (Swift 6.4.2) printed
two warnings in `Sources/SrtFlow/VideoEditTextLayout.swift` (lines 331 and 336 on `8184ccc9`):

```
warning: cannot use inout expression here; argument 'value' must be a pointer that outlives the call to
'init(spec:valueSize:value:)' [#TemporaryPointers]
```

The paragraph style of every text overlay (alignment, line spacing) was built from pointers that were no longer valid when
CoreText read them. That is undefined behaviour: it worked in every build so far, and an optimized build may read garbage
for the alignment or the line spacing. 0.18.81 is the first release built on this Mac with Xcode 27.2.

## Root cause

`TextTypesetter.attributedString` built two `CTParagraphStyleSetting(… value: &alignment)` /
`(… value: &lineHeightMultiple)` in an array, then called `CTParagraphStyleCreate(settings, settings.count)`. An `&x`
argument converted to a pointer is valid only during the call it is passed to, here each setting's initializer. The
array kept the pointers and CoreText dereferenced them one call later. It worked because both variables happen to stay
in the same stack frame until the function returns; nothing in the language promises that, and the optimizer may reuse
or move them.

Why nothing caught it before:

- The compiler only warns, and the warning can't be made an error. CI's Swift 6.3.3 printed the same two warnings on every
  compile of the file (20 times in #594's run), among about 4,000 other warning lines of a full build.
- The diagnostics are errors in the compiler's own tables (`GROUPED_ERROR`, group `TemporaryPointers`) that the type
  checker downgrades to warnings. On Swift 6.4.2, neither `-Werror TemporaryPointers` nor `-warnings-as-errors`, nor
  `-swift-version 6`, turned them into errors (tested on a scratch file; the group name itself is accepted). So the
  brief's first choice, `swiftSettings: [.unsafeFlags(["-Werror", "TemporaryPointers"])]` in `Package.swift`, could not
  work.

## Fix

- `Sources/SrtFlow/VideoEditTextLayout.swift`: `paragraphStyle(alignment:lineHeightMultiple:)` builds both settings and
  calls `CTParagraphStyleCreate` inside nested `withUnsafeBytes(of:)` closures, so both pointers outlive the create call.
  Same values, same sizes, same order: behaviour unchanged.
- The sweep: a cold debug build of the whole package (the App, `skycut-mcp`, `skycut-web-motion`, `SrtFlowCoreChecks`
  and the libraries) and a cold `-c release` build with Swift 6.4.2 reported exactly these two `TemporaryPointers`
  diagnostics and no other in `Sources/`. `checks/` and `scripts/` have none either (a scan of their Swift for the forms,
  and #594's CI log, where every compiled check's warnings appear).
- The guard, `scripts/check-temporary-pointers.sh`, reads the compiler's own verdict instead of a pattern: SwiftPM always
  writes serialized diagnostics (`.dia`) next to the objects, one per source file in a debug build and one per module in a
  release build, and a file's `.dia` changes only when that file compiles. Any of them naming the `TemporaryPointers`
  group (or holding its text) fails the check, whatever form the conversion takes (`&x` into a C struct's pointer field,
  `UnsafeRawPointer(&x)`, an array into `UnsafePointer`). Before that it builds a two-file fixture package with the same
  toolchain and configuration, the bug's pattern next to the fix's: unless exactly the bug's file is flagged, it stops
  with exit 2 rather than pass everything.
  - Only the current build counts (fix round 1): `.build` keeps the `.dia` of removed targets and files, and a missing
    `.dia` isn't rebuilt by an incremental build. So the targets and sources come from `swift package describe`, a removed
    target's or file's old `.dia` is never read, and a current file or module without one means no verdict (exit 2). The
    fixture builds with every `SWIFTPM_*` variable cleared: `SWIFTPM_BUILD_DIR` would send it into the build under test.
  - `scripts/check-all.sh` runs it in shard 1 right after the full App build (CI: Swift 6.3.3, debug).
  - `scripts/build-app.sh` runs it on the release build before anything is packaged (this Mac: Swift 6.4.2, `-O`), next
    to `scripts/debug-hook-probe.sh`; `checks/release-signing.sh` pins that line in build-app.sh's order.
- The rule: [Text overlays](../architecture/text-overlays.md), "Pointers handed to CoreText outlive the create call".

## Verification

- Red before the fix, green after (each run builds and probes):
  - debug: `origin/main`'s file put back → red, «Sources/SrtFlow/VideoEditTextLayout.swift: 2× cannot use inout
    expression here…»; the fix restored (byte-identical) → green, 1,215 diagnostics files read, 8 s;
  - release: the cold `-c release` build of `origin/main` → red, «SrtFlow (whole module): 2×…»; after the fix the
    incremental release build → green.
- The probe can't go blind quietly: a copy whose scan matches nothing stops at the control (exit 2), an empty bin folder
  exits 2, and a scratch package with `UnsafeRawPointer(&n)` and `UnsafePointer<Int>(array)` is flagged (2×, the clean
  file not). Removing the probe's line from `build-app.sh` turns `checks/release-signing.sh` red; removing it from
  `check-all.sh` turns `checks/check-all-shards.sh` red.
- Fix round 1 (Codex found the first version passed the old file with its `.dia` removed, and failed on old `.dia`
  files of removed code): the old file kept with its `.dia` removed now exits 2; the built-in cases (a removed target and
  a removed module-named file → green, a current file without its `.dia` → exit 2) each failed against a mutation that
  brings the old reading back, and a scan that stops counting missing files fails the control. With `SWIFTPM_BUILD_DIR`
  set to the build under test the probe stays green in both configurations and no fixture product lands there.
- Same pixels: a scratch harness rendered 60 overlays through `TextRenderer.render` (3 alignments × line spacing 0.6, 1,
  1.25, 2.5, 3 × four texts: one word, two lines, a wrapped title, Chinese with a line break) at 1920×1080 and printed each
  bitmap's origin, size, inked pixels, line origins and SHA-256 of its RGBA bytes. Built with the old and the new file,
  each `-Onone` and `-O` (Swift 6.4.2): all four outputs byte-identical (57 distinct bitmaps; the matrix moves the first
  line by 0 / 221 / 442 px with the alignment and the second by 250 px at 2.5×). The old code under `-O` rendering the
  same is the "works today".
- `scripts/check-text-render.sh` 215/215 as committed and once more built with `-O` (a temporary local copy);
  `scripts/check-local.sh text-render subtitle-burn-size video-fade mcp temporary-pointers` green.

## Lessons

1. A warning that stays a warning is invisible among thousands. When the compiler can't promote a group to an error,
   read its serialized diagnostics: they are complete after incremental builds too, and they name the group.
2. A pointer made from `&x`, an array or a string lives for one call. When anything keeps it (a C struct's field, an
   array of settings, a stored `Unsafe…Pointer`), put `withUnsafeBytes(of:)` / `withUnsafePointer(to:)` around every use.
3. A new Xcode can surface old undefined behaviour: before the first release built with it, build every product and
   compare the warning groups with the previous toolchain's.
4. A check that reads build products reads only the current build (what the package says now, not what the folder
   holds) and refuses to judge when one it needs is missing: a build folder keeps old files and doesn't restore lost ones.
