import Foundation

// PlayerClock 悬停预览（peek）状态机的自检。编译方式见 scripts/check-player-clock.sh。
//
// 背景（docs/bugfixes/2026-08-08-hover-ghost-playhead.md）：悬停扫块以前直接
// seek，用户点定的播放头会被悄悄拖走。peek 的合同是：画面可以去别处看一眼，
// 但 `time`（播放头）必须原地不动；任何真正的定位/播放/换片都终结 peek。

var failures = 0
var checks = 0

func check(_ condition: Bool, _ message: String, line: Int = #line) {
    checks += 1
    if !condition {
        failures += 1
        print("FAIL [line \(line)] \(message)")
    }
}

let clock = PlayerClock()
var labels = [TransportReadout]()
let readout = TransportReadout.updates(of: clock).sink { labels.append($0) }

// 1. 基线：seek 移动播放头，displayTime 跟随
clock.seek(to: 8)
check(clock.time == 8, "seek 后播放头在 8")
check(clock.peekTime == nil, "seek 后不该有 peek")
check(clock.displayTime == 8, "displayTime 无 peek 时等于播放头")
check(labels.map(\.text) == ["0:00.0", "0:08.0"] && labels.last?.isPeek == false, "Readout starts at the playhead")
clock.peek(at: 8.01)
clock.peek(at: 8.04)
check(labels.count == 3 && labels.last?.text == "0:08.0" && labels.last?.isPeek == true,
      "Mark the same tenth on hover, once")
clock.peek(at: 155.36)
check(labels.last?.text == "2:35.4" && labels.last?.isPeek == true, "Marker time in minutes and tenths")

// 2. peek：画面时间变，播放头不动
clock.peek(at: 15)
check(clock.time == 8, "peek 期间播放头必须原地不动")
check(clock.peekTime == 15, "peekTime 记录悬停位置")
check(clock.displayTime == 15, "displayTime 跟随 peek")

// 3. endPeek：回播放头
clock.endPeek()
check(clock.peekTime == nil, "endPeek 清掉影子指针")
check(clock.displayTime == 8, "endPeek 后画面回播放头")
check(labels.last?.text == "0:08.0" && labels.last?.isPeek == false, "Leaving restores the playhead")

// 4. 没在 peek 时 endPeek 是无害 no-op
clock.endPeek()
check(clock.time == 8, "空 endPeek 不动播放头")

// 5. peek 中真正 seek（点标尺/点字幕）：peek 终结、播放头移动
clock.peek(at: 12)
clock.seek(to: 3)
check(clock.peekTime == nil, "seek 终结 peek")
check(clock.time == 3, "seek 把播放头移过去")
check(clock.displayTime == 3, "displayTime 回到播放头")
check(labels.last?.text == "0:03.0" && labels.last?.isPeek == false, "Click shows the new playhead")

// 6. peek 中开始播放：必须从播放头起播，peek 终结
clock.peek(at: 17)
clock.togglePlayback()
check(clock.peekTime == nil, "播放终结 peek（从播放头起播，不是从悬停处）")
check(clock.time == 3, "播放起点是播放头")
clock.pause()

// 7. peek 中换条目（预览重建）：peek 清干净
clock.peek(at: 9)
clock.detach()
check(clock.peekTime == nil, "detach 清掉 peek")
check(clock.time == 0, "detach 归零")

// 8. 负数入参收口
clock.peek(at: -5)
check(clock.peekTime == 0, "peek 负数收口到 0")
clock.endPeek()

// 9. 播放头的慢读法（检查器、素材库那一栏读它，不被播放一跳一跳叫醒）
checkPacedPlayhead(clip: URL(fileURLWithPath: CommandLine.arguments[1]))

// 10. 回到开头（Return / Home）：只有它请时间线滚回最左
checkGoToStart()

// 11. 卸片之后晚到的时间回调不许把播放头写回旧位置（新建 / 打开工程）
checkDetachDropsLateTicks(clip: URL(fileURLWithPath: CommandLine.arguments[1]))

checkPlayDuringPreviewInstallation(clip: URL(fileURLWithPath: CommandLine.arguments[1]))

// Play starts the sound only with a picture that moves at once: after a pause and on a new item.
checkSyncedStarts(clip: URL(fileURLWithPath: CommandLine.arguments[3]))
// A hover on its own player leaves the editing picture placed and primed: Play during or after it starts at once.
checkHoverKeepsTheEditingPicture(clip: URL(fileURLWithPath: CommandLine.arguments[3]))
// After the idle stop, after a click while playing and when they drift: picture and sound start and stay together.
checkOutputStartWaits(clip: URL(fileURLWithPath: CommandLine.arguments[3]))
checkStalledStartPinsTheSound()
checkSeekWhilePlayingLandsTogether(clip: URL(fileURLWithPath: CommandLine.arguments[3]))
checkDriftCorrectionKeepsThePictureMoving(clip: URL(fileURLWithPath: CommandLine.arguments[3]))
// A stop before the end (the receipt's spots): reached from the tick, the next start positioned, dropped by Pause, a seek, an edit.
checkStopBeforeTheEnd(clip: URL(fileURLWithPath: CommandLine.arguments[3]))
// The preview's own placements keep it: a rebuild during a spot's positioned or cold start; a click still drops it.
checkStopKeptThroughRebuild(clip: URL(fileURLWithPath: CommandLine.arguments[3]))
// The benchmark's sound position at a picture: a sliver between two audio blocks is not missing sound.
checkAudioTimeline()

// 声音主时钟被系统停掉、恢复失败、换引擎和卸片之后的生命周期。
checkAudioSourceRecovery(clip: URL(fileURLWithPath: CommandLine.arguments[1]))

// 播到头由声音主时钟自己收尾（不然播放头一直往后走、引擎永远不算停着）；在尽头 play() 不开播，用户按播放从 0 重播（UI-2）。
checkAudioSourceStopsAtEnd(clip: URL(fileURLWithPath: CommandLine.arguments[1]))
// 片尾的两种交错：自然播完不 seek 再按播放、旧的「播到头」通知晚到时已经回退重播（2 秒的短素材）；按播放从 0 重播又停在总长上。
checkAudioSourceEndInterleavings(short: URL(fileURLWithPath: CommandLine.arguments[2]))

// 12. 播放头的外推（电平条读它，不问播放器）：停着就是最近一跳；播放中补上过去的时间、最多补一跳；时钟倒退按没过时间算。
check(PlaybackTimeEstimate.estimate(tick: 8, tickHost: 100, now: 100.02, isPlaying: false, maxLead: 0.05) == 8,
      "停着：就是最近一跳")
check(abs(PlaybackTimeEstimate.estimate(tick: 8, tickHost: 100, now: 100.02, isPlaying: true, maxLead: 0.05) - 8.02) < 1e-9,
      "播放中：补上过去的 20 ms")
check(abs(PlaybackTimeEstimate.estimate(tick: 8, tickHost: 100, now: 100.9, isPlaying: true, maxLead: 0.05) - 8.05) < 1e-9,
      "回调晚到：最多补一跳（50 ms），不许一直往前跑")
check(PlaybackTimeEstimate.estimate(tick: 8, tickHost: 100, now: 99.5, isPlaying: true, maxLead: 0.05) == 8,
      "时钟倒退：按没过时间算")
check(PlaybackTimeEstimate.estimate(tick: 8, tickHost: 0, now: 100, isPlaying: true, maxLead: 0.05) == 8,
      "还没收到过回调（tickHost 0）：不外推")

print("\(checks) checks, \(failures) failures")
if failures == 0 { print("All checks passed") }
exit(failures == 0 ? 0 : 1)
