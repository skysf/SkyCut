// What each language says about the plans, word for word and in its place. Written out here and never read from the content:
// a translation that swaps two labels, changes a number or drops a condition must fail, even when the page is consistent
// with itself (Codex on PR #606, finding 4: eight such mistakes passed every test).
import test from 'node:test';
import assert from 'node:assert/strict';
import {SITE_LANGUAGES,copyOf,readable} from './expected-languages.mjs';
import {render} from '../scripts/template.mjs';
import {featureGroups,characterRows,localModelRows} from '../content/feature-matrix.js';
import {cloudModelGroups} from '../content/ai-models.js';
// labels: locked to Pro, the Free export, the Pro export, the Free plan's credits, no credits used, credits used, then where a
// feature is used: via AI, in the app or via AI. Then the two Pro cards' credit lines, who may use Pro, the prices in the
// answer on costs, when an account is needed, and the fallback to one-click Connect.
const FACTS={
  en:{labels:['Requires Pro','Sky Studio watermark','No watermark','No credits included','No credits used','Uses credits','Via AI','In the app or via AI'],
    monthly:'No credits included',yearly:'1,000 Sky Studio credits for each paid year',devices:'Pro is for one person on up to 2 Macs',cost:'Pro is $19 a month or $149 a year',
    account:'AI editing works without an account You need one to buy and use Pro and for Sky Studio services',paste:'You can also paste a key instead.'},
  zh:{labels:['需要 Pro','带 Sky Studio 水印','无水印','不赠送积分','不扣积分','消耗积分','让 AI 调用','界面或 AI'],
    monthly:'月付不送积分',yearly:'每个付费年送 1,000 Sky Studio 积分',devices:'Pro 一个账号一人使用 最多 2 台 Mac',cost:'Pro 每月 ¥129 或每年 ¥999',
    account:'传统手工剪辑和 AI 自动剪辑都不需要账号 购买和使用 Pro 以及使用 Sky Studio 的服务时才需要',paste:'也可以点「改为粘贴密钥」。'},
  'zh-hant':{labels:['需要 Pro','帶 Sky Studio 浮水印','無浮水印','不送點數','不扣點數','使用點數','透過 AI','App 裡或透過 AI'],
    monthly:'月繳不送點數',yearly:'每個付費年送 1,000 Sky Studio 點數',devices:'Pro 限一人使用 最多 2 台 Mac',cost:'Pro 每月 $19 或每年 $149 以美元計',
    account:'傳統手動剪輯和 AI 自動剪輯都不需要帳號 購買和使用 Pro 以及使用 Sky Studio 的服務時才需要',paste:'也可以按「改为粘贴密钥」（Paste a key instead）貼上金鑰。'},
  es:{labels:['Requiere Pro','Marca de agua de Sky Studio','Sin marca de agua','Sin créditos incluidos','Sin consumir créditos','Consume créditos','Mediante IA','En la app o mediante IA'],
    monthly:'Sin créditos incluidos',yearly:'1 000 créditos de Sky Studio por cada año pagado',devices:'Pro es para una persona en hasta 2 Macs',cost:'Pro cuesta $19 al mes o $149 al año',
    account:'La edición con IA funciona sin cuenta La necesitas para comprar y usar Pro y para los servicios de Sky Studio',paste:'También puedes elegir Pegar una clave.'},
  ja:{labels:['Pro が必要','Sky Studio の透かし入り','透かしなし','クレジットは付きません','クレジット不要','クレジットを使用','AI を通して','アプリからも AI からも'],
    monthly:'クレジットは付きません',yearly:'1 年分の支払いごとに Sky Studio クレジット 1,000',devices:'Pro は 1 人用で 最大 2 台の Mac で使えます',cost:'Pro は月額 $19 または年額 $149 米ドルです',
    account:'AI 編集もアカウントなしで使えます Pro の購入と利用 そして Sky Studio のサービスにはアカウントが必要です',paste:'代わりに「Paste a key instead」からキーを貼り付けることもできます。'},
  fr:{labels:['Pro requis','Filigrane Sky Studio','Sans filigrane','Aucun crédit inclus','Aucun crédit consommé','Consomme des crédits','Par l’IA','Dans l’app ou par l’IA'],
    monthly:'Aucun crédit inclus',yearly:'1 000 crédits Sky Studio par année payée',devices:'Pro est prévu pour une personne sur 2 Mac maximum',cost:'Pro coûte $19 par mois ou $149 par an',
    account:'Le montage par IA fonctionne sans compte Il vous en faut un pour acheter et utiliser Pro et pour les services Sky Studio',paste:'Vous pouvez aussi coller une clé avec « Paste a key instead ».'},
  tr:{labels:['Pro gerekir','Sky Studio filigranı','Filigransız','Kredi dahil değil','Kredi harcamaz','Kredi harcar','Yapay zekâ ile','Uygulamada veya yapay zekâ ile'],
    monthly:'Kredi dahil değildir',yearly:'Ödenen her yıl için 1.000 Sky Studio kredisi',devices:'Pro tek kişi içindir ve en fazla 2 Mac’te kullanılabilir',cost:'Pro ayda $19 veya yılda $149',
    account:'Yapay zekâyla düzenleme hesapsız çalışır Hesap yalnızca Pro’yu satın almak ve kullanmak ile Sky Studio hizmetlerinden yararlanmak için gerekir',paste:'Bunun yerine “Paste a key instead” ile bir anahtar da yapıştırabilirsiniz.'},
  de:{labels:['Erfordert Pro','Sky Studio Wasserzeichen','Ohne Wasserzeichen','Keine Credits enthalten','Ohne Credits','Nutzt Credits','Über KI','In der App oder über KI'],
    monthly:'Keine Credits enthalten',yearly:'1 000 Sky Studio Credits pro bezahltem Jahr',devices:'Pro gilt für eine Person auf bis zu 2 Macs',cost:'Pro kostet $19 im Monat oder $149 im Jahr',
    account:'KI-Schnitt funktioniert ohne Konto Du brauchst eines für Kauf und Nutzung von Pro und für Sky Studio Dienste',paste:'Du kannst stattdessen auch einen Key einfügen („Paste a key instead“).'},
};
const plain=html=>html.replace(/<[^>]+>/g,' ').replace(/&#39;/g,"'").replace(/&quot;/g,'"').replace(/&amp;/g,'&').replace(/[  ]+/g,' ').trim();
const same=text=>text.replaceAll(' ',' ');

test('the plan facts are written out for every site language',()=>assert.deepEqual(Object.keys(FACTS).sort(),[...SITE_LANGUAGES].sort()));

for(const language of SITE_LANGUAGES) {
  const facts=FACTS[language];
  test(`${language}: every cell of the comparison says what its plan and feature mean, in this language's words`,async()=>{
    const page=readable(render(await copyOf(language)));
    const [locked,watermark,clean,noneIncluded,free,paid,ai,both]=facts.labels;
    const cellsOf=id=>[...page.match(new RegExp(`<tr data-feature="${id}">([\\s\\S]*?)</tr>`))[1].matchAll(/<td data-access="[^"]+">([\s\S]*?)<\/td>/g)]
      .map(([,cell])=>({labels:[...cell.matchAll(/<span>([^<]*)<\/span>/g)].map(match=>plain(match[1])),spoken:plain(cell.match(/aria-label="([^"]*)"/)[1])}));
    const both2=labels=>[labels,labels];
    const want={watermark:[[watermark],[clean]],skyStudioStyles:[[locked],[ai]],annualCredits:[[noneIncluded],[same(facts.yearly)]],
      cloudAI:both2([ai,paid]),characterRead:both2([ai,free]),characterManage:both2([ai,free]),
      characterGenerate:both2([ai,paid]),characterCreate:both2([ai,paid]),characterHeadshot:both2([ai,paid]),voiceChange:both2([both,paid]),
      speech:both2([both,free]),translation:both2([both,free]),vision:both2([ai,free]),shots:both2([ai,free]),kokoro:both2([ai,free]),synth:both2([ai,free])};
    for(const group of cloudModelGroups)want[`model-${group.id}`]=both2([group.inApp?both:ai,paid]);
    const rows=[...featureGroups.flatMap(group=>group.rows),...characterRows,...localModelRows].map(row=>row.id).concat(cloudModelGroups.map(group=>`model-${group.id}`));
    for(const id of rows)assert.deepEqual(cellsOf(id).map(cell=>cell.labels),want[id]??[[],[]],id);
    // The cross of the Free column is read out as what is missing, never as "included".
    assert.deepEqual(['watermark','skyStudioStyles','annualCredits'].map(id=>cellsOf(id)[0].spoken),[watermark,locked,noneIncluded]);
    assert.equal(new Set(facts.labels).size,facts.labels.length,'no two labels read the same');
  });

  test(`${language}: the cards, the terms, the answers and the setup guide state price, credits, seats and account in their own place`,async()=>{
    const copy=await copyOf(language),page=readable(render(copy));
    const credits=page.match(/<div class="pricing-billing ">[\s\S]*?<p class="pricing-credits">([^<]*)<\/p>[\s\S]*?<div class="pricing-billing pricing-yearly">[\s\S]*?<p class="pricing-credits">([^<]*)<\/p>/);
    assert.deepEqual(credits.slice(1).map(plain),[facts.monthly,same(facts.yearly)],'the monthly card, then the yearly one');
    assert.equal(plain(page.match(/<p class="pricing-devices">([^<]*)<\/p>/)[1]),facts.devices);
    const answers=[...page.matchAll(/<details><summary>[\s\S]*?<\/summary><p>([\s\S]*?)<\/p><\/details>/g)].map(match=>plain(match[1]));
    const cost=answers.filter(answer=>/[$¥]/.test(answer));
    assert.equal(cost.length,1,'one answer gives prices');assert.ok(cost[0].includes(facts.cost),cost[0]);
    assert.deepEqual(cost[0].match(/[$¥][\d.,]+/g),facts.cost.match(/[$¥][\d.,]+/g),'and no other amount');
    assert.equal(answers.filter(answer=>answer.includes(facts.account)).length,1,'when an account is needed: to buy Pro, to use it, and for Sky Studio services');
    const steps=[...readable(render(copy,'docs')).matchAll(/<article><span class="step-number">\d<\/span><div><h2>[\s\S]*?<\/h2><p>([\s\S]*?)<\/p>/g)].map(match=>plain(match[1]));
    assert.equal(steps.length,4);assert.ok(steps[2].includes(facts.paste),'step 3 keeps the fallback to one-click Connect');
  });
}
