// 核对真实页面上的标价 对比表与模型入口 不调用付款或云端模型服务
import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile,access} from 'node:fs/promises';
import {render,languages} from '../scripts/template.mjs';
import {pricing} from '../scripts/pricing.mjs';
import {prices,annualBreakdown} from '../content/pricing.js';
import {featureGroups,characterRows,localModelRows} from '../content/feature-matrix.js';
import {SITE_LANGUAGES} from './expected-languages.mjs';
import {cloudModelGroups,skyStudioApiSource,skyStudioRevision,localVoiceLanguages,localVoiceRoles,soundEffectPresets,voiceCatalogSnapshot} from '../content/ai-models.js';
const sectionOf=c=>render(c).match(/<section class="pricing\b[\s\S]*?<\/section>/)[0];
const rowOf=(html,id)=>html.match(new RegExp(`<tr data-feature="${id}">([\\s\\S]*?)<\\/tr>`))?.[1];
const accessOf=(html,id)=>[...rowOf(html,id).matchAll(/<td data-access="([^"]+)"/g)].map(m=>m[1]);
// What each language's pricing section must say: free AI editing without an account, the yearly and monthly credits, the
// Mac limit, tax, renewal, refunds and that credits are bought separately.
const expected={
  en:['AI editing is free No account needed','1,000 Sky Studio credits for each paid year','No credits included','2 Macs','exclude tax','Local taxes','Cancel auto renewal anytime','nonrefundable','required by law','purchased separately'],
  zh:['AI 剪辑免费用 不需要账号','每个付费年送 1,000 Sky Studio 积分','月付不送积分','2 台 Mac','不含税','所在地另加','随时取消自动续费','已付费用不退','法律另有规定','积分另购'],
  de:['KI-Schnitt kostenlos Kein Konto nötig','1 000 Sky Studio Credits pro bezahltem Jahr','Keine Credits enthalten','2 Macs','ohne Steuern','Lokale Steuern','jederzeit kündbar','Keine Erstattung','gesetzlich vorgeschrieben','separat gekaufte'],
  'zh-hant':['AI 剪輯免費用 不需要帳號','每個付費年送 1,000 Sky Studio 點數','月繳不送點數','2 台 Mac','以美元計','不含稅','所在地另加','隨時取消自動續訂','已付費用不退','法律另有規定','點數另購'],
  ja:['AI 編集は無料 アカウント不要','Sky Studio クレジット 1,000','クレジットは付きません','最大 2 台の Mac','米ドル','税別','地域の税金','いつでも解約できます','返金されません','法律で定められた場合','別途購入'],
  fr:['Montage par IA gratuit Sans compte','1 000 crédits Sky Studio par année payée','Aucun crédit inclus','2 Mac maximum','dollars américains','hors taxes','taxes locales','à tout moment','ne sont pas remboursables','la loi l’exige','achetés séparément'],
  tr:['Yapay zekâyla düzenleme ücretsiz Hesap\u00a0gerekmez','Ödenen her yıl için 1.000 Sky Studio kredisi','Kredi dahil değildir','en fazla 2 Mac','ABD doları','vergi hariçtir','Yerel vergiler','istediğiniz zaman iptal edin','iade edilmez','yasaların gerektirdiği','ayrıca satın alınan'],
  es:['Edición con IA gratis Sin necesidad de cuenta','1 000 créditos de Sky Studio por cada año pagado','Sin créditos incluidos','2 Macs','sin impuestos','impuestos locales','cuando quieras','no son reembolsables','la ley disponga','comprados aparte'],
};
const featureLabels={
  zh:{'model-narration':'旁白生成','model-effects':'音效生成','model-background':'图片背景去除',synth:'内置音效合成器',kokoro:'内置多语言声音合成'},
  en:{'model-narration':'Narration generation','model-effects':'Sound effect generation','model-background':'Image background removal',synth:'Built-in sound effect synth',kokoro:'Built-in multilingual voices'},
  de:{'model-narration':'Sprecherstimmen erzeugen','model-effects':'Soundeffekte erzeugen','model-background':'Bildhintergründe entfernen',synth:'Integrierter Soundeffekt-Synthesizer',kokoro:'Integrierte mehrsprachige Stimmen'},
  'zh-hant':{'model-narration':'旁白生成','model-effects':'音效生成','model-background':'圖片去背',synth:'內建音效合成器',kokoro:'內建多語言聲音合成'},
  ja:{'model-narration':'ナレーション生成','model-effects':'効果音生成','model-background':'画像の背景除去',synth:'内蔵の効果音シンセ',kokoro:'内蔵の多言語音声'},
  fr:{'model-narration':'Génération de voix off','model-effects':'Génération d’effets sonores','model-background':'Suppression de l’arrière-plan',synth:'Synthétiseur d’effets sonores intégré',kokoro:'Voix multilingues intégrées'},
  tr:{'model-narration':'Seslendirme üretimi','model-effects':'Ses efekti üretimi','model-background':'Görsel arka planını kaldırma',synth:'Yerleşik ses efekti sentezleyicisi',kokoro:'Yerleşik çok dilli sesler'},
  es:{'model-narration':'Generación de locución','model-effects':'Generación de efectos de sonido','model-background':'Eliminación del fondo de imágenes',synth:'Sintetizador de efectos de sonido integrado',kokoro:'Voces multilingües integradas'},
};
test('pricing is checked in every site language',()=>{
  for(const list of [languages,Object.keys(expected),Object.keys(featureLabels)])assert.deepEqual([...list].sort(),[...SITE_LANGUAGES].sort());
});
for(const language of SITE_LANGUAGES) {
  test(`${language}: pricing keeps real prices terms and the sole purchase destination`,async()=>{
    const {default:c}=await import(`../content/${language}.js`);
    const section=sectionOf(c),text=section.replace(/<[^>]*>/g,' ');
    for(const phrase of expected[language])assert.ok(text.includes(phrase),phrase);
    for(const term of ['Claude Code',['zh','zh-hant'].includes(language)?'Claude 桌面版':'Claude Desktop','Codex','MCP','Sky Studio'])assert.ok(text.includes(term));
    assert.doesNotMatch(text,/[。！？；，、：!?;:]|\b\d+%/);
    assert.doesNotMatch(section,/undefined|\[object Object\]|<form|dodo|iframe/i);
    const p=prices(language);
    assert.deepEqual([...section.matchAll(/<strong(?: [^>]*)?>([^<]+)<\/strong>/g)].map(m=>m[1]),[`${p.symbol}0`,`${p.symbol}${p.monthly}`,`${p.symbol}${(p.yearly/12).toFixed(2)}`]);
    const links=[...section.matchAll(/<a\b[^>]*>/g)].map(m=>m[0]);assert.equal(links.length,3);
    assert.ok(links.some(link=>link.includes('href="https://skylu.ai/download/skycut"')));
    assert.ok(links.some(link=>/href="https:\/\/skystudioai.com\/app\/skycut\/pro" target="_blank" rel="noopener noreferrer"/.test(link)));
    const free=section.match(/<article class="pricing-card pricing-free"[\s\S]*?<\/article>/)[0];
    for(const key of ['freePrice','freeSummary','freeCompare'])assert.ok(free.includes(c.pricing[key]));
    assert.match(free,/href="#pricing-comparison"/);assert.match(section,/id="pricing-comparison"/);
    if(language==='zh')assert.ok(text.includes('微信支付一次性买一年 ¥999 不会自动续费'));
    else assert.doesNotMatch(section,/微信|WeChat|[¥￥]|CNY/);
    for(const kind of ['docs','privacy','error']) {
      const page=render(c,kind);assert.ok(page.includes(`href="/${language}/#pricing"`));assert.doesNotMatch(page,/id="pricing"/);
    }
  });
  test(`${language}: each comparison row has aligned Free and Pro cells and models have explicit access and billing`,async()=>{
    const {default:c}=await import(`../content/${language}.js`);
    const section=sectionOf(c),table=section.match(/<table>[\s\S]*?<\/table>/)[0];
    const expectedRows=[...featureGroups.flatMap(g=>g.rows.map(r=>r.id)),...characterRows.map(r=>r.id),...localModelRows.map(r=>r.id),...cloudModelGroups.map(g=>`model-${g.id}`)];
    assert.deepEqual([...table.matchAll(/data-feature="([^"]+)"/g)].map(m=>m[1]),expectedRows);
    for(const id of expectedRows) {
      const row=rowOf(table,id);assert.equal((row.match(/<th scope="row"/g)||[]).length,1);assert.equal((row.match(/<td /g)||[]).length,2);
    }
    // Owner, 2026-12-11: AI editing works on every plan. Pro differs only in the watermark, Sky Studio's styles and
    // craft cards, and the yearly credits, so every other row reads the same in both columns.
    const paid=table.match(/<tbody class="comparison-advantages">([\s\S]*?)<\/tbody>/)[1];
    assert.deepEqual([...paid.matchAll(/data-feature="([^"]+)"/g)].map(m=>m[1]),['watermark','skyStudioStyles','annualCredits']);
    assert.deepEqual(featureGroups[0].rows.map(r=>r.id),['aiEditing','cloudAI'],'the table opens with AI editing on every plan');
    assert.deepEqual(accessOf(table,'aiEditing'),['included','included']);
    assert.deepEqual(accessOf(table,'cloudAI'),['cloudAI','cloudAI']);
    assert.deepEqual(accessOf(table,'watermark'),['watermarked','clean']);
    assert.deepEqual(accessOf(table,'skyStudioStyles'),['unavailable','ai']);
    assert.deepEqual(accessOf(table,'annualCredits'),['none','annualCredits']);
    for(const id of expectedRows.filter(id=>!['watermark','skyStudioStyles','annualCredits'].includes(id))) {
      const [free,pro]=accessOf(table,id);assert.equal(free,pro,`${id} reads the same on Free and Pro`);
    }
    assert.doesNotMatch(table.replace(/<tr data-feature="skyStudioStyles">[\s\S]*?<\/tr>/,''),/data-access="unavailable"/,'nothing but Sky Studio styles is locked to Pro');
    for(const id of ['characterRead','characterManage'])assert.deepEqual(accessOf(table,id),['aiNoCredits','aiNoCredits']);
    for(const id of ['characterGenerate','characterCreate','characterHeadshot'])assert.deepEqual(accessOf(table,id),['cloudAI','cloudAI']);
    for(const item of characterRows)for(const phrase of c.pricing.compare.features[item.id])assert.ok(rowOf(table,item.id).includes(phrase));
    assert.ok(table.includes(c.pricing.compare.charactersTitle));assert.ok(table.includes(c.pricing.compare.charactersNote));
    for(const id of ['imageAngle','imageUpscale']) {
      const imageRow=rowOf(table,`model-${id}`);
      assert.ok(imageRow.includes(c.pricing.compare.models[id]));assert.ok(imageRow.includes(c.pricing.compare.modelDetails[id]));
      assert.deepEqual(accessOf(table,`model-${id}`),['cloudAI','cloudAI']);
    }
    assert.match(rowOf(table,'model-imageUpscale'),/2/);assert.match(rowOf(table,'model-imageUpscale'),/4/);
    // Change Voice is the one editing row that spends credits: in the app or via AI, on both plans.
    for(const group of featureGroups.filter(g=>!['ai','pro'].includes(g.id)))for(const item of group.rows)assert.deepEqual(accessOf(table,item.id),item.id==='voiceChange'?['cloudBoth','cloudBoth']:['included','included']);
    for(const id of ['voiceLibrary','voiceChange'])for(const phrase of c.pricing.compare.features[id])assert.ok(rowOf(table,id).includes(phrase));
    for(const id of ['speech','translation'])assert.deepEqual(accessOf(table,id),['localBoth','localBoth']);
    for(const id of ['vision','shots','kokoro','synth'])assert.deepEqual(accessOf(table,id),['localAI','localAI']);
    assert.match(rowOf(table,'speech'),/macOS 26/);assert.match(rowOf(table,'translation'),/macOS 15/);
    // Upscaling, voice design and voice conversion also work from the app; every cloud model is reached through AI on any plan.
    assert.deepEqual(cloudModelGroups.filter(g=>g.inApp).map(g=>g.id),['voiceDesign','voiceChange','upscale']);
    for(const group of cloudModelGroups)assert.deepEqual(accessOf(table,`model-${group.id}`),group.inApp?['cloudBoth','cloudBoth']:['cloudAI','cloudAI']);
    for(const id of ['cloning','voiceDesign','voiceChange']) {
      const voiceRow=rowOf(table,`model-${id}`);
      assert.ok(voiceRow.includes(c.pricing.compare.models[id]));assert.ok(voiceRow.includes(c.pricing.compare.modelDetails[id]));
    }
    for(const model of cloudModelGroups.flatMap(g=>g.models))assert.ok(table.includes(model.title),model.title);
    for(const [id,label] of Object.entries(featureLabels[language]))assert.ok(rowOf(table,id).includes(`<span class="comparison-label">${label}</span>`),label);
    assert.doesNotMatch(section.replace(/<[^>]*>/g,' '),/Kokoro/i);
    assert.ok(rowOf(table,'kokoro').includes(c.pricing.compare.features.kokoro[1]));
    for(const lang of localVoiceLanguages)assert.ok(rowOf(table,'kokoro').includes(c.pricing.compare.languages[lang]));
    const synth=rowOf(table,'synth');
    assert.ok(synth.includes(c.pricing.compare.features.synth[1]));assert.ok(synth.includes(String(soundEffectPresets.length)));
    assert.doesNotMatch(synth,/<ul\b/);
    for(const preset of soundEffectPresets)assert.doesNotMatch(synth.replace(/<[^>]*>/g,' '),new RegExp(`\\b${preset}\\b`,'i'));
    assert.ok(table.includes(c.pricing.compare.access.noCredits));assert.ok(table.includes(c.pricing.compare.access.usesCredits));
    // Each cell shows the labels its access means, row by row: credits used or not, in the app or via AI (CXFREEWEB1 finding 5).
    const a=c.pricing.compare.access;
    const labelsFor={included:[],ai:[a.ai],watermarked:[a.watermarked],clean:[a.clean],none:[a.none],unavailable:[a.unavailable],
      localUI:[a.inApp,a.noCredits],localBoth:[a.both,a.noCredits],localAI:[a.ai,a.noCredits],aiNoCredits:[a.ai,a.noCredits],
      cloudAI:[a.ai,a.usesCredits],cloudUI:[a.inApp,a.usesCredits],cloudBoth:[a.both,a.usesCredits],annualCredits:[c.pricing.yearlyCredits]};
    for(const label of [a.ai,a.inApp,a.both,a.noCredits,a.usesCredits])assert.ok(label&&label.trim(),'every access label has text');
    const cells=[...table.matchAll(/<td data-access="([^"]+)">([\s\S]*?)<\/td>/g)];
    assert.equal(cells.length,expectedRows.length*2);
    for(const [,key,cell] of cells)assert.deepEqual([...cell.matchAll(/<span>([^<]*)<\/span>/g)].map(m=>m[1]),labelsFor[key].map(label=>label.replace(/&/g,'&amp;')),`${key} cell labels`);
    for(const cell of [...rowOf(table,'cloudAI').matchAll(/<td [\s\S]*?<\/td>/g)].map(m=>m[0])) {
      assert.ok(cell.includes(`<span>${a.usesCredits}</span>`),'letting AI use cloud models uses credits');assert.ok(!cell.includes(`<span>${a.noCredits}</span>`));
    }
    assert.ok(section.includes(c.pricing.compare.catalogNote));assert.doesNotMatch(table,/2 Macs?\b|2 台/);
    const cards=section.match(/<div class="pricing-grid">([\s\S]*?)<div class="pricing-comparison"/)[1];
    assert.doesNotMatch(cards,/pricing-features|data-feature=|<ul/);
  });
  test(`${language}: annual equivalents and savings come from the displayed price data while JSON-LD retains real prices`,async()=>{
    const {default:c}=await import(`../content/${language}.js`);
    const p=prices(language),section=sectionOf(c);
    const yearly=section.match(/<div class="pricing-billing pricing-yearly">[\s\S]*?<\/div>/)[0];
    assert.ok(yearly.includes(`<strong data-annual-monthly>${p.symbol}${(p.yearly/12).toFixed(2)}</strong><span>${c.pricing.month}</span>`));
    assert.ok(yearly.includes(`class="pricing-billed-yearly">${c.pricing.billedYearly} <b data-annual-total>${p.symbol}${p.yearly}</b> ${c.pricing.year}`));
    assert.ok(section.includes(`data-annual-saving>${p.symbol}${p.monthly*12-p.yearly}</b>`));
    const saving=yearly.match(/<p class="pricing-saving">([\s\S]*?)<\/p>/)[1].replace(/<[^>]*>/g,'');
    assert.equal(saving,c.pricing.saving.replace('{amount}',`${p.symbol}${p.monthly*12-p.yearly}`));
    assert.ok(yearly.indexOf('data-annual-monthly')<yearly.indexOf('pricing-billed-yearly'));
    const custom=pricing({...c,pricing:{...c.pricing,monthly:25,yearly:210}});
    assert.ok(custom.includes(`data-annual-monthly>${p.symbol}17.50</strong>`));assert.ok(custom.includes(`data-annual-saving>${p.symbol}90</b>`));
    assert.ok(custom.includes(`data-annual-total>${p.symbol}210</b>`));
    const graph=JSON.parse(render(c).match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/)[1])['@graph'];
    const offers=graph.find(node=>node['@type']==='SoftwareApplication').offers;
    assert.deepEqual(offers.map(offer=>offer.price),[0,p.monthly,p.yearly]);
    assert.deepEqual(offers.slice(1).map(offer=>offer.priceSpecification.billingDuration),['P1M','P1Y']);
  });
}
test('annual price arithmetic rounds monthly equivalents to two decimals and handles other tariffs',()=>{
  assert.deepEqual(annualBreakdown(prices('en')),{perMonth:'12.42',saving:'79'});
  assert.deepEqual(annualBreakdown(prices('zh')),{perMonth:'83.25',saving:'549'});
  assert.deepEqual(annualBreakdown({monthly:20,yearly:120}),{perMonth:'10.00',saving:'120'});
  assert.deepEqual(annualBreakdown({monthly:9.99,yearly:99.5}),{perMonth:'8.29',saving:'20.38'});
});
test('the SkyCut-only snapshot accounts for 39 catalog records, all nine image entries and the voice catalog',async()=>{
  const models=cloudModelGroups.flatMap(g=>g.models);
  assert.equal(skyStudioRevision,'86b797a9c935c3499674fce33525ab0255527745');
  assert.equal(models.length,34);assert.equal(new Set(models.map(m=>m.id)).size,34);
  assert.equal(models.reduce((sum,m)=>sum+m.kinds.length,0),39);
  // Voice models are exactly the ones in the catalog snapshot the App is checked against: same ids, kinds and titles.
  const catalog=JSON.parse(await readFile(new URL('../../'+voiceCatalogSnapshot,import.meta.url),'utf8')).models;
  const voiceKinds=['voice','voice_clone','voice_enroll','voice_design','voice_convert'];
  assert.deepEqual(models.filter(m=>m.kinds.some(kind=>voiceKinds.includes(kind))).map(m=>[m.id,m.kinds[0],m.title]).sort(),catalog.map(m=>[m.id,m.kind,m.title]).sort());
  assert.ok(models.every(m=>m.id!=='zonos2'),'the old cloning model left the catalog');
  // 2026-11-10 Sky Studio PR #245 Omni 的公开 id 换成 1.2 Veo 3.1 Pro 下架 五个共享视频模型各占文生和图生两条
  assert.deepEqual(cloudModelGroups.find(g=>g.id==='video').models.map(m=>[m.id,m.title,m.kinds.length]),[
    ['minimax-h3','Minimax H3',2],['gemini-omni-1.2-flash','Gemini Omni 1.2 Flash',2],['veo-fast','Veo 3.1 Fast',2],
    ['seedance-2-pro','Seedance 2.0 Pro',2],['seedance-2-5','Seedance 2.5',2],
    ['wan-3.0-text-to-video','Wan 3.0 Text to Video',1],['wan-3.0-image-to-video','Wan 3.0 Image to Video',1],
    ['wan-3.0-reference-to-video','Wan 3.0 Reference to Video',1],
  ]);
  assert.deepEqual(models.filter(m=>m.kinds.includes('image')).map(m=>[m.id,m.title,m.operation||null]),[
    ['seedream5-flash','Seedream 5.0 Flash',null],['nano2','Nano Banana 2',null],
    ['nano2-lite','Nano Banana 2 Lite',null],['nano-banana-pro','Nano Banana Pro',null],
    ['gpt-image-2','GPT Image 2',null],['seedream5-pro','Seedream 5.0 Pro',null],
    ['qwen-angles','Qwen Angles','camera_angle'],['image-upscale','Image Upscale','upscale'],
    ['ideogram-remove-background','Ideogram Remove Background',null],
  ]);
  assert.deepEqual(cloudModelGroups.find(g=>g.id==='upscale').models.map(m=>m.kinds),[['upscale'],['upscale']]);
  assert.ok(models.every(m=>!['pro','nano-banana','seedream5-lite','dreamina','character-import'].includes(m.id)));
  assert.deepEqual([...new Set(models.flatMap(m=>m.kinds))].sort(),['image','image_to_video','lipsync','music','sound_effect','text_to_video','upscale','voice','voice_clone','voice_convert','voice_design','voice_enroll']);
  assert.ok(models.every(m=>m.title && m.kinds.length));
});
test('features cite App sources or the pinned Character contract and local voice and sound counts match the App',async()=>{
  const rows=[...featureGroups.flatMap(g=>g.rows),...characterRows,...localModelRows];
  assert.equal(new Set(rows.map(r=>r.id)).size,rows.length);
  for(const row of rows)for(const source of row.sources) {
    if(source.startsWith('https://')) {
      const url=new URL(source);assert.equal(source.split('#')[0],skyStudioApiSource);
      assert.ok(['#saved-character-references-2026-11-07','#native-character-creation-and-management-2026-11-07'].includes(url.hash));
    } else await access(new URL('../../'+source,import.meta.url));
  }
  const roles=await readFile(new URL('../../Sources/SrtFlow/AIVoiceRole.swift',import.meta.url),'utf8');
  assert.equal((roles.match(/AIVoiceRole\(name:/g)||[]).length,localVoiceRoles);
  const languages=[...roles.match(/static let kokoroLanguages[^=]*= \[([^\]]+)\]/)[1].matchAll(/"([a-z]+)"/g)].map(m=>m[1]);
  assert.deepEqual(languages.sort(),[...localVoiceLanguages].sort());
  const synth=await readFile(new URL('../../Sources/SrtFlow/SoundEffects/SoundEffectPreset.swift',import.meta.url),'utf8');
  const cases=synth.slice(synth.indexOf('enum SoundEffectPreset'),synth.indexOf('/// 默认多长'));
  const presets=[...cases.matchAll(/case ([a-z, ]+)/g)].flatMap(m=>m[1].split(',').map(s=>s.trim()));
  assert.deepEqual(presets,soundEffectPresets);
});
