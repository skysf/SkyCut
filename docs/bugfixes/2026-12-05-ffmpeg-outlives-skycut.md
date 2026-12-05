# 2026-12-05 SkyCut's ffmpeg outlived SkyCut: an export's ffmpeg spun for 5.5 days

## Symptom

On 2026-11-28 at 22:26 (0.18.74) an editor export hit the stall later fixed in #576: its filter graph never wrote a frame.
SkyCut then went away, most likely a Force Quit at 0 %. Its ffmpeg (`…/SkyCut.app/Contents/Helpers/ffmpeg -hide_banner
-nostdin -y -loglevel error -progress pipe:1 …`) was handed to launchd (parent pid 1) and spun at about 96 % of one core
until the reboot on 12-04: 5 days 13 hours, holding the export's 665 MB workspace (`SrtFlow-…` in the temporary folder) open.
By then an install had moved its app bundle to the Trash (`~/.Trash/SkyCut.app 07-50-07-442.app/…`).

On main (14b1229c), with a staged test app, its bundled ffmpeg, scratch media and the real MCP helper (Verification, step 1):

| Job | Normal Quit | Force Quit (SIGKILL to the app) |
| --- | --- | --- |
| Editor export | ffmpeg survives (parent 1), its workspace stays; a short one runs on to the end of its encode and leaves `export-output.mp4` | ffmpeg survives (parent 1), its workspace stays |
| Compress | ffmpeg gone within 1 s, its hidden claim removed | ffmpeg survives (parent 1), its hidden claim stays in the output folder |

## Root cause

1. ffmpeg is a child process. When its parent dies it is reparented to launchd and nothing stops it. The `-progress pipe:1`
   pipe does not either: ffmpeg ignores SIGPIPE, and a stuck graph never writes progress.
2. A normal Quit stopped only Compress / Burn In (`EncodeJob.stopAllForQuit`). The editor export and the other ffmpeg jobs
   had no quit hook at all. Compress got only SIGTERM, which an ffmpeg stuck in its filter graph does not act on: ffmpeg's
   handler only sets a flag, and exits by itself only at the fourth signal.
3. A Force Quit or a crash runs no SkyCut code, so only the next launch can end what was left. Nothing did.

## Fix

The rule: [blocking media reads](../architecture/blocking-media-reads.md) "ffmpeg never outlives SkyCut".

- **A normal Quit stops every ffmpeg job** (`Sources/SrtFlow/FFmpegQuitStop.swift`, new). Every ffmpeg job is admitted before
  it starts and let go once it has exited; each job holds its own unfinished files there. `applicationWillTerminate` calls
  `FFmpegQuitStop.shared.stopAll()` where `EncodeJob.stopAllForQuit()` was (still before the update installs): no new ffmpeg
  starts, each run gets its own cancel (SIGTERM), what still runs after 0.5 s gets SIGKILL, and the held files are removed
  off the main thread, all within 2 s and without a dialog. A held file goes only as what it is (a private file while it is a
  regular file, a claim while it is the job's own file, a folder only when it is a real `SrtFlow-…` folder straight in the
  temporary directory). `EncodeJob.stopAllForQuit` is gone: the claim is held from the moment it is made until it is handed
  over or discarded.
- **The launch ends ffmpeg that a SkyCut which is gone left running** (`OrphanedFFmpegSweep.swift`, `OrphanedFFmpeg.swift`,
  `ProcessTable.swift`, new; started from `startServices`). Once per launch, off the main thread: an ffmpeg that is a SkyCut
  bundle's `Contents/Helpers/ffmpeg`, whose parent is launchd and whose user is this user gets SIGTERM, then SIGKILL 3 s later
  if it is still there. Right before each signal it is read again and signalled only while it is still the same process (pid,
  start time, executable, user, parent launchd). The release and the beta end the orphans of any SkyCut bundle (an Info.plist
  naming `com.srtflow.…`, read only in the Applications and temporary folders, so the launch never makes macOS ask); every
  other identity only those of its own bundle, so a check, smoke or E2E app never ends an orphan of the user's SkyCut or of
  another run. Unsure cases (an executable that can't be read, an Info.plist that can't be read, a bundle in a folder macOS
  may ask about) are left running and logged.
- The class, every place that starts ffmpeg, and what a normal Quit does with it now:

| Where | ffmpeg for | At a normal Quit |
| --- | --- | --- |
| `FFmpegProcess` in `VideoEditExporter` | the editor export (panel and `export_video`) | stopped; its workspace removed |
| `FFmpegProcess` in `EncodeJob` | Compress / Burn In (page and `compress_videos`, `burn_subtitles`) | stopped; its claim removed |
| `FFmpegProcess` in `BurnInPreviewRenderer` | the Burn In page's style preview frame | stopped; its preview folder removed |
| `FFmpegProcess` in `SkyStudioGeneratedVideo.makeCopy` | the H.264 copy of a WebM generation | stopped; its private partial file removed |
| `FFmpegProcess` in `UpscaleAudioMux.mux` | the original sound put back into an upscale | stopped; its partial file removed |
| `Process` in `StillImageClipFactory.run` | an image or freeze frame turned into a still clip | stopped; its `partial-…` file removed |
| `Process` in `MediaProbe.probeWithFFmpeg` | `ffmpeg -i` for files AVFoundation can't read | not admitted: exits once it has read the header, writes nothing; a stuck one is ended by the next launch |
| `posix_spawn` in `FFmpegRuntimeProbe` | `-version` / `-filters` when the engine is located | not admitted: owns its children (5 s deadline, its own waitpid), writes nothing; same backstop |

  `VideoEditPrerender` and `AudioLibraryRow` came up in the first list but start no ffmpeg (the prerender is AVFoundation
  inside SkyCut; the row only names FFmpegProcess in a comment).

## Verification

- Step 1 (table above): a scratch driver (not in the repository) staged `SkyCutB104.app` (identity
  `com.srtflow.e2e<pid>.skystudiosmoke`, bundled `Contents/Helpers/ffmpeg`, a loopback licence fixture), launched it with
  `open -g -j -n` (nothing came forward), drove `export_video` / `compress_videos` through its own `skycut-mcp` on a 10-minute
  320×180 synthetic video, then sent the quit Apple event to the test bundle id, or SIGKILL to the test app's own pid. Every
  orphan it made was ended (pid, start time and path checked), the bundle unregistered and deleted.
- After the fix, the same driver ran the same four jobs on the fixed build, and opened the same test app again after each
  Force Quit:

| Job | Normal Quit | Force Quit, then the same app opened again |
| --- | --- | --- |
| Editor export | ffmpeg gone within 1 s, its workspace removed, nothing in the export folder | ffmpeg survives the Force Quit (no SkyCut code runs on SIGKILL); the next launch's sweep ends it 0.8 s after launch with SIGTERM and logs `Orphaned ffmpeg <pid> of …/SkyCutB104.app (its SkyCut is gone): ended with SIGTERM` |
| Compress | ffmpeg gone within 1 s, its claim removed | the same: ended 0.8 s after the next launch |

  After a Force Quit the export's workspace and the Compress claim stay (no file sweep: not in scope).
- `scripts/check-local.sh export-profile still-clip-encode upscale` green (`SRTFLOW_FFMPEG` at the main checkout's
  `vendor/ffmpeg`): every scan guard, `check-export-profile.sh` (324 assertions), `check-still-clip-encode.sh`,
  `check-upscale.sh` (140 checks). The manual items are in the rule's "人工回归" list (a Force Quit during a real export, then
  a relaunch; ⌘Q during a long export).
- Reverse verification: each sabotage applied alone to the wiring guards and in two groups to the behaviour checks, then
  restored (all green again):
  - `checks/file-io-off-main-wiring.sh` red for: the quit stop removed from `applicationWillTerminate`, the launch sweep removed,
    `FFmpegProcess` admitting to another stop, the export's workspace or the encode's claim not held, the read before the
    signal removed, the parent check removed, a test identity sweeping every bundle, a new file that starts a process, a check
    that lists every process; `checks/app-update-wiring.sh` red when the quit stop is gone.
  - `check-export-profile.sh` with the export not admitted and its workspace not held (the bug), SIGTERM only, and any held
    folder removed: `FAIL: a quit stops the export's ffmpeg: Report(running: 0, …), held folders []`, `FAIL: the stopped export
    ends quietly and writes nothing into the export folder`, `FAIL: the stop ends both runs: Report(running: 2, killed: 0,
    stillRunning: 1, …)`, `FAIL: a run that ignores SIGTERM gets SIGKILL after the grace`, `FAIL: quitting stops the encode's
    ffmpeg and removes only its own file: Report(running: 1, killed: 0, stillRunning: 1, removed: 1, …)` (a Compress ffmpeg
    still flushing a second after SIGTERM), `FAIL: a quit leaves everything else: …`.
  - `check-export-profile.sh` with no parent check, a test identity sweeping every bundle, no read before the signal, and
    Info.plists read anywhere: `FAIL: the sweep never touches an ffmpeg whose SkyCut is alive`, `FAIL: a test identity never
    ends another bundle's ffmpeg, and reads nothing to decide that`, `FAIL: a pid that now names another process (another start
    time) gets no signal`, `FAIL: nothing is read in /Users/someone/Downloads/SkyCut.app (macOS may ask)` (and the other
    seven places), and the real orphans' `FAIL: a test app's sweep leaves another SkyCut bundle's orphan, another app's ffmpeg,
    a loose ffmpeg and a live child: [… endedByTerm …]`.

## Lessons

- A child process that can outlive SkyCut needs both halves: a bounded, silent stop at Quit, and a sweep at the next launch
  for a Force Quit or a crash, where no SkyCut code runs.
- SIGTERM is not a stop for ffmpeg: a stuck graph never acts on it. Follow it with SIGKILL after a short grace.
- A pid is not an identity. Read the process again (start time, executable, parent) right before each signal.
- Test apps run production launch code on the developer's Mac and on CI. Anything they do to other processes is scoped to the
  run's own things (here: their own bundle), the way the test tooling's rule 1 is.
- A first inventory found by grepping a type name is not the class: two hits only named it in comments, and two launchers
  start ffmpeg without it. List launch sites by what starts a process (`Process()`, `posix_spawn`), and keep the list in a guard.
