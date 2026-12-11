// Guide: a voiceover in your own voice, and changing the voice of a clip, in SkyCut.
// Facts follow docs/architecture/voice-library.md and the app's own interface strings;
// what works without Pro follows docs/reports/2026-11-11-voice-real-smoke.md; since 2026-12-11 the AI
// voiceover works on every plan too (AI editing is free), and Pro only removes the export watermark.
// Credit amounts are not stated: the app shows the price before each paid step.
import en from './en.js';
import zh from './zh.js';
import zhHant from './zh-hant.js';
import ja from './ja.js';
export default {
  slug:'ai-voiceover-in-your-own-voice',
  type:'guide',
  published:'2026-11-11',updated:'2026-12-11',
  asOf:'2026-11',
  sources:[],
  languages:{en,zh,'zh-hant':zhHant,ja},
};
