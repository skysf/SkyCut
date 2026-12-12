// What the tests expect of the site's languages. Written out here and never read from scripts/site-config.mjs, so a
// language dropped from the site, or added without its pages and statements, turns them red.
export const SITE_LANGUAGES=['en','zh','zh-hant','es','ja','fr','tr','de'];
// The lang attribute and JSON-LD inLanguage: what a page is written in.
export const PAGE_TAGS={en:'en',zh:'zh-CN','zh-hant':'zh-Hant',es:'es',ja:'ja',fr:'fr',tr:'tr',de:'de'};
// hreflang on the site pages: both Chinese versions exist, so each names its script and neither claims all of Chinese.
export const PAGE_HREFLANG={en:'en',zh:'zh-Hans','zh-hant':'zh-Hant',es:'es',ja:'ja',fr:'fr',tr:'tr',de:'de'};
// Open Graph names a region, as its readers expect.
export const PAGE_LOCALE={en:'en_US',zh:'zh_CN','zh-hant':'zh_TW',es:'es_ES',ja:'ja_JP',fr:'fr_FR',tr:'tr_TR',de:'de_DE'};
// Simplified Chinese quotes yuan, every other language dollars.
export const currencyOf=language=>language==='zh'?'CNY':'USD';
export const pricesOf=language=>language==='zh'?[0,129,999]:[0,19,149];
// The founder page has four languages; the others get the closest one.
export const FOUNDER_PAGE={en:'en',zh:'zh','zh-hant':'zh',es:'es',ja:'en',fr:'en',tr:'en',de:'de'};
// A page, or the copy it is made from, without the line-break points of Japanese headings and labels.
export const readable=value=>typeof value==='string'?value.replace(/\u200b|<wbr>/g,''):Array.isArray(value)?value.map(readable)
  :value&&typeof value==='object'?Object.fromEntries(Object.entries(value).map(([key,item])=>[key,readable(item)])):value;
export const copyOf=async language=>(await import(`../content/${language}.js`)).default;
// The addresses in a page's language menu, as a browser would see them.
export const menuOf=html=>{
  const menu=html.match(/<details class="language-menu"[^>]*>[\s\S]*?<\/details>/)[0];
  return [...menu.matchAll(/<a href="([^"]+)" lang="([^"]+)"[^>]*>([\s\S]*?)<\/a>/g)].map(([,pathname,lang,label])=>({pathname,lang,label}));
};
