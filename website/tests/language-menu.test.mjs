// The language menu (owner, 2026-12-12): Sky Studio's structure, an icon and the language's own name, in its order, then
// German. Flags are SVG images: Windows has no flag emoji, and Chrome and Edge there show two letters, so none may reach
// a page.
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import {SITE_LANGUAGES,PAGE_HREFLANG,PAGE_LOCALE,copyOf,menuOf} from './expected-languages.mjs';
import {render,languages} from '../scripts/template.mjs';
import {renderGuide,renderGuideHub} from '../scripts/guide-page.mjs';
import {guideRoutes,guideLanguages,guidesIn} from '../scripts/guide-model.mjs';
import {GUIDE_LANGUAGES} from '../scripts/site-config.mjs';
import {guides} from '../content/guides/index.js';
import {FLAGS,flagSVG} from '../scripts/flags.mjs';
import {cssStyles} from '../scripts/css-cascade.mjs';
import {renderLlms,renderLlmsFull} from '../scripts/llms.mjs';
import {renderSitemap} from '../scripts/sitemap.mjs';
// Code, icon (a flag's drawing, or the character itself) and name: Sky Studio's shared/languages.ts, then German.
const MENU=[
  ['en','us','English'],['zh','cn','简体中文'],['zh-hant','繁','繁體中文'],['es','es','Español'],
  ['ja','jp','日本語'],['fr','fr','Français'],['tr','tr','Türkçe'],['de','de','Deutsch'],
];
const label=([,icon,name])=>`<span class="language-icon" aria-hidden="true">${FLAGS[icon]?flagSVG(icon):icon}</span><span>${name}</span>`;
const entryOf=code=>MENU.find(entry=>entry[0]===code);
const button=html=>html.match(/<details class="language-menu"[^>]*><summary>([\s\S]*?)<\/summary>/)[1];
const FLAG_EMOJI=/[\u{1F1E6}-\u{1F1FF}]/u;
const sitePages=async()=>(await Promise.all(SITE_LANGUAGES.map(async language=>{
  const copy=await copyOf(language);return ['','docs','privacy'].map(kind=>({language,kind,html:render(copy,kind)}));
}))).flat();
const guidePages=async()=>{
  const pages=[];
  for(const {language,guide,path} of guideRoutes({drafts:false})) {
    const copy=await copyOf(language);pages.push({language,guide,path,html:guide?renderGuide(copy,guide):renderGuideHub(copy)});
  }
  return pages;
};

test('every site page offers the eight languages, icon and name, in Sky Studio\'s order with German last',async()=>{
  assert.deepEqual(MENU.map(entry=>entry[0]),SITE_LANGUAGES);assert.deepEqual(languages,SITE_LANGUAGES);
  for(const {language,kind,html} of [...await sitePages(),{language:'en',kind:'error',html:render(await copyOf('en'),'error')}]) {
    const at=kind&&kind!=='error'?`${kind}/`:'';
    assert.deepEqual(menuOf(html),MENU.map(entry=>({pathname:`/${entry[0]}/${at}`,lang:entry[0],label:label(entry)})),`/${language}/${kind}`);
    assert.ok(button(html).startsWith(label(entryOf(language))),`/${language}/${kind}: the button shows the page's own icon and name`);
    assert.equal((html.match(/aria-current="true"/g)||[]).length,1);
    // The phone navigation and the language menu are native disclosures with one name: the browser keeps one of them open.
    assert.deepEqual([...html.matchAll(/<details class="(language-menu|mobile-menu)" name="([^"]+)">/g)].map(match=>[match[1],match[2]]),[['language-menu','header-menu'],['mobile-menu','header-menu']]);
    assert.ok(html.includes(`lang="${language}" hreflang="${language}" aria-current="true"`));
  }
});

test('an article lists the languages it is written in and no other, and every entry is a page that exists',async()=>{
  const pages=await guidePages(),built=new Set(pages.map(page=>page.path)),sitemap=renderSitemap();
  assert.ok(pages.length>50);
  for(const {language,guide,path,html} of pages) {
    const written=guide?guideLanguages(guide):GUIDE_LANGUAGES.filter(code=>guidesIn(code,{drafts:false}).length);
    const codes=SITE_LANGUAGES.filter(code=>written.includes(code)),at=code=>guide?`/${code}/guides/${guide.slug}/`:`/${code}/guides/`;
    // Language by language: this article in that language, not just some page that exists.
    assert.deepEqual(menuOf(html),codes.map(code=>({pathname:at(code),lang:code,label:label(entryOf(code))})),`${path} lists its own languages, in the site's order`);
    for(const code of codes)assert.ok(built.has(at(code)),`${path} offers ${at(code)}, which no build writes`);
    const head=html.split('</head>')[0],hreflang=code=>code==='zh'&&!codes.includes('zh-hant')?'zh':PAGE_HREFLANG[code];
    const alternates=[...codes.map(code=>[hreflang(code),`https://skycut.app${at(code)}`]),['x-default',`https://skycut.app${at('en')}`]];
    assert.deepEqual([...head.matchAll(/<link rel="alternate" hreflang="([^"]+)" href="([^"]+)">/g)].map(match=>[match[1],match[2]]),alternates,path);
    const listing=sitemap.match(new RegExp(`<url>\\s*<loc>https://skycut\\.app${path}</loc>[\\s\\S]*?</url>`))[0];
    assert.deepEqual([...listing.matchAll(/hreflang="([^"]+)" href="([^"]+)"/g)].map(match=>[match[1],match[2]]),alternates,`${path} in the sitemap`);
    assert.ok(head.includes(`<link rel="canonical" href="https://skycut.app${at(language)}">`),path);
    assert.deepEqual([...head.matchAll(/<meta property="(og:locale(?::alternate)?)" content="([^"]+)">/g)].map(match=>[match[1],match[2]]),[['og:locale',PAGE_LOCALE[language]],...codes.filter(code=>code!==language).map(code=>['og:locale:alternate',PAGE_LOCALE[code]])],path);
    assert.ok(button(html).startsWith(label(entryOf(language))),path);
  }
  // No guide is written in French or Turkish yet, so no article may offer them.
  assert.ok(guides.every(guide=>!guide.languages.fr&&!guide.languages.tr));
});

test('no page and no llms file contains a flag emoji',async()=>{
  for(const {language,kind,html} of await sitePages())assert.doesNotMatch(html,FLAG_EMOJI,`/${language}/${kind}`);
  for(const {path,html} of await guidePages())assert.doesNotMatch(html,FLAG_EMOJI,path);
  for(const text of [renderLlms(),renderLlmsFull()])assert.doesNotMatch(text,FLAG_EMOJI);
  assert.match('🇺🇸 English',FLAG_EMOJI,'the pattern sees a flag emoji');
});

test('the flags are the set both sites draw',()=>{
  // Sky Studio pins the same fingerprint (its tests/contracts/public-seo-geo.contract.spec.ts): redraw a flag on both.
  const drawn=JSON.stringify(Object.fromEntries(Object.keys(FLAGS).sort().map(code=>[code,flagSVG(code)])));
  assert.equal(createHash('sha256').update(drawn).digest('hex'),'d2c0812e6cc7b8cd804160f76e3c8cb707c86725756111d84b22a13482e18449');
  for(const code of Object.keys(FLAGS)) {
    const svg=flagSVG(code);
    assert.match(svg,/^<svg xmlns="http:\/\/www\.w3\.org\/2000\/svg" width="1\.25em" height="\.8333em" viewBox="0 0 24 16">/);
    assert.doesNotMatch(svg,/\bid=|href|url\(|<script|<text/,`${code} is plain shapes, safe to repeat on a page`);
  }
  assert.throws(()=>flagSVG('xx'),/no flag drawn/);
});

test('the icon box is Sky Studio\'s LANGUAGE_ICON_STYLE, the same for a flag and for 繁, without a ring or background',async()=>{
  const styles=cssStyles(await readFile(new URL('../src/styles/base.css',import.meta.url),'utf8'));
  assert.deepEqual(styles.filter(rule=>rule.selector.includes('language-icon')).map(rule=>({...rule.declarations})),[{
    display:'inline-flex','align-items':'center','justify-content':'center',width:'1.25em',height:'1.25em','flex-shrink':'0','font-size':'1em','line-height':'1',
  }]);
});

test('the sign-up form offers the same languages by name, the page\'s own selected',async()=>{
  for(const {language,kind,html} of await sitePages()) {
    if(kind)continue;
    const options=[...html.match(/<select id="email-language"[\s\S]*?<\/select>/)[0].matchAll(/<option value="([^"]+)" (selected)?>([^<]+)<\/option>/g)];
    assert.deepEqual(options.map(([,code,,name])=>[code,name]),MENU.map(([code,,name])=>[code,name]));
    assert.deepEqual(options.filter(option=>option[2]).map(option=>option[1]),[language]);
  }
});
