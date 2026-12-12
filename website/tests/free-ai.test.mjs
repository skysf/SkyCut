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
import {GUIDE_LANGUAGES} from '../scripts/site-config.mjs';
import {SITE_LANGUAGES,copyOf} from './expected-languages.mjs';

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
    /AI ?(自動)?剪輯[^。；，]{0,6}(?<!不)需要[^。；，]{0,12}(帳號|金鑰|密鑰|密钥|Key)/,/(建立|填入)[^。]{0,8}(Key|金鑰|密鑰)/],
  ja:[/トライアル|7 日間/,/AI[^。、]{0,30}Pro (が必要|の機能)/,/AI 編集は Pro/,/SkyCut Pro (なら|では)[^。]{0,20}(Claude|Codex|助手|AI)/,
    /AI 編集[^。]{0,20}(アカウント|キー)[^。]{0,8}(が必要|必須)/,/キーを(入力|作成)/],
  de:[/Pro-Test|7 Tage Pro|7-tägig/,/KI[^.]{0,40}(gehört zu|ist eine) Pro/,/erfordern Pro/,/Freischaltung/,
    /KI-Schnitt[^.]{0,40}(braucht|erfordert|benötigt)[^.]{0,20}(Konto|Key)/,/Key (eintragen|erstellen)|erstelle einen Key/],
  es:[/prueba de (Pro|7 días)/,/(forma parte de|una función de) Pro/,/mediante IA requiere Pro/,/autorización de Sky Studio/,
    /edición con IA[^.]{0,40}(?<!no )(necesita|requiere)[^.]{0,20}(cuenta|key)/i,/(crea|añade) (una|tu) key/i],
  fr:[/\bessai (gratuit|Pro|de \d+ jours)|\b7 jours\b/i,/montage par IA[^.;]{0,40}\b(nécessite|demande|requiert|exige) (SkyCut )?Pro\b/i,/montage par IA[^.;]{0,20}\b(fait partie de|est une fonction de) (SkyCut )?Pro\b/i,/\bPro (ajoute|permet|inclut)[^.;]{0,40}\bmontage par IA\b/i,/avec SkyCut Pro[^.;]{0,20}\b(Claude|Codex|l’IA)\b/i,
    /montage par IA[^.;]{0,40}(?<!\bne )\b(demande|nécessite|requiert|exige)[^.;]{0,20}\b(compte|clé)/i,/\b(créez|ajoutez|saisissez) (une|votre) clé/i],
  tr:[/deneme sürümü|\b7 gün/i,/yapay zekâyla düzenleme[^.;]{0,30}Pro(’ya|’yu)? (gerektirir|gerekir|gerekli)/i,/yapay zekâyla düzenleme[^.;]{0,20}Pro(’nun)? (bir )?(özelliğidir|parçasıdır)/i,/Pro[^.;]{0,20}yapay zekâyla düzenlemeyi (ekler|açar|içerir)/i,
    /yapay zekâyla düzenleme[^.;]{0,30}(hesap|hesabı|anahtar|anahtarı) (gerektirir|gerekir|gereklidir|şarttır)/i,/(anahtar oluşturun|anahtarınızı girin)/i],
};
// These site pages never carried the old rule, so nothing in history shows that their patterns fire: these sentences say it
// the way an old page would have, and each must be refused.
const oldSentences={
  'zh-hant':['AI 剪輯需要 Sky Studio 金鑰','AI 剪輯需要 Pro','讓 Claude 剪片需要 Pro','AI 透過 MCP 操作需要 Pro','有 SkyCut Pro 的話 Claude 會替你剪','新帳號享 7 天試用','先建立一把金鑰'],
  fr:['Un essai gratuit de 7 jours commence à la première connexion','Le montage par IA nécessite Pro','Le montage par IA fait partie de SkyCut Pro','Pro ajoute le montage par IA et retire le filigrane','Avec SkyCut Pro, Claude monte pour vous',
    'Le montage par IA demande un compte Sky Studio','Le montage par IA nécessite une clé','Créez une clé dans Sky Studio'],
  tr:['7 günlük deneme sürümü ilk bağlantıda başlar','Yapay zekâyla düzenleme için Pro gerekir','Yapay zekâyla düzenleme Pro özelliğidir','Pro, yapay zekâyla düzenlemeyi ekler',
    'Yapay zekâyla düzenleme için Sky Studio hesabı gerekir','Sky Studio’da bir anahtar oluşturun'],
};
const refuse=(text,language,where)=>{for(const pattern of oldRule[language])assert.doesNotMatch(text,pattern,`${where} still states the old rule`);};

// The new rule as each site language says it: the pricing badge, the FAQ answer on AI editing, docs step 3 (free AI
// editing, then how to connect Sky Studio in one click) and the home description (search results and every page's
// SoftwareApplication node).
const siteContract={
  en:{badge:'AI editing is free No account needed',faq:'It works on every plan and needs no account',docs:'AI editing is free and needs no Sky Studio account or key',connect:'click Connect Sky Studio in Settings → Sky Studio; in the browser, sign in, enter the code from SkyCut and click Allow',description:'AI editing is free.'},
  zh:{badge:'AI 剪辑免费用 不需要账号',faq:'免费版也能用 不需要账号',docs:'AI 剪辑免费用，不需要 Sky Studio 账号',connect:'在「设置 → Sky Studio」点「连接 Sky Studio」，在打开的浏览器里登录，输入 SkyCut 给的码，点「允许」',description:'包含 AI 剪辑'},
  de:{badge:'KI-Schnitt kostenlos Kein Konto nötig',faq:'Das geht in jedem Tarif und ohne Konto',docs:'Für den KI-Schnitt brauchst du weder ein Sky Studio-Konto noch einen Key',connect:'klicke unter Einstellungen → Sky Studio auf „Connect Sky Studio“, melde dich im Browser an, gib den Code aus SkyCut ein und klicke auf „Allow“',description:'KI-Schnitt kostenlos.'},
  'zh-hant':{badge:'AI 剪輯免費用 不需要帳號',faq:'免費版也能用 不需要帳號',docs:'AI 剪輯免費用，不需要 Sky Studio 帳號，也不需要金鑰',connect:'在「设置 → Sky Studio」（Settings → Sky Studio）按「连接 Sky Studio」（Connect Sky Studio），在打開的瀏覽器裡登入，輸入 SkyCut 給的碼，按「允許」',description:'包含 AI 剪輯'},
  ja:{badge:'AI 編集は無料 アカウント不要',faq:'どのプランでも使え アカウントは不要です',docs:'AI 編集は無料で、Sky Studio のアカウントもキーも要りません',connect:'「Settings → Sky Studio」で「Connect Sky Studio」を押します。開いたブラウザでログインし、SkyCut に表示されたコードを入力して「許可」を押します',description:'AI 編集は無料です。'},
  fr:{badge:'Montage par IA gratuit Sans compte',faq:'Cela fonctionne avec toutes les formules et sans compte',docs:'Le montage par IA est gratuit et ne demande ni compte ni clé Sky Studio',connect:'cliquez sur « Connect Sky Studio » dans Settings → Sky Studio ; dans le navigateur, connectez-vous, saisissez le code affiché par SkyCut et cliquez sur « Autoriser »',description:'Montage par IA gratuit.'},
  tr:{badge:'Yapay zekâyla düzenleme ücretsiz Hesap gerekmez',faq:'Her planda çalışır ve hesap gerektirmez',docs:'Yapay zekâyla düzenleme ücretsizdir; Sky Studio hesabı da anahtar da gerekmez',connect:'“Settings → Sky Studio” bölümünde “Connect Sky Studio” düğmesine tıklayın; tarayıcıda oturum açın, SkyCut’ın gösterdiği kodu girin ve “İzin ver” düğmesine tıklayın',description:'Yapay zekâyla düzenleme ücretsiz.'},
  es:{badge:'Edición con IA gratis Sin necesidad de cuenta',faq:'Funciona en todos los planes y sin cuenta',docs:'La edición con IA no necesita cuenta ni Key de Sky Studio',connect:'haz clic en Conectar Sky Studio en Ajustes → Sky Studio; en el navegador, inicia sesión, escribe el código de SkyCut y haz clic en Permitir',description:'La edición con IA es gratis.'},
};
// The guide download box in each guide language.
const guideContract={
  en:'AI editing works on every plan with no account needed',zh:'AI 剪辑免费用，不需要账号','zh-hant':'AI 剪輯在所有方案都能用，不需要帳號',
  ja:'AI 編集はどのプランでもアカウントなしで使えます',de:'KI-Schnitt funktioniert in jedem Tarif ohne Konto',es:'la edición con IA funciona en todos los planes, sin necesidad de cuenta',
};

test('the patterns for a language that never stated the old rule do refuse it',()=>{
  assert.deepEqual(Object.keys(oldRule).sort(),[...SITE_LANGUAGES].sort());
  for(const [language,sentences] of Object.entries(oldSentences)) {
    for(const sentence of sentences)assert.throws(()=>refuse(sentence,language,'sample'),/still states the old rule/,`${language}: ${sentence}`);
    for(const pattern of oldRule[language])assert.ok(sentences.some(sentence=>pattern.test(sentence)),`${language}: no sample fires ${pattern}`);
  }
});

test('the homepage, docs and privacy pages carry the new rule in every language, visible and in JSON-LD',async()=>{
  assert.deepEqual(Object.keys(siteContract).sort(),[...SITE_LANGUAGES].sort());assert.deepEqual(languages,SITE_LANGUAGES);
  for(const language of SITE_LANGUAGES) {
    const copy=await copyOf(language);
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
    const shell=await copyOf(language),phrase=guideContract[language];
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
