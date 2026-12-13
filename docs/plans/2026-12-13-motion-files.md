# Rendered web motion takes too much disk: HEVC for opaque pages, a clean-up command, unused renders go

> Plan, 2026-12-13 (to-do MCP-101). Section 1 holds the user's decisions and an interactive mock-up they approved. What is built
> and the rules that last go to the code, its checks and the architecture docs named in section 8; this file keeps the why, the
> measurements and the order of work.

## 1. What the user decided (2026-12-13)

1. **Both formats stay and the AI picks** (set_motion): high-quality HEVC for opaque pages, ProRes 4444 when it is needed. No
   format named: SkyCut decides from the frames. HEVC named and the page really has transparency: SkyCut writes ProRes 4444 and
   tells the AI, or the clear parts would turn black. «Only 1/255 short of opaque» counts as opaque. New renders only: old movies
   stay valid. The user sees old and new pictures side by side before the format change is merged.
2. **«Clean Up Motion Files…»** for a published film, in the project's name menu under «Show in Finder». Its dialog says how much it
   frees now and about how long rendering again takes. The exported film, the project and the pages stay.
3. **Another project in the same folder**: the dialog has a checkbox, off by default. Off: every movie the other project uses stays.
   On: both are cleaned, with the total for both.
4. **A cleaned project never renders by itself.** A line over the preview says so and has «Render Again (about 4 min, 8 GB)»; while it
   renders it shows the progress and Stop; stopped half-way it offers the rest. A movie missing for any other reason is still
   restored at once, as today.
5. **Export with cleaned motion** says why it can't and what to click; it never writes a film with holes.
6. **Renders no clip uses go silently when the project closes.** Going back to an older saved version renders those clips again.
7. **The AI may clean up only when the person asks**: ask mode asks first, full access does it and reports. The AI starts rendering
   again by itself when the person asks for work that needs the pictures.
8. **Exporting must not get slower, and should be as fast as it can** (added the same day, while this plan was written).

Two PRs: A the format and how the export reads it (section 3), B the files (sections 4 to 6). A faster default for the export's encoder is
a question to the user (section 9). Merging is going live; a release is asked for separately.

## 2. Why the folder grows, and what was measured

`SkyCut/Motion/motion-<sha256>.mov` beside the project: ProRes 4444, about 33 MB per second whatever is on the screen (a full-screen
chart marked transparent: 43 to 48). Two films in work hold 34 GB, 10 GB of it used by no clip. Nothing ever deletes a render.

**The movie.** Ten real pages, 24 frames each, encoded with AVAssetWriter as the helper does and compared with the page's own pixels (M1,
macOS 26.6):

| | MB/s, average (range) | PSNR Y | PSNR colour | frames/s encoding |
| --- | --- | --- | --- | --- |
| ProRes 4444, today | 33.5 (25.6–44.1) | 43–66 dB | 47–63 dB | 72–86 |
| **HEVC 10-bit 4:2:0, quality 0.75** | **7.5 (0.5–22.5)** | 44–53 | 37–53 | about 165 |
| HEVC 10-bit 4:4:4, quality 0.75 | 9.0 (0.7–31.1) | 44–53 | 49–56 | 56–170 |

**The export.** SkyCut's own export command for two real films (33 and 35 motion clips, nearly the whole picture), the same pictures in the
new format. `hw` = the motion movies decoded by VideoToolbox (`-hwaccel videotoolbox` on those inputs):

| | ProRes, today | HEVC 4:2:0, software decoding | HEVC 4:2:0, hw | HEVC 4:4:4, hw |
| --- | --- | --- | --- | --- |
| film 1, first minute, x264 (default) | 50.2 s | | 39.9 s | 39.8 s |
| film 2, first 69 s, x264 (default) | 40.6 s | | 31.5 s | 31.5 s |
| film 1 / film 2, 40 s of the whole film's graph, x264 | 35.6 / 31.2 s | 37.3 / 36.2 s | 33.5 / 25.9 s | 35.3 / 25.6 s |
| film 1, first minute, hardware encoder | 13.6 s | | 7.8 s | 10.1 s |
| film 1, whole (301 s), hardware encoder | 99.9 s | | 45.9 s | |
| peak memory, 33 motion inputs | 8.5 GB | | 3.4 GB | |

What follows from it:

- **HEVC without hardware decoding would make exports 5 to 16 % slower; with it they are 20 % faster with the default encoder and twice as fast
  with the hardware one.** So PR A changes both at once.
- **4:2:0, not 4:4:4.** In the finished film (H.264 4:2:0) a clip at its own size is as good from either (colour 46.4 dB from 4:2:0, 45.6 from
  4:4:4 and from ProRes). 4:4:4 keeps more only in a clip enlarged a lot (2x: 47.7 dB against 45.3) and in the preview at 3x zoom, where thin
  orange letters of the 4:2:0 movie differ slightly in tint. 4:2:0 exports up to 30 % faster with the hardware encoder, is smaller, has a
  public profile constant and exists in the software encoder too. ProRes 4444 stays for a clip that will be enlarged a lot, keyed or graded
  hard.
- **Convert to 10 bits ourselves.** AVAssetWriter turns BGRA into YUV with 8-bit precision: white 943 instead of 940, colour 513 instead
  of 512, so black comes back as 1,0,1. Our own loop gives exactly ProRes's values for black, white, grey and the primaries, in 1.5 ms
  per 1080p frame.
- **Alpha.** Of 30 stored pages marked transparent, 28 have a lowest alpha of 254 in every frame (rounding of half-clear layers over an
  opaque fill); the other two are really clear (0).
- **Preview.** Hardware decoding: 224 to 491 frames/s at 1080p against ProRes's 241 to 251 in software.

Expected: the two films' 34 GB → 24 GB with the unused ones gone → about 6 GB rendered again in the new format → 0 after clean-up.

## 3. PR A: the movie format

### 3.1 The rule

- `WebMotionFormatRequest` (kit): `auto` (default), `hevc`, `prores4444`. `auto` and `hevc` write the same movie; they differ only in
  what is told when the page turns out transparent.
- **A frame is opaque when its lowest alpha is at least 254** (`WebMotionPixels`). Such a frame is written with alpha 255 in both formats.
  Frame hashes and the "same t twice" check stay on the page's own pixels.
- **Every frame opaque → HEVC; one frame that isn't → ProRes 4444 with alpha, as today.** `prores4444` always writes ProRes 4444; an
  opaque page then has no alpha channel in the file, as today.

### 3.2 Encoding while not yet knowing

Frames are encoded as they are drawn, so the answer comes late. The first frame picks the writer: clear → ProRes 4444 from the start (a title
over the picture), opaque → HEVC. At the first later frame that isn't opaque the helper drops the HEVC file and starts over from frame 0 in
ProRes 4444; only a page that turns clear later (a fade out at its end) is drawn twice. Frames drawn again must hash as before, or the page
fails "same t twice". No decode of the HEVC file, ever: ProRes frames come from the page.

The same restart covers an HEVC encoder that isn't there, refuses the size, fails, or makes no progress (waiting for it, and finishing, get
their own time limit): **a render never fails because of HEVC.** The second writer gets a file name of its own, so a stuck first one can't touch
it. The total time limit counts two drawings (4 s a frame instead of 2; an endless loop still stops at the 4 s per frame). The result says
which format was written and, as a plain fact, why it isn't HEVC; the answer to the AI is worded from that and from what this call asked.

### 3.3 HEVC settings (`FrameEncoder`, a new `HEVCMovie` beside it)

- Every frame whole (`MaxKeyFrameInterval` 1, no temporal compression, no reordering): scrubbing stays as it is, and no optimized media is
  made (`keyframeInterval` 0). Quality 0.75. BT.709 tags as now. `hvc1`.
- Profile `HEVC_Main10_AutoLevel`. No hardware HEVC encoder (CI's virtual machines): the software one, 8 frames/s at 1080p, every Mac that
  runs SkyCut has the hardware.
- Input: buffers filled by a pure function in the kit (BGRA → 10-bit video range BT.709, rounded like exact arithmetic), the colours halved
  there as well. (Planned as full colour for VideoToolbox to halve; the side-by-side pictures showed that it drops three of four samples.)
- Read-back: one video track of the expected codec, no alpha channel, exactly as many samples as frames, each a whole frame at its own
  time, exactly frames / fps long.

### 3.4 The export reads it in hardware

The plan of an export gives each input file its arguments once (`inputIndex` is by path). A web-motion movie whose format description says HEVC
gets `-hwaccel videotoolbox` before its `-i`. Only these: SkyCut wrote them itself, so the stream is known; footage stays as it is (the films'
is H.264 up to 1080p, cheap to decode). Hardware and software give the same bits (checked on a real movie, 66 of 66 frames), and 33 such
inputs at once work.

When ffmpeg fails, or ends well but its log names a hardware decoding error, the exporter runs the same command once more without the hardware
arguments, in the same temporary folder; only a complete, clean run is delivered. Stop and Quit hold for both runs.

**PR A isn't merged when exports get slower:** besides the minute-long runs of section 2, one whole film through the production path with the
default encoder, from ProRes and from HEVC (the earlier whole-film runs with that encoder were stopped half-way and prove nothing).

### 3.5 What is stored and what is told

- `WebMotionResult.format` (`hevc` / `prores4444`; missing in older receipts = ProRes 4444) and `formatNote`. `transparent` keeps its meaning with
  the new rule. `WebMotionVersion.renderer` 2 → 3 (encoding changed): new renders get new fingerprints, stored clips keep their movies.
- `WebMotionClipRecord.format`: written only for a forced `prores4444`, so that recovery, the inspector's Re-render, splits and templates
  keep it. It is part of the fingerprint only then. An older SkyCut would drop it on its next save, so the project format goes to v41, as
  for every such field.
- `set_motion`: one parameter `format` (auto | hevc | prores4444). Left out on an existing clip it keeps the clip's choice; `auto` clears
  it. The answer carries `format`, `movie_mb` and, when it applies, `format_note`.
  `get_timeline` shows `format` on a clip that forces it. The guide says: leave it out; prores4444 only when the user asks for it or the
  clip will be enlarged a lot, keyed or graded hard.

## 4. PR B: which movies may go, and the mark «cleaned on purpose»

### 4.1 Which movies may go

The folder belongs to every project file beside it, and **a rendered movie can be another film's ordinary media**: on 2026-12-13 three of the
user's films used the credits movie out of a fourth one's Motion folder, as a plain file without a page. Deleting it would have taken the
picture out of three films.

`WebMotionFolderUse` (background queue, never the main thread) answers for one folder:

- **SkyCut's own movies only**: a regular file with one link, named exactly `motion-<64 hex>.mov`, directly in a real `SkyCut/Motion` folder,
  and either a clip beside it carries its page or its receipt lies beside it. Anything else is never touched.
- **Used beside it**: every project file in the project's own folder, searched as text (any mention of the 64 hex digits counts: a newer
  format, a hidden clip, a field nobody thought of). Plus the open projects' clips in memory (their file is up to 2 s behind).
- **Used as ordinary media anywhere**: a clip without a page, or an entry of a media table, in any project file SkyCut can find: Spotlight,
  the recent projects, the saved versions, the folders around the project. Such a movie always stays, whatever the dialog's box says.
  481 files, 150 MB on this Mac: under a second.
- A project file beside it that can't be read stops everything: nothing is deleted.

A clip **with** its page in a project elsewhere doesn't protect a movie: it is rendered again there when that project is opened. Saved
versions don't either (decision 6).

### 4.2 The mark

`motion-<sha256>.cleaned` beside the movie it replaces: small JSON with when, the movie's bytes and its render seconds. Per movie and in the
Motion folder, because the folder is what is shared: it holds for every project beside it without touching their files, it travels when the
folder is copied, and two SkyCuts never rewrite one list. **Written first, then the movie is deleted**; an existing movie always wins over a
mark; a movie that could not be deleted loses the mark again.

- One rule answers found / missing / **cleaned** for the load, recovery, a save and the readiness question of 5.4: the movie beside the
  project, then the stored path; only when neither is there, a mark beside either. A cleaned clip keeps its stored path, so the mark is
  found again.
- Recovery renders only missing ones. A render of the same fingerprint removes the mark; a render with a new one (another macOS, another
  renderer) leaves the old mark for the projects and versions that still name it.
- Save As carries marks like movies, before the paths are rewritten; otherwise the copy would render everything at once.
- No mark (an unused render removed at close, a movie deleted in Finder, an older clean-up by hand): restored at once, as today. A lone
  project file copied to where the old folder can't be reached knows of no mark either and renders its movies.

## 5. PR B: the four things it does

### 5.1 Clean up (`WebMotionCleanup`)

- **Survey** for the dialog: this project's movies, the other projects beside it and what they use, unused ones, ordinary media that stays;
  bytes from the files, seconds from the receipts (a missing receipt: from its frames). Box off: everything no other project beside it uses,
  unused ones only when none of those is open (its undo history may name them). Box on: everything.
- **Clean**: stops a recovery or a Render Again of these projects, surveys again, then deletes only what the dialog listed and still
  qualifies. Every motion of the cleaned projects is marked, also one whose movie was missing already, or recovery would go on filling the
  folder. For good, not to the Trash: the Trash frees nothing. Receipts, pages and parameters stay (small; the time comes from them, and a
  movie can be made again from them).
- Refused with a plain message while an export runs or waits, or while an AI is working on a project of this folder.
- The dialog adds one line when this Mac's macOS or fonts differ from when the movies were made: the lettering may come out slightly
  different.
- Afterwards every open project that used the folder looks for its movies again, rebuilds its preview and drops the timeline pictures of
  those movies.
- The menu item is dimmed for a project without web motion. The dialog is a sheet on the project menu, like Versions….

### 5.2 Render again (`WebMotionRecovery`, `WebMotionFilesStatus`)

- `WebMotionFilesStatus`, one per open project, `@Observable`: cleaned clips, the estimate, the run (done / total / seconds left), the last
  failure. It changes only when one of these changes; the editor's root reads one Bool of it, the bar reads the rest.
- «Render Again» runs through the recovery that exists: same document guards, document repairs without undo steps, one render at a time, each
  movie once however many clips share it, in timeline order, each picture back as it is done. Editing goes on meanwhile.
- A page that fails is named with its reason and the others go on. Before each render the disk must have room for it and 1 GB more; if not,
  the run stops and says so.
- Stop keeps what is done. Closing the project stops it; the marks of the rest are still there.
- The size is an estimate: a movie from before HEVC counts 30 % of its bytes (33 real ones: 8.06 → 2.46 GB).

### 5.3 Unused renders at close (`WebMotionUnusedRenders`)

- When a project's document is really gone (New, Open and Open Recent in the main window, a project window, the AI's close_project; not a
  window that only went to the background), after its file is written: the movies in its folder that may go and that no project file beside it
  mentions are deleted. Silent, in the background, no marks.
- **Put off** while another open project uses the folder, while an export or an AI job is running (it may hold an older state of the
  project) and while another SkyCut (release and Beta) is running: the folder is remembered like the ones open at a quit. Not done at all when
  anything beside it can't be read.
- **Quitting does nothing itself**, so it never waits for a drive: the folders of the projects open at that moment are remembered and done in
  the background after the next launch.

### 5.4 Is the picture there? (`WebMotionReadiness`)

One question, answered off the main thread from a timeline snapshot and the marks, never from what the screen last showed: which visible
clips have no movie, and are they cleaned or still being restored. The export panel and `export_video` ask it before a file name is taken or a
job starts (the graph asks once more), `inspect_video` of the timeline and `look` as well.

## 6. PR B: the AI's side

- `manage_files` gets the action `clean_motion`. Only this action is a project call: it takes `project`, waits in that project's line and is
  refused for a project of another session; `include_other_projects` is refused while another session is working on one of them. Ask mode asks
  with the same facts as the dialog, from `AIFileTools`, one of the four places that may ask; the token is bound to the project as it is open
  now, the folder, the choice and the set of movies, and a set that changed is asked again. Full access does it and reports. Its description
  says «only when asked».
- `set_motion restore=true`, alone: renders cleaned movies again as a job with progress, without an undo step; `cancel_job` stops it.
- What it is told: `get_timeline` marks such clips and says how to restore; `look` names clips on screen that have no picture;
  `export_video` and `inspect_video` of the timeline refuse at once with the call that helps.

## 7. Checks

Each new guard is seen red once with the rule taken out, and that is written down.

| What | Where |
| --- | --- |
| Lowest alpha 254 = opaque, 253 not; the 10-bit conversion: black, white, grey, primaries, every value against exact arithmetic | `check-web-motion` (pure) |
| Opaque page → HEVC, every frame whole, flat colours within 2; a 254 page the same; forced ProRes; `hevc` on a transparent page → ProRes with a note and right alpha; a page that turns clear half-way → ProRes, early frames exact; an HEVC encoder that is missing, fails or hangs (test variable) → ProRes with a note | `check-web-motion` |
| An export with an HEVC motion clip on V2: decoded in hardware where there is any, pictures identical with and without it, right colours; one file used by two clips; a hardware error → run again in software, one complete film | `check-motion-placement` |
| `format` stored only when forced, in the fingerprint only then, kept by recovery, split, template and a save; old receipts and projects read | `check-motion-placement`, `check-project-file` |
| Marks: not rendered on open, on rebuild, on activation, after a restart, after undo in a background project; an unmarked missing movie still is; carried by Save As; gone after a render | `check-motion-placement`, a third group with its own time limit |
| May go: two projects in one folder, a hidden clip, a newer format version, an unreadable file (nothing deleted), **a movie another film in another folder uses as ordinary media (stays, box on too)**, a file that isn't SkyCut's, a link | same |
| Clean up off / on; a recovery in progress stops; what changed while the dialog was open is kept; a failed delete; refused while exporting or while an AI works on it | same |
| Render again: progress, stop and go on, a failing page doesn't stop the others, no room on the disk, no undo step | same |
| Close: New, Open, window, AI; a window that goes to the background doesn't; the folders remembered at quit are done after the next launch; skipped with a second open project or a running job; going back to a version renders again | same |
| AI: ask mode asks and the token is bound, full access reports, restore job, the four answers | `check-motion-placement`, `check-mcp` |
| Deleting motion files only in the two files that own it, on the cache queue | a scan in `checks/web-motion-wiring.sh` |

Pictures off screen: the dialog (both forms), the bar in its states at 430 and 900 pt, Forest and Classic, en / zh-Hans / es.

**Real smoke, invisible** (the staged App of 12-13: own home, own bundle id, windows under the desktop picture), on synthetic projects only, never on
the user's films:
- PR A: a full-canvas page, a chart page with alpha 254 and a transparent title over a video, through the real `skycut-mcp`; preview frames, a real
  export compared with the same film from ProRes, its time.
- PR B: two projects in one folder and a third elsewhere that uses one of the movies as a plain file; clean up with the box off and on; close
  and reopen; render again, stop, go on; export before and after; quit and start again.

## 8. Docs

- `web-motion-renderer.md`: 8 (formats, the opaque rule), 10 (renderer 3), 11 (speed), 13 (checks), 15 (marks, clean-up, unused renders, restore).
- `video-edit-project-file.md` «Generated web-motion movies are project caches» and the v41 row; `project-versions.md` 2, 5 and 8 (a movie
  rendered again is no change of the project); `export-settings.md` (hardware decoding, the second run); `ai-control-mcp.md` items 6, 15, 64 (the
  one place an AI deletes for good: generated movies, after a yes or in full access); `mcp-guide.md` 16; the guide topics of `set_motion` and
  `manage_files`.
- This plan's index line in AGENTS.md, last commit.

## 9. Not in this change

- HEVC with alpha for real transparency. Converting old movies without rendering. A list of what takes how much space. Cleaning several projects
  at once. Deleting receipts, pages or parameters.
- Bringing a movie out of another film's Motion folder in as a real web-motion clip with its page, instead of a plain file (to-do list).
- **Export speed, measured, left out:** putting a full-screen opaque clip in place of what is under it instead of laying 33 overlays over each
  other gives the same pictures bit for bit and 6 to 8 % more speed; not worth changing how every export is put together.
- **Asked to the user, who said yes the same evening; its own PR:** the film export's default encoder. x264 `slow` → `medium`: 45.0 → 31.4 s for the
  same minute, the file 1 % bigger, the picture the same within 0.1 dB ([export settings](../architecture/export-settings.md), section 6). The hardware
  encoder by default: 6 to 7 times faster than today, but the same picture needs a file up to three times as big. Compress and Burn In keep `slow`.

## 10. Order of work

PR A: rule and conversion with their checks → encoder and restart → export → App side and set_motion → docs → Codex review → side-by-side pictures to the user → real
smoke → merge.
PR B: what may go and the marks → recovery, render again, the bar → the command and its dialog → unused renders → AI side → docs → pictures →
Codex review (it deletes files: every fix round goes back to Codex) → real smoke → merge.

## 11. Codex's review of this plan (2026-12-13, gpt-6.2-sol max: ten points to fix before code)

Taken in: movies used as ordinary media elsewhere (checked: real, three films), only SkyCut's own movies, marks that survive path rewrites, a
recovery in progress, a failed delete, limits for a stuck encoder, the second run of an export, the readiness question, v41, the AI's routing
and token, the whole-film timing, and the notes on exact rounding, sample counts, shared movies, thumbnails and version equality.

Solved more simply than proposed: instead of locking every reader of the folder, the clean-up is refused while an export or an AI is at work,
and what slips through ends as an export that says why it failed, never as a film with holes; instead of a lock between two SkyCuts, the
silent clean-up waits until only one runs; instead of work inside the quit path, the next launch does it.
