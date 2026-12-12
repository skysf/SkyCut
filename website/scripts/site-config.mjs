// Shared public identity and route inventory for HTML, structured data and the sitemap.
export const ORIGIN='https://skycut.app';
// The site's languages as Sky Studio lists its own (owner, 2026-12-12; its shared/languages.ts LANGUAGE_OPTIONS): the same
// codes, names, icons and order, then German, which only this site has. A code is also the address: /zh-hant/.
// `flag` is a drawing in flags.mjs; Traditional Chinese has no flag, its icon is the character 繁 as plain text.
export const LANGUAGE_OPTIONS=[
  {code:'en',name:'English',flag:'us'},{code:'zh',name:'简体中文',flag:'cn'},{code:'zh-hant',name:'繁體中文',icon:'繁'},
  {code:'es',name:'Español',flag:'es'},{code:'ja',name:'日本語',flag:'jp'},{code:'fr',name:'Français',flag:'fr'},
  {code:'tr',name:'Türkçe',flag:'tr'},{code:'de',name:'Deutsch',flag:'de'},
];
export const LANGUAGES=LANGUAGE_OPTIONS.map(option=>option.code);
export const languageName=code=>LANGUAGE_OPTIONS.find(option=>option.code===code).name;
// The lang attribute and JSON-LD inLanguage say what the page is written in.
export const LANGUAGE_TAGS={en:'en',zh:'zh-CN','zh-hant':'zh-Hant',es:'es',ja:'ja',fr:'fr',tr:'tr',de:'de'};
// The languages a guide can be written in: the ones the Guides section has interface copy for (content/guide-copy.js).
export const GUIDE_LANGUAGES=['en','zh','zh-hant','es','ja','de'];
// hreflang says who a page is for. Where both Chinese versions of a page exist each names its script; a page with only
// the Simplified version says plain `zh`, without a region, so that every Chinese reader is sent to it.
export function hreflangFor(language,cluster) {
  if(language==='zh')return cluster.includes('zh-hant')?'zh-Hans':'zh';
  return LANGUAGE_TAGS[language];
}
export const PAGES=['','docs','privacy'];
export const INDEXABLE_PAGES=['','docs','privacy'];
export const DOWNLOAD_URL='https://skylu.ai/download/skycut';
export const FOUNDER_URL='https://skylu.ai/founder/';
// The founder page speaks English, Simplified Chinese, German and Spanish; every other reader gets the closest of those.
const FOUNDER_LANGUAGES={'zh-hant':'zh',ja:'en',fr:'en',tr:'en'};
export const founderURL=language=>`${FOUNDER_URL}?lang=${FOUNDER_LANGUAGES[language]||language}`;
export const PERSON_ID='https://skylu.ai/#person';
export const STUDIO_URL='https://skystudioai.com/';
export const PRO_PURCHASE_URL='https://skystudioai.com/app/skycut/pro';
export const ORGANIZATION_ID=`${STUDIO_URL}#organization`;
export const SUPPORT_EMAIL='support@skycut.app';
// IndexNow key: public by design, served as /<key>.txt (public/<key>.txt). Changing it means replacing that file.
export const INDEXNOW_KEY='d060f29490b71ebe66f2da0c1bedffd7';
// The same facts Sky Studio publishes about itself (its shared/brandEntities.ts).
export const STUDIO_ENTITY={
  alternateName:'Sky Studio AI',logo:`${STUDIO_URL}logo_webOnly.png`,
  sameAs:['https://www.wikidata.org/wiki/Q139824875','https://www.youtube.com/@SkyStudio_AI','https://www.tiktok.com/@skystudio_ai'],
};
// What SkyCut runs on and the interface languages the app ships (Resources/*.lproj).
export const APP_FACTS={
  operatingSystem:'macOS 15 or later',processor:'Apple silicon arm64',device:'Mac',
  interfaceLanguages:['en','zh-Hans','es'],transcriptionSystem:'macOS 26',
};
// AI crawlers named in robots.txt (owner, 2026-11-11: allow both kinds, keep /api/ closed).
// Only tokens their operators document; everything else still falls under `*`.
export const AI_CRAWLERS={
  answers:['OAI-SearchBot','ChatGPT-User','Claude-SearchBot','Claude-User','PerplexityBot','Perplexity-User','DuckAssistBot','MistralAI-User','Meta-ExternalFetcher','Applebot'],
  training:['GPTBot','ClaudeBot','Google-Extended','Applebot-Extended','CCBot','meta-externalagent','Amazonbot'],
};
export function pageURL(language,kind='') {
  return kind==='error'?`${ORIGIN}/404.html`:`${ORIGIN}/${language}/${kind?kind+'/':''}`;
}
