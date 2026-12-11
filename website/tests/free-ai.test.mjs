// Owner, 2026-12-11: AI editing works on every plan with no account and there is no trial.
// SkyCut Pro removes the export watermark and adds Sky Studio's editing styles and craft cards.
// Every public page in every language says so, and none still says the old rule.
import test from 'node:test';
import assert from 'node:assert/strict';
import {render,languages} from '../scripts/template.mjs';
import {renderGuide,renderGuideHub} from '../scripts/guide-page.mjs';
import {renderLlms,renderLlmsFull} from '../scripts/llms.mjs';
import {guides} from '../content/guides/index.js';
import {guideCopy} from '../content/guide-copy.js';
import {shellCopy} from '../content/guide-shell.js';
import {GUIDE_LANGUAGES} from '../scripts/site-config.mjs';

const visibleText=html=>html.split('</head>')[1].replace(/<[^>]+>/g,' ').replace(/&#39;/g,"'").replace(/&amp;/g,'&').replace(/&quot;/g,'"').replace(/\s+/g,' ');
// What the old rule looked like in each language: a trial, or AI editing tied to Pro, a key or an entitlement.
// `Requires Pro` alone stays allowed: Sky Studio's styles and the watermark-free export are Pro.
// zh never says 「所有版本 / 任何版本 / 两个版本」 for the plans: it reads as "every software version" (owner, 2026-12-11).
const oldRule={
  en:[/\btrial\b/i,/\bAI (editing|control)\b[^.;]{0,40}\b(needs?|requires?) (SkyCut )?Pro\b/i,/\bAI (editing|control)\b[^.;]{0,20}\b(is part of|is a) (SkyCut )?Pro\b/i,/\bPro (adds|lets|includes)\b[^.;]{0,40}\bAI\b/i,
    /through AI requires Pro/i,/\b(entitlement|Sky Studio access)\b/i],
  zh:[/体验期|Pro 体验|7 天/,/所有版本|任何版本|两个版本/,/AI ?剪辑(需要|属于|是) ?(SkyCut )?Pro/,/让 (Claude|Codex|AI)[^。，；]{0,12}需要 (SkyCut )?Pro/,/有 SkyCut Pro 的话/,
    /通过 AI 调用工具需要 Pro/,/(需要|取决于)[^。]{0,12}授权/],
  'zh-hant':[/試用|7 天/,/AI ?剪輯(需要|屬於|是) ?(SkyCut )?Pro/,/讓 (Claude|Codex|AI)[^。，；]{0,12}需要 (SkyCut )?Pro/,/AI 透過 MCP 操作需要 Pro/,/有 SkyCut Pro 的話/],
  ja:[/トライアル|7 日間/,/AI[^。、]{0,30}Pro (が必要|の機能)/,/AI 編集は Pro/,/SkyCut Pro (なら|では)[^。]{0,20}(Claude|Codex|助手|AI)/],
  de:[/Pro-Test|7 Tage Pro|7-tägig/,/KI[^.]{0,40}(gehört zu|ist eine) Pro/,/erfordern Pro/,/Freischaltung/],
  es:[/prueba de (Pro|7 días)/,/(forma parte de|una función de) Pro/,/mediante IA requiere Pro/,/autorización de Sky Studio/],
};
const refuse=(text,language,where)=>{for(const pattern of oldRule[language])assert.doesNotMatch(text,pattern,`${where} still states the old rule`);};

test('the homepage, docs and privacy pages carry the new rule in all four languages',async()=>{
  for(const language of languages) {
    const {default:copy}=await import(`../content/${language}.js`);
    for(const kind of ['','docs','privacy'])refuse(visibleText(render(copy,kind)),language,`/${language}/${kind}`);
    const home=visibleText(render(copy));
    assert.ok(home.includes(copy.pricing.aiNote),`${language} pricing says AI editing is on every plan`);
    assert.ok(copy.pricing.compare.groups.ai,`${language} comparison opens with AI editing on every plan`);
  }
});

test('every guide and guide hub in every language carries the new rule',async()=>{
  for(const language of GUIDE_LANGUAGES) {
    const shell=await shellCopy(language);
    const written=guides.filter(guide=>guide.languages[language]);
    if(written.length)refuse(visibleText(renderGuideHub(shell)),language,`/${language}/guides/`);
    for(const guide of written) {
      const text=visibleText(renderGuide(shell,guide));
      refuse(text,language,`/${language}/guides/${guide.slug}/`);
      assert.ok(text.includes(guideCopy[language].ctaBody),`${guide.slug} ${language} ends with the new download box`);
    }
  }
});

test('the llms fact sheets carry the new rule',()=>{
  for(const text of [renderLlms(),renderLlmsFull()]) {
    refuse(text,'en','llms');
    assert.ok(text.includes('AI editing works on every plan, with no account needed.'));
  }
});
