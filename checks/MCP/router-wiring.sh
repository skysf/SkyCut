#!/usr/bin/env bash
# scripts/check-mcp.sh 的一节（由它 source 进来，不单独跑）：AI 的调用在 App 里怎么走 —— 路由的撤销分组、
# 窗口什么时候摆到前面、几个会话共用一个 App 时的工程核对、App 卡住时的「探一下」和放弃。都是扫描，秒级。
# 2026-10-14 从 check-mcp.sh 拆出来（那个文件超过了 600 行的上限，docs/architecture/coding-standards.md）。
# 约束见 docs/architecture/ai-control-mcp.md 第三节、第四节第 1、4、46 条。

echo "==> 路由：改工程的工具各是一步撤销"
# 不显式分组的话 AI 的每一步都堆进同一组，⌘Z 一按全部退光；手动关自动开的那一组又会让下一次登记
# 抛异常、App 闪退（docs/bugfixes/2026-09-27-ai-edits-share-one-undo-group.md）。
ROUTER="Sources/SrtFlow/AIToolRouter.swift"
for tool in splitClip deleteItems duplicateItems setTransition setFilter; do
  if [ "$(grep -cE "case \\.${tool}: return try AIUndoGrouping\\.step\\(undo\\)" "${ROUTER}" || true)" -ne 1 ]; then
    echo "✗ ${ROUTER} 里 ${tool} 没包在 AIUndoGrouping.step 里：它的改动会和别的步并成一步撤销" >&2
    exit 1
  fi
done
# 单项与批量同一提交点：先校验，成功才开组；在路由外包会让失败请求留下空撤销组。
python3 - <<'PYTHON'
from pathlib import Path
router = Path("Sources/SrtFlow/AIToolRouter.swift").read_text()
status = Path("Sources/SrtFlow/AIProjectTools.swift").read_text()
assert '"mcp_catalog": MCPCatalogSync.statusJSON' in status, "get_status must report the actual App catalog identity"
for call in ["AIClipTools.apply(plan, project)", "AITimelineTools.setKeyframes(args, project)",
             "AITimelineTools.setTrack(args, project)", "AIOverlayTools.setText(args, project)", "AIOverlayTools.setShape(args, project)",
             "AIOverlayTools.setCanvas(args, project)"]:
    assert f"return try {call}" in router, f"missing direct routing to validated commit: {call}"
    assert f"AIUndoGrouping.step(undo) {{ try {call}" not in router, f"opens an empty group before validation: {call}"
for name, count in [("AIClipTools", 1), ("AITimelineTools", 2), ("AIOverlayTools", 2)]:
    source = Path(f"Sources/SrtFlow/{name}.swift").read_text()
    assert source.count("AIBatchEditTools.commit(edit, project,") == count, f"single-item commits must reuse batch transaction: {name}"
PYTHON
# edit_subtitles 给了字体要先等字体表（await），同样只把同步的提交包起来。
if [ "$(grep -cE 'return try AIUndoGrouping\.step\(undo\) \{ try AISubtitleTools\.edit\(args, style: style, project\) \}' "${ROUTER}" || true)" -ne 1 ]; then
  echo "✗ ${ROUTER} 里 edit_subtitles 的提交没包在 AIUndoGrouping.step 里" >&2
  exit 1
fi
for tool in AISpeechCutTool AIBeatCutTool AIVoiceoverTool AICutSoundTool; do
  # 先赋给变量再比较：直接写在 [ "$(…)" ] 里，CI 的 /bin/bash 3.2 会把 "…{ … , … }…" 当花括号展开、拆成两个词，
  # [ 报 too many arguments、if 走 else —— 这条到 2026-10-03 为止从来没生效过
  # （docs/bugfixes/2026-10-03-check-mcp-undo-scan-split-by-brace-expansion.md，checks/shell-brace-in-nested-quotes.sh 钉着）。
  wrapped="$(grep -cE "return try AIUndoGrouping\\.step\\(undo\\) \\{ try ${tool}\\.apply\\(plan, project\\) \\}" "${ROUTER}" || true)"
  if [ "${wrapped}" -ne 1 ]; then
    echo "✗ ${ROUTER} 里 ${tool} 的提交没包在 AIUndoGrouping.step 里" >&2
    exit 1
  fi
done
# set_track duck_others_db (MCP-29): apply opens the step itself, only when a curve changes (an empty group would stay on the
# undo stack and ⌘Z would do nothing); its one perform is inside that step and the router does not wrap it again.
duck_tool="Sources/SrtFlow/AISpeechDuckTool.swift"
duck_routed="$(grep -cE 'return try AISpeechDuckTool\.apply\(plan, project\)$' "${ROUTER}" || true)"
duck_stepped="$(grep -cE 'if changed \{ _ = AIUndoGrouping\.step\(project\.effectiveUndoManager\) \{ project\.perform \{' "${duck_tool}" || true)"
duck_performs="$(grep -cE 'project\.perform' "${duck_tool}" || true)"
if [ "${duck_routed}" -ne 1 ] || [ "${duck_stepped}" -ne 1 ] || [ "${duck_performs}" -ne 1 ]; then
  echo "✗ set_track duck_others_db: AISpeechDuckTool.apply must hold its only perform inside AIUndoGrouping.step, opened only when a curve changes" >&2
  exit 1
fi
if [ "$(grep -cE 'AIUndoGrouping\.step\(project\.effectiveUndoManager\)' Sources/SrtFlow/AITimelineTools.swift || true)" -ne 1 ]; then
  echo "✗ add_clips 那一次 perform 没包在 AIUndoGrouping.step 里" >&2
  exit 1
fi
# freeze_frame 抽帧转码要 await：把「提交那一下」包进 AIUndoGrouping.step 交给定格去做。
if [ "$(grep -c 'AIUndoGrouping.step(undo, body)' Sources/SrtFlow/AIClipTools.swift || true)" -ne 1 ] \
   || [ "$(grep -c 'commit {' Sources/SrtFlow/VideoEditFreezeFrame.swift || true)" -ne 1 ]; then
  echo "✗ freeze_frame 的提交没包进 AIUndoGrouping.step（或定格没把 perform 交给 commit）" >&2
  exit 1
fi
MANUAL="$(grep -lE 'endUndoGrouping\(\)' Sources/SrtFlow/AI*.swift | grep -v 'AIUndoGrouping.swift' || true)"
if [ -n "${MANUAL}" ]; then
  echo "✗ 这些文件自己在关撤销组：${MANUAL}（手动关掉按事件自动开的那一组，下一次登记就抛异常、App 闪退）" >&2
  exit 1
fi
# 一处登记落在 step 外面就够把后面全并成一步：App 在后台收不到事件，按事件自动开的那一组关不上，之后每个 step
# 看见「开着一组」都嵌进去（2026-09-27 冒烟：add_clips 先挂字幕再进 step，撤一步整条时间线空了，
# docs/bugfixes/2026-09-27-ai-undo-swallowed-by-subtitle-attach.md）。add_clips 挂字幕必须在放素材的那个 step 里：
ADD_STEP="$(awk '/try AIUndoGrouping\.step\(project\.effectiveUndoManager\) \{/,/^        \}$/' Sources/SrtFlow/AITimelineTools.swift)"
if [ "$(grep -c 'project.attachSubtitle(' <<<"${ADD_STEP}" || true)" -ne 1 ] \
   || [ "$(grep -c 'project.attachSubtitle(' Sources/SrtFlow/AITimelineTools.swift || true)" -ne 1 ]; then
  echo "✗ add_clips 挂字幕不在放素材的那个 AIUndoGrouping.step 里：在后台的 App 里之后 AI 的每一步都会并进同一组" >&2
  exit 1
fi
# 不是用户事件引起的异步落账（AI 起的生成字幕 / 翻译结束时、静帧转换失败删占位块）也各包一层：落账那一行的上一行是 step。
for pair in "Sources/SrtFlow/SubtitleGen/TranscriptionTask.swift|project.replaceSubtitleForGeneration(" \
            "Sources/SrtFlow/SubtitleGen/SubtitleTranslationService.swift|project.applyTranslations(" \
            "Sources/SrtFlow/AIUpscaleTool.swift|project.applyUpscale(" \
            "Sources/SrtFlow/VoiceChange/VoiceChangeJob.swift|project.perform { state in"; do
  file="${pair%%|*}"
  call="${pair#*|}"
  if [ "$(grep -cF "${call}" "${file}" || true)" -ne 1 ] \
     || ! grep -q 'AIUndoGrouping.step(project.effectiveUndoManager) {' <<<"$(grep -B1 -F "${call}" "${file}" | head -1)"; then
    echo "✗ ${file} 的异步落账（${call}）没包在 AIUndoGrouping.step 里：AI 起的任务一结束，之后的改动撤一步全退" >&2
    exit 1
  fi
done
if grep -nE '^ +perform\(rebuildsPreview: false\) \{ \$0\.remove\(clipID\) \}' Sources/SrtFlow/VideoEditProject.swift; then
  echo "✗ 静帧转换失败删占位块的 perform 没包在 AIUndoGrouping.step 里（异步落账）" >&2
  exit 1
fi
echo "   ✓ 10 个同步的改动工具 + edit_clip / edit_subtitles / cut_speech / cut_to_beat / add_voiceover / freeze_frame 的提交 + add_clips（连同挂字幕）都各是一步；生成字幕、翻译写回、"
echo "     删占位块这些异步落账也各是一步；没人手动关撤销组"

echo "==> 看得见：窗口只在开工程时摆一次"
# 每一步都 orderFrontRegardless 的话，用户在别的 App 里干活时 SrtFlow 一步一跳、盖住他的窗口（docs/plans/2026-09-27-mcp.md 第 32 条）；
# 2026-10-17 起几个工程同时剪，「每一轮开始摆一次」也会乱成一团 —— 只在开工程时摆一次（方案板 3）：开 / 建进主窗口、会话第一次在主窗口
# 那个（这一次打开）上做要摆剪辑页的事（真摆了才记）、set_view visible。路由不再看「这一轮是不是刚开始」。
PRESENTER="Sources/SrtFlow/AIEditorPresenter.swift"
if [ "$(grep -c 'startsNewRound' "${ROUTER}" || true)" -ne 0 ] \
   || [ "$(grep -c 'let visible = AISession.shared.viewMode(for: project) == .visible' "${ROUTER}" || true)" -ne 1 ] \
   || [ "$(grep -cF 'let firstShow = visible && !recordingScreen && AISession.shared.claimFirstShow(of: project, session: call.session)' "${ROUTER}" || true)" -ne 1 ] \
   || [ "$(grep -c 'prepareEditor(project: project, bringForward: firstShow)' "${ROUTER}" || true)" -ne 1 ]; then
  echo "✗ ${ROUTER} 摆主窗口不是只在「这个会话第一次在它上面做要摆剪辑页的事」时（又按一轮一轮摆，或者不看这个工程的看法）" >&2
  exit 1
fi
RAISE_BLOCK="$(awk '/if bringForward \{/,/^            \}/' "${PRESENTER}")"
# 第三处是「窗口被关了、开回来」那一下（placeReopenedWindow）：看得见时摆前面，后台 / 录屏时放最后面。
REOPEN_BLOCK="$(awk '/private static func placeReopenedWindow\(/,/^    \}/' "${PRESENTER}")"
# 只数代码行（注释里提到它不算）：正好两处，if bringForward 里一处、开回来那一下一处。
if [ "$(grep -v '^[[:space:]]*//' "${PRESENTER}" | grep -c 'orderFrontRegardless' || true)" -ne 2 ] \
   || [ "$(grep -c 'window.orderFrontRegardless()' <<<"${RAISE_BLOCK}" || true)" -ne 1 ] \
   || [ "$(grep -c 'window.orderFrontRegardless()' <<<"${REOPEN_BLOCK}" || true)" -ne 1 ]; then
  echo "✗ ${PRESENTER} 在 if bringForward 和开回来的那一下之外也把窗口摆到前面（一轮中途又会一步一跳）" >&2
  exit 1
fi
# 后台模式（方案第 7 条）：一次都不摆窗口、不跟着选中 / 挪播放头（seek 除外，它就是要给用户看那一刻）。
if [ "$(grep -c 'guard always || AISession.shared.viewMode(for: project) == .visible else { return }' "${PRESENTER}" || true)" -ne 1 ]; then
  echo "✗ ${PRESENTER} 的 reveal 在后台模式下照样选中、挪播放头" >&2
  exit 1
fi
echo "   ✓ 主窗口只在会话第一次在它上面做要摆剪辑页的事时摆；摆窗口只在 if bringForward 和开回来的那一下里；按工程的看法，后台不摆窗口、不跟着选中"

echo "==> 几个 AI 会话、几个工程：改动只落在会话自己的那个工程上"
# 2026-10-06 盲测：桌面版的会话把 App 切到了用户的工程，这边的会话接着改（docs/bugfixes/2026-10-14-ai-edits-land-in-another-sessions-project.md）；
# 2026-10-17 起一个会话一组工程（docs/plans/2026-10-17-multi-project-ai-editing.md）：路由排到这个调用之后、摆窗口 / 开一轮之前
# 定下落在哪个工程（AIProjectSessions.target），不能落就一样都不做；用到的工程回给小程序；碰工程的按工程排队；工具在 AICallContext 里跑。
CHECK_AT="$(grep -n 'switch sessions.target(' "${ROUTER}" | cut -d: -f1 || true)"
PRESENT_AT="$(grep -n 'try await AIEditorPresenter.prepareEditor(' "${ROUTER}" | cut -d: -f1 || true)"
ROUND_AT="$(grep -n 'if call.policy.startsRound { AISession.shared.round(for: project).beginIfNeeded(project: project) }' "${ROUTER}" | cut -d: -f1 || true)"
if [ -z "${CHECK_AT}" ] || [ -z "${PRESENT_AT}" ] || [ -z "${ROUND_AT}" ] \
   || [ "${CHECK_AT}" -gt "${PRESENT_AT}" ] || [ "${CHECK_AT}" -gt "${ROUND_AT}" ]; then
  echo "✗ ${ROUTER} 没在摆窗口、开一轮之前定「落在这个会话的哪个工程」（定在第 ${CHECK_AT:-?} 行、摆窗口第 ${PRESENT_AT:-?} 行）" >&2
  exit 1
fi
# A focus request (set_view focus=true) returns no stamp: it only shows a project (checks/MCP/focus-wiring.sh pins that part).
if [ "$(grep -cF 'let stamp = outcome.failed || showsOnly ? nil : outcome.stamp ?? target.map(sessions.stamp)' "${ROUTER}" || true)" -ne 1 ] \
   || [ "$(grep -c 'project: answer.project)' Sources/SrtFlow/AIBridgeServer.swift || true)" -ne 1 ]; then
  echo "✗ 路由没把这次用到 / 开关的工程回给小程序（AIBridgeServer）：小程序记不住会话的一组工程" >&2
  exit 1
fi
if [ "$(grep -cF 'return ["project:" + id]' "${ROUTER}" || true)" -lt 1 ] \
   || [ "$(grep -cF 'await lines.waitForLast(in: "switch:" + call.session, observe: awaitingSwitch)' "${ROUTER}" || true)" -ne 1 ] \
   || [ "$(grep -cF 'AICallContext.$current.withValue(context)' "${ROUTER}" || true)" -ne 1 ]; then
  echo "✗ ${ROUTER} 没按工程排队、不带 project 的没先等这个会话的开 / 建 / 关，或工具没在 AICallContext 里跑（几个子代理会串文件夹）" >&2
  exit 1
fi
# 上下文只放「是谁」，文件夹现查：抄一份进来的话，open_folder 当场报的 output_folder 是上一个文件夹
#（docs/bugfixes/2026-10-17-open-folder-reports-previous-output-folder.md）。
if grep -q 'var folder' Sources/SrtFlow/AICallContext.swift \
   || [ "$(grep -cF 'if let context = AICallContext.current { return folder(project: context.project, session: context.session) }' Sources/SrtFlow/AIWorkspace.swift || true)" -ne 1 ]; then
  echo "✗ AICallContext 又抄了一份文件夹，或 AIWorkspace.current 没按调用是谁现查：调用当中换了文件夹，同一个调用还用旧的" >&2
  exit 1
fi
if [ "$(grep -c 'sessionProject.stamp(MCPBridge.Request(' Sources/SrtFlowMCP/AppConnection.swift || true)" -ne 1 ] \
   || [ "$(grep -c 'sessionProject.note(tool: tool, response: response)' Sources/SrtFlowMCP/AppConnection.swift || true)" -ne 1 ]; then
  echo "✗ 小程序发请求没带会话的工程，或收到回答没记下来（Sources/SrtFlowMCP/AppConnection.swift）" >&2
  exit 1
fi
echo "   ✓ 路由第 ${CHECK_AT} 行定工程（摆窗口在第 ${PRESENT_AT} 行之后）；用到的工程回给小程序；按工程排队、在调用上下文里跑；小程序带着、记着"

echo "==> look: answers within about 25 s or becomes a job; a look lets its project's line go once it has read the project"
# 2026-11-17 (docs/bugfixes/2026-11-17-look-hangs-and-dropped-calls.md): a look held its project's line until its last frame, the helper's
# 120 s give-up then dropped the calls behind it and lost the look's own result. The behaviour is checked with real App objects in
# scripts/check-look-jobs.sh (the routing boundary after the argument check, no account); the protocol wiring is pinned here,
# and that the router asks nothing about the plan (2026-12-11: no licence gate) in checks/sky-studio-wiring/ai-for-everyone.sh.
python3 - <<'PYTHON'
from pathlib import Path
router = Path("Sources/SrtFlow/AIToolRouter.swift").read_text()

def body(text, start):
    begin = text.index(start)
    return text[begin:text.index("\n    }\n", begin)]

handle = body(router, "private func handleRequest(")
assert "SkyStudioAccount" not in handle and "aiRefusal" not in handle, "no licence gate before routing (every plan runs every tool, 2026-12-11)"
assert handle.index("MCPArgumentCheck.problem(tool: tool") < handle.index("return await routeValidated(request, tool: tool, begin: begin, arrival: arrival)"), "routing stays after the argument check (with the call's arrival, AICallArrival)"
route = body(router, "func routeValidated(")
look_at = route.index("if call.tool == .look {")
timed_at = route.find("return await AILookCall.run(in: lines,")
prepare_at = route.find("prepare: { waiting in")
keys_at = route.find("await self.queueKeys(call, awaitingSwitch: waiting)")
join_at = route.find("return self.lines.join(keys,")
assert 0 <= look_at < timed_at < prepare_at < keys_at < join_at, "look's timer must wrap asynchronous queue selection, then joining the selected lines"
assert "await queueKeys(" not in route[:timed_at], "no queue-selection await may precede the look timer"
assert "{ begin in await self.execute(call, begin) }" in route, "look still uses the real execute / target path"
assert "tails" not in router, "the router's lines are AICallLines (the old Task tails held every read until it was done)"
enqueue = body(router, "private func enqueue(")
for line in ["await lines.waitForTurn(place)", "defer { place.letGo() }", "AICallLines.$current.withValue(place)"]:
    assert line in enqueue, "enqueue must wait for its turn, run in its place's context and let go when done: " + line
# Each way of looking lets its line go once, after its last read of the project and before its first await; shots=true never does.
for path, start, last_read in [
    ("Sources/SrtFlow/AILookTool.swift", "private static func lookAtTimeline(", "times = times.map { min(max(0, $0), lastFrame) }"),
    ("Sources/SrtFlow/AILookTool.swift", "private static func lookAtFile(", "if let ask = try AIWorkspace.shared.confirmReading([url]"),
    ("Sources/SrtFlow/AILookFiles.swift", "static func look(", "if let ask = try AIWorkspace.shared.confirmReading(urls"),
    ("Sources/SrtFlow/AILookText.swift", "static func look(", "let label = target.label(project)"),
]:
    text = body(Path(path).read_text(), start)
    go, first_await, read = text.find("AICallLines.letGo()"), text.find("await "), text.find(last_read)
    assert text.count("AICallLines.letGo()") == 1 and 0 <= read < go < first_await, \
        f"{path} {start}: let the line go once, after the last read of the project and before the first await"
    assert "project.state" not in text[go:], f"{path} {start}: reads project.state after letting its line go"
assert "AICallLines.letGo()" not in Path("Sources/SrtFlow/AILookShots.swift").read_text(), "shots=true reads the project at its end: it keeps the line"
PYTHON
echo "   ✓ look starts its timed lifecycle before queue selection and joining; the lines are AICallLines; each look lets go after its last read of the project (shots keeps it)"

echo "==> 同一个文件夹出几个版本：文件名带版本，第二个工程不给版本就拒"
# 2026-10-17 用户定（docs/plans/2026-10-17-multi-project-ai-editing.md 板 5、L 节）：只靠撞名加编号（「南极 2」）用户分不清哪个是哪个。
OPEN_TOOLS="Sources/SrtFlow/AIProjectOpenTools.swift"
NEW_BODY="$(awk '/    static func newProject\(/,/^    \}/' "${OPEN_TOOLS}")"
GATE_AT="$(grep -n 'try refuseUnnamedVersion(version, in: folder)' <<<"${NEW_BODY}" | cut -d: -f1 || true)"
CREATE_AT="$(grep -n 'let url = ExportFileName.unoccupied(' <<<"${NEW_BODY}" | cut -d: -f1 || true)"
if [ -z "${GATE_AT}" ] || [ -z "${CREATE_AT}" ] || [ "${GATE_AT}" -gt "${CREATE_AT}" ] \
   || [ "$(grep -c 'AIVersionName.stem(' <<<"${NEW_BODY}" || true)" -ne 1 ] \
   || [ "$(grep -c 'AIVersionName.stem(' Sources/SrtFlow/AIExportDestination.swift || true)" -ne 1 ]; then
  echo "✗ new_project 没在建工程之前查「这个文件夹里已经有你的工程、却没给版本」，或 new_project / export_video 没经 AIVersionName 拼名字" >&2
  exit 1
fi
echo "   ✓ new_project 第 ${GATE_AT} 行查版本（建工程在第 ${CREATE_AT} 行）；new_project、export_video 都经 AIVersionName 拼「名字 - 版本」"

echo "==> 停止按工程：用户在一个工程上按停止，只拒绝落在它上面的调用、只取消跟着它停的任务"
# 2026-10-17 用户定（docs/plans/2026-10-17-multi-project-ai-editing.md 板 4、E 节）：剪 5 条时停一条，别的照剪。
STOP_AT="$(grep -n 'if let refusal = round.refusalAfterStop() {' "${ROUTER}" | cut -d: -f1 || true)"
if [ -z "${STOP_AT}" ] || [ "${STOP_AT}" -lt "${CHECK_AT}" ] || [ "${STOP_AT}" -gt "${PRESENT_AT}" ]; then
  echo "✗ ${ROUTER} 没在定了工程之后、摆窗口之前查这个工程停没停（停一个工程会挡住别的、或者停了还摆窗口）" >&2
  exit 1
fi
if grep -n 'func cancelAll' Sources/SrtFlow/AIJobs.swift || grep -rn 'AISession\.shared\.refusalAfterStop\|AISession\.shared\.phase' Sources/SrtFlow; then
  echo "✗ 又有了全 App 一份的停止（AIJobs.cancelAll / AISession 的 phase）：停一个工程会停掉所有工程" >&2
  exit 1
fi
if [ "$(grep -c 'stopsWith: project.shortID' "${ROUTER}" || true)" -ne 1 ]; then
  echo "✗ ${ROUTER} 起任务时没记「停哪个工程时跟着停」（不碰工程的任务停不掉）" >&2
  exit 1
fi
if [ "$(grep -cF 'if let owner = job.session, owner != (AICallContext.current?.session ?? AIProjectSessions.anonymous) {' Sources/SrtFlow/AIExportTools.swift || true)" -ne 1 ]; then
  echo "✗ cancel_job 能取消别的会话起的任务（几个会话共用一个 App 时会停掉别人的导出，方案 B.5）" >&2
  exit 1
fi
echo "   ✓ 第 ${STOP_AT} 行按工程查停止；没有全 App 一份的停止；任务记着跟哪个工程停；cancel_job 只取消自己会话的"

echo "==> App 卡住的时候：探一下不经主线程、放弃了的不做、主窗口开得回来"
# 2026-10-06 盲测：App 卡死时 AI 每个调用干等 120 秒、只拿到「read: Resource temporarily unavailable」；拉起来之后
# open_project 报「主窗口关着」（docs/bugfixes/2026-10-14-ai-calls-time-out-silently-when-app-hangs.md）。
BRIDGE="Sources/SrtFlow/AIBridgeServer.swift"
PROBE_BODY="$(awk '/private func probe\(_ request: MCPBridge.Request\)/,/^    \}/' "${BRIDGE}")"
PROBE_ON_MAIN="$(grep -cE 'waitForMainActor|MainActor' <<<"${PROBE_BODY}" || true)"
if [ "$(grep -cF 'case MCPBridge.probeTool: response = probe(request)' "${BRIDGE}" || true)" -ne 1 ] \
   || [ -z "${PROBE_BODY}" ] || [ "${PROBE_ON_MAIN}" -ne 0 ]; then
  echo "✗ ${BRIDGE} 的「探一下」没在收发线程上当场答（经了主线程，主线程卡死时就答不上来）" >&2
  exit 1
fi
# 小程序要 App 的工具清单（App 升级过、会话还是升级前开的）：同样在收发线程上当场答、不经主线程
#（docs/bugfixes/2026-10-14-stale-helper-tool-list.md）。
if [ "$(grep -cF 'case MCPBridge.catalogTool: response = MCPBridge.Response(id: request.id, result: MCPCatalogSync.catalogResult())' "${BRIDGE}" || true)" -ne 1 ]; then
  echo "✗ ${BRIDGE} 不在收发线程上答小程序要的工具清单（catalogTool）：App 升级后旧小程序换不上新清单" >&2
  exit 1
fi
if [ "$(grep -cF 'if MCPUnixSocket.peerClosed(fd) { calls.abandon(id) }' "${BRIDGE}" || true)" -ne 1 ] \
   || [ "$(grep -cF 'await AIToolRouter.shared.handle(request, begin: { calls.begin(id) })' "${BRIDGE}" || true)" -ne 1 ]; then
  echo "✗ ${BRIDGE} 没在小程序断开时放弃还没开始的调用，或没把「还做不做」交给路由：App 缓过来后会照做 AI 已经当作失败的调用" >&2
  exit 1
fi
BEGIN_AT="$(grep -n 'guard begin() else {' "${ROUTER}" | cut -d: -f1 || true)"
PROJECT_AT="$(grep -n 'switch sessions.target(' "${ROUTER}" | head -1 | cut -d: -f1 || true)"
if [ -z "${BEGIN_AT}" ] || [ -z "${PROJECT_AT}" ] || [ "${BEGIN_AT}" -gt "${PROJECT_AT}" ]; then
  echo "✗ ${ROUTER} 的 execute 没在一开始问「还做不做」（第 ${BEGIN_AT:-?} 行）" >&2
  exit 1
fi
if [ "$(grep -cF 'while mainWindow() == nil, openMainWindow == nil, Date() < deadline {' "${PRESENTER}" || true)" -ne 1 ] \
   || ! grep -q 'window.orderBack(nil)' <<<"${REOPEN_BLOCK}" \
   || [ "$(grep -cF 'let _ = AIEditorPresenter.noteMenuOpenWindow(openWindow)' Sources/SrtFlow/SrtFlowApp.swift || true)" -ne 1 ]; then
  echo "✗ 主窗口开不回来：没等刚启动的窗口、开回来的窗口后台时没放到最后面、或菜单里没把「打开主窗口」交出来" >&2
  exit 1
fi
# 报错里叫用户按的快捷键要和菜单里「Edit Video」那一项一致（以前写着 Command-3，那是烧录字幕）。
EDIT_KEY="$(grep -A1 'SectionButton(title: "Edit Video", section: .videoEdit)' Sources/SrtFlow/SrtFlowApp.swift | grep -oE 'keyboardShortcut\("[0-9]"' | grep -oE '[0-9]' || true)"
if [ -z "${EDIT_KEY}" ] || [ "$(grep -cF "static let editVideoShortcut = \"Command-${EDIT_KEY}\"" "${PRESENTER}" || true)" -ne 1 ]; then
  echo "✗ ${PRESENTER} 的 editVideoShortcut 和菜单里 Edit Video 的快捷键（Command-${EDIT_KEY:-?}）对不上" >&2
  exit 1
fi
echo "   ✓ 探一下当场答、断开即放弃、路由先问还做不做；刚启动等窗口、开回来按看法放、菜单交出打开动作；快捷键 Command-${EDIT_KEY} 对得上"

echo "==> 路由：说明上没有的参数名，整个调用不做"
# 以前不认识的名字直接丢掉：Codex 给 set_text 传 end，时长悄悄用了默认的 3 秒（docs/bugfixes/2026-10-27-unknown-tool-arguments-silently-ignored.md）。
# 核对要在建 Call、排队之前（不排队、不摆窗口、不开一轮）；纯值的规矩在 checks/MCP/ArgumentCheckChecks.swift。
CHECK_AT="$(grep -n 'if let problem = MCPArgumentCheck.problem(tool: tool, arguments: request.arguments) {' "${ROUTER}" | cut -d: -f1 || true)"
CALL_AT="$(grep -n 'let call = Call(' "${ROUTER}" | head -1 | cut -d: -f1 || true)"
if [ -z "${CHECK_AT}" ] || [ -z "${CALL_AT}" ] || [ "${CHECK_AT}" -gt "${CALL_AT}" ]; then
  echo "✗ ${ROUTER} 的 handle 没在建 Call 之前核对参数名（MCPArgumentCheck.problem）：说明上没有的参数又会被悄悄丢掉" >&2
  exit 1
fi
echo "   ✓ 参数名在排队之前核对"

# 最终 JSON 统一压掉终态的旧阶段，不能只在某一种云任务里修。
if ! grep -qF 'return AIJobResult.json(object, status: job.status.rawValue)' Sources/SrtFlow/AIJobs.swift; then
  echo "✗ get_job 没经共用终态清理，完成快照 / 后续刷新会重新带回旧 phase" >&2
  exit 1
fi

echo "==> 路由：说明书 skycut_guide 由 App 照 recipes 的路子答"
# 不排队、不摆窗口、不算这一轮，和 recipes 同一行 Policy（docs/architecture/mcp-guide.md；方案 docs/plans/2026-11-09-mcp-guide.md 2.3）。
# 没开通也照答在 checks/SkyStudio/GateChecks.swift；内容和大小在 checks/MCP/GuideChecks.swift。
python3 - <<'PYTHON'
import re
from pathlib import Path
router = Path("Sources/SrtFlow/AIToolRouter.swift").read_text()
assert router.count("case .skycutGuide: return try AIGuideTools.guide(args)") == 1, "skycut_guide must be answered by AIGuideTools"
row = re.search(r"case ([^\n:]*\.skycutGuide\b[^\n:]*):\n\s*\(serialized, presentsEditor, startsRound\) = \(([^)]*)\)", router)
assert row, "skycut_guide has no Policy row in the router"
assert ".recipes" in row.group(1), "skycut_guide must share recipes' Policy row, found: case " + row.group(1)
assert row.group(2).replace(" ", "") == "false,false,false", "skycut_guide must not queue, present the editor or start a round"
PYTHON
echo "   ✓ skycut_guide 交给 AIGuideTools，和 recipes 同一行 Policy（不排队、不摆窗口、不算这一轮）"

echo "==> 路由：给 AI 的报错指到那个工具的说明书，只在 catch AIToolError 那一处加"
# 方案 3.3：约 430 处抛 AIToolError 的地方一个都不改，路由统一加「Guide: skycut_guide topic=<工具名>」；参数名写错的那句在 MCPArgumentCheck 里加
# （ArgumentCheckChecks 查）。别的地方自己调 result(guide:) 就会出现两份不一样的指路。
python3 - <<'PYTHON'
import re
from pathlib import Path
router = Path("Sources/SrtFlow/AIToolRouter.swift").read_text()
assert router.count("return Outcome(json: error.result(guide: call.tool), failed: true)") == 1, \
    "the router's catch AIToolError must answer with error.result(guide: call.tool)"
callers = [str(p) for p in Path("Sources").rglob("*.swift") if "result(guide:" in p.read_text() and p.name not in ("AIToolRouter.swift", "AIToolIO.swift")]
assert not callers, "only the router adds the guide pointer, found: " + ", ".join(callers)
PYTHON
echo "   ✓ 报错的说明书指路只在路由的 catch 那一处加"

echo "==> Connect AI: only Doubao's own connector verifies the Doubao Work tile"
# A successful get_status verifies the tile only through the helper's attestation (request.host, read from its own
# parent process by MCPLocalClient), never through the client's own name: on 2026-12-04 a script Doubao's agent ran the
# helper with made SkyCut show Verified (docs/bugfixes/2026-12-05-doubao-verified-without-its-connector.md). The rule
# itself is checked in checks/MCP/ClientSetupChecks.swift; this pins who calls it and where host comes from.
python3 - <<'PYTHON'
from pathlib import Path
sources = {str(p): p.read_text() for p in Path("Sources").rglob("*.swift")}
router = sources["Sources/SrtFlow/AIToolRouter.swift"]
decision = "AIConnectClient.verifiedClient(tool: call.tool, failed: outcome.failed, host: call.request.host)"
assert router.count(decision) == 1, "the router must decide verification only with " + decision
callers = sorted(path for path, text in sources.items() if ".verifiedRead(" in text)
assert callers == ["Sources/SrtFlow/AIToolRouter.swift"] and router.count(".verifiedRead(") == 1, \
    "only the router marks a manual client verified, found: " + ", ".join(callers)
named = sorted(path for path, text in sources.items() if "manualClient(named:" in text)
assert not named, "a client's own name must never verify a manual connector, found: " + ", ".join(named)
helper = sources["Sources/SrtFlowMCP/AppConnection.swift"]
assert helper.count("let host = MCPLocalClient.doubaoHost") == 1 and helper.count("host: host") == 1, \
    "the helper's host must come only from MCPLocalClient.doubaoHost"
setters = sorted(path for path, text in sources.items() if path.startswith("Sources/SrtFlowMCP/") and "host:" in text)
assert setters == ["Sources/SrtFlowMCP/AppConnection.swift"], "only AppConnection sets the request's host, found: " + ", ".join(setters)
PYTHON
echo "   ✓ the router verifies Doubao Work only through request.host; the helper's host comes only from its parent process"
