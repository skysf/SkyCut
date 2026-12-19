# Web-motion renderer: a page becomes a movie, outside SkyCut

> Covers: `skycut-web-motion` (the helper process that renders a motion web page), SkyCut's API for it
> (`WebMotionRenderer.render`), the page contract, the locks, the time and memory limits, the page clock, the transparent
> background, the page checks before a movie is accepted (MCP-75), versions, packaging, and the checks that pin all of it.
> Also covers MCP-74's stored source, project-relative cache and `set_motion` AI call (2026-11-17).
> Since 2026-12-19 also the renderer's side of code shots: moments, the secure origin and the method ladder, part renders, a movie
> and its receipt as a pair. Their long rules, and what follows a moment, are in [code shots](code-shots.md).
> The shared library and panel contract is in [motion presets](motion-presets.md).
> Its three original bundled pages use this same renderer and project/cache path; see the official-template contract there.
>
> Origin (2026-11-16/17): the web-motion probe (internal research, `2026-11-16-web-motion-probe/report.md`) showed that an
> AI-written page rendered with the Mac's own WebKit gives frame-exact, transparent titles whose text matches SkyCut's own.
> The precondition — alpha video on upper tracks, the same in preview and export — was merged as #430
> ([freeze frame 4a3](freeze-frame.md)). The user decided (「按建议」, 2026-11-16): the network lock is never relaxed;
> transparency uses the fast non-public switch with a calibration before every render and switches to the public way by
> itself when wrong. Task G10 built the renderer. Every movie was ProRes 4444 until 2026-12-13; opaque pages are HEVC since (section 8).

## 1. Why a helper process

The page is code written by an AI, run on the user's Mac. WebKit has no public way to stop one page or to cap its memory:
inside SkyCut, a page stuck in `while (true) {}` could only be waited out, and the probe watched a page grow to 1.5 GB.
So pages render in a separate command-line process, `skycut-web-motion`, started per render. SkyCut can kill it at any
moment; its WebKit processes (WebContent, GPU, Networking) end with it (measured: 0.1–0.3 s later, killed or not).

- **No window, no `NSApplication`.** A run loop and windowless `WKWebView`s. Measured 2026-11-17: as fast as the probe's
  off-screen window (the probe's lightest 1080p title: 25 frames/s on one page, 66 on three), and nothing can ever appear on
  screen.
- **Command line, not XPC**: same pattern, packaging and signing as `skycut-mcp`; no launchd plist, nothing to register.
- **One render at a time** (`WebMotionRenderGate`): three helpers at once measured slower than one helper drawing on three pages.

## 2. The renderer API

`WebMotionRenderer.render(_ job: WebMotionJob, verify:, publish:) async throws -> WebMotionRender`

- `WebMotionJob`: page HTML, parameters (a JSON object), duration, output size, fps, output URL; optional layout height
  (default 1080), seed, clock epoch, page instances (default 3), sample count for "same t twice" (default 8), alpha path
  (default `.auto`), movie format (default `.auto`, section 8), limits (default `WebMotionLimits.standard(frames:)`). Code shots
  (2026-12-19) add the attempt's `method` and the `capability` that admits a `webgpu` one, `strictMoments` (a render the AI asked
  for in this call) and a `composite` (part of a shot, or a composite drawn again): [code shots](code-shots.md).
- `WebMotionRender`: the movie, the `WebMotionResult` (checks, frame hashes, alpha path and calibration, whether any frame
  is translucent, the movie's format and why, versions, timing) and the peak memory. The movie is written next to the output first; once the helper's
  checks and the caller's `verify` passed, it is renamed over whatever is at the output in one step
  (`WebMotionCacheFiles.install`, on `WebMotionCacheFiles.queue`). What was there is never removed first: a failed `verify`
  or install leaves it as it was ([case](../bugfixes/2026-11-19-web-motion-rerender-deletes-cached-movie.md)). A `publish`
  takes the place of that rename: the cache publishes the movie with its receipt as a pair (section 15).
- Errors (`WebMotionRenderError`): `.rejected(result)` — the page failed a check or a time limit, `result.failure.message`
  is the page's own text (give it back to the AI verbatim); `.killed` — SkyCut stopped it (memory, or a helper that ignored
  its own limits); `.rendererFailed` — not the page's fault (a lock unavailable on this macOS, the encoder, a crash);
  `.invalid`, `.helperMissing`, `.cancelled` (cancelling the task kills the helper). Code shots add `.capability` (exit 5: the
  method this attempt was given can't draw here, and SkyCut tries the next one), `.partRefused` (exit 6: part of the shot can't
  be drawn this way, with one reason) and `.noMethod` (no method the page names can draw here).
- `WebMotionRenderer.calibrate()` runs the helper's calibration task: two fixed pages of its own, no movie, and back comes what
  this Mac's WebView can draw with (`WebMotionCapability`, [code shots](code-shots.md) section 5).
- Callers that run it for AI work run it inside `AIJobs` (App Nap, [AI interface (MCP) rule 59](ai-control-mcp.md)).
- The helper is found at `SRTFLOW_WEB_MOTION_HELPER` (checks), `SkyCut.app/Contents/Helpers/skycut-web-motion`, or next to
  SkyCut's own executable (`swift run` builds every product into one folder).

## 3. The page contract

| What | Rule |
| --- | --- |
| Entry point | `window.motion = { frame(t), duration?, ready? }`. `frame(t)` draws the picture for t seconds and nothing else. It may return a promise; `ready` (a promise) is awaited once after load (decode images, wait for fonts) — it must not wait on timers |
| Parameters | `window.MOTION_PARAMS`: the job's JSON object, frozen, defined before any page script |
| What is rendered | `window.MOTION_RENDER`: `{ width, height }` in CSS px, `pixelWidth`, `pixelHeight`, `fps`, `duration`, `frames`; and `method` only for a page that names its methods (below) |
| Moments (2026-12-19) | `window.motion.moments = { land: 1.5 }`, or a function returning such an object, from `MOTION_PARAMS` and `MOTION_RENDER`'s size, fps and duration only (never its `method`). Names: a lowercase letter, then up to 31 lowercase letters, digits or underscores; at most 24; seconds inside the render; `hit` is SkyCut's. Read at load in every page instance and snapped to the first frame at or after each ([code shots](code-shots.md) section 2) |
| Methods (2026-12-19) | A page that draws with the GPU names its methods, best first: `<meta name="skycut-methods" content="webgpu webgl2 2d">`. SkyCut sends one per attempt, read as `MOTION_RENDER.method`; WebGPU only through the OffscreenCanvas pattern. Without the tag nothing changes ([code shots](code-shots.md) section 5) |
| Viewport | 1080 CSS px tall by default, width from the output's aspect ratio (607.5 for 1080 × 1920): SkyCut's text sizes are defined on a 1080-high canvas ([text overlays](text-overlays.md)), so a page's px match them. The page is drawn straight at the output size (vector zoom), never scaled from a bitmap |
| Fonts | The Mac's own (same as SkyCut's text). No web fonts, no images except `data:` / `blob:` |
| Pure function of t | No state carried between frames, randomness only from `Math.random` / `crypto` (seeded), CSS animations that exist at load (they run from t = 0). Frames are drawn by several page instances, out of order in the second pass; a part render draws single frames (section 15) |
| Not allowed | Network, files, frames, workers, eval, navigation, new windows, camera / microphone / location / clipboard / notifications, storage that survives |

## 4. The locks

Measured 2026-11-17 with a page that aims every network path at a local TCP + UDP listener (`checks/WebMotion/ReachPages.swift`).
The probe's lockdown (first four rows) let two kinds of traffic out: **WebRTC sent STUN over UDP and TURN over TCP, and
link preconnect opened TCP connections** (from `<link rel=preconnect>`, and from a clicked link even though the navigation
itself is refused) — content rules and CSP do not cover either.

| Lock | How | Closes |
| --- | --- | --- |
| Content rules | `WKContentRuleList`, one rule blocking every URL | fetch, XHR, beacon, sockets, event source, images, styles, fonts, scripts, media, frames |
| CSP in the page | `WebMotionPageHTML.locked`: Content-Security-Policy + `x-dns-prefetch-control: off` before any page markup (after a leading doctype), no line break added | the same loads in the page (each also by itself), workers, eval, form posts; violations become page errors the AI can read |
| Navigation | only the first main-frame load of the one URL that load was meant for (`about:blank` from `loadHTMLString(_:baseURL: nil)`; for a `webgpu` attempt only, the secure origin below); later navigations and subframes cancelled; `createWebViewWith` → nil | navigation, popups, downloads, subframe loads; no file URL, no origin (a `webgpu` attempt: only its own) |
| Storage | non-persistent data store | cookies / localStorage / IndexedDB surviving a render |
| Permissions | media capture denied in the UI delegate; no geolocation or notification delegate; JS dialogs answered at once | camera, microphone, location, notifications, clipboard (no user gesture), a dialog blocking a frame |
| **WebKit feature switches** (non-public) | `Lockdown.switchOff`: `PeerConnectionEnabled`, `LinkPreconnect` (both leaked), `LinkDNSPrefetchEnabled`, `WebTransportEnabled`, `LinkPreconnectEarlyHintsEnabled`, `BeaconAPIEnabled`, each read back after setting | WebRTC (even from a fresh `about:blank` iframe realm: deleting the constructor in JS would not do), preconnect, DNS prefetch |
| **Secure origin** (2026-12-19, a `webgpu` attempt and its calibration only) | the page loads at `https://motion.skycut.invalid/` (`loadHTMLString` with that base URL); `Lockdown.secureContextFeatures` switches off and reads back 33 more WebKit features; the GPU rules script removes the secure-context interfaces without a switch; admitted only with a calibration that proved it on this macOS build, WebKit and Mac | what a secure context adds besides the GPU: storage, the file system, the Cache API, cookies, broadcast and lock channels, service and shared workers, notifications and push, credentials and payments, clipboard and share, media devices, location, wake locks, speech, gamepads, device orientation |

- **Fail closed.** A missing switch, a switch that stays on, or a rule list that does not compile refuses the render
  (`rendererFailed`). The network lock is never relaxed (user, 2026-11-16).
- DNS prefetch cannot be observed without touching the Mac's DNS (not allowed on this machine): it is locked by the switch
  and the meta tag and verified by reading the switch back, not by watching DNS.
- Pages only ever load in the helper: SkyCut's own web-motion code has no `WKWebView` (`checks/web-motion-wiring.sh`).
- **The secure origin is gated** (code shots, 2026-12-19): WebGPU exists only in a secure context, so a `webgpu` attempt alone
  loads there; every other page keeps `about:blank` and byte-identical scripts. The calibration run proves it under these very
  locks (one delegate URL, the first load only, a secure context at that origin, cookies and storage refused, the page's surface
  the legacy page's plus the GPU and the clock-seeded `crypto.randomUUID`, a second navigation refused); a newer WebKit that adds
  anything fails the proof by name. After load, a `webgpu` page must be a secure context at that origin and every other page has
  `about:blank`'s opaque origin, else the render is refused. A missing switch refuses the secure load; anything unproven makes
  WebGPU unavailable, with why; no lock is relaxed for it. `.invalid` is a reserved name, not an egress guarantee: the locks are.
  Rules: [code shots](code-shots.md) section 5.
- What no lock can stop: a page can draw anything (a fake interface, misleading text) — a person looks at the result;
  a page can tell which fonts this Mac has (nothing leaves the Mac). Found 2026-12-19, not fixed: a same-origin `about:blank`
  iframe inside a `webgpu` page keeps the interfaces the GPU rules removed (the script runs in the main frame only), and its GPU
  queues aren't awaited; no network or storage is reachable from it.
- **A page that navigates** (`location.href = …`) is refused, and WebKit then never settles `document.fonts.ready` although
  `document.fonts.status` is `loaded` (measured): the clock waits for fonts only while they are loading. Before that fix the
  render waited out its load limit and blamed "an endless loop". A navigation in `<head>` can also stop the parser: the
  page then fails "frame entry".
- Every page instance is kept until the helper exits, also one rejected while loading (released at once, WebKit tore it
  down before anything was done with it; the checks need it alive to prove nothing leaks afterwards).

## 5. Time limits

`WebMotionLimits` (defaults `standard(frames:)`): load 15 s (per page instance: load, fonts, `motion.ready`), script 4 s
(one frame's JavaScript), snapshot 15 s, total 60 s + 4 s per frame (a page may be drawn twice, section 8), at most 30 min. Caps: output ≤ 3840 × 2160 either
way, even sizes ≥ 16, ≤ 60 s, 1–120 fps, page ≤ 2 MB, parameters ≤ 256 KB.

- **The helper enforces them and exits.** The page's JavaScript runs in WebKit's own process, so the helper's main thread
  stays free while a page loops forever and its timers fire on time (`Deadline.within`). The probe's first version waited
  inside a task group for the stuck call and hung until the total limit.
- **SkyCut backstops a helper that does not**: no event for longer than its slowest single step allows
  (max(load, script + 2 × snapshot)) + 10 s, or past its total + 10 s → SIGKILL.
- The helper also stops when SkyCut is gone (its parent changed).
- End-to-end checks wait through the frame-based total, the App's backstop and teardown before treating a live
  render as stuck. Record the last operation and window state when a test's deadline expires.
- Frames are drawn several at a time; when several fail, the earliest is reported.
- **Frames only from timing inside the caps.** `WebMotionRequest.frameCount` turns a duration and frame rate into frames
  only when both are inside the caps (`timingWithinCaps`, at most 7,200 frames) and is 0 otherwise; `problems()` refuses
  the rest in plain words. Nothing may convert duration × fps to `Int` before that check: a finite 10^20 s duration (an AI
  argument, `parameters.duration`, a damaged project record) overflowed inside validation and quit SkyCut and the helper
  ([case](../bugfixes/2026-11-19-web-motion-huge-duration-quits-app.md)). A stored frame rate outside the caps is named by
  this validation; the inspector's own message covers only its length field.

## 6. Memory

WebKit has no public per-page cap, so SkyCut watches the render every 0.25 s: the footprint (`proc_pid_rusage` physical
footprint, what Activity Monitor shows) of the helper plus the WebKit processes it reported (non-public accessors
`_webProcessIdentifier`, `_gpuProcessIdentifier`, `_networkProcessIdentifier`; a missing one is skipped), and the Mac's
pressure (`kern.memorystatus_vm_pressure_level`). `WebMotionMemoryPolicy` decides:

| Mac | Kill when |
| --- | --- |
| normal | the render uses more than its budget: min(3 GB, a quarter of memory, at least 0.5 GB) |
| warning (low memory) | the render uses more than 1 GB |
| critical (out of memory) | always: the render is the one thing SkyCut can give back right away |

Measured: the check pages (320 × 180) peak at 45–80 MB in all; the probe measured 300–400 MB at 1080p (helper 70–130,
GPU process 200–280, each page about 25). The hog check (it grows 128 MB a frame; the watch looks every 50 ms there) has
used a 320 MB budget since 2026-11-20 ([case](../bugfixes/2026-11-20-web-motion-hog-budget-at-its-edge.md)).
- Against the earlier 600 MB, CI's runs from 11-18 to 11-19 were killed at 601–970 MB in 106 of 107; a quarter of those
  were within 20 MB of the budget, and one stalled at 509 MB and finished unkilled.
- With 320 MB, an M1 kills it at 529–626 MB after about 1 s (three runs).

After the helper ends, SkyCut waits until every reported WebKit process is really
gone (an exiting process can no longer be described while its pid still exists: that counts as not gone yet) and kills any
still running as the same process after 3 s (`WebMotionProcessTeardown`; only a process still identifiable as the same one
is ever signalled).

Real machine-wide pressure is not simulated in checks: `memory_pressure -S` would push every app on a shared Mac into
purging. The checks inject "critical" / "warning" readings and use a real hog page against a small budget.

Process discovery begins before the first calibration/load and samples the live retained-page collection every 50 ms,
including pages awaiting fonts/ready, rejected pages and replacement processes. Positive PIDs are unique and only changes
emit events; repeated sampling is not a progress heartbeat. A final scan stops discovery before `.result`, which remains
the terminal protocol line. Existing exit cleanup and test linger are not moved ahead of it.

A raw reported PID is not ownership. The parent retains its first monotonic receipt tick and retries unresolved identity
lookups on live watch ticks before measuring the real footprint. A candidate must have a positive kernel start-abstime
no later than that receipt; repeated reports never refresh the ceiling. BSD identity is read before the birth check,
and safely pinned identities remain in teardown history. Watch cancellation drains its serial handler before the final
snapshot. The ceiling guards post-receipt reuse; it does not introduce a helper-supplied process-identity protocol.
WebContent/GPU identifiers come from the view; networking comes from its configured data store only when
`_networkProcessExists` is true. The view's testing network getter can assert before first load and must not be polled:
`responds(to:)` checks selector availability, not that getter's initialized page/data-store precondition. This discovery
rule never shares stores or changes each view's nonpersistent configuration. Unavailable private getters retain their
existing reduced-coverage behavior; the public alpha path does not replace them.

`load-memory` is a separately selectable regression group: two sequential fixed 32 MiB pages use the first locked view
and an unresolved ready promise, preventing earlier calibration processes from masking missing discovery. An exact native
WebContent/held-byte/deadline probe and an observation of real live budget inputs gate the injected low budget. A finite
one-event child fixture proves nil-first identity retry during live sampling, not merely during teardown; an independent
identity owns test cleanup even on failure. Local reverse checks select this group instead of the existing frame hog
(320 MiB budget since 2026-11-20). See [the load-memory case](../bugfixes/2026-11-18-web-motion-load-memory-window.md).

## 7. The page clock

Before any page script runs, `PageClock.bootstrap` puts the page's time under the renderer:

- `performance.now()`, `Date.now()`, `new Date()` / `Date()` (from the job's epoch), `document.timeline.currentTime` read the
  render time;
- `setTimeout` / `setInterval` / `requestIdleCallback` run when the render time passes them, in due order, each seeing its
  due time (at most 10 000 per frame, an interval at least 1 ms); zero-delay timers from load run before the first frame;
- `requestAnimationFrame` callbacks run once per frame with the frame's time, before `frame(t)`;
- `Math.random`, `crypto.getRandomValues`, `crypto.randomUUID` come from a seeded generator re-seeded from (seed, t) at
  every frame: a frame's random numbers do not depend on what was drawn before;
- CSS animations and transitions, Web Animations and SVG (SMIL) animations are paused and set to the render time; those that
  exist when loading ends run from t = 0, later ones count from the frame that first saw them (differs per page instance:
  such a page fails "same t twice");
- errors (uncaught, unhandled rejections, thrown by `frame(t)`, blocked loads) are recorded verbatim with the frame time;
- the control object is non-writable and non-configurable.

**Rule: the takeover is written from the idea, for SkyCut** (2026-11-17). The probe tool's version was derived from
OpenFilm's code and must not be copied or adapted; the probe tool's names (`CLOCK_SHIM`, `FILM_CLOCK`) must not appear in
`Sources/` (scan guard). Not covered: `Intl` formatting of "now", a fresh iframe realm's own `Math.random` — both make a page
non-deterministic, which "same t twice" catches.

## 8. Transparent background, and which movie is written

- **Fast path** (default): WebKit's non-public "draws background" switch, so snapshots carry alpha.
- **Calibration before every render**: a 64 × 16 page (nothing / 50 % green / opaque red / 25 % white) drawn with the same
  locked configuration and zoom; each patch must read its premultiplied value ± 3 (`WebMotionAlphaCalibration`). Wrong
  (e.g. a macOS without the switch: the clear patch reads opaque white) → `.auto` switches to the public path by itself and
  reports why; `.fast` refuses.
- **Public path**: each frame drawn over opaque black and over opaque white (an inline `!important` background on `<html>`,
  restored before the next frame); alpha = 255 − mean(W − B) over the three channels, color = B clamped to alpha
  (`WebMotionPixels.deriveAlpha`). Two snapshots a frame (0–35 % slower measured, section 11); pages must not blend against
  what is behind them (`mix-blend-mode`).
- Measured 2026-11-17: fast and public paths decode to identical frames on the check's alpha page, and differ by at most
  0 / 1 / 2 levels on the probe's three titles (the probe: 0 / 1 / 2).

### The movie: HEVC for opaque pages, ProRes 4444 for the others (2026-12-13)

ProRes 4444 takes about 33 MB a second at 1080p whatever is drawn, and one film's motions filled 19.6 GB. The user decided (MCP-101;
numbers in the [plan](../plans/2026-12-13-motion-files.md)): both formats stay, the AI may pick one, SkyCut decides when it doesn't; real
transparency is never HEVC; movies already in a project stay as they are until their clip is rendered again.

- **A frame is opaque when its lowest alpha is at least 254** (`WebMotionPixels.opaqueAlpha`). Half-clear layers over an opaque fill
  round to 254 in WebKit's 8-bit blending: 28 of 30 stored pages marked transparent were that, in every frame. 253 is see-through.
  Frame hashes and "same t twice" stay on the pixels as drawn.
- **Every frame opaque → HEVC; one that isn't → ProRes 4444 with alpha.** `.prores4444` writes ProRes 4444 whatever the frames are;
  `.hevc` gives the same movie as `.auto`, because in HEVC the clear parts would be black. The result says which format was written, when
  the first see-through frame came and what an HEVC encoder that failed said (`WebMotionMovieReport`, plain facts).
- **HEVC** (`MovieSettings`): Main10, 4:2:0, constant quality 0.75, every frame whole (scrubbing as before, and no
  [optimized media](optimized-media.md) is made of it). On ten real pages 7.5 MB a second on average. In the exported film it looks like
  ProRes at the clip's own size, with slightly softer colour edges when enlarged to twice the size: that is what asking for ProRes 4444 is for.
- **SkyCut fills HEVC's 10-bit 4:2:0 buffers itself** (`WebMotionTenBit`). Never hand the encoder BGRA or full colour instead. BGRA goes
  through 8-bit YUV (black comes back as 1, 0, 1). Of full colour VideoToolbox keeps one sample in four and drops the rest: a one-pixel
  coloured line on an odd column turned grey, and thin coloured letters got a fringe. Averaged over the four, colours come within 1.3 dB of
  what an export makes of a ProRes movie; dropped, they were 1.7–3 dB below it (five real pages, 2026-12-13).
- **ProRes 4444**: premultiplied BGRA as WebKit draws it, every buffer tagged `AlphaChannelMode = premultiplied` so AVFoundation writes the
  `almo` box SkyCut reads (`SourceAlpha`, [freeze frame 4a3](freeze-frame.md)). Premultiplied on purpose: the preview's compositor wants
  premultiplied sources, so these movies never need the copy SkyCut makes for straight-alpha files. A movie of only opaque frames is
  written with alpha 255 and has no alpha channel. Both formats carry BT.709 tags like `AlphaSourceCopies`.
- **The ProRes encoder settles with the first frame whether a movie has alpha**, and leaves it out when that frame is 255 everywhere. A
  movie that has see-through frames later therefore gets one corner pixel of its first frame at 254 (`StoredAlpha.marked`). Before, such a
  page was refused ([case](../bugfixes/2026-12-13-web-motion-turning-clear-refused.md)).
- **Frames are written as they are drawn, so the format may have to change on the way** (`FramePasses`). The first frame picks the writer.
  The first later frame that isn't opaque gives that movie up, and the page is drawn again from frame 0 into ProRes 4444 with alpha. Never
  convert the movie given up: the new frames come from the page. A frame drawn again must hash as it did, or the page fails `same_twice`, and
  frames drawn together with the one that turned the movie over count as well (their errors, their pixels).
- **HEVC never costs a render.** An encoder this Mac doesn't have, one that fails, and one that takes no frame or doesn't finish within
  20 s end the same way: the page again, in ProRes 4444. (One that blocks a call outright can't be answered from inside: SkyCut then stops
  the render as it stops any helper that went silent, section 5.)
- **Movies are begun in a folder of the render's own** beside the output (`FramePasses.stagingFolder`, `mkdtemp`), each at its own name: a
  writer given up deletes its file whenever it gets through. The finished one is renamed out. SkyCut puts a folder of its own around it
  (`WebMotionRenderer`), so a killed helper leaves nothing either while SkyCut runs and the drive is there. Nothing outside these two folders is ever created or deleted, also when the helper is
  started by hand beside other files.
- **Read back before it is accepted** (`MovieReadBack`): the format meant, in one format description; alpha with the premultiplied tag, or
  none; one whole frame per frame, each at its time (the movie's clock has a tick for every frame at any frame rate, 29 a second too); exactly
  frames / fps long.
- **An export decodes SkyCut's HEVC motions in hardware** (`hardwareDecodedMovies` in VideoEditExportPlan.swift: `-hwaccel videotoolbox`
  before that input, nothing for footage). In software a film full of them would export 5–16 % slower than from ProRes; in hardware it is
  faster. Both decoders give the same 10-bit frames. ffmpeg repeats the last picture when the hardware fails on one and still ends well, so
  `VideoEditExportRun` reads its lines: such a run, or one that failed, is done again in software before anything is delivered.
- **Their scale step keeps the colours exact** (`exactColours`). A film takes the colour standard of its first clip. When that has no tag (most
  generated footage) or BT.601's, ffmpeg turns the motion's BT.709 into it, and its usual way leaves 10-bit 4:2:0 two levels darker. Exact
  rounding costs 15 ms a frame there and nothing where no colour has to be converted.

## 9. Checks before a movie is accepted (MCP-75)

| Check | Fails when |
| --- | --- |
| `loads` | load, fonts or `motion.ready` not done within the load limit; the page's WebKit process ended while loading |
| `frame_entry` | no `window.motion.frame` function; in a render the AI asked for in that call (`strictMoments`), a malformed `window.motion.moments` (elsewhere it reads as no moments, with a warning) |
| `same_twice` | a sample frame (8 spread evenly) drawn again, last first, on the next page instance, differs in any pixel (SHA-256); page instances declare different moments (both values named) |
| `no_blank_frames` | every frame is fully transparent, or a 1–2 frame empty gap sits between drawn frames (an image or font not ready). Empty frames at the start (fade in) and end (fade out), and longer gaps, pass |
| `no_page_errors` | any error at load or while drawing (verbatim, with t); a blocked load (CSP: says what and why); the page's WebKit process ended |
| `no_timeout` | a time limit was hit (says which, at which t) |

The result lists every check (passed / failed / not reached) and the first failure with the page's own text, e.g.
`ReferenceError: Can't find variable: undefinedFunction (at frame@about:blank:2:63) (while drawing t = 0.500 s)`.

Code shots (2026-12-19; the rules: [code shots](code-shots.md)) add no check name; the six stay the page contract.

- **Moments**: read and compared as above; a moment whose frame draws the same picture as the frame before is a warning
  (`momentWarnings`), never a failure. The result, and so the receipt and a cache hit, carries the moments (`[]` when the page
  declares none, `nil` only in receipts from before).
- **Not the page's failure**: a capability failure (exit 5: a lost device, out of memory, no adapter, no WebGL2, a lost WebGL
  context for the method this attempt was given; SkyCut steps down in a new run) and a part refusal (exit 6: `seams_differ`,
  `see_through`, `format_differs`, `base_changed`, `join_failed`, `moment_twice`; the answer is to render the whole shot).
- **A composite** (part of a shot drawn over a kept movie, or a composite drawn again by recovery): up to two kept frames each
  side of a drawn run are drawn with the new page and must hash as the kept movie's receipt says (the seams); samples are drawn
  again for each page that draws; the empty-frame rule runs over the whole movie, the kept frames' flags from the old receipt;
  the moments are each part's; the join by passthrough is accepted only once proven (read back as one movie, every kept sample
  byte for byte, the frames at each join decoded as drawn or kept, the kept movie unchanged).

## 10. Versions and determinism

The result carries `WebMotionVersion.renderer` (bump it whenever the same page, parameters and system can draw different
pixels: clock rules, alpha handling, zoom / layout, capture, encoding), macOS version and build, and WebKit's version.
Same page + parameters + versions → the same frame hashes: two renders compared hash for hash and decoded frame for frame
in the checks. Different macOS / WebKit versions may change text pixels (probe, inferred): MCP-74 stores the versions.

**One backing scale for every page instance (2026-12-05).** The calibration page and every worker are pinned to backing
scale 1 before they load (`BackingScale.pin`: WebKit's non-public device-scale override, read back). A view is sized in
points equal to the output's pixels, and `pageZoom` is the pixel ratio. Each page instance's reported ratio is still checked
after it loads. Never size a view from a display's scale, and never assume one scale per helper or per Mac:
- WebKit gives a windowless view the scale of the display with the keyboard focus when the view is made. On a Retina panel
  plus a 1x display, one render's views got 2 and 1 (the first view 2, every later one 1), and every page was refused
  ([case](../bugfixes/2026-12-05-web-motion-mixed-display-scales.md)).
- Sizing each view for the scale it got is no fix, because the zoom changes the pixels. At scale 2 (zoom 0.5 on a page
  1080 px high), WebKit's minimum logical font size (9 pt after the zoom) drew 15.5 px text at 18 px, and SVG and shadow
  edges moved. A scale-1 and a scale-2 view draw different frames, so "same t twice" and "two renders identical" fail.
- A WebKit without the override renders at the scale it gives each view, as before 2026-12-05. A page instance at another
  scale than the calibration page then refuses the render, naming both scales.

Renderer version 2 is the first with the pin. On a Retina display, version 1 drew small text larger. Version 3 (2026-12-13) writes opaque
pages as HEVC; the frames themselves are version 2's.

**One kind of scroll bars (2026-12-19).** The helper pins its pages to the overlay kind before the first web view
(`ScrollBars.pinToOverlay`: `AppleShowScrollBars` = `WhenScrolling` in this process's argument domain, which outranks the person's
setting here and is never written anywhere). No frame shows that kind, also while a page scrolls itself. With a mouse, with "Show
scroll bars: Always" and on GitHub's virtual Macs (measured there: overlay when a process starts, legacy within 3 s), macOS gives pages
the legacy kind: a page a few pixels taller than its frame was laid out 17 px narrower with a bar in its movie, and an opaque one read
as see-through ([case](../bugfixes/2026-12-19-web-motion-scroll-bars-in-movies.md)). A Mac with a trackpad draws the same frames as before. A page
drawn on a Mac with legacy bars may differ when it is drawn again, without the bar, one that showed the system's bars on purpose included;
its movie stays until then. The version stays 3 all the same: a new one would have thrown away every rendered movie for those few (decided
2026-12-19). Never let a page's pixels depend on a setting or a device of the Mac it is drawn on.

**Code shots bump nothing** (2026-12-19): a page that names no methods gets byte-identical scripts and the `about:blank` load,
so its pixels and its key stay as they were and no existing movie renders again; the renderer is still version 3. The key
(section 15) gains parts only where they apply: the method and, for `webgpu` and `webgl2`, the adapter's identity (vendor,
architecture, device, description and a digest of its features and limits) for a page that names its methods, so a stepped-down
movie, or one drawn on another GPU, never shares a file with the intended one; a composite's recipe, its earlier pages' digests
and the digest of the movie it kept samples of. GPU pages follow the guide's determinism rules (devices and pipelines built in
`ready`, randomness only from `MOTION_PARAMS`, `t` and the seeded `Math.random`); the `gpu` group draws every frame twice and
compares two renders ([code shots](code-shots.md) section 5).

Official templates are checked pages, rather than exceptions to these rules. Each shipped page is rendered completely twice in
the App-linked motion checks and every frame hash must match; the helper's six checks also run on both renders. Their small bundled
browser movies have receipts binding source HTML, default parameters and movie bytes to the actual helper result. Template changes
require regenerating the corresponding preview. Canvas backing sizes use `MOTION_RENDER.pixelWidth` / `pixelHeight`; CSS geometry
uses `width` / `height`, and device-space shadow radii/offsets scale with that ratio, so 4K output does not upscale a 1080-pixel bitmap.

The ice design sets its text/font at load and its SVG paths, clip and opacity from each requested time. Its Canvas prototype failed
frame replay on this Mac even after resetting the backing store; this observation is specific to that prototype and environment.
The accepted SVG page passes the unchanged exact comparison. See the [replay case](../bugfixes/2026-11-18-official-ice-frame-replay.md).

Official parameter checks also compare actual pixels at common times, with a lower-fps control matched to the full render.
Names, JSON values and a changed frame count alone cannot prove a visual response. Shortening a duration places its changed
fade in the shared sample range; extending a hold can legitimately preserve that range. The collision page applies its final
envelope to its canvas element after a shadowed-text alpha path failed this check; see the
[duration fade case](../bugfixes/2026-11-18-official-word-shadow-fade.md).

## 11. Speed

Measured 2026-11-17 on the M1 (8 cores, 16 GB, load 8–12 from other sessions), release build, the probe's three 1080p titles
(4 s at 24 fps = 96 frames), whole helper run including the lock, calibration, loading and the second draws:

| Title | 3 page instances | 1 page instance | public alpha path (3 instances) |
| --- | --- | --- | --- |
| light SVG with a glow | 3.6 s (48 frames/s drawing) | 5.1 s | 3.6 s |
| particles, motion blur, flash | 5.3 s (25) | 10.5 s | 6.9 s |
| three large blurs and a mask | 5.2 s (26) | 10.3 s | 6.6 s |

The probe's tool took 2.7 / 5.1 / 6.4 s with three pages at load ~30 (no checks). Renders with one and three instances are
hash-identical; fast and public alpha differ by at most 0 / 1 / 2 levels on decoded frames (the probe: 0 / 1 / 2). The public
path costs 0–35 % here, not the probe's half: the derivation is a tight loop in the release build (the debug build used by the
checks is several times slower on it). A small check page (320 × 180, 12 frames) takes about 1 s, most of it the lock, the
calibration and loading three pages.

HEVC costs the render nothing (2026-12-13, M1, release build): 3 s of a 1080p page took 1.2 s in all in either format. In a debug build the
10-bit conversion is slow (a few frames a second at 1080p), so the checks render small pages.

## 12. Packaging and signing

`scripts/build-app.sh` copies `skycut-web-motion` into `SkyCut.app/Contents/Helpers/` (next to ffmpeg and `skycut-mcp`);
`scripts/signing/sign-app.sh` refuses to sign without it and signs it before the outer bundle (only through `sign-app.sh`,
[code signing](code-signing-and-permissions.md)). No entitlements: the helper needs none (no camera, no network). Since
2026-11-26 it runs under the hardened runtime like every piece of the app: the pages' JavaScript runs in WebKit's own
processes, and a Developer-ID, hardened build rendered the E2E reference motion with all six checks passed.

## 13. Checks and guards

| Check | Pins |
| --- | --- |
| `scripts/check-web-motion.sh` (`checks/WebMotion/`) | the clock (production script driven directly in a WKWebView); normal pages pass, two renders identical, movie tagged premultiplied; alpha values, fast = public, broken fast path switches / is refused; which format a page becomes, its alpha from the first frame on, exact 10-bit colours, a missing / failing / stuck HEVC encoder; views given a Retina, a 1x or mixed backing scales draw the same frames at scale 1; hostile pages (loops, error, kept state, no entry, flicker, huge canvas) and an out-of-bounds request the helper refuses itself; a listener sees no connection or datagram, no file read, no permission, no surviving storage; hog killed at budget, injected pressure kills, both backstops; the check's own main thread never stalls (it stands in for SkyCut). `SRTFLOW_WEB_MOTION_CHECKS=group,…` runs some groups |
| `checks/web-motion-wiring.sh` | packaging and signing order; pages only in the helper; one HTML loader, every load locked, every configuration from `Lockdown` with its locks; the fonts rule; no probe-tool clock names; the check in check-all |
| `checks/release-signing.sh` | `sign-app.sh` signs four things (ffmpeg, `skycut-mcp`, `skycut-web-motion`, the app) |
| `scripts/check-web-motion.sh` code-shot groups (2026-12-19): `secure`, `gpu`, `methods`, `moments`, `parts` | `secure`: the calibration's proof under the production lock (that URL first and once, a second navigation refused, a secure context, nothing added but the GPU, cookies and storage refused, the system it was measured on named); a missing switch and a broken proof fail by name while WebGL2's measurement stands; a measurement that comes back missing proves nothing; the reach and hostile pages at that origin. `gpu`: the OffscreenCanvas pattern right on every frame, frame 0 included, also when the page doesn't await its own work (a completion made late on purpose); a visible WebGPU canvas a page error; every frame drawn twice and two renders identical; alpha. `methods`: the tag, SkyCut's choice and `MOTION_RENDER.method` per method; untagged pages; a method the tag doesn't name refused; an injected lost device, out-of-memory error and lost WebGL context as capability failures with kind and why, the next method rendering after teardown; a page that loses its own context a page error; a failed attempt's moments kept; WebGPU switched off leaving WebGL2. `moments`: reading and snapping, a function of the parameters, none, two renders equal, malformed declarations failing when asked and read as none otherwise, disagreeing instances, the still-picture warning. `parts`: a range over an HEVC shot joined (kept samples compared here, not taken from the helper's word; retimed; one description; seams; moments), progress while it joins, refusals (a seam that differs, a see-through range into HEVC, encodes tagged BT.601 against the kept movie, a replaced base, one moment name twice, past the caps), recovery giving the same frames, and with alpha two overlapping ranges whose recovery reproduces every boundary and mark (lead-ins) |
| `checks/web-motion-wiring.sh` (code shots) | section 4: one secure origin, used only for a `webgpu` attempt and its calibration, always with the secure-context switches; the clock's GPU rules only in a page with a method; the queue await itself. Section 10: a movie and its receipt published by `WebMotionReceipts` (never over a valid pair, the old receipt gone before the movie, the new one after it, under the place's lock) and carried by `WebMotionProjectFiles.carry`; a commit or recovery lands in the project's folder as it is now. Section 11: parts joined only in the helper (`MovieJoin`, called by `CompositeRun`), sample for sample, after the seams were compared, and proven against what was drawn and kept, never against the join's own plan |

Test-only environment variables the helper reads: `SRTFLOW_WEB_MOTION_TEST_BREAK_FAST_ALPHA=1` (skip the fast switch, as a
macOS without it would), `SRTFLOW_WEB_MOTION_TEST_LINGER=<s>` (keep the pages alive after the result, so a lock that
failed has time to leak before the process is gone), and `SRTFLOW_WEB_MOTION_TEST_LOAD_PROBE=<temporary JSON path>`
(the negative load-memory fixture uses request HTML in the first locked calibration view and records exact WebContent,
held bytes and load deadline without emitting a process event). `SRTFLOW_WEB_MOTION_TEST_SCALES=2,1` gives each new view
that scale before the pin, in creation order (the calibration page first, the last value repeating), as WebKit does on a
Mac whose displays differ. A scale that does not read back fails the render: without the override nothing is simulated,
and on CI's one display every case would pass anyway. `SRTFLOW_WEB_MOTION_TEST_BREAK_SCALE_OVERRIDE=1` acts as a WebKit
without the override; the `scale` group requires that refusal. `SRTFLOW_WEB_MOTION_TEST_HEVC=missing|fails|hangs|unfinished` breaks
the HEVC encoder: not there, failing on its third frame, taking no frame, never finishing (its patience is then 1 s).

Since 2026-12-19 (code shots), also: `SRTFLOW_WEB_MOTION_TEST_GPU=lost|oom|webgl|pending` injects, once per page instance and
through the real event, a lost device, an out-of-memory error or a lost WebGL context, or makes every GPU queue's completion
300 ms late (`pending`: a clock that didn't await it would capture too early); `SRTFLOW_WEB_MOTION_TEST_NO_WEBGPU=1` switches
WebKit's WebGPU off in every view (macOS 15's case, simulated); `SRTFLOW_WEB_MOTION_TEST_MISSING_SWITCH=1` asks for a
secure-origin switch WebKit doesn't have (the secure load must be refused); `SRTFLOW_WEB_MOTION_TEST_BREAK_SECURE=1` keeps the
secure-context interfaces the GPU rules remove (the proof must fail by name); `SRTFLOW_WEB_MOTION_TEST_MEASURE=surface|storage`
makes the secure page's surface or its storage verdict come back missing (the proof must fail, never pass on nothing);
`SRTFLOW_WEB_MOTION_TEST_COLOUR=601` tags the movies BT.601, as an encoder of another setting would (a part render must be
refused with `format_differs`). One variable is the checks' own: `SRTFLOW_WEB_MOTION_EXPECT_NO_GPU=1`, a runner saying that it has no
graphics adapter for WebGPU. Only then, and only when the calibration proved the origin and found no adapter, may `gpu` leave out ten
checks and `methods` nine, saying so (`SecureChecks.needsAdapter`, the one reader; it counts them where they run. Codex CXSHOTS9: any
reason for a missing GPU used to do).
WebGL2 has to draw on every runner, and everything else runs: the two canvases WebGPU can't have, and the secure origin's pages, sent with
the runner's own proven calibration marked as having an adapter, through the production gate. CI sets it (`checks.yml`, 2026-12-19: GitHub's
macOS runners have WebGL2 and no WebGPU adapter; `checks/web-motion-wiring.sh` pins the reader, its two uses and their counts: [code
shots](code-shots.md) section 11).

**Reverse verification (2026-11-17)**: each lock and rule sabotaged on its own, the relevant group run, restored.

| Sabotage | What went red |
| --- | --- |
| WebRTC switch left on | network page: 8 STUN datagrams and a TURN-over-TCP allocation reached the listener |
| link preconnect switch left on | navigation page: a bare TCP connection (a clicked link preconnects although the navigation is refused) |
| content rules and CSP both removed | 233 HTTP requests reached the listener |
| content rules removed (CSP kept) / CSP removed (rules kept) | nothing leaks either way (each blocks the HTTP paths by itself); without CSP the attempts no longer come back as page errors (red) |
| `document.fonts.ready` awaited unconditionally | the network page waits out its load limit |
| `Math.random`, timers, `requestAnimationFrame`, CSS settling, `Date` back on the wall clock | the clock harness and the pixel bands |
| no premultiplied tag; calibration that never objects; the opaque-page rule reverted | the helper's file check; the broken-fast-path switch; the opaque page |
| memory budget ignored; SkyCut never kills; no-progress backstop off | the hog; the SIGKILL and bounded-run checks; the silent fake helper |
| teardown treating an unreadable process as gone | "WebKit processes ended" |
| no per-frame or load limit | the loops are stopped only by SkyCut's backstop after 24 s |
| empty frames, same t twice, page errors or frame entry not checked | the flicker, kept-state, error and no-entry pages are accepted |

Two of these were missed by the first version of the checks, and the fixes are why the checks look as they do: the network
page also navigated (a refused navigation stops the page's pending WebRTC and preconnects before they reach the network), and a
page rejected while loading was released at once (the linger window had no page left). `checks/web-motion-wiring.sh`: ten
sabotages (copy after signing, helper unsigned or not required, a `WKWebView` in SkyCut, an unlocked load, the WebRTC switch
dropped, a switch not read back, unguarded `fonts.ready`, a probe-tool clock name, a second configuration), each red with its
own message.

Reverse verification of the pin (2026-12-05, a Retina panel plus a 1x display): with `BackingScale.pin` removed, the
`scale` group failed 5 of its 6 checks. This Mac's own displays and every mixed injection were refused ("could not fix the
page's size"). A Retina-only injection was accepted at scale 2, with all 12 frames different from scale 1. With the pin
restored, all 6 passed. Review round 1 (Codex) found that a WebKit without the override passed all 6 on one 1x display,
simulating nothing; the refusal and its negative control were added. With the read-back ignored again, that control went
red. With the getter missing on one simulated 1x display, the 6 cases passed and only the control was red; with the
refusal in place, the same simulation failed at the reference render, giving the reason.

Reverse verification of the movie formats (2026-12-13), each broken on its own and restored: rounding dropped from the 10-bit conversion, its
two lowest bits dropped, three of four colour samples dropped (as VideoToolbox does: the lines on odd columns and rows turned grey); 254
no longer opaque; the first frame not marked ("2 descriptions", the released renderer's refusal); a see-through frame let into HEVC; frames
drawn again not compared; an HEVC failure not answered. Each turned its own `format` check red. On the export's side: no hardware decoder, one
for every input, ffmpeg's lines not read, a second run after Stop or on a full disk, the plain scale step (54, 138, 116 arrived as
50, 139, 115 instead of 53, 140, 116); and in the App: the forced format not passed on, not in
the fingerprint, lost to a template, not in the project's version.

Reverse verification of code shots (2026-12-19), each broken on its own and restored. `secure`, `gpu`, `methods`: the
secure-context switches dropped, first-load-only dropped, the visible-canvas refusal dropped, method validation dropped, a device
loss reported as a page error, the WebGPU-off switch ignored, `MOTION_RENDER.method` withheld; after review, a blanket no-GPU
excuse, a storage write taken for a refusal, the secure origin admitted without a matching calibration or on a missing
measurement, the clock's queue await removed (red only since the late-completion page: this WebKit's `transferToImageBitmap`
waits for the GPU work itself, so the first version of the check could not see it). `moments`: strict moments ignored, snapping
rounded down, agreement skipped, the warning dropped. `parts`: a join copying the wrong kept sample (refused by the helper's own
proof, and with that proof off too, by the check's own byte comparison), seams not drawn, the see-through refusal dropped, the
description check dropped, both base identity checks dropped, lead-ins dropped. `checks/web-motion-wiring.sh`: section 4 went red
with the loader, the origin or the GPU rules taken out, section 10 with the valid-pair check or the folder re-check removed.

## 14. Manual regression (before a release)

- [ ] Packaged app: `Contents/Helpers/skycut-web-motion` exists, is arm64, signed with the pinned certificate
      (`codesign -d -r-`), and a render from the packaged app works.
- [ ] A downloaded (quarantined) app: the helper is not killed by the system (else the error carries the fix command).
- [ ] Real memory pressure on a spare Mac: a render under "critical" is stopped and SkyCut keeps running.
- [ ] A non-Retina display (backing scale 1) and a Retina one give the same frame hashes for the same page.
- [ ] A Mac with a Retina panel plus a 1x external display: render a page via set_motion and via the Motion panel, once
      with the keyboard focus on each display. Every render is accepted, with the same frames.
- [ ] A 4K, 60 s page: total time stays within its limit; SkyCut stays responsive.
- [ ] Code shots (WebGPU and its step-down, part renders across their seams, ties, a composite after a clean-up): the list in
      [code shots](code-shots.md) section 10.

## 15. Stored motion and the AI call (MCP-74, 2026-11-17)

`EditClip.webMotion` stores the HTML, canonical JSON parameters, editable field descriptions, duration, local hit, output geometry,
declared fonts and render provenance. This is project format v36: an older app must refuse rather than discard the only source for
rebuilding a missing movie. Splitting/copying retains the full source and local hit; replacing the source with imported media clears it.
The movie is absent from the imported-media/bookmark table. See [project files](video-edit-project-file.md). Format v43 (code shots,
2026-12-19) adds a shot's recipe of parts with the earlier pages that still draw them (`parts`, `earlier`) and two render facts,
`provenance.moments` and `provenance.method` ([code shots](code-shots.md) sections 2, 4 and 5).

`WebMotionCache` writes `SkyCut/Motion/motion-<SHA256>.mov` beside the project, plus optional HTML, parameter and check-receipt sidecars.
The key includes the page, sorted parameters, duration/hit, output geometry/fps, renderer version, OS/build, WebKit, declared/current
font-file identities and the movie format when the clip forces one. `MOTION_PARAMS.duration` and `MOTION_PARAMS.hit` are reserved and always match the source's timing controls.
Since 2026-12-19 the key also holds, only where they apply, a tagged page's method and adapter and a composite's recipe (section 10).
A changed input gets a new file so undo still has the previous render. A cache hit needs the movie and an accepted receipt with each
of the six checks once (six entries of one check are not six); since 2026-12-19 a receipt also binds its very movie (its SHA-256
and size from the helper's read-back, the file's identity after the rename): a copy is hashed once and bound again, a receipt
from before code shots keeps the old rule. Every caller reuses a hit (same fingerprint, same frames) that shows what its render must
(`WebMotionCache.Acceptance`: the moments, a composite's parts as recorded, no malformed moments for a call that asked), the
inspector's Re-render included; an explicit whole render takes one only with a receipt that binds it, so a movie from before code
shots is drawn again once, under a name of its own. Only checks that compare two real renders pass `force`. Rendering a fingerprint
again (a missing, failing or unbound receipt) never replaces the movie that clips, undo, a Save As or another project may be reading:
a movie that can't stand for the render keeps its name, and the render takes the next of its names (`WebMotionCache.places`, code
shots item 21). The system identity is compared in `verify`, then the movie and its receipt are published as a pair
(`WebMotionReceipts.publish`, under the place's lock, only where the name is free: a receipt left there is set aside and comes back
when the movie can't go in; the movie is renamed in, its new receipt last, so a crash in between leaves no hit). Every save carries each
movie with its receipt (a file already there under its name must be this motion's movie, by its recorded size or a passing receipt,
else the save is refused), and a render whose project was saved elsewhere meanwhile is carried into the new folder as a pair before its
commit ([code shots](code-shots.md) section 4). The cache's receipt reads and writes, folder creation, the install and the sidecars (also Show Page's) run on
`WebMotionCacheFiles.queue`, not on the main thread or in the cooperative pool. Recovery's checks for a missing movie run on it
too (since 2026-11-19; recovery runs on every preview rebuild and app activation, [case](../bugfixes/2026-11-19-drive-checks-on-main-thread.md)):
the rule is `WebMotionProjectFiles.cache(for:projectURL:exists:)`, shared with the project load (which runs off the main thread
with the load), and the answer lands only on clips still as they were looked at; a clip that changed meanwhile is looked at again.
An untitled manual project uses a temporary directory until Save/Save As carries the movie beside the project.

A carried project-relative movie wins over its former absolute path. A different OS or missing original fonts produces a warning in
`get_timeline`; UI callers use the same warning helper. It does not replace a carried movie. Fixed page fonts and editable font parameters are separate
from historical render provenance. Only an explicit re-render/input edit or missing cache renders locally (one cleaned up on purpose only when
asked, section 17). Open and runtime revalidation run `WebMotionRecovery`; recovery changes no undo history, retains trims/transforms, and cannot land in another document. Visible missing
motion makes export fail with a readiness message, rather than silently drop the picture.

One library (`MotionPresetLibrary`) lists native presets first, bundled official web designs next, and reusable project pages last.
AI discovery is `get_timeline.motion_library`: native entries use `set_text`, web entries use `set_motion`. Web ids are `official:<name>`
or `project:<clip UUID>`; the HTML comes from the bundled source or stored record, never from an arbitrary file URL. New custom pages
become reusable project entries as soon as their clip is committed.

`set_motion` takes a template id or full page, parameters/fields, optional `clip_id`, `at` or `hit_at`, local `hit`, duration, upper track,
name and fixed fonts. Parameter changes merge top-level values and re-render the same clip identity, retaining its cut, speed and effects.
With `clip_id`, a new `page` changes only the page (values, form, fonts, name, timing and geometry stay; the template origin
is cleared), and a `template` brings its page, form and fonts while the clip's values (over the template's defaults), name
and timing stay; passed values override ([case](../bugfixes/2026-12-05-web-motion-page-revision-loses-values.md)).
`format` (auto / hevc / prores4444, section 8) is kept with the clip only when it is prores4444 (`WebMotionClipRecord.forcedFormat`, project
format v41), so every later render of it, copies and templates included, asks for it again; left out it stays, `auto` and `hevc` clear it.
The answer carries `format`, `movie_mb` and, when the movie isn't what was asked or could have been, `format_note`.
The clip's length comes from the checked movie, including rounding a requested duration to whole frames; a 0.51 s request at 24 fps is
a 0.5 s source. Parameter edits keep the existing lane, including a hidden lane, whenever the new span fits; a collision on a hidden lane
is refused rather than making the picture visible. Reusing a template for a new clip adopts the destination canvas and project fps;
editing an existing clip retains its source geometry. Generated caches cannot enter cloud upscale or its source swap: re-render the page.
`hit_at` aligns the local source hit through the clip's trim and speed; a hit outside a trimmed source is refused. An expanded whole source
may move its hit into the new range. The default track is V2, with overlap lifted by the existing import landing rule. Hidden/removed
targets become a new upper track; a new motion never lands on V1. A `range`, and a render of a clip that names no place and keeps its
length, stays in the clip's slot, on V1 too; a new length or place still moves a V1 clip up.

**Code shots** (2026-12-19; the rules: [code shots](code-shots.md)). `range=[from, to]`, with `clip_id` and a changed page, template,
parameters or fonts, draws only those page seconds over the clip's movie and keeps its length, hit, size, frame rate, format and
method. A call with `clip_id` and no `range` that changes the drawing, or that has nothing else in it, is an explicit whole render: it
drops a composite's recipe and binds a movie from before code shots; one that only moves or renames the clip reuses its movie. `ties:
["<item>:<moment>"]`, alone, ties items to the clip's moments: a plain edit in one undo step, no render. add_clips' `follow:
"<shot>.<moment>"` lands a new item on a moment and ties it there, the moment looked at again right before the commit. Every refusal of
the three answers one `reason`, `changed: false` and a `next_step` (a range's: the whole shot, or for a movie from before code shots
one render of it as it is). set_motion's renders are the strict ones (malformed moments fail `frame_entry`). The answer adds
`moments` (name, frame, time; only when the page names some), `moment_warnings`, up to three shown moments in `look_times`, `part`
(`drawn`, `kept_byte_for_byte`, `seams_checked_at`) and `range` (`requested`, `applied`) after a part render, `note` when a whole
render dropped a recipe, and
`method {used, wanted, why}` when the movie was drawn with a simpler method than the page wanted. get_timeline lists a web
motion's `moments` (`local`, and `at` while its piece shows it) and a tied clip's `follows`; get_status gives `motion_rendering`.
Recovery and Render Again draw a composite encode by encode with its recorded method and, on the same key, only as it drew
before; one that can't be drawn again stays missing with the reason. They move no tied item.

The user decided on 2026-12-05 that AI pages never ask: the locked helper has no network or file access, and a toggle was declined.
A new AI-written page renders in either permission mode without a question (from 2026-11-17 until then it asked once in
request-approval mode). `confirm_token` left `set_motion`'s schema; an older client still passing it is accepted and ignored
(`MCPArgumentCheck.retired`). The network lock, page locks, memory/time limits, the six checks and the helper-only rule are identical
in both modes, and nothing in `Sources/SrtFlow/WebMotion/` may ask or read the permission mode. `AIMotionTool` owns an `AIJobs.motion` task;
after 25 s it returns the job id and finishes through `get_job`. The complete result includes clip id, render time, six checks and
`look_times`; failures preserve the helper's original text and checks. Cancellation or a changed document/clip cannot commit stale output.
Both AI and UI use `WebMotionActions`: asynchronous rendering, then one synchronous `AIUndoGrouping.step`/`perform` commit.

For an existing clip, both request creation and service preparation capture its source lane UUID and visibility
(`WebMotionSourceLane`). Compare that context before the queued task starts rendering and after rendering/probing, as well as
clip values and document generation. A vertical-only move or hidden-state edit must not be overwritten; a reorder
of the same lane is allowed. Existing destinations are captured by UUID before queuing and resolved to their current
visible index; a removed/hidden destination uses a new upper track. New/insert targets keep their positional policy.
A successful lane-only move still notes/saves the AI round and reports `before_round_version`; `unchanged` requires
a movie taken as it was (a cache hit: one drawn again in its place never reads unchanged, 2026-12-19) and both clip values and
source-lane context to match. See [the regression case](../bugfixes/2026-11-17-web-motion-render-overwrites-track-edits.md).

`scripts/check-motion-placement.sh` links real App objects in its own bundle/defaults domain and drives the real helper with small synthetic
pages. It covers placement, template reuse, parameter edits, undo/redo, new pages rendering without a question in both permission
modes (and an older client's ignored token), error atomicity, system/font warnings, missing
cache recovery, over-long durations / frame rates (AI calls and a reopened project) refused before any job or render, and
same-fingerprint renders that keep the cached movie (reuse, a failed install, another system identity, a Save As mid-install). `checks/MCP/motion-wiring.sh` pins router, that no web-motion file asks, jobs, generation guards, undo, discovery and recovery; it is sourced by
`check-mcp`, including scans-only. Renderer lockdown checks remain `scripts/check-web-motion.sh`. Since 2026-12-19 a movie
and its receipt are pinned as a pair (`ReceiptPairs`, `ReceiptPairRaces`, the `cache` group), and code shots through the real App and
helper (`shots`, `shots-whole`, `shots-repair`: [code shots](code-shots.md) section 9).
The timeline drop wiring guard counts `WebMotionActions` as a separate, exactly-once consumer of `mediaImportLandings`, like the
AI importer; the file drop's preview and commit must still be its only two calls. No second landing calculation is permitted.

Reverse verification (2026-11-17): the initial 72 real placement assertions pass; bypassing the clip equality gate makes the stale-render
assertion fail (1/72), and bypassing page approval makes the approval/no-token group fail (2/46 before stopping). Both production edits
were restored and the full assertions passed again. Additional regressions: a parameter edit on a hidden lane failed before the fix
(1/74), and reverting movie-based source length failed both non-grid duration assertions (2/79); both were restored to green.
Reverse verification (2026-12-05, pages never ask): putting `AIMotionApproval` and its call back into `AIMotionTool` turned the
core group red (6 of 66 before stopping: the request-approval page asked, placed nothing and left no undo step, and the older
client's token was refused) and turned `motion-wiring.sh` and `approval-wiring.sh` red; restored, 241 core and 167 official
assertions passed. These runs used an uncommitted helper change on a Mac whose WebKit gave windowless views backing scale 1 or 2
unpredictably (a Retina panel next to a 1x display), which otherwise refuses every render before any of these groups run.
The first development harness run exposed mixed incremental App objects after a
model layout change; a clean rebuild of only the App target removed that failure. This is not evidence of a source or compiler fix.

Additional manual regression before release:

- [ ] Copy a project and its `SkyCut/Motion` folder to a second Mac: the carried movie plays unchanged and the OS/font warnings appear;
      edit a parameter, re-render, and check the new lettering over the shot.
- [ ] Delete only a cached movie while its project is open: recovery restores it without a relink prompt or an undo entry; exporting
      during recovery reports that the motion is not ready.
- [ ] Save As during a render, close/reopen the destination, and confirm the movie is carried beside that project; changing/closing the
      project during a render cannot add the result to another document.

The lookup ID selects a template; a nonempty `WebMotionClipRecord.templateID` retains the source's origin.
Both UI and AI project-template reuse keep an official origin, so unchanged default names/labels still follow the UI language.
A source with no origin receives the project lookup ID; explicit new page input constructs a fresh source. Custom names/labels
and values remain authored. See the [origin regression](../bugfixes/2026-11-18-official-template-origin-on-reuse.md).

## 16. UI draft and preview boundary (2026-11-17)

The unified preset panel and web parameter form are specified in [Motion presets](motion-presets.md).
A card displays the rendered movie; no preview page executes in the App. A user tap/drop captures its document
and requested start before creating a Task (`WebMotionPresetRequest`), rather than relying only on the service's
later capture. The editor captures the original clip and source-lane context; a stale draft or another document
is rejected before helper startup. Typing stays local until Re-render succeeds through `WebMotionActions`.
Installed fonts use the existing browser, and page diagnostics retain their original text. Showing the page only
writes the stored source/parameters through queued IO and reveals the HTML in Finder.

## 17. Cleaned-up and unused movies (MCP-101, 2026-12-13)

A rendered movie can always be made again from its page, so it may be deleted; the user's decisions are in the
[plan](../plans/2026-12-13-motion-files.md). Three things delete or bring back movies: Clean Up Motion Files… (the project menu, or
`manage_files action=clean_motion`), the silent clean-up at close, and Render Again (the bar over the preview, or `set_motion restore=true`).

**Which movies may go** (`WebMotionFolderUse`, read from the drive each time, never from memory, on a queue of its own so that no render or
export waits for a slow drive):

- Only SkyCut's own: a regular file with one link, named `motion-<64 hex>.mov`, directly in a real `SkyCut/Motion`, whose page is in a project
  beside the folder or whose receipt lies beside it.
- **Known limit: a movie without its receipt that no project beside the folder names any more stays, however many of them pile up**
  (Codex CXSHOTS7 B2, B3). Nothing proves such a file is SkyCut's, not even its page beside it, and another project's undo may still need
  it, so no clean-up lists or deletes it. A Save As by SkyCut 0.18.85 and before carried no receipts, and a render never replaces a movie: it
  leaves one like that under its name and takes the next ([code shots](code-shots.md) item 21).
- A project beside the folder uses a movie when its file mentions the 64 digits anywhere, so a hidden clip, a field nobody thought of and a file
  of a newer format count. The open projects' clips in memory count too, asked again before each single deletion: their file may be two seconds
  behind, or not exist yet.
- **The hands-off ranges are read past** (`handsOff`, format 42; `ProjectMotionUse`, for both rules here): they name the media the person changed
  by hand, motion movies too, so that the edit receipt's fixes leave it alone, and use none of it. Read as uses they kept a motion moved or
  retyped by hand from every clean-up, in every folder ([case](../bugfixes/2026-12-18-hands-off-ranges-kept-motion-movies.md)). A new field
  that names files says the same here: a use or not.
- **A movie that any project shows as an ordinary file, without its page, never goes** (nor is it ever drawn again in its place), whatever was chosen: no page would bring it back there
  (three of the user's films used a fourth one's credits movie like that). Such a project leaves word beside the movie whenever it is saved or
  opened: `motion-<sha>.plain` (`WebMotionProjectFiles.markPlainUses`; the deletion itself looks for it once more), so the movie is safe also
  when the project is on another drive, in iCloud or nowhere to be found. For projects not opened since 2026-12-13 `ProjectFileFinder` looks: Spotlight, the recent ones, the saved
  versions, the folders around; a match is by the movie's name, and one that can't be read counts as showing none (accepted). A project
  elsewhere that has the page doesn't protect the movie: it is rendered again there.
- The folder can't be listed, or a project file beside it can't be read or is only in iCloud: nothing is deleted.

**The mark** (`WebMotionProjectFiles.CleanMark`): `motion-<sha>.cleaned` where the movie was, with when, how big and how long the render took.
Never a list in the project or in the settings: the folder is what is shared, so the mark counts for every project beside it, travels when
the folder is copied, and Save As carries it (a mark that can't be carried fails the save, like a movie). Written before the movie is deleted,
removed again when that fails, removed by every render and cache hit of that fingerprint.
`WebMotionProjectFiles.cache(for:projectURL:exists:)` is the one rule for found / missing / cleaned, for the load, recovery, a save and the
questions below: the folder beside the project decides first, the movie there over its mark; then the stored path. So a copy cleaned up after a
Save As stays clean although the original's movies are still there, also when an undo brings their paths back, and no save carries a movie into a
folder that has its mark. A cleaned clip keeps the path its mark lies at.

- **Recovery never renders a cleaned movie by itself**: not on open, on a preview rebuild, on activation, after a restart or an undo. A movie that
  is missing without a mark is restored at once as before: lost, deleted by hand, or an unused render an undo or a saved version names again
  (in a project without a window too: `scheduleRebuild` starts recovery there instead of a rebuild).
- A cleaned clip whose page has a movie under today's fingerprint takes it without rendering (`WebMotionCache.existing`): after an update of SkyCut
  or macOS the movie comes back under a new name, and an undo brings the old name back. What wasn't found is looked up again only when the cleaned
  clips or the folder changed (`lastCleaned` holds only those, or an undo of something found would stay without a picture).
- A SkyCut from before 2026-12-13 knows no marks and renders a cleaned project when it opens it.

**Clean Up** (`WebMotionCleanup`): the survey behind the dialog and the AI's question, then the deletion, for good (the Trash frees nothing). Box off:
what no other project beside this one uses; renders nobody uses only while none of those is open (its undo history may name them). Box on:
everything but the ordinary files. What the rules protect is computed from every project beside the folder; the dialog only shows the ones
that share movies.

- The yes is for one project in one folder, the projects the box named and the files that were counted: when the project was saved elsewhere,
  replaced or closed meanwhile, nothing is deleted. The folder is looked at again when it is done, only what was listed **and** still may go goes,
  and only while it is still the very file that was listed.
- Every motion of the cleaned projects is marked, also one whose movie was missing already, except what a project that wasn't ticked needs too.
  **A project the box didn't name, or that wasn't ticked, is left alone altogether**: nothing it uses goes or is marked, and its recovery or
  Render Again goes on.
- Refused, before anybody is asked and again before deleting, while an export runs or waits and while an AI job runs on an open project of the folder.
- The cleaned projects' recovery is paused meanwhile; afterwards each looks for its movies anew and rebuilds its preview. The app's readers of
  pictures and tracks let go of the deleted files (`letGo`), or their space would stay taken until the project closes.
- The project's file, its undo history and the small files beside the movies don't change.

**Render Again** (`WebMotionRecovery.renderAgain`): the same run as recovery (document guards, document repairs without an undo step, one render at a
time), each movie once however many clips show it and whatever they are called, in timeline order. A page that fails is named and the others go
on; with less than 1 GB to spare on the drive beside the next movie the run stops and says so; Stop, and closing the project, keep what is done.

- One request per project: a second click or the AI joins it, the bar shows it from the click on, and Stop ends it also while it waits, without
  touching what recovery restores by itself. A render that waits for another film's gives up its place at once (`WebMotionRenderGate`).
- **A movie that is back rebuilds the preview even when nothing about the clips changed** (the same file as before is the usual case): a look that
  finds one the last look lacked (`lastMissing`) rebuilds. A project that got a movie back has the other open ones of the folder look, too; one
  that is busy looks once more when it is done, after a Render Again that waits. A closed document looks no more.
- An edit of a motion isn't refused because its old movie came back or moved meanwhile: `WebMotionProjectFiles.sameEdit` compares the source and the
  settings, not the movie.
- What it changes in a project (a new fingerprint) is saved once, after the run: every save takes the keyboard from the field somebody is typing in.
- `WebMotionFilesStatus` (one per open project) carries what the bar shows and changes only when that does: the editor's root reads its `isShown`,
  the project menu its `hasMotions`, never the timeline.

**Unused renders at close** (`WebMotionUnusedRenders`): each changed word makes a new movie, because undo needs the old one. Once a document is really
gone (New, Open, a closed project window, the AI's close_project; not a window that only went to the background), the movies in its
folder that no project file beside it mentions go, silently and without a mark. Put off, and remembered for after the next launch, while
another open project uses the folder, while an export or any AI job runs, and while another SkyCut runs. Quitting only remembers the folders
of the open projects, so it never waits for a drive. Nothing goes from a folder without a project file beside it.
Nobody asked for this, so it bothers nobody: a project file in another protected place than the film's own (Documents, the Desktop, Downloads, iCloud; not
where a recent project is, macOS has asked there) or on another drive isn't touched at all, and while there is such a file nothing goes silently.

**Whoever needs the pictures asks first** (`WebMotionReadiness`, from a timeline snapshot and the drive, never from what the screen last showed): the
export panel before the folder is touched, `export_video` before a name is reserved, `inspect_video` of the timeline before a job starts; they
refuse with what to do. `get_timeline` and `look` report `motions_without_picture` with the reason. The export graph looks once more right before
ffmpeg starts, so what slips through ends as an export that says why, never as a film with holes.

**Deleting stays in one place**: `WebMotionCleanup.deleteMovie`, called by the two above on the cache queue (`checks/web-motion-wiring.sh`, part 9).

Checks: `scripts/check-motion-placement.sh`, the `cleanup` group (real App objects and renders, synthetic films); `check-project-file` (the marks' rules,
pure); `check-mcp`; `check-e2e-gui` (the real dialog, bar and export panel, the preview's player, this process's open files); `check-e2e` (the real
MCP helper). Reverse verification (2026-12-13): 60 rules taken out, every assertion named for them went red (27 before the review: marks ignored;
the ordinary files, the other projects or an open one's unused renders not kept; not looked at again or not cut to what was listed; a failed delete
that keeps its mark; no busy check; links taken for movies; no room check; one failing page ending the run; today's movie not taken; closes
that ignore an open film, a job, another SkyCut, an unreadable file, a moved film or what was put off; Save As without marks; the AI's yes not bound
to the movies; another session's film; `look` outside its times; a load that asks for cleaned movies; a render that counts as a change; both guards.
19 after it: no joining of two requests; Stop that stops recovery; marks or pauses for a film that wasn't ticked; a yes used in another folder; movies
carried back in after Save As; open projects not asked; a replaced file deleted; a folder that can't be listed; no keep mark written, read or
carried; an undo without a window; a bar for clips that are gone; one name for two clips; a save per movie; a waiting render that can't give
up; a preview that isn't rebuilt. 10 after the second: the original's movie shown in, or carried into, a cleaned copy; a file swapped after the
question; films the box didn't name; no last look for the keep mark; a clean-up and a click that wait for each other; an edit refused because a
movie came back; the other film not told; an empty folder that hides who else needs a motion. 4 after the third: a found movie not looked up again
after an undo; a request that waits behind one more look; a closed film that goes on looking; the other film not told when Stop came right after
the install). Pictures: `scripts/render-motion-cleanup.sh`.

Manual regression before a release:

- [ ] Clean a film up, play it, quit, start again, open it: no picture where the motions were, the bar over the preview, the fan quiet. Render
      Again: the pictures come back one by one while the film can be edited.
- [ ] Close a film after changing a motion's words a few times, with Beta and release not both running: the Motion folder holds one movie per motion.
