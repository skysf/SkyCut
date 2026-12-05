# 2026-12-05 With a Retina panel and a 1x display, the web-motion renderer refused every page

## Symptom

On the user's Mac, a MacBook's Retina panel with a 1x external display attached, every web-motion render failed with
"The renderer could not fix the page's size: the page sees 320.0×180.0 CSS px at 0.5x, expected 320.0×180.0 at 1.0x."
The failure hit `set_motion`, the Motion panel and official templates alike. The Mac ran macOS 26.5.2 with WebKit
21624.2.5.11.8 (Safari 27.2, installed 2026-12-04).

- `scripts/check-web-motion.sh` on the unchanged renderer: 113 passed, 13 failed. Nine were this refusal: every normal,
  clock, layout, alpha and hostile page that got past loading.
  - The other four were the `tooNew` process-retry checks. Their fixture waits 2 s for four 50 ms samples, and the machine
    load was 16–19 at the time. They passed in the next run, at load 3.
- `scripts/check-motion-placement.sh`: both groups stopped at their first render, core at 1 of 22 and official at 1 of 11.
- Lane MOT1 found it while testing #586, which makes a page the AI's first choice for titles. The installed 0.18.78 hits
  the same refusal.

## Root cause

1. **WebKit picks a windowless view's backing scale when the view is made, from `NSScreen.main`.** By Apple's
   definition, `NSScreen.main` is the display with the keyboard focus, which in a helper without windows is another app's
   window. A probe made eight windowless views in one process, and each view's scale matched `NSScreen.main` just before
   the view was made:
   - `NSScreen.main` was the Retina panel (2) before the first view was made and the 1x display after it;
   - the first view got scale 2, and the other seven got 1.

   MOT1 saw the same pattern twice. A third time the later views got 2, so the result depends on where the focus is.
2. **The renderer assumed one scale per helper process.** `HelperRun.calibrate()` measured the scale once, on the
   calibration page (the first view), and `loadPages()` sized every page instance for it. The view's points were set to
   pixels ÷ scale and `pageZoom` to pixel ratio ÷ scale. A worker that got scale 1 after a calibration at 2 reported
   `devicePixelRatio` 0.5 instead of 1, so `validate` refused the page.
3. **Sizing each view for the scale it got would not have been enough, because the scale changes the pixels.** The same
   output can be drawn at scale 1 with zoom r or at scale 2 with zoom r/2. A probe drew both, pinning each scale with
   WebKit's override:
   - Boxes and canvas drawings came out identical.
   - DOM text differed by up to 255 levels in 41,618 bytes. Glow and SVG edges differed by up to 39 levels.
   - The cause is WebKit's minimum logical font size, 9 pt after the zoom. At zoom 0.5, a 15.5 px font is computed as
     18 px. This happens on the common 1920×1080 page with a 1080 px layout as well as on 320×180 pages.

   So a scale-1 worker and a scale-2 worker draw different frames, and "same t twice" fails as soon as the workers differ.
   A Retina Mac and a 1x Mac (or one Mac with the focus on either display) also drew different pixels for the same page and
   the same versions. That breaks the cache's rule of one fingerprint, one picture.
   - The existing manual regression item "a non-Retina display and a Retina one give the same frame hashes" was never true
     for text.
   - MOT1's local workaround rebuilt each worker for the scale it reported. It rendered on this Mac because the workers
     happened to share scale 1 there. It would have failed "same t twice" whenever the workers' scales differed, and it
     drew different text depending on the focused display.

## Fix

Every page instance is pinned to backing scale 1 before it loads, so no display can change what a page draws.

- `Sources/SrtFlowWebMotion/BackingScale.swift` (new): `pin` sets WebKit's non-public device-scale override
  (`-_setOverrideDeviceScaleFactor:` through key-value coding) and reads it back. `simulateDisplay` is the test seam:
  `SRTFLOW_WEB_MOTION_TEST_SCALES=2,1` gives each new view such a scale before the pin, in creation order, as a Mac with
  mixed displays does.
- `PageWorker.init` calls both for every view: the calibration page and every worker. The rest of the renderer is
  unchanged.
  - The calibration still measures the scale (now 1), and workers are sized from it.
  - Each worker's ratio is still checked after loading. When it differs, the message now names both backing scales.
  - With one scale for every view, the alpha calibration's fast or public choice holds for every worker.
- Scale 1 was chosen over 2 for two reasons:
  - The view's points are then the output's pixels, as SkyCut's own text is drawn.
  - WebKit's minimum-font enlargement starts at half the CSS size it does at scale 2: below 9 px instead of 18 px on a
    1080 px page.
- If a WebKit has no override, the renderer behaves as before. On a Mac whose views get different scales, such a WebKit
  refuses with the new message.
- `WebMotionVersion.renderer` is now 2 (`Sources/SrtFlowWebMotionKit/WebMotionResult.swift`), because renders made at
  scale 2 drew small text larger. Without the bump, Re-render would keep reusing such a movie. The e2e golden's
  `renderer` follows.
- Ride-along (test tooling): `scripts/gui-smoke/client-measure/smoke-env.sh assemble` now copies `skycut-web-motion`
  into the test App, so harness runs can render `set_motion`.

## Verification

On the user's Mac, with both displays online: the built-in Retina LCD at 2560×1600 and an external display at 1920×1080 (1x).

- `scripts/check-web-motion.sh`: 165 passed, 0 failed (before: 113 / 13).
- `scripts/check-motion-placement.sh`: 239 core and 167 official checks pass (before: both groups stopped at their first
  render).
- New `scale` group in `checks/WebMotion/ScaleChecks.swift`. A page with a 13 px caption, a shadowed title and an SVG
  stroke is rendered with views given scale 1 (the reference) and then:
  - this Mac's own displays;
  - a Retina display (2);
  - 2 then 1;
  - 1 then 2;
  - 1, 2, 1, 2.

  Each must be accepted at backing scale 1 with the reference's 12 frame hashes. A scale the helper cannot give refuses the
  render, and a negative control (`SRTFLOW_WEB_MOTION_TEST_BREAK_SCALE_OVERRIDE`) requires that refusal: without it, a
  WebKit with no override passed every case on one 1x display (found in review).
- Reverse verification: with `BackingScale.pin` removed, the group failed 5 of its 6 checks. This Mac's own displays and
  each mixed injection were refused. The Retina-only injection was accepted at scale 2 with all 12 frames different.
  Restored, all 6 passed.
- A staged test App (`smoke-env.sh assemble` and `start`, `open -g`, `set_view mode=background`, a synthetic clip) rendered
  a `set_motion` page through the MCP driver: 2.1 s on 3 page instances, all six page checks passed. `look` showed the
  96 px title and its 15.5 px kicker over the clip, and the frontmost app never changed.
- Manual (before a release): [web-motion renderer](../architecture/web-motion-renderer.md) section 14, a Retina panel
  plus a 1x display, `set_motion` and the Motion panel with the focus on each display.

## Lessons

- A windowless view's backing scale is not a property of the Mac: it can differ between views of one process. Pin it,
  never measure it once.
- Before adapting to an environment value, check whether the value changes the output. Here the scale changed the zoom,
  and the zoom changed the text size, so adapting would have traded a refusal for frames that differ.
- The long-term rule: [web-motion renderer](../architecture/web-motion-renderer.md) section 10, "One backing scale for
  every page instance".
