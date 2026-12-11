// 四语言共用的功能行与授权差异 文案和样式不在这里 来源供测试和文档核对 不展示给访客
import {skyStudioApiSource} from './ai-models.js';
const row=(id,sources,free='included',pro='included')=>({id,sources,free,pro});
const architecture=name=>`docs/architecture/${name}.md`;
// AI editing works on every plan with no account (owner, 2026-12-11); Pro differs only in the export watermark,
// Sky Studio's editing styles and craft cards and the yearly credits.
export const featureGroups=[
  {id:'ai',rows:[
    row('aiEditing',[architecture('ai-control-mcp'),'Sources/SrtFlowMCPKit/MCPToolCatalog.swift']),
    row('cloudAI',[architecture('sky-studio-jobs')],'cloudAI','cloudAI'),
  ]},
  {id:'pro',rows:[
    row('watermark',[architecture('sky-studio-account'),architecture('export-watermark')],'watermarked','clean'),
    row('skyStudioStyles',[architecture('sky-studio-account'),architecture('ai-control-mcp')],'unavailable','ai'),
    row('annualCredits',['docs/plans/2026-10-27-paid-plans-and-sky-studio-key.md'],'none','annualCredits'),
  ]},
  {id:'editing',rows:[
    row('multitrack',[architecture('video-tracks'),architecture('clip-animation')]),
    row('timeline',[architecture('timeline-drag-gestures'),architecture('timeline-clipboard'),architecture('timeline-linkage')]),
    row('speed',[architecture('timeline-drag-gestures'),'Sources/SrtFlow/VideoEditFreezeFrame.swift']),
    row('projects',[architecture('video-edit-project-file'),architecture('open-projects'),architecture('optimized-media')]),
  ]},
  {id:'picture',rows:[
    row('transform',[architecture('preview-free-transform')]),
    row('animation',[architecture('clip-animation'),architecture('keyframe-animation'),architecture('video-fades')]),
    row('transitions',[architecture('transition-handles')]),
    row('color',[architecture('filters')]),
    row('covers',[architecture('cover-blur-mosaic')]),
  ]},
  {id:'graphics',rows:[
    row('text',[architecture('text-overlays')]),
    row('textAnimation',[architecture('text-overlays')]),
    row('shapes',[architecture('shapes')]),
  ]},
  {id:'sound',rows:[
    row('audioEdit',[architecture('audio-waveform'),architecture('audio-volume-curve'),architecture('audio-fades')]),
    row('mixing',[architecture('audio-mixer')]),
    row('scenes',[architecture('sound-scenes')]),
    row('library',['Sources/SrtFlow/AudioLibraryPanel.swift']),
    row('voiceLibrary',[architecture('voice-library'),'docs/reports/2026-11-11-voice-real-smoke.md']),
    row('voiceChange',[architecture('voice-library'),'docs/reports/2026-11-11-voice-real-smoke.md'],'cloudBoth','cloudBoth'),
  ]},
  {id:'subtitles',rows:[
    row('subtitleEdit',['README.md',architecture('subtitle-track-visibility-and-layout')]),
    row('subtitleStyle',[architecture('subtitle-track-visibility-and-layout'),'README.md']),
  ]},
  {id:'tools',rows:[
    row('recording',['README.md',architecture('screen-recording-lifecycle')]),
    row('compression',['README.md',architecture('export-settings')]),
    row('subtitleTools',['README.md']),
  ]},
  {id:'export',rows:[
    row('videoExport',[architecture('export-settings'),'Sources/SrtFlowCore/VideoEncodeSettings.swift']),
    row('audioExport',[architecture('export-settings'),architecture('export-audio-mixdown')]),
    row('subtitleExport',[architecture('export-settings')]),
  ]},
];
// 角色操作是服务功能 不额外计入 /models 条目
// Characters live in a Sky Studio account and are reached through the AI tools, on every plan.
const characterReferences=`${skyStudioApiSource}#saved-character-references-2026-11-07`;
const characterManagement=`${skyStudioApiSource}#native-character-creation-and-management-2026-11-07`;
export const characterRows=[
  row('characterRead',[characterReferences],'aiNoCredits','aiNoCredits'),
  row('characterGenerate',[characterReferences],'cloudAI','cloudAI'),
  row('characterCreate',[characterManagement],'cloudAI','cloudAI'),
  row('characterManage',[characterManagement],'aiNoCredits','aiNoCredits'),
  row('characterHeadshot',[characterManagement],'cloudAI','cloudAI'),
];
// 本机计算不扣积分 Where a tool can be used (the app or the AI) does not depend on the plan.
export const localModelRows=[
  row('speech',['Sources/SrtFlow/SubtitleGen/SpeechTranscriptionService.swift'],'localBoth','localBoth'),
  row('translation',['Sources/SrtFlow/SubtitleGen/SubtitleTranslationService.swift'],'localBoth','localBoth'),
  row('vision',['Sources/SrtFlow/AIVision.swift'],'localAI','localAI'),
  row('shots',['Sources/SrtFlow/AIShotScan.swift','Sources/SrtFlow/AIShotDetector.swift'],'localAI','localAI'),
  row('kokoro',['Sources/SrtFlow/AIVoiceRole.swift','Sources/SrtFlow/KokoroVoiceSettingsRow.swift'],'localAI','localAI'),
  row('synth',['Sources/SrtFlow/SoundEffects/SoundEffectPreset.swift',architecture('sound-effect-synth')],'localAI','localAI'),
];
