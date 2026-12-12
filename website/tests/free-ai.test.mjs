// Owner, 2026-12-11: AI editing works on every plan with no account and there is no trial.
// SkyCut Pro removes the export watermark and adds Sky Studio's editing styles and craft cards.
// Every public page in every language says so (in its visible text and in its JSON-LD), and none still says the old rule.
// The expected sentences are written here, not read from the content, so an emptied or reworded source turns this red.
import test from 'node:test';
import assert from 'node:assert/strict';
import {render,languages} from '../scripts/template.mjs';
import {renderGuide,renderGuideHub} from '../scripts/guide-page.mjs';
import {renderLlms,renderLlmsFull} from '../scripts/llms.mjs';
import {guides} from '../content/guides/index.js';
import {guideCopy} from '../content/guide-copy.js';
import {shellCopy} from '../content/guide-shell.js';
import {GUIDE_LANGUAGES} from '../scripts/site-config.mjs';

const unescape=text=>text.replace(/&#39;/g,"'").replace(/&amp;/g,'&').replace(/&quot;/g,'"');
const visibleText=html=>unescape(html.split('</head>')[1].replace(/<[^>]+>/g,' ')).replace(/\s+/g,' ');
// Every string in the page's JSON-LD graphs: descriptions, FAQ answers, feature names.
const strings=value=>typeof value==='string'?[value]:Array.isArray(value)?value.flatMap(strings):value&&typeof value==='object'?Object.values(value).flatMap(strings):[];
const graphs=html=>[...html.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)].flatMap(m=>JSON.parse(m[1])['@graph']);
const jsonText=html=>strings(graphs(html)).join(' \n ');
const has=(text,phrase,where)=>{
  assert.ok(typeof phrase==='string'&&phrase.trim().length>0,`${where}: the expected sentence is not empty`);
  assert.ok(typeof text==='string'&&text.includes(phrase),`${where} says: ${phrase}`);
};

// What the old rule looked like in each language: a trial, AI editing tied to Pro, an entitlement, or AI editing that
// needs a Sky Studio account or key (including the old "create a key first" steps; pasting a key is still the
// fallback to one-click Connect Sky Studio, so "paste a key" alone stays allowed).
// `Requires Pro` alone stays allowed: Sky Studio's styles and the watermark-free export are Pro.
// zh never says 「所有版本 / 任何版本 / 两个版本」 for the plans: it reads as "every software version" (owner, 2026-12-11).
const oldRule={
  en:[/\btrial\b/i,/\bAI (editing|control)\b[^.;]{0,40}\b(needs?|requires?) (SkyCut )?Pro\b/i,/\bAI (editing|control)\b[^.;]{0,20}\b(is part of|is a) (SkyCut )?Pro\b/i,/\bPro (adds|lets|includes)\b[^.;]{0,40}\bAI\b/i,
    /through AI requires Pro/i,/\b(entitlement|Sky Studio access)\b/i,
    /\bAI (editing|control)\b[^.;]{0,40}\b(needs?|requires?) (an? |your )?(Sky Studio )?(account|key|API key)\b/i,/\b(create|get|add) (a|your) (Sky Studio )?key\b/i],
  zh:[/体验期|Pro 体验|7 天/,/所有版本|任何版本|两个版本/,/AI ?剪辑(需要|属于|是) ?(SkyCut )?Pro/,/让 (Claude|Codex|AI)[^。，；]{0,12}需要 (SkyCut )?Pro/,/有 SkyCut Pro 的话/,
    /通过 AI 调用工具需要 Pro/,/(需要|取决于)[^。]{0,12}授权/,/AI ?(自动)?剪辑[^。；，]{0,6}(?<!不)需要[^。；，]{0,12}(账号|Key)/,/(创建|填入)[^。]{0,8}Key/],
  'zh-hant':[/試用|7 天/,/AI ?剪輯(需要|屬於|是) ?(SkyCut )?Pro/,/讓 (Claude|Codex|AI)[^。，；]{0,12}需要 (SkyCut )?Pro/,/AI 透過 MCP 操作需要 Pro/,/有 SkyCut Pro 的話/,
    /AI ?(自動)?剪輯[^。；，]{0,6}(?<!不)需要[^。；，]{0,12}(帳號|Key)/,/(建立|填入)[^。]{0,8}Key/],
  ja:[/トライアル|7 日間/,/AI[^。、]{0,30}Pro (が必要|の機能)/,/AI 編集は Pro/,/SkyCut Pro (なら|では)[^。]{0,20}(Claude|Codex|助手|AI)/,
    /AI 編集[^。]{0,20}(アカウント|キー)[^。]{0,8}(が必要|必須)/,/キーを(入力|作成)/],
  de:[/Pro-Test|7 Tage Pro|7-tägig/,/KI[^.]{0,40}(gehört zu|ist eine) Pro/,/erfordern Pro/,/Freischaltung/,
    /KI-Schnitt[^.]{0,40}(braucht|erfordert|benötigt)[^.]{0,20}(Konto|Key)/,/Key (eintragen|erstellen)|erstelle einen Key/],
  es:[/prueba de (Pro|7 días)/,/(forma parte de|una función de) Pro/,/mediante IA requiere Pro/,/autorización de Sky Studio/,
    /edición con IA[^.]{0,40}(?<!no )(necesita|requiere)[^.]{0,20}(cuenta|key)/i,/(crea|añade) (una|tu) key/i],
};
const refuse=(text,language,where)=>{for(const pattern of oldRule[language])assert.doesNotMatch(text,pattern,`${where} still states the old rule`);};

// The new rule as each site language says it: the pricing badge, the FAQ answer on AI editing, docs step 3 (free AI
// editing, then how to connect Sky Studio in one click) and the home description (search results and every page's
// SoftwareApplication node).
const siteContract={
  en:{badge:'AI editing is free No account needed',faq:'It works on every plan and needs no account',docs:'AI editing is free and needs no Sky Studio account or key',connect:'click Connect Sky Studio in Settings → Sky Studio; in the browser, sign in, enter the code from SkyCut and click Allow',description:'AI editing is free.'},
  zh:{badge:'AI 剪辑免费用 不需要账号',faq:'免费版也能用 不需要账号',docs:'AI 剪辑免费用，不需要 Sky Studio 账号',connect:'在「设置 → Sky Studio」点「连接 Sky Studio」，在打开的浏览器里登录，输入 SkyCut 给的码，点「允许」',description:'包含 AI 剪辑'},
  de:{badge:'KI-Schnitt kostenlos Kein Konto nötig',faq:'Das geht in jedem Tarif und ohne Konto',docs:'Für den KI-Schnitt brauchst du weder ein Sky Studio-Konto noch einen Key',connect:'klicke unter Einstellungen → Sky Studio auf „Connect Sky Studio“, melde dich im Browser an, gib den Code aus SkyCut ein und klicke auf „Allow“',description:'KI-Schnitt kostenlos.'},
  es:{badge:'Edición con IA gratis Sin necesidad de cuenta',faq:'Funciona en todos los planes y sin cuenta',docs:'La edición con IA no necesita cuenta ni Key de Sky Studio',connect:'haz clic en Conectar Sky Studio en Ajustes → Sky Studio; en el navegador, inicia sesión, escribe el código de SkyCut y haz clic en Permitir',description:'La edición con IA es gratis.'},
};
// The guide download box in each guide language.
const guideContract={
  en:'AI editing works on every plan with no account needed',zh:'AI 剪辑免费用，不需要账号','zh-hant':'AI 剪輯在所有方案都能用，不需要帳號',
  ja:'AI 編集はどのプランでもアカウントなしで使えます',de:'KI-Schnitt funktioniert in jedem Tarif ohne Konto',es:'la edición con IA funciona en todos los planes, sin necesidad de cuenta',
};

test('the homepage, docs and privacy pages carry the new rule in all four languages, visible and in JSON-LD',async()=>{
  assert.deepEqual(Object.keys(siteContract).sort(),[...languages].sort());
  for(const language of languages) {
    const {default:copy}=await import(`../content/${language}.js`);
    const expected=siteContract[language];
    for(const kind of ['','docs','privacy']) {
      const html=render(copy,kind),where=`/${language}/${kind}`;
      refuse(visibleText(html),language,where);refuse(jsonText(html),language,`${where} JSON-LD`);
      const app=graphs(html).find(node=>node['@type']==='SoftwareApplication');
      has(app.description,expected.description,`${where} SoftwareApplication description`);
    }
    const home=render(copy),homeText=visibleText(home);
    has(homeText,expected.badge,`/${language}/ pricing badge`);
    has(homeText,expected.faq,`/${language}/ FAQ`);
    const faq=graphs(home).find(node=>node['@type']==='FAQPage');
    has(faq.mainEntity.map(item=>item.acceptedAnswer.text).join(' '),expected.faq,`/${language}/ FAQPage JSON-LD`);
    has(unescape(home.match(/<meta name="description" content="([^"]*)"/)[1]),expected.description,`/${language}/ meta description`);
    const docs=visibleText(render(copy,'docs'));
    has(docs,expected.docs,`/${language}/docs/ step 3`);has(docs,expected.connect,`/${language}/docs/ step 3 connect`);
    assert.ok(copy.pricing.compare.groups.ai,`${language} comparison opens with AI editing on every plan`);
  }
});

test('every guide and guide hub in every language carries the new rule, visible and in JSON-LD',async()=>{
  assert.deepEqual(Object.keys(guideContract).sort(),[...GUIDE_LANGUAGES].sort());
  for(const language of GUIDE_LANGUAGES) {
    const shell=await shellCopy(language),phrase=guideContract[language];
    has(guideCopy[language].ctaBody,phrase,`${language} download box copy`);
    const written=guides.filter(guide=>guide.languages[language]);
    if(written.length) {
      const hub=renderGuideHub(shell);
      refuse(visibleText(hub),language,`/${language}/guides/`);refuse(jsonText(hub),language,`/${language}/guides/ JSON-LD`);
    }
    for(const guide of written) {
      const html=renderGuide(shell,guide),where=`/${language}/guides/${guide.slug}/`;
      refuse(visibleText(html),language,where);refuse(jsonText(html),language,`${where} JSON-LD`);
      const box=html.match(/<aside class="guide-cta">([\s\S]*?)<\/aside>/);
      assert.ok(box,`${where} ends with the download box`);
      has(visibleText(`</head>${box[1]}`),phrase,`${where} download box`);
    }
  }
});

test('the llms fact sheets carry the new rule',()=>{
  for(const text of [renderLlms(),renderLlmsFull()]) {
    refuse(text,'en','llms');
    has(text,'AI editing works on every plan, with no account needed.','llms');
  }
  // The account question: the key also switches Pro on in SkyCut (CXFREEWEB1 finding 1).
  has(renderLlmsFull(),'to use Pro in SkyCut','llms-full');
});
