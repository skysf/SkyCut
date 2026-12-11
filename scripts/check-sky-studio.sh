#!/usr/bin/env bash
# Sky Studio 账号与照授权拦（收费方案第 5 刀）的自检：
#   1. 粘进来的 Key 怎么整理（`sk-` 开头、URL 安全的字符；去掉 Bearer、引号、首尾空白），钥匙串那一条叫什么；
#   2. 发给 Sky Studio 的机器号：SHA-256(硬件 UUID + 盐) 钉死一组值（盐改了就红），这台 Mac 读得到、发出去的不是原样的 UUID；
#   3. /me 的回答：合同里的样例逐字段读、日期带毫秒也认、认不出的字段不管、少了必须的就不算回答、网址只认 https（和本机）、存下来读回来一样；
#   4. SkyStudioAPI：假 URLSession 协议上看发出去的地址 / 方法 / 四个头，401 / 426 / 429 原样留着 code 和附加字段，
#      502 的网页 / 2xx 读不成 / 断网各是哪一种，环境变量只能把地址指到本机；
#   5. 此刻的授权（SkyCutLicense）：没有 Key / 没问到过 / 过了 valid_until 都按免费版，服务器的钟换成本机的，钟往回拨不作数，
#      开关只听服务器的；什么时候再问（SkyStudioRefresh）：前台非正式版 1 分钟 / 正式版 30 分钟、后台 6 小时、失败退避 5 分钟；
#      自助购买合同 v1 的可选字段（含 pro_source）/ 旧回答 / 合同 fixture / 缓存往返，购买地址进入设置、导出和 AI 共用的此刻授权；
#   6. What the licence decides (SkyCutGates): the watermark rule on since 2026-10-28, its testing switch unable to turn it off; the
#      watermark follows the server; no AI tool is refused for the plan (2026-12-11: GateChecks finds no gate wording anywhere in the
#      AI's plan status; the router itself is checked in scripts/check-export-profile.sh); get_status' skycut_plan under every
#      licence, the export's watermark note, Sky Studio's styles and craft cards needing SkyCut Pro；
#   7. 第 6 刀的任务（生成、upscale、克隆走 Sky Studio）：/models 怎么读、/quote 和 /jobs 发什么、状态和成品怎么读、取消的两种结果、
#      /uploads 之后 PUT（只带服务器给的头、不带 Key）、下载成品；SkyStudioJobRun 满了等着再交（同一个 idempotency_key）、照 poll_after_seconds
#      问、断网几次不算失败、停的时候排着队的退钱 / 开始了的取消不了、没做成 / 回的不像话 / 等太久各是哪一种；
#   8. 积分的每日上限和按天的账（SkyStudioSpendStore）：默认 1,000、额度内照做 / 超了不做（2026-11-01 起是硬上限）、记账退回按那一天、
#      上限夹住取整、存下来读回来一样。
#   9. generate_media 送 Sky Studio 的那一份（SkyStudioGeneration，第 6 刀 6b）：种类的词表和类型对账、每种的默认值（画幅跟画布 / 首帧、
#      目录没给取值时视频 5 秒 768p、音效 5 秒 wav、音乐纯音乐不给时长）、用不上的参数说一句不送、请求体、问句和状态行上的记号、
#      离谁最近的画幅、成品的扩展名；
#      图生视频的首帧（真写几张图：宽高比、EXIF 转了 90 度的对调、PNG 原样传、TIFF 转成 JPEG 传完删掉、不是图的说清楚）。
#  10. 声音的接口合同（SkyCut 声音方案第十节 PR 1，还没接任何入口）：/models 的预设声音 / 角色 / 授权文案对着目录快照
#      （checks/SkyStudio/Fixtures/models-voice-*.json）读；/voices 和长期授权的请求；读稿整段报价（params.batches）读回 voice_plan /
#      每批的价 / 一次性费用、每批 /jobs 带同一个 params.plan、拉丁字母的非英文稿才带 params.language；建 MiniMax 版 / 设计 / 变声的
#      请求和结果；429 的 pool、/me 的 max_running_audio_jobs、两个新上传用途。
#      声音 PR 3：add_voiceover 的 voice 在 Sky Studio 上是谁（SkyStudioVoicePick：认声音的顺序、默认 gemini:Charon、角色只认 voice_roles、
#      英式男声读非英文、本机退档按性别）；报价之前怎么分批、报价之后每批照报价交（SkyStudioVoicePlan）；恢复记录 version 2。
#      声音 PR 5：报价之前怎么读（SkyStudioVoiceReading：合不合批、整段换 eleven-v4、按字数估）、一句超长先在句末分、
#      原文切成词 / 对到原文上 / 按字数估（SpeechWordTokens / SpeechWordAlignment / SpeechWordEstimate）、Eleven 的字符时间切句。
#      声音 PR 4：按池领槽（SkyStudioJobSlots：声音池 8 / 共用池 3、读不到声音池都进共用池、先来先得、等的时候被停就离队、
#      对着假 Sky Studio 数同时开着的单、429 看 pool 拿着槽等、同一个 key 再交）；一段旁白几批各在哪一步（SkyStudioVoiceBatchBoard）。
#      2026-11-10 审查（VoiceSplitChecks）：切句对字不计较繁简、转写语言按字形、没有词可对时按字数估句界、每批按自己的文字定上限。
#      2026-12-10 (VoiceSeamChecks): a batch is cut in the pause between two lines, found in the audio, also where the recognizer
#      folds that pause into a word; a line keeps its words by text; a seam without a pause is cut at its quietest spot and flagged.
#      声音 PR 8：声音库界面里的纯值（VoiceLibraryUIChecks：选择器列什么、「新建」为什么还灰着、服务器的错误是哪一种）。
#  11. Sky Studio's editing styles (2026-11-19, SS5 plan 5.1, 5.4; StyleContentChecks / StyleLibraryChecks): the manifest and a
#      style read with their checksums, the two routes on the fake server (paths, headers, If-None-Match / 304, errors kept),
#      the copies on this Mac, features.recipes and what the AI is told without it; the library asks the list again only when
#      10 minutes old, offline uses this Mac's copy, serves copies only while the licence includes recipes, keeps nothing
#      fetched while the licence ended, deletes texts on a /me without recipes and everything when the key goes.
#  12. Sky Studio's craft cards (2026-11-20, SS5 plan 5.6; CardContentChecks / CardLibraryChecks): the cards part of the manifest and
#      each page (entry, catalogue, card) read with their checksums, the card routes on the fake server (?group=, ?version=, 304),
#      the copies by kind / id / version, the refusal text; readCard on every path (not entitled, nothing published, unknown page,
#      offline, 403 / 404 / 503, a text not the listed one, the licence ending mid-fetch, licence changes) and the craft_cards answer.
#  13. Uploads to Sky Studio's storage (2026-11-23; UploadRetryChecks / UploadAnswerChecks against a local 127.0.0.1 server, no
#      proxy): a PUT whose connection drops after the body is tried again at the same signed address (works on try 2 or 3), three
#      tries in all, then `upload_network` in plain words; an answer stands even when its body stalls (a 403 is refused after one
#      PUT); a TLS failure, a cancel and a refused renewal end it; an address about to run out or of unknown validity is renewed.
#      The debug-only hook SRTFLOW_TEST_UPLOAD_DROPS (CloudUploadFault): scripts/debug-hook-probe.sh passes this build without DEBUG
#      and refuses the debug build (the control); the hook's own checks (checks/UploadFault/main.swift) run in a second binary built
#      with -D DEBUG.
#      Downloads of paid results (2026-11-24; DownloadRetryChecks and DownloadEdgeChecks, the same server): every GET asks for
#      identity bytes; a GET cut mid-body is resumed (Range; never an encoded answer) or started again, three GETs in all, then
#      `download_network`; only the whole result is kept (a short or encoded 206, an empty 200: `download_incomplete`), and only one
#      checked against its length replaces a file already there (an encoded 200 does not); a 403 / 404 / 410, or an answer whose status
#      was held back, asks once for a fresh address, never the same GET again; another answer and a TLS failure end it; a stop says
#      the GETs it sent. HeldDownloadChecks: a request's key is part of what it is bound to, and only its own job is downloaded again.
#      The debug-only hook SRTFLOW_TEST_DOWNLOAD_DROPS (CloudDownloadFault) is refused by the same probe; its checks
#      (checks/UploadFault/DownloadFaultChecks.swift) run in the -D DEBUG binary.
#  14. SkyCut's own daily credit limit stopping a request (2026-11-24, MSG1; DailyLimitChecks): the AI's result names the limit,
#      gives the numbers, the reset and three options (the exact set_settings call with a friendly suggested value, which still
#      asks the user; the settings path read from every real string table; waiting); the panels' line in every language.
#      Its twin, Sky Studio's balance refusal (BalanceRefusalChecks): the account, not SkyCut's limit; the numbers; where to add credits.
#      Tokens and settlements (Codex CXM3): a raise's token void after any change of the limit, checked before anything is written
#      (LimitTokenChecks); a settlement on the booking's day key, in one ledger write, a keyless one only on a proven day (SettleChecks).
#
# 不碰真的网络、不碰真的钥匙串（钥匙串的读写只有一份 KeychainSecret，真钥匙串在 scripts/check-keychain.sh，本机手动）。
# 合同在 Sky Studio 仓库的 docs/agents/skycut-api.md；规矩见 docs/architecture/sky-studio-account.md。
#
# 用法：
#   scripts/check-sky-studio.sh
#
# 编法同 check-mcp.sh：被测代码在 SrtFlow app target 里，SwiftPM 不允许两个 target 共用源文件，所以挑纯值文件单独编成自检二进制。
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/swiftpm.sh

# Rosetta 终端下必须显式指定 arm64（见 docs/build/）。
ARCH_FLAG="--arch arm64"
TRIPLE="arm64-apple-macosx15.0"

echo "==> swift build ${ARCH_FLAG} --target SrtFlowMCPKit"
# SwiftPM 的编译诊断走 stdout：静默成功可以，失败必须倾倒完整输出
#（>/dev/null 会把编译错误吞成无字天书，见 docs/bugfixes/ 2026-08-08 CI 首跑案例）。
BUILD_OUT="$(swiftpm build ${ARCH_FLAG} --target SrtFlowMCPKit 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD_OUT="$(swiftpm build ${ARCH_FLAG} --target SrtFlowCore 2>&1)" || { printf '%s\n' "${BUILD_OUT}"; exit 1; }
BUILD_DIR="$(swiftpm build ${ARCH_FLAG} --show-bin-path)"

OUT="$(mktemp -d)/skystudiocheck"
trap 'rm -rf "$(dirname "$OUT")"' EXIT

echo "==> 编译自检二进制"
# 清单是手抄的（scripts/check-project-file.sh 开头讲了为什么），由 checks/check-script-source-lists.sh 守着。
xcrun swiftc \
  -target "$TRIPLE" \
  -wmo \
  -I "$BUILD_DIR/Modules" \
  -o "$OUT" \
  Sources/SrtFlow/KeychainSecretExecutor.swift \
  Sources/SrtFlow/KeychainNative.swift \
  Sources/SrtFlow/KeychainDialogs.swift \
  Sources/SrtFlow/KeychainSecret.swift \
  Sources/SrtFlow/KeychainSecretCache.swift \
  Sources/SrtFlow/MediaReadQueue.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioKey.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioKeyWrites.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioKeychainNoticePolicy.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioJobAccess.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioMachine.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioMe.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioAPI.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioConnectFlow.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioConnectAnswers.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioConnectAPI.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioConnectInstall.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioConnectCandidate.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioConnectServices.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioConnectBrowser.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioConnectIntents.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioConnectMatrix.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioConnectResolver.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioConnectDisconnect.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioConnect.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioUploadRetry.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioUploadFailure.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioDownloadRetry.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioDownloadFailure.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioContent.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCards.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCardWords.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioContentAPI.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioContentCache.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioStyleLibrary.swift \
  Sources/SrtFlow/AICraftCardsAnswer.swift \
  Sources/SrtFlow/AIRecipeSkyStudioPart.swift \
  Sources/SrtFlow/AIRecipe.swift \
  Sources/SrtFlow/SkyStudio/SkyCutLicense.swift \
  Sources/SrtFlow/SkyStudio/SkyCutProNotice.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioProblem.swift \
  Sources/SrtFlow/SkyStudio/SkyCutGates.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioJob.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacter.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterSummary.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterCapabilities.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterNativeRequest.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioReceiptFile.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterPlan.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterWorkflow.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterReceipt.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterJobReport.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioReferenceImage.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterAssets.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterAccess.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterGeneration.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterAPI.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioFilm.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioFilmReader.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioFilmInputs.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioOfficialQuote.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioOfficialPrepared.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioOfficialReceipt.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioOfficialReceiptStore.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioBilling.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioJobFailure.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioModels.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioModelPolicy.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioReferencePolicy.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioReferenceFit.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioReferenceFitFailure.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioReferenceImageFit.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioReferenceTotal.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioReferenceSetImage.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioJobRun.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioJobSlots.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioGeneration.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioGenerationDuration.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioMusicLength.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVideoSound.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioGenerationRefusal.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioGenerationName.swift \
  Sources/SrtFlow/AIVoiceoverPlacement.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioGenerationControls.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioImageOperation.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioImageResult.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioGenerationRequests.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioHeldDownloads.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioGenerationFrame.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioSpend.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioApproval.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioJobGate.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioRepeatGuard.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioRepeatWords.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioRequestDigest.swift \
  Sources/SrtFlow/SkyStudio/SkyCutDailyLimit.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioBalanceRefusal.swift \
  Sources/SrtFlow/SettingsCategory.swift \
  Sources/SrtFlow/AppLanguage.swift \
  Sources/SrtFlow/AppTheme.swift \
  Sources/SrtFlow/AppThemePalette.swift \
  Sources/SrtFlow/AppThemeAppearance.swift \
  Sources/SrtFlow/PerfCounters.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioHeldCredits.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceBatch.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoicePlan.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceReading.swift \
  Sources/SrtFlow/AIVoiceoverTiming.swift \
  Sources/SrtFlow/SpeechWordTokens.swift \
  Sources/SrtFlow/SpeechWordAlignment.swift \
  Sources/SrtFlow/SpeechWordEstimate.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceBudget.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceSplit.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceSeam.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceSplitEstimate.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceCheckpoint.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceStopSummary.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceCatalog.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceLibrary.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceQuote.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceResults.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceRequests.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceAPI.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoicePick.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceBatchBoard.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceListing.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceApproval.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceLibraryErrors.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceStandingNotice.swift \
  Sources/SrtFlow/VoiceLibrary/VoicePickerRows.swift \
  Sources/SrtFlow/VoiceLibrary/NewVoiceGate.swift \
  Sources/SrtFlow/AIVoiceRole.swift \
  Sources/SrtFlow/AIVoiceChoice.swift \
  Sources/SrtFlow/AITextLanguage.swift \
  Sources/SrtFlow/SpeechWordTimes.swift \
  Sources/SrtFlow/AIVoiceWords.swift \
  Sources/SrtFlow/AIToolIO.swift \
  Sources/SrtFlow/AIConfirmations.swift \
  Sources/SrtFlow/AIAccessPolicy.swift \
  Sources/SrtFlow/AIDraftPolicy.swift \
  Sources/SrtFlow/AIOverrideQuote.swift \
  Sources/SrtFlow/AISettingsApproval.swift \
  Sources/SrtFlow/AIAccessStore.swift \
  Sources/SrtFlow/CloudMedia/DailySpend.swift \
  Sources/SrtFlow/CloudMedia/CloudTransfer.swift \
  Sources/SrtFlow/CloudMedia/CloudUploadFault.swift \
  Sources/SrtFlow/CloudMedia/CloudDownloadFault.swift \
  Sources/SrtFlow/CloudMedia/CloudResultDownload.swift \
  Sources/SrtFlow/CloudMedia/CloudResultPlace.swift \
  Sources/SrtFlow/CloudMedia/CloudJobPhase.swift \
  checks/Shared/ScratchDefaults.swift \
  checks/SkyStudio/main.swift \
  checks/SkyStudio/Harness.swift \
  checks/SkyStudio/Stub.swift \
  checks/SkyStudio/KeyChecks.swift \
  checks/SkyStudio/KeychainCacheChecks.swift \
  checks/SkyStudio/MeChecks.swift \
  checks/SkyStudio/APIChecks.swift \
  checks/SkyStudio/ConnectChecks.swift \
  checks/SkyStudio/ConnectFakes.swift \
  checks/SkyStudio/ConnectRunnerChecks.swift \
  checks/SkyStudio/ConnectCandidateChecks.swift \
  checks/SkyStudio/ConnectInstallChecks.swift \
  checks/SkyStudio/ConnectLeftoverChecks.swift \
  checks/SkyStudio/ConnectRaceChecks.swift \
  checks/SkyStudio/ConnectMatrixChecks.swift \
  checks/SkyStudio/ConnectKeychainChecks.swift \
  checks/SkyStudio/LicenseChecks.swift \
  checks/SkyStudio/RefreshChecks.swift \
  checks/SkyStudio/ProPurchaseChecks.swift \
  checks/SkyStudio/ProNoticeChecks.swift \
  checks/SkyStudio/GateChecks.swift \
  checks/SkyStudio/StyleContentChecks.swift \
  checks/SkyStudio/StyleLibraryChecks.swift \
  checks/SkyStudio/CardContentChecks.swift \
  checks/SkyStudio/CardLibraryChecks.swift \
  checks/SkyStudio/JobChecks.swift \
  checks/SkyStudio/UploadServer.swift \
  checks/SkyStudio/UploadRetryChecks.swift \
  checks/SkyStudio/UploadAnswerChecks.swift \
  checks/SkyStudio/DownloadRetryChecks.swift \
  checks/SkyStudio/DownloadEdgeChecks.swift \
  checks/SkyStudio/HeldDownloadChecks.swift \
  checks/SkyStudio/FilmChecks.swift \
  checks/SkyStudio/OfficialQuoteChecks.swift \
  checks/SkyStudio/OfficialReceiptChecks.swift \
  checks/SkyStudio/OfficialPreparedChecks.swift \
  checks/SkyStudio/OfficialApprovalChecks.swift \
  checks/SkyStudio/AdmissionChecks.swift \
  checks/SkyStudio/JobRunChecks.swift \
  checks/SkyStudio/SpendChecks.swift \
  checks/SkyStudio/ApprovalChecks.swift \
  checks/SkyStudio/RepeatGuardChecks.swift \
  checks/SkyStudio/AccessChecks.swift \
  checks/SkyStudio/DailyLimitChecks.swift \
  checks/SkyStudio/BalanceRefusalChecks.swift \
  checks/SkyStudio/LimitTokenChecks.swift \
  checks/SkyStudio/SettleChecks.swift \
  checks/SkyStudio/VoiceChecks.swift \
  checks/SkyStudio/VoiceTimingChecks.swift \
  checks/SkyStudio/VoiceSplitChecks.swift \
  checks/SkyStudio/VoiceSeamChecks.swift \
  checks/SkyStudio/VoiceLibraryToolChecks.swift \
  checks/SkyStudio/VoiceStandingNoticeChecks.swift \
  checks/SkyStudio/VoiceLibraryUIChecks.swift \
  checks/SkyStudio/VoiceRecoveryChecks.swift \
  checks/SkyStudio/VoiceStopChecks.swift \
  checks/SkyStudio/VoiceCatalogChecks.swift \
  checks/SkyStudio/VoiceLibraryChecks.swift \
  checks/SkyStudio/VoicePlanChecks.swift \
  checks/SkyStudio/VoiceJobChecks.swift \
  checks/SkyStudio/VoicePickChecks.swift \
  checks/SkyStudio/VoiceSlotChecks.swift \
  checks/SkyStudio/GenerationChecks.swift \
  checks/SkyStudio/ModelPolicyChecks.swift \
  checks/SkyStudio/ModelExpansionChecks.swift \
  checks/SkyStudio/ImageOperationChecks.swift \
  checks/SkyStudio/ImageApprovalChecks.swift \
  checks/SkyStudio/ImageResultChecks.swift \
  checks/SkyStudio/ToolResultChecks.swift \
  checks/SkyStudio/GenerationDurationChecks.swift \
  checks/SkyStudio/MusicLengthChecks.swift \
  checks/SkyStudio/VideoSoundChecks.swift \
  checks/SkyStudio/CharacterChecks.swift \
  checks/SkyStudio/CharacterApprovalChecks.swift \
  checks/SkyStudio/CharacterFixtures.swift \
  checks/SkyStudio/CharacterNativeChecks.swift \
  checks/SkyStudio/CharacterRecoveryChecks.swift \
  checks/SkyStudio/ReferenceFitChecks.swift \
  checks/SkyStudio/ReferenceImageFitChecks.swift \
  checks/SkyStudio/ReferenceTotalChecks.swift \
  checks/SkyStudio/ReferenceTotalImageChecks.swift \
  "$BUILD_DIR"/SrtFlowMCPKit.build/*.o \
  "$BUILD_DIR"/SrtFlowCore.build/*.o

echo "==> 跑自检"
"$OUT"

# SRTFLOW_TEST_UPLOAD_DROPS (Sources/SrtFlow/CloudMedia/CloudUploadFault.swift) exists only in debug builds. The binary above is built
# without DEBUG, as release is, and lists the hook's file: scripts/debug-hook-probe.sh must pass it. scripts/build-app.sh runs the same
# probe on the real release binary. docs/architecture/sky-studio-jobs.md, "Uploads that the network interrupts".
echo "==> 调试钩子不进非调试构建"
/bin/bash scripts/debug-hook-probe.sh "$OUT"

echo "==> 编译上传断线钩子的自检（-D DEBUG，同冒烟用的调试构建）"
DEBUG_OUT="$(dirname "$OUT")/uploadfaultcheck"
xcrun swiftc \
  -target "$TRIPLE" \
  -wmo \
  -D DEBUG \
  -I "$BUILD_DIR/Modules" \
  -o "$DEBUG_OUT" \
  Sources/SrtFlow/AIToolIO.swift \
  Sources/SrtFlow/CloudMedia/CloudTransfer.swift \
  Sources/SrtFlow/CloudMedia/CloudUploadFault.swift \
  Sources/SrtFlow/CloudMedia/CloudDownloadFault.swift \
  Sources/SrtFlow/CloudMedia/CloudResultDownload.swift \
  Sources/SrtFlow/CloudMedia/CloudResultPlace.swift \
  Sources/SrtFlow/MediaReadQueue.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioAPI.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioUploadRetry.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioUploadFailure.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioDownloadRetry.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioDownloadFailure.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioBilling.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacter.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterAPI.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterAssets.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterCapabilities.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterNativeRequest.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioCharacterSummary.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioFilm.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioFilmInputs.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioFilmReader.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioGenerationRefusal.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioJob.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioJobFailure.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioMachine.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioMe.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioModels.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioOfficialQuote.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceLibrary.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceQuote.swift \
  Sources/SrtFlow/SkyStudio/SkyStudioVoiceResults.swift \
  checks/SkyStudio/Harness.swift \
  checks/SkyStudio/UploadServer.swift \
  checks/UploadFault/DownloadFaultChecks.swift \
  checks/UploadFault/main.swift \
  "$BUILD_DIR"/SrtFlowMCPKit.build/*.o \
  "$BUILD_DIR"/SrtFlowCore.build/*.o
# The control: the probe refuses the debug build, which carries the hook, so its pass above means something (a probe that no longer
# refuses, say without its exit 1, turns red here).
if PROBE_OUT="$(/bin/bash scripts/debug-hook-probe.sh "$DEBUG_OUT" 2>&1)"; then
  echo "✗ scripts/debug-hook-probe.sh passed the debug build, which carries the upload and download hooks: the release check would be blind" >&2
  exit 1
fi
# Each hook must be named by the refusal on its own, so the probe cannot lose one of them unseen.
for HOOK in SRTFLOW_TEST_UPLOAD_DROPS SRTFLOW_TEST_DOWNLOAD_DROPS; do
  case "${PROBE_OUT}" in
    *"${HOOK}"*) ;;
    *) printf '✗ scripts/debug-hook-probe.sh refused the debug build without naming %s:\n%s\n' "${HOOK}" "${PROBE_OUT}" >&2; exit 1 ;;
  esac
done
echo "==> 跑上传断线钩子的自检"
"$DEBUG_OUT"
