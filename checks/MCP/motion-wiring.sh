#!/usr/bin/env bash
# Native presets and web motion share the project/undo contracts. Sourced before check-mcp compiles.
# 动效预设（docs/architecture/motion-presets.md 第二节第 5、9 条）：界面上改字的两个入口都经 MotionPresetGroups.update（标题挪了、
# 改了字，同一套跟着走）；粘贴给预设换新组号（粘出来的一套不和原来那套连在一起）。
if [ "$(grep -c 'MotionPresetGroups.update(id, in: &\$0, change)' Sources/SrtFlow/VideoEditProject+Text.swift || true)" -ne 2 ] \
   || [ "$(grep -c 'MotionPresetTag.renew(' Sources/SrtFlow/VideoEditClipboardPaste.swift || true)" -ne 2 ]; then
  echo "✗ 动效预设：VideoEditProject.updateTextOverlay / liveUpdateTextOverlay 要经 MotionPresetGroups.update，粘贴要给文字和形状都换新组号"
  exit 1
fi
echo "   ✓ 动效预设：界面上改字经 MotionPresetGroups.update、粘贴换新组号"

python3 - <<'PYTHON'
from pathlib import Path

def require(path, snippet):
    if snippet not in Path(path).read_text():
        raise SystemExit(f"FAIL: web motion wiring: {path} must contain {snippet}")

require("Sources/SrtFlow/AIToolRouter.swift", "case .setMotion: return try await AIMotionTool.set(args, project)")
require("Sources/SrtFlow/AIToolRouter.swift", ".setTransition, .setText, .setMotion, .setShape")
# AI-written pages never ask, in either permission mode (user, 2026-12-05): nothing in the web-motion code may raise a
# question or read the permission mode. The behaviour is pinned by the real App check's approval group (Approval.swift).
for path in sorted(Path("Sources/SrtFlow/WebMotion").glob("*.swift")):
    for snippet in ("AIConfirmations", "AIAccessStore", "needs_confirmation"):
        if snippet in path.read_text():
            raise SystemExit(f"FAIL: web motion wiring: {path} must not contain {snippet}: AI-written pages never ask (2026-12-05)")
require("checks/MotionPlacement/Main.swift", "try await runMotionApprovalChecks(fixture)")
require("Sources/SrtFlow/WebMotion/AIMotionTool.swift", "AIJobs.shared.start(.motion")
require("Sources/SrtFlow/WebMotion/AIMotionTool.swift", "AIJobs.shared.finish(job, .done")
require("Sources/SrtFlow/WebMotion/AIMotionTool.swift", "AIRoundVersions.reporting(project, in: answer)")
# The edit is noted unless the movie was taken as it was and neither the clip nor its lane differs (Codex CXSHOTS4 C6).
require("Sources/SrtFlow/WebMotion/AIMotionTool.swift", "lane: request.expectedSourceLane,")
require("Sources/SrtFlow/WebMotion/AIMotionTool.swift", "now: WebMotionSourceLane.capture(placed.clip.id, in: project.state)")
require("Sources/SrtFlow/WebMotion/AIMotionTool.swift", "placed.rendered.cacheHit && expected == placed.clip && lane == now")
require("Sources/SrtFlow/WebMotion/WebMotionActions.swift", "project.isCurrentGeneration(generation)")
require("Sources/SrtFlow/WebMotion/WebMotionActions.swift", "WebMotionProjectFiles.sameEdit(project.state.clip(with: id!), before)")
require("Sources/SrtFlow/WebMotion/WebMotionActions.swift", "let sourceLane = WebMotionSourceLane.capture(id, in: project.state)")
require("Sources/SrtFlow/WebMotion/WebMotionActions.swift", "WebMotionSourceLane.capture(id, in: project.state) == sourceLane")
require("Sources/SrtFlow/WebMotion/AIMotionRequest.swift", "self.expectedSourceLane = WebMotionSourceLane.capture(replacing, in: state)")
require("Sources/SrtFlow/WebMotion/AIMotionTool.swift", "WebMotionProjectFiles.sameEdit(project.state.clip(with: request.replacing!), request.expectedClip)")
require("Sources/SrtFlow/WebMotion/AIMotionTool.swift", "WebMotionSourceLane.capture(request.replacing, in: project.state) == request.expectedSourceLane")
require("Sources/SrtFlow/WebMotion/AIMotionRequest.swift", "self.expectedTargetLaneID = targetLaneID")
require("Sources/SrtFlow/WebMotion/AIMotionRequest.swift", "state.overlayTracks.firstIndex { $0.id == id && !$0.isHidden }")
require("Sources/SrtFlow/WebMotion/AIMotionTool.swift", "preferring: request.resolvedTarget(in: project.state)")
require("Sources/SrtFlow/WebMotion/WebMotionActions.swift", "AIUndoGrouping.step(project.effectiveUndoManager)")
require("Sources/SrtFlow/WebMotion/WebMotionCache.swift", "WebMotionRenderer.render(")
# add_clips follow (Codex CXSHOTS7 B5, B6): the landing, the track and the settled result's ties are looked at before anything is committed.
clips, at = Path("Sources/SrtFlow/AITimelineTools.swift").read_text(), 0
for step in ("try AIClipFollow.revalidate(followed, in: project)", "try AIClipFollow.land(&plans, &landings, follows, items: itemOf, in: project.state)",
             "AIClipFollow.raise(&plans, follows, in: project.state)",
             "TimelineSettlement.settle(&trial, after: project.state, linkage: linkage, deletesContent: false)",
             "try AIClipFollow.requireTies(follows, items: itemOf, in: trial)", "try AIUndoGrouping.step(project.effectiveUndoManager) {"):
    at = clips.find(step, at)
    if at < 0: raise SystemExit(f"FAIL: web motion wiring: add_clips follow must run {step}, in order, before its undo step")
require("Sources/SrtFlow/VideoEditProjectDocument.swift", "WebMotionRecovery.start(for: self)")
require("Sources/SrtFlow/VideoEditExportGraph.swift", "try requireMotionCaches(state)")
# Motions cleaned up on purpose (web-motion-renderer.md, section 17): whoever needs their pictures asks the drive before anything else, and recovery
# never renders them by itself.
require("Sources/SrtFlow/AIExportTools.swift", 'if !audioOnly { try await AIMotionFiles.requirePictures(state, projectURL: project.documentURL, for: "Nothing was exported") }')
require("Sources/SrtFlow/AIInspectionTool.swift", 'if file == nil { try await AIMotionFiles.requirePictures(state, projectURL: project.documentURL, for: "Nothing was inspected") }')
require("Sources/SrtFlow/AILookTool.swift", "await AIMotionFiles.reporting(state, projectURL: projectURL, at: times, in: &payload)")
require("Sources/SrtFlow/FilmProduction/AIFilmProductionTool.swift", "await AIMotionFiles.reporting(state, projectURL: project.documentURL, in: &payload)")
require("Sources/SrtFlow/VideoEditExportSheet.swift", "motionProblem = await WebMotionReadiness.of(state, projectURL: projectURL).message")
require("Sources/SrtFlow/WebMotion/WebMotionRecovery.swift", "if cache.cleaned { missing.cleaned.append(current) } else if cache.missing { missing.lost.append(current) }")
require("Sources/SrtFlow/AIFileTools.swift", "static func confirmMotionCleanup(")
require("Sources/SrtFlow/AIMotionCleanupTool.swift", "if let ask = try AIFileTools.confirmMotionCleanup(")
for path, hook in (("Sources/SrtFlow/VideoEditProjectDocument.swift", "defer { WebMotionUnusedRenders.projectClosed(closed) }"),
                   ("Sources/SrtFlow/OpenProjects.swift", "WebMotionUnusedRenders.projectClosed(project.documentURL)"),
                   ("Sources/SrtFlow/SrtFlowApp.swift", "WebMotionUnusedRenders.rememberAtQuit()"),
                   ("Sources/SrtFlow/SrtFlowApp.swift", "WebMotionUnusedRenders.startAfterLaunch()")):
    require(path, hook)
require("Sources/SrtFlow/AITimelineSummary.swift", 'result["motion_library"] = AIMotionSummary.library(state)')
for consumer in ["VideoEditInspector.swift", "VideoEditTimelineClipBlock.swift"]:
    require("Sources/SrtFlow/" + consumer, "var displayName = ClipDisplayName()")
name = "Sources/SrtFlow/ClipDisplayName.swift"
require(name, "@Environment(\\.locale) private var locale")
require(name, "let _ = locale.identifier")
require(name, "webMotion: clip.webMotion.map { OfficialWebMotionLabels.title($0) }")
require(name, "libraryID: clip.remoteKey, titles: LibraryClipTitles.shared.byID")
block = "Sources/SrtFlow/VideoEditTimelineClipBlock.swift"
require(block, "let name = displayName(clip)")
require(block, "content(name: name)")
require(block, "Text(verbatim: name)")
require(block, ".instantHelp(verbatim: name, anchor: bubble)")
require(block, "TooltipParts.shared.drew({ marks?.names(on: size, edge: edge) ?? [] }, on: bubble)")
require(block, """.onAppear {
            guard clip.remoteKey != nil else { return }
            for store in AudioLibraryStore.all { store.loadIfNeeded() }""")
require("Sources/SrtFlow/VideoEditInspector.swift", "displayName(seam.outgoing), displayName(seam.incoming)")
require("Sources/SrtFlow/VideoEditInspector.swift", "clipHeader(clip)")
require("Sources/SrtFlow/VideoEditInspector+ClipHeader.swift", "clip: clip, name: displayName(clip)")
driver = "scripts/check-motion-placement.sh"
require(driver, 'for group in ("core", "cache", "official", "formats", "cleanup", "again", "shots", "shots-whole", "shots-repair"):')
require(driver, 'subprocess.Popen([sys.argv[1], group], stdin=subprocess.DEVNULL, env=env)')
require(driver, 'env["SRTFLOW_MOTION_PLACEMENT_DIR"] = os.path.join(sys.argv[2], group)')
require(driver, 'code = check.wait(timeout=360)')
require(driver, 'failures.append(f"{group}: timed out after 360 s")')
require(driver, 'failures.append(f"{group}: exit {code}")')
require(driver, 'if failures:\n    print("FAIL: motion placement groups: " + "; ".join(failures), flush=True)\n    sys.exit(1)')
require("checks/MotionPlacement/Main.swift", "CommandLine.arguments.count == 2")
require("checks/MotionPlacement/Main.swift", "case .core: try await runCoreChecks(root)")
require("checks/MotionPlacement/Main.swift", "case .cache: try await runCacheChecks(root)")
require("checks/MotionPlacement/Main.swift", "case .official: try await runMotionOfficialChecks(root)")
require("checks/MotionPlacement/Main.swift", "case .formats: try await runMotionFormatChecks(root)")
require("checks/MotionPlacement/Main.swift", "case .cleanup: try await runMotionCleanupChecks(root, renderingAgain: false)")
require("checks/MotionPlacement/Main.swift", "case .again: try await runMotionCleanupChecks(root, renderingAgain: true)")
require("checks/MotionPlacement/Main.swift", "case .shots: try await runMotionShotChecks(root)")
require("checks/MotionPlacement/Main.swift", "case .shotsWhole: try await withMotionShotFixture(root, runMotionShotWholeChecks)")
require("checks/MotionPlacement/Main.swift", "case .shotsRepair: try await withMotionShotFixture(root, runMotionShotRepairChecks)")
for part in ["runMotionRenderAgainChecks", "cleansOneFilm", "sharedFolder", "refusals", "runMotionNeighbourChecks", "runMotionFolderChecks", "runMotionCleanupAIChecks"]:
    require("checks/MotionPlacement/Cleanup.swift", f"        try await {part}(films)")
print("PASS: web motion uses the locked renderer, never asks, jobs, document guards, one undo, cache recovery and discovery")
PYTHON

