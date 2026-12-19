import Foundation

// 从 main.swift 拆出去的各组，一律从这里调（main.swift 是登记过的老超标文件，只许降不许涨：
// 以前每加一组就在它身上多两行）。每组一个文件，编译方式见 scripts/check-timeline-snap.sh。

func runSplitOutGroups() {
    checkSnapBasics()       // 1：起点吸附（SnapBasics.swift）
    checkTrim()             // 1b：裁切，一段的范围、一组一起裁（Trim.swift）
    checkAlignmentGuides()  // 1c：对齐点、整组外沿、磁吸也亮线（Guides.swift）
    checkTrimSnap()         // 1d：裁切的吸附与对齐线（TrimSnap.swift）
    checkSeek()             // 1e：点一下播放头落到哪（Seek.swift）
    checkLinkage()          // 1f：联动 —— 压在主轨块上的东西跟着它的画面走（Linkage.swift）
    checkLinkageCaptions()  // 1g：生成的字幕句跟着它的那段声音走（LinkageCaptions.swift）
    checkLinkageCues()      // 1h：字幕句两头各自跟着画面换算、说的话剩不到一半才删（LinkageCues.swift）
    checkLinkageSwap()      // 1i：同 id 换了素材（upscale 换源、edit_clip 换文件）联动不动任何东西（LinkageSwap.swift）
    checkLinkagePartner()   // 1j：一段画面自己分出去的声音跟着它的画面走（LinkagePartner.swift）
    checkLinkageVoiceCues() // 1k: subtitles made from a sound off V1 follow that sound, never the picture (LinkageVoiceCues.swift)
    checkLinkageMergedTranslations() // 1l: a merged translation goes by all its originals' speech (LinkageMergedTranslation.swift)
    checkLinkageLineage()   // 1m: pieces an edit cut keep what sat on them, by explicit lineage (LinkageLineage.swift)
    checkLinkageMoments()   // 1n: what is tied to a code shot's moment follows it (rule 14, LinkageMoments.swift)
    checkMagnet()           // 1g：磁吸跟着工程走、只在改到 V1 的排布时排紧（Magnet.swift）
}
