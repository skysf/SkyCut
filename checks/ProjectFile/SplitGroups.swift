import Foundation

// 从 main.swift 拆出去的各组，一律从这里调（main.swift 是登记过的老超标文件，只许降不许涨：
// 以前每加一组就在它身上多一段 do / catch）。每组一个文件，编译方式见
// scripts/check-project-file.sh。一组抛错不拦着后面的组，照样记一条失败。

func runSplitOutGroups(root: URL) {
    let groups: [(name: String, run: (URL) throws -> Void)] = [
        ("轨道行高", checkRowHeights),                // 27：RowHeights.swift
        ("音量曲线与推子", checkVolumeCurveAndMixer),   // 28：VolumeCurve.swift
        ("声音场景", checkSoundScenes),                // 29：SoundScene.swift
        ("素材书签缓存", checkMediaBookmarkCache),      // 30：BookmarkCache.swift
        ("数字等待", checkNumberDelay),               // 31：NumberDelay.swift
        ("文字行", checkTextRows),                    // 32：TextRows.swift
        ("全选与滤镜多选", checkSelectAll),           // 33：SelectAll.swift
        ("单个隐藏（剪辑 / 文字 / 形状 / 滤镜）", checkHiddenItems),  // 24：HiddenItems.swift
        ("两条字幕轨", checkSubtitleTracks),           // 34：SubtitleTracks.swift
        ("字幕生成：只用选中的片段", checkSubtitleSources),  // 35：SubtitleSources.swift
        ("实心的形状", checkFilledShapes),             // 36：FilledShapes.swift
        ("工程自己的字幕样式与逐词高亮", checkSubtitleLook),  // 37：SubtitleLook.swift
        ("盖一块（模糊 / 马赛克）", checkCoverShapes),   // 38：CoverShapes.swift
        ("关键帧的缓动", checkKeyframeEasing),          // 39：KeyframeEasing.swift
        ("标记：所有块 + 标尺", checkMarkersEverywhere),  // 40：Markers.swift
        ("片段换成 upscale 文件 / 换回原片", checkUpscaleSwap),  // 41：Upscale.swift
        ("圆和圆弧", checkCircleArcShapes),             // 43：CircleArcShapes.swift
        ("磁吸跟着工程走", checkMainMagnet),             // 42：MainMagnet.swift
        ("形状的入场 / 出场动画", checkShapeAnimations),  // 44：ShapeAnimations.swift
        ("出场是入场倒着放", checkExitCurves),          // 45：ExitCurves.swift
        ("字幕几行跟着工程走", checkSubtitleMaxLines),   // 46：SubtitleMaxLines.swift
        ("工程文件的后缀：新存 .skycut、老的 .srtflowproj 照认", checkProjectFileExtension),  // 47：ProjectFileExtension.swift
        ("精确源画面矩形", checkSourceRegions),          // 48：Regions.swift
        ("Old freeze tails leave their clip's link group", checkOldFreezeTails),  // 49: OldFreezeTails.swift
        ("Web-motion source and disposable project caches", checkWebMotionProjectFiles),  // 50: WebMotion.swift
        ("Voice band: a clip's own 300 Hz-3 kHz lowered", checkVoiceBand),  // 51: VoiceBand.swift
        ("Sound role: what a clip's sound is, saved", checkSoundRole),  // 52: SoundRole.swift
        ("Web motion: the movie format somebody asked for", checkMotionFormat),  // MotionFormat.swift
        ("Web motion: the mark of a movie cleaned up on purpose", checkMotionMarks),  // MotionMarks.swift
        ("Web motion: a Save As where something has a movie's name or its receipt's", checkMotionSaveAs),  // MotionSaveAs.swift
        ("The editing style a film was cut with", checkEditingStyle),  // 53: EditingStyle.swift
        ("What an empty project is: nothing the person made", checkEmptyProject),  // 54: EmptyProject.swift
        ("Hands-off ranges: what the person changed by hand (v42)", checkHandsOff),  // 55: HandsOff.swift
        ("Code shots: a recipe of parts and render facts (v43)", checkMotionParts),  // 56: MotionParts.swift
        ("Code shots: ties to a moment (v43)", checkMomentTies),  // 57: MotionParts.swift
    ]
    for group in groups {
        do {
            try group.run(root)
        } catch {
            check(false, "\(group.name)那一组抛错：\(error)")
        }
    }
}
