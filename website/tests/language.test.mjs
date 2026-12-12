// Exercise the real browser entry point on the real pages' menus, including navigation, storage and manual selection.
import test from 'node:test';
import assert from 'node:assert/strict';
import {SITE_LANGUAGES,copyOf,menuOf} from './expected-languages.mjs';
import {applyLanguage,browserLanguage,supported} from '../src/language.js';
import {render} from '../scripts/template.mjs';
import {renderGuide,renderGuideHub} from '../scripts/guide-page.mjs';
import {guides} from '../content/guides/index.js';
const key='SrtFlow.website.language';
const copies=Object.fromEntries(await Promise.all(SITE_LANGUAGES.map(async language=>[language,await copyOf(language)])));
// The page the site serves at an address; an unknown one is the 404 page.
function pageAt(pathname) {
  const [language,section='',slug='']=pathname.split('/').filter(Boolean);
  const copy=copies[language||'en'];
  if(copy&&section==='guides')return slug?renderGuide(copy,guides.find(guide=>guide.slug===slug)):renderGuideHub(copy);
  return copy&&['','docs','privacy'].includes(section)?render(copy,section):render(copies.en,'error');
}

function visit(href,options,verify) {
  const saved=new Map(['location','navigator','localStorage','document'].map(name=>[name,Object.getOwnPropertyDescriptor(globalThis,name)]));
  const storage=options.storage || new Map();
  const redirects=[];
  const links=menuOf(pageAt(new URL(href).pathname)).map(({lang,pathname})=>({lang,pathname,click:null,addEventListener(event,handler){if(event==='click')this.click=handler;}}));
  const values={
    location:{href,replace:href=>redirects.push(href)},
    navigator:{languages:options.languages,language:options.language},
    localStorage:{
      getItem(name){if(options.blockStorage)throw Error('Storage disabled');return storage.get(name) ?? null;},
      setItem(name,value){if(options.blockStorage)throw Error('Storage disabled');storage.set(name,value);},
    },
    document:{querySelectorAll(selector){assert.equal(selector,'.language-menu a[lang]','it reads the language menu and nothing else');return links;}},
  };
  for(const [name,value] of Object.entries(values))Object.defineProperty(globalThis,name,{value,configurable:true});
  try {
    applyLanguage();
    verify({redirects,storage,links});
  } finally {
    for(const [name,descriptor] of saved) {
      if(descriptor)Object.defineProperty(globalThis,name,descriptor);
      else delete globalThis[name];
    }
  }
}

test('the primary device language includes Chinese scripts and regions; unsupported primaries use English',()=>{
  assert.deepEqual(supported,SITE_LANGUAGES,'the entry point knows every site language');
  for(const language of ['zh','zh-CN','zh-SG','zh-Hans','zh-Hans-HK','zh-Hans-TW','ZH-cn','zh_CN'])assert.equal(browserLanguage([language]),'zh',language);
  for(const language of ['zh-Hant','zh-Hant-TW','zh-Hant-CN','zh-TW','zh-HK','zh-MO','ZH-tw','zh_HK'])assert.equal(browserLanguage([language]),'zh-hant',language);
  for(const [language,expected] of [['en-GB','en'],['de-AT','de'],['es-AR','es'],['fr-FR','fr'],['fr-CA','fr'],['ja-JP','ja'],['ja','ja'],['tr-TR','tr'],['tr','tr'],['ko-KR','en'],['ar','en'],['pt-BR','en']])assert.equal(browserLanguage([language]),expected,language);
  // Only the primary language counts, and a code that merely starts like one of ours is another language.
  assert.equal(browserLanguage(['ko-KR','de-DE']),'en');
  assert.equal(browserLanguage(['ru-RU','zh-CN']),'en');
  for(const language of ['zha','fry','trv','jam','del'])assert.equal(browserLanguage([language]),'en',language);
  assert.equal(browserLanguage([]),'en');
});

test('the actual homepage entry selects device language and retains query parameters and section links',()=>{
  for(const [language,expected] of [['zh','zh'],['zh-TW','zh-hant'],['zh-HK','zh-hant'],['de-DE','de'],['es-MX','es'],['ja-JP','ja'],['fr-CA','fr'],['tr-TR','tr'],['ko-KR','en']]) {
    visit('https://skycut.app/?utm_source=launch#download',{languages:[language]},({redirects})=>{
      assert.deepEqual(redirects,[`https://skycut.app/${expected}/?utm_source=launch#download`]);
    });
  }
});

test('empty or missing language arrays fall back to navigator.language',()=>{
  for(const languages of [[],undefined])visit('https://skycut.app/',{languages,language:'zh-CN'},({redirects})=>assert.deepEqual(redirects,['https://skycut.app/zh/']));
});

test('manual selection is remembered on the next root visit instead of being overridden by the device',()=>{
  for(const choice of SITE_LANGUAGES) {
    const storage=new Map();
    visit('https://skycut.app/zh/',{languages:['zh-CN'],storage},({links,redirects})=>{
      assert.deepEqual(redirects,[]);
      links.find(link=>link.lang===choice).click();
    });
    assert.equal(storage.get(key),choice);
    visit('https://skycut.app/',{languages:['zh-CN'],storage},({redirects})=>assert.deepEqual(redirects,[`https://skycut.app/${choice}/`]));
  }
});

test('explicit language selection preserves the route and is saved even when the current locale already matches',()=>{
  for(const language of SITE_LANGUAGES)for(const current of ['en','ja',language])visit(`https://skycut.app/${current}/docs/?lang=${language}&utm_source=help#setup`,{languages:['ko-KR']},({redirects,storage})=>{
    assert.deepEqual(redirects,[`https://skycut.app/${language}/docs/?utm_source=help#setup`]);
    assert.equal(storage.get(key),language);
  });
});

test('storage failures and stale saved languages cannot prevent automatic localization',()=>{
  visit('https://skycut.app/',{languages:['zh-HK'],blockStorage:true},({redirects})=>assert.deepEqual(redirects,['https://skycut.app/zh-hant/']));
  visit('https://skycut.app/',{languages:['es-ES'],storage:new Map([[key,'ru']])},({redirects})=>assert.deepEqual(redirects,['https://skycut.app/es/']));
  visit('https://skycut.app/de/',{languages:['zh'],blockStorage:true},({links,redirects})=>{
    assert.deepEqual(redirects,[]);
    assert.doesNotThrow(()=>links.find(link=>link.lang==='zh').click());
  });
});

test('explicit localized URLs remain stable for shared links and search indexing',()=>{
  for(const path of ['es/privacy/','zh-hant/','ja/docs/','fr/','tr/docs/'])
    visit(`https://skycut.app/${path}`,{languages:['zh-CN'],storage:new Map([[key,'de']])},({redirects})=>assert.deepEqual(redirects,[],path));
});

test('?lang= follows an article only into a language it is written in, never to a page that is not there',()=>{
  const sixLanguages='guides/edit-video-with-claude-code/',threeLanguages='guides/claude-code-vs-codex-for-video-editing/';
  for(const [from,to] of [['zh-hant','de'],['ja','zh-hant'],['en','ja']])
    visit(`https://skycut.app/${from}/${sixLanguages}?lang=${to}#faq`,{languages:['en-US']},({redirects})=>assert.deepEqual(redirects,[`https://skycut.app/${to}/${sixLanguages}#faq`]));
  // Not written in German, French or Turkish: the reader stays on the article, and the choice still counts at the root.
  for(const language of ['de','fr','tr'])
    visit(`https://skycut.app/en/${threeLanguages}?lang=${language}`,{languages:['en-US']},({redirects,storage})=>{
      assert.deepEqual(redirects,[]);assert.equal(storage.get(key),language);
    });
  // The hub exists in the languages that have a guide.
  visit('https://skycut.app/zh/guides/?lang=en',{languages:['zh-CN']},({redirects})=>assert.deepEqual(redirects,['https://skycut.app/en/guides/']));
  visit('https://skycut.app/ja/guides/?lang=fr',{languages:['ja-JP']},({redirects})=>assert.deepEqual(redirects,[]));
  // An address the site doesn't have shows the 404 page, whose menu leads to the homepages.
  visit('https://skycut.app/en/nowhere/?lang=tr',{languages:['en-US']},({redirects})=>assert.deepEqual(redirects,['https://skycut.app/tr/']));
});
