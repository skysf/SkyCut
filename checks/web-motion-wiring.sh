#!/usr/bin/env bash
# Scan guard: the web-motion renderer's wiring (docs/architecture/web-motion-renderer.md). What scripts/check-web-motion.sh
# cannot see because it builds the pieces itself:
#   1. Package.swift ships the helper product skycut-web-motion (target SrtFlowWebMotion); the App links only the kit.
#   2. build-app.sh copies the helper into Contents/Helpers before signing; sign-app.sh refuses to sign without it and
#      signs it before the outer bundle (a nested binary signed after the outer one breaks the outer signature).
#   3. Pages are only ever rendered in the helper: no WKWebView in SkyCut's own web-motion code.
#   4. Every page goes through the lock: one place loads HTML (about:blank, or the one secure origin, only for a webgpu attempt
#      and its calibration, with what a secure context adds switched off), the helper loads only locked HTML, every
#      configuration comes from Lockdown, which blocks every URL, keeps no data, opens no window, and switches off and
#      reads back the WebKit features that leaked past CSP and content rules (WebRTC, link preconnect); the clock's GPU
#      rules only in a page with a method.
#   5. The page clock waits for document.fonts.ready only while fonts are loading (after a refused navigation it never
#      settles: the render hung until its load limit).
#   6. The clock takeover was written for SkyCut: the probe tool's names (derived from OpenFilm) appear nowhere in Sources.
#   7. scripts/check-web-motion.sh runs in check-all (CI); the workflow says that GitHub's runners have no WebGPU adapter, and only the
#      checks that need one may be excused by that, never the secure origin's lock.
#   9. A rendered movie is deleted in one place (WebMotionCleanup.deleteMovie), called only by the clean-up the person asked for and by the
#      silent one at close, both on the cache folder's queue; nothing else in the App's web-motion code removes files (marks: CleanMark.remove).
#  10. A movie and its receipt are a pair: published by WebMotionReceipts (never over a valid pair, the receipt after its movie), carried
#      by WebMotionProjectFiles.carry (the receipt after its movie), and a commit or recovery lands in the project's folder as it is now.
#  11. Parts of a shot are joined only in the helper (MovieJoin, called by CompositeRun), sample for sample, after the seams were
#      compared, and the join is proven (read back, kept bytes, decoded seams, the base unchanged) or the render refused.
set -euo pipefail
cd "$(dirname "$0")/.."

FAILED=0
fail() {
  echo "✗ $*" >&2
  FAILED=1
}
count() { { grep -cF -- "$1" "$2" || true; }; }
line_of() { { grep -nF -- "$1" "$2" || true; } | awk -F: 'NR == 1 { print $1 }'; }

HELPER_DIR="Sources/SrtFlowWebMotion"
APP_DIR="Sources/SrtFlow/WebMotion"

echo "==> 1. Package.swift ships the helper"
if [ "$(count '.executable(name: "skycut-web-motion", targets: ["SrtFlowWebMotion"])' Package.swift)" -ne 1 ]; then
  fail "Package.swift has no product skycut-web-motion built from SrtFlowWebMotion"
fi

echo "==> 2. Packaging: copied into Contents/Helpers before signing, signed before the outer bundle"
COPY="$(line_of 'cp "$BUILD_DIR/skycut-web-motion" "$APP/Contents/Helpers/skycut-web-motion"' scripts/build-app.sh)"
SIGN_CALL="$(line_of 'scripts/signing/sign-app.sh "$APP"' scripts/build-app.sh)"
if [ -z "${COPY}" ] || [ -z "${SIGN_CALL}" ] || [ "${COPY}" -gt "${SIGN_CALL}" ]; then
  fail "scripts/build-app.sh must copy skycut-web-motion into Contents/Helpers before it calls sign-app.sh"
fi
SIGN="scripts/signing/sign-app.sh"
SIGN_HELPER="$(line_of 'sign_code "${APP}/Contents/Helpers/skycut-web-motion"' "${SIGN}")"
SIGN_OUTER="$(line_of 'sign_code --entitlements "${SIGNING_ENTITLEMENTS}" "${APP}"' "${SIGN}")"
if [ -z "${SIGN_HELPER}" ] || [ -z "${SIGN_OUTER}" ] || [ "${SIGN_HELPER}" -gt "${SIGN_OUTER}" ]; then
  fail "${SIGN} must sign Contents/Helpers/skycut-web-motion before the outer bundle"
fi
if [ "$(count 'for helper in ffmpeg skycut-mcp skycut-web-motion; do' "${SIGN}")" -ne 1 ]; then
  fail "${SIGN} must refuse to sign an app without Contents/Helpers/skycut-web-motion"
fi

echo "==> 3. Pages render only in the helper"
IN_APP="$({ grep -rln 'WKWebView' "${APP_DIR}" || true; })"
if [ -n "${IN_APP}" ]; then
  fail "SkyCut's own web-motion code creates web views (pages must only run in the helper): ${IN_APP}"
fi

echo "==> 4. Every page goes through the lock"
LOADERS="$({ grep -rlF 'loadHTMLString(' "${HELPER_DIR}" || true; })"
if [ "${LOADERS}" != "${HELPER_DIR}/PageWorker.swift" ] \
  || [ "$(count 'loadHTMLString(html, baseURL: secure ? Lockdown.secureOrigin : nil)' "${HELPER_DIR}/PageWorker.swift")" -ne 1 ] \
  || [ "$({ grep -rhoE 'loadSimulatedRequest|loadFileURL|\.load\(URLRequest|loadHTMLString\([^)]*baseURL: URL\(' "${HELPER_DIR}" || true; } | wc -l | tr -d ' ')" -ne 0 ]; then
  fail "only PageWorker may load HTML, once: about:blank, or the one secure origin for a webgpu attempt (no file URL, no other origin); found: ${LOADERS:-none}"
fi
if [ "$({ grep -rhF 'motion.skycut.invalid' "${HELPER_DIR}" || true; } | grep -vE '^[[:space:]]*//' | wc -l | tr -d ' ')" -ne 1 ] \
  || [ "$(count 'static let secureOrigin = URL(string: "https://motion.skycut.invalid/")!' "${HELPER_DIR}/Lockdown.swift")" -ne 1 ] \
  || [ "$(count 'private var secure: Bool { request.method == MotionMethod.webgpu.rawValue }' "${HELPER_DIR}/HelperRun.swift")" -ne 1 ] \
  || [ "$(count 'if secure { try switchOff(secureContextFeatures + (testMissingSwitch ? ["NoSuchFeatureForChecks"] : []), in: configuration.preferences) }' "${HELPER_DIR}/Lockdown.swift")" -ne 1 ]; then
  fail "one secure origin (Lockdown.secureOrigin), used only for a webgpu attempt and its calibration, always with the secure-context switches off"
fi
RUN="${HELPER_DIR}/HelperRun.swift"
CAL="${HELPER_DIR}/CapabilityRun.swift"
PAGE_LOADS="$({ grep -ohE '(page|worker)\.load\(' "${HELPER_DIR}"/*.swift || true; } | wc -l | tr -d ' ')"
if [ "$(count 'WebMotionPageHTML.locked(' "${RUN}")" -ne 2 ] || [ "$({ grep -cE '(page|worker)\.load\(' "${RUN}" || true; })" -ne 2 ] \
  || [ "$(count 'try await page.load(WebMotionPageHTML.locked(Self.html))' "${CAL}")" -ne 1 ] || [ "${PAGE_LOADS}" -ne 3 ]; then
  fail "the helper loads three pages (the alpha calibration and the page in ${RUN}, the capability calibration in ${CAL}), each through WebMotionPageHTML.locked(…)"
fi
CLOCK_GPU="${HELPER_DIR}/PageClockGPU.swift"
if [ "$(count '__GPU_RULES__' "${HELPER_DIR}/PageClock.swift")" -ne 2 ] || [ "$(count 'guard let method else { return "const gpuRules = null;" }' "${CLOCK_GPU}")" -ne 1 ] \
  || [ "$(count 'if (gpuRules) await gpuRules.settle();' "${HELPER_DIR}/PageClock.swift")" -ne 2 ]; then
  fail "the clock's GPU rules go only into a page with a method, and the clock awaits every GPU queue before load ends and before a frame is captured"
fi
# The wait itself, not only its calls (Codex CXSHOTS3 B6): settle awaits each queue's completion; the gpu group's late completion
# proves it with pixels.
if [ "$(count 'try { await queue.onSubmittedWorkDone(); }' "${CLOCK_GPU}")" -ne 1 ]; then
  fail "the clock's settle no longer awaits each queue's onSubmittedWorkDone(): a frame could be captured before the page's GPU work is done"
fi
CONFIGS="$({ grep -rlF 'WKWebViewConfiguration()' "${HELPER_DIR}" || true; })"
if [ "${CONFIGS}" != "${HELPER_DIR}/Lockdown.swift" ]; then
  fail "every web view configuration must come from Lockdown.configuration; WKWebViewConfiguration() found in: ${CONFIGS:-none}"
fi
LOCK="${HELPER_DIR}/Lockdown.swift"
for needle in '"url-filter":".*"},"action":{"type":"block"}' 'configuration.websiteDataStore = .nonPersistent()' \
  'for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }' \
  '"PeerConnectionEnabled", "LinkPreconnect", "LinkDNSPrefetchEnabled", "WebTransportEnabled",' \
  'if get(preferences, getSelector, feature) { throw LockdownError.stillOn(key) }' \
  'try switchOff(switchedOffFeatures, in: configuration.preferences)' \
  'decisionHandler(.deny)'; do
  if [ "$(count "${needle}" "${LOCK}")" -ne 1 ]; then
    fail "${LOCK} lost a lock: ${needle}"
  fi
done

# A Mac with a mouse puts scroll bars into every page larger than its frame (2026-12-19): the kind is pinned before the first web view.
PINNED="$(line_of 'ScrollBars.pinToOverlay()' "${HELPER_DIR}/main.swift")"
RUNS="$(line_of 'await HelperRun(request: request).run()' "${HELPER_DIR}/main.swift")"
if [ -z "${PINNED}" ] || [ -z "${RUNS}" ] || [ "${PINNED}" -ge "${RUNS}" ] \
  || [ "$(count 'arguments["AppleShowScrollBars"] = "WhenScrolling"' "${HELPER_DIR}/ScrollBars.swift")" -ne 1 ]; then
  fail "the helper must pin its pages to overlay scroll bars (ScrollBars.pinToOverlay) before it runs: a page would draw another movie on a Mac with a mouse"
fi

echo "==> 5. document.fonts.ready only while fonts are loading"
CLOCK="${HELPER_DIR}/PageClock.swift"
if [ "$(count "if (document.fonts && document.fonts.status !== 'loaded') await document.fonts.ready;" "${CLOCK}")" -ne 1 ] \
  || [ "$({ grep -rhoF 'await document.fonts.ready' "${HELPER_DIR}" || true; } | wc -l | tr -d ' ')" -ne 1 ]; then
  fail "${CLOCK} must wait for document.fonts.ready only while document.fonts.status is not 'loaded'"
fi

echo "==> 6. The clock takeover was written for SkyCut"
PROBE_NAMES="$({ grep -rlE 'CLOCK_SHIM|FILM_CLOCK' Sources || true; })"
if [ -n "${PROBE_NAMES}" ]; then
  fail "the probe tool's clock (derived from OpenFilm) must not be copied or adapted: ${PROBE_NAMES}"
fi

echo "==> 7. The renderer checks run in check-all"
if [ "$(count 'scripts/check-web-motion.sh' scripts/check-all.sh)" -ne 1 ]; then
  fail "scripts/check-all.sh must run scripts/check-web-motion.sh (CI only runs what check-all lists)"
fi

# GitHub's macOS runners have no WebGPU adapter (2026-12-19): the workflow says so in a variable. One function reads it
# (SecureChecks.needsAdapter: only with the origin proven and no adapter found), and only what draws with WebGPU may be left out by it, the
# count said: never the secure origin's lock, a missing WebGL2, production code or a script (Codex CXSHOTS9).
if ! python3 - <<'PYTHON'
from pathlib import Path
import re
name, reader = "SRTFLOW_WEB_MOTION_EXPECT_NO_GPU", "checks/WebMotion/SecureChecks.swift"
def files(*roots): return [path for root in roots for path in sorted(Path(root).rglob("*")) if path.is_file() and "__pycache__" not in path.parts]
def text(path): return path.read_bytes().decode("utf-8", "replace")
# The name anywhere but a comment: in the one reader, this guard and the workflow's step (below).
spoken = {str(path): [line for line in text(path).splitlines() if name in line and not re.match(r"\s*(//|#)", line)]
          for path in files("Sources", "checks", "scripts", ".github", "packaging") + [Path("Package.swift")]}
spoken = {path: lines for path, lines in spoken.items() if lines}
allowed = [".github/workflows/checks.yml", reader, "checks/web-motion-wiring.sh"]
assert sorted(spoken) == allowed, f"{name} is read or set outside {allowed}: {sorted(set(spoken) - set(allowed)) or 'one of them lost it'}"
assert [line.strip() for line in spoken[reader]] == [f'guard ProcessInfo.processInfo.environment["{name}"] == "1", capability.secureOrigin.proven,'], \
    f"{reader} may read {name} once, in needsAdapter, with the origin proven: {spoken[reader]}"
body = text(Path(reader)).split("static func needsAdapter(", 1)[1].split("static func run()", 1)[0]
assert name in body and 'why == "WebGPU found no graphics adapter." else {' in body, "needsAdapter excuses a missing adapter only"
assert "return check(run == count," in body, "needsAdapter counts what it would leave out where it runs"
# Who leaves checks out, and how many: the whole list.
uses = [(str(path), call) for path in files("checks") if path.suffix == ".swift" for call in re.findall(r"(?<!func )needsAdapter\([^)]*\)", text(path))]
expected = [("checks/WebMotion/GPUChecks.swift", 'needsAdapter("gpu", 10, '), ("checks/WebMotion/MethodChecks.swift", 'needsAdapter("methods", 9, ')]
assert len(uses) == 2 and all(path == want and call.startswith(start) for (path, call), (want, start) in zip(uses, expected)), f"checks left out: {uses}"
workflow = Path(".github/workflows/checks.yml").read_text()
step = workflow[workflow.index("- name: Run checks (shard"):workflow.index("scripts/check-all.sh --shard")]
assert spoken[allowed[0]] == ['          ' + name + ': "1"'] and name + ': "1"' in step, "the check-all step, and only it, says the runner has no WebGPU"
PYTHON
then
  fail "a runner without a WebGPU adapter is said so once, and excuses only the checks that draw with WebGPU (above)"
fi

echo "==> 8. Process discovery finishes before terminal output and live watch retries precede sampling"
if ! python3 - <<'PYTHON'
from pathlib import Path
run = Path("Sources/SrtFlowWebMotion/HelperRun.swift").read_text()
report = Path("Sources/SrtFlowWebMotion/HelperReport.swift").read_text()
parent = Path("Sources/SrtFlow/WebMotion/WebMotionHelperProcess.swift").read_text()
assert "self?.created.flatMap { $0.processIdentifiers }" in run, "discovery must read the live retained pages"
assert "report.beforeFinish = { [processTracker] in processTracker.finish() }" in run, "discovery must have a before-result finalizer"
finish = report[report.index("func finish("):]
assert finish.index("beforeFinish?()") < finish.index("emit(WebMotionEvent(kind: .result"), "final discovery must precede the terminal event"
watch = parent[parent.index("timer.setEventHandler"):]
assert watch.index("pinReported(using: watch.identityReader)") < watch.index("WebMotionMemoryWatch.footprint"), "identity retry must precede live memory sampling"
assert "await finishWatch(timer)" in parent, "watch handlers must drain before the final snapshot"
PYTHON
then
  fail "web-motion process discovery/identity lifecycle wiring drifted"
fi

echo "==> 9. One place deletes rendered movies, on the cache queue, and only two ask it to"
if ! python3 - <<'PYTHON'
import re
from pathlib import Path
app = Path("Sources/SrtFlow")
folder = app / "WebMotion"
code = {path: "\n".join(re.sub(r"//.*", "", line) for line in path.read_text().splitlines()) for path in app.rglob("*.swift")}
callers = {path.name: text.count("deleteMovie(") for path, text in code.items() if "deleteMovie(" in text}
assert callers == {"WebMotionCleanup.swift": 2, "WebMotionUnusedRenders.swift": 1}, f"deleteMovie is declared and called in {callers}"
removing = {path.name: len(re.findall(r"removeItem\(|trashItem\(|unlink\(", text)) for path, text in code.items()
            if path.parent == folder and re.search(r"removeItem\(|trashItem\(|unlink\(", text)}
allowed = {"WebMotionCleanup.swift": 1,      # the movie
           "WebMotionRenderer.swift": 1,     # its own private folder
           "WebMotionReceipts.swift": 3,     # its staged receipt and copy, and the receipt it set aside before a movie went in
           "WebMotionMoviePreview.swift": 1, "OfficialWebMotionPresetCard.swift": 1}
extra = {name: count for name, count in removing.items() if count > allowed.get(name, 0)}
assert not extra, f"files are removed in {extra}: rendered movies only go through WebMotionCleanup.deleteMovie"
cleanup = code[folder / "WebMotionCleanup.swift"]
assert "nonisolated private static func delete(" in cleanup and cleanup.count("await MediaReadQueue.run(on: WebMotionCacheFiles.queue, { delete(movie, marks: marks) })") == 1, "the clean-up deletes on the cache queue, one movie at a time"
assert "!needed().contains(fingerprint)" in cleanup and "where !needed(in: folder).contains(fingerprint)" in code[folder / "WebMotionUnusedRenders.swift"], "both ask the open projects before each deletion"
assert cleanup.count("try refuseWhileBusy(affected(") == 2 and cleanup.count("        try stillTheSame()") == 3, "the clean-up asks before, between and after it looked again whether an export or an AI is at work and whether it is still the same film"
unused = code[folder / "WebMotionUnusedRenders.swift"]
assert "quietly: true" in unused and "report.unasked == 0" in unused and unused.count("mayLook(at: folder)") == 2, "the silent clean-up never opens files macOS might ask about, gives up when there are any, and asks twice whether it may"
assert "WebMotionCleanup.OpenUse.init" in unused and "OpenProjects.shared.all.map(OpenUse.init)" in cleanup, "both ask the open projects, saved or not, right before they delete"
PYTHON
then
  fail "web-motion movies may only be deleted by WebMotionCleanup and WebMotionUnusedRenders, through deleteMovie on the cache queue"
fi

echo "==> 10. A movie and its receipt are published and carried as a pair (code-shots plan 7.6)"
if ! python3 - <<'PYTHON'
import re
from pathlib import Path
app = Path("Sources/SrtFlow")
code = {path: "\n".join(re.sub(r"//.*", "", line) for line in path.read_text().splitlines()) for path in app.rglob("*.swift")}
receipts = code[app / "WebMotion/WebMotionReceipts.swift"]
publish = receipts[receipts.index("static func publish("):receipts.index("private static func restore(")]
# Codex CXSHOTS6 R1: nothing there is ever replaced: a valid pair that stands for the render is taken, anything else makes the name taken
# (the caller tries the next), and the movie goes in only where nothing is (the checks' forced renders aside).
order = ["WebMotionPairLock.with(movie)", "if let existing = hit(movie), accepts(existing) { return Published(result: existing, kept: true) }",
         "if WebMotionCacheFiles.kind(at: movie) != nil { return nil }",
         # Codex CXSHOTS3 B1/B3, CXSHOTS6 R2: the new receipt is staged; a receipt left there (a file only) goes aside before the movie is
         # renamed in; the staged receipt is renamed in only after the file at the place proved to be the one staged, and only then the
         # one aside is deleted; all of it under the place's lock.
         "if let kind = WebMotionCacheFiles.kind(at: receipt), kind != S_IFREG { return nil }", "try write(result, to: stagedReceipt)",
         "rename(receipt.path, aside.path)", "if try !WebMotionCacheFiles.installNew(staged, at: movie)", "guard WebMotionFileIdentity.of(movie) == file",
         "rename(stagedReceipt.path, receipt.path)", "unlink(aside.path)"]
assert all(needle in publish for needle in order) and [publish.index(n) for n in order] == sorted(publish.index(n) for n in order), "a receipt is staged, the one left there set aside, the movie renamed into a free name and proven, then the receipt renamed in"
assert publish.count("WebMotionCacheFiles.install(staged, at: movie)") == 1 and "if force { try WebMotionCacheFiles.install(staged, at: movie) }" in publish, "only a forced render (the checks) goes over a movie"
# Each way out gives the receipt set aside back, or keeps it under its own name, on its own (Codex CXSHOTS7): the name taken right before the
# rename, and a movie that can't go in.
taken, failed = publish[publish.index("installNew(staged, at: movie)"):].split("} catch {", 1)
assert "_ = restoreNote(aside, to: receipt)" in taken, "a name taken right before the rename gives the receipt set aside back"
assert 'let note = asideKept ? restoreNote(aside, to: receipt) : ""' in failed.split("do {", 1)[0], "a movie that can't go in gives the receipt set aside back"
# Codex CXSHOTS4 C3: hit's own body only (publish holds the same lock further down).
assert "WebMotionPairLock.with(movie)" in receipts[receipts.index("static func hit("):receipts.index("struct Published")], "binding a copied receipt again holds the place's lock"
assert "if let renamed = try ExclusiveInstall.renameIfFree(staged, to: destination) { return renamed }" in code[app / "WebMotion/WebMotionCacheFiles.swift"], "a movie takes its name through the repo's exclusive rename"
installs = {path.name: text.count("WebMotionCacheFiles.install(") for path, text in code.items() if "WebMotionCacheFiles.install(" in text}
assert installs == {"WebMotionReceipts.swift": 1, "WebMotionRenderer.swift": 1}, f"a movie is renamed over another outside the forced publication and a render without a cache: {installs}"
named = sorted(path.name for path, text in code.items() if '"render.json"' in text)
assert named == ["VideoEditWebMotionRecord.swift", "WebMotionFolderUse.swift"], f"a receipt's place is named outside WebMotionClipRecord.receipt(beside:) (and Clean Up's reader): {named}"
cache = code[app / "WebMotion/WebMotionCache.swift"]
assert "WebMotionReceipts.hit(place.movie)" in cache and "WebMotionReceipts.publish(staged: staged, result: result, at: place.movie, force: force," in cache, "the cache hits and publishes only through WebMotionReceipts"
files = code[app / "WebMotionProjectFiles.swift"]
carry = files[files.index("static func carry("):]
order = ["try WebMotionPairLock.with(destination)", "guard kind == S_IFREG, rename(receipt.path, aside.path) == 0 else {",
         "try manager.moveItem(at: temporary, to: destination)", "try carryReceipt(from: source, to: destination, withItsMovie: true)"]
assert all(needle in carry for needle in order) and [carry.index(n) for n in order] == sorted(carry.index(n) for n in order), "a save sets a receipt left at the place aside (a file only), then carries the movie and its own receipt, under the place's lock"
assert "withItsMovie || bindsItsMovie(receipt)" in carry, "beside a movie that is there on its own only a receipt that binds its movie by its hash"
assert "let (rendered, info) = try await inCurrentFolder(made, info: try probed.get(), project: project, generation: generation," in code[app / "WebMotion/WebMotionActions.swift"], "a commit carries its pair into the project's folder as it is now, with that movie's facts"
assert "let carried = try WebMotionReceipts.carry(source, result: result, to: destinations," in code[app / "WebMotion/WebMotionActions.swift"], "the commit takes a valid pair there, or publishes its own there as a pair"
assert "guard project.isCurrentGeneration(generation), !Task.isCancelled else { break }" in code[app / "WebMotion/WebMotionActions.swift"], "a pair is carried only for the document its render began for"
assert code[app / "WebMotion/WebMotionRecovery.swift"].count("WebMotionActions.inCurrentFolder(") == 2, "recovery and a cleaned clip taking today's movie land in the folder as it is now"
PYTHON
then
  fail "a rendered movie and its receipt must be published, read and carried as a pair (WebMotionReceipts, WebMotionProjectFiles.carry)"
fi

echo "==> 11. Parts of a shot are joined only in the helper, by passthrough, and proven (code-shots plan 7.3, 7.4)"
if ! python3 - <<'PYTHON'
import re
from pathlib import Path
sources = Path("Sources")
code = {path: "\n".join(re.sub(r"//.*", "", line) for line in path.read_text().splitlines()) for path in sources.rglob("*.swift")}
passthrough = sorted(str(path) for path, text in code.items() if "outputSettings: nil, sourceFormatHint:" in text)
assert passthrough == ["Sources/SrtFlowWebMotion/MovieJoin.swift"], f"samples are copied into a movie outside the helper's MovieJoin: {passthrough}"
joins = sorted(str(path) for path, text in code.items() if "MovieJoin.join(" in text)
assert joins == ["Sources/SrtFlowWebMotion/CompositeRun.swift"], f"MovieJoin.join is called from {joins}"
run = code[Path("Sources/SrtFlowWebMotion/CompositeRun.swift")]
prove = run[run.index("private func prove("):]
# Kept frames against the kept movie's sample at the same index, and each seam against what was drawn or kept, never against the
# join's own plan (a plan that copied the wrong sample would prove itself).
for needle in ["try await MovieReadBack.verify(joined,", "MovieJoin.Piece(movie: baseURL, frames: run, firstSample: run.lowerBound), in: joined",
               "let expected = encodeOf[frame].map", "MovieJoin.decodesEqual(joined, frame: frame, expected.movie, sample: expected.sample",
               "WebMotionFileIdentity.of(URL(fileURLWithPath: base.path)) != base.file"]:
    assert needle in prove, f"the join's proof lost: {needle}"
assert "origin(of:" not in prove, "the proof must not ask the join's plan what a frame should be"
draw = run[run.index("private func drawSeams("):run.index("private func drawEncodes(")]
assert "throw refuse(.seamsDiffer," in draw, "the seams are compared with the kept movie's receipt"
assert "CMFormatDescriptionEqual(" in run and "throw refuse(.formatDiffers," in run, "a new encode's format description must equal the kept movie's"
assert "StartOver" not in run and "makeEncoder" not in run, "a composite is never encoded another way: it is refused"
PYTHON
then
  fail "parts of a shot are joined only in the helper's MovieJoin, by passthrough, after the seams, and proven before they are claimed"
fi

if [ "${FAILED}" -ne 0 ]; then
  exit 1
fi
echo "✓ web-motion-wiring: helper packaged and signed in order, pages only in the helper, every page locked, movies and receipts published as pairs, parts joined by proven passthrough"
