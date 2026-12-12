// What each language says about the plans, word for word and in its place. Written out here and never read from the content:
// a translation that swaps two labels, cards or answers, changes a number or drops a condition must fail, even when the page
// is consistent with itself (Codex on PR #606: first eight, then eight more such mistakes passed every test).
import test from 'node:test';
import assert from 'node:assert/strict';
import {SITE_LANGUAGES,copyOf,readable} from './expected-languages.mjs';
import {render} from '../scripts/template.mjs';
import {featureGroups,characterRows,localModelRows} from '../content/feature-matrix.js';
import {cloudModelGroups} from '../content/ai-models.js';
import {icon} from '../src/icons.js';
// columns: the head of the comparison. labels: included, locked to Pro, the Free export, the Pro export, the Free plan's
// credits, no credits used, credits used, then where a feature is used: via AI, in the app or via AI.
// free, monthly, yearly: the three price cards, line by line. buy, devices: how to buy Pro and who may use it.
// cost, account: the question, then what its answer says. connect, paste: step 3 of the setup guide, what Connect is for and
// the fallback to it.
const FACTS={
  en:{columns:['Feature','Free','Pro'],labels:['Included','Requires Pro','Sky Studio watermark','No watermark','No credits included','No credits used','Uses credits','Via AI','In the app or via AI'],
    free:['Free','$0 Free forever'],monthly:['Monthly','$19 / month','No credits included'],yearly:['Yearly','$12.42 / month','Billed yearly $149 / year','1,000 Sky Studio credits for each paid year'],
    buy:'Sign in to Sky Studio to purchase',devices:'Pro is for one person on up to 2 Macs',
    cost:['How much does it cost','Pro is $19 a month or $149 a year'],
    account:['Do I need a Sky Studio account','Not to edit AI editing works without an account You need one to buy and use Pro and for Sky Studio services'],
    connect:'To use Pro on this Mac or any Sky Studio service, click Connect Sky Studio',paste:'You can also paste a key instead.'},
  zh:{columns:['功能','免费版','Pro'],labels:['包含','需要 Pro','带 Sky Studio 水印','无水印','不赠送积分','不扣积分','消耗积分','让 AI 调用','界面或 AI'],
    free:['免费版','¥0 永久免费'],monthly:['月付','¥129 / 月','月付不送积分'],yearly:['年付','¥83.25 / 月','按年付费 ¥999 / 年','每个付费年送 1,000 Sky Studio 积分'],
    buy:'登录 Sky Studio 后购买',devices:'Pro 一个账号一人使用 最多 2 台 Mac',
    cost:['多少钱','Pro 每月 ¥129 或每年 ¥999'],
    account:['需要 Sky Studio 账号吗','传统手工剪辑和 AI 自动剪辑都不需要账号 购买和使用 Pro 以及使用 Sky Studio 的服务时才需要'],
    connect:'要在这台 Mac 上用 Pro，或使用 Sky Studio 的任何服务，在「设置 → Sky Studio」点「连接 Sky Studio」',paste:'也可以点「改为粘贴密钥」。'},
  'zh-hant':{columns:['功能','免費版','Pro'],labels:['包含','需要 Pro','帶 Sky Studio 浮水印','無浮水印','不送點數','不扣點數','使用點數','透過 AI','App 裡或透過 AI'],
    free:['免費版','$0 永久免費'],monthly:['月繳','$19 / 月','月繳不送點數'],yearly:['年繳','$12.42 / 月','按年付費 $149 / 年','每個付費年送 1,000 Sky Studio 點數'],
    buy:'登入 Sky Studio 後購買',devices:'Pro 限一人使用 最多 2 台 Mac',
    cost:['要多少錢','Pro 每月 $19 或每年 $149 以美元計'],
    account:['需要 Sky Studio 帳號嗎','傳統手動剪輯和 AI 自動剪輯都不需要帳號 購買和使用 Pro 以及使用 Sky Studio 的服務時才需要'],
    connect:'要在這台 Mac 上用 Pro，或使用 Sky Studio 的任何服務，在「设置 → Sky Studio」（Settings → Sky Studio）按「连接 Sky Studio」',paste:'也可以按「改为粘贴密钥」（Paste a key instead）貼上金鑰。'},
  es:{columns:['Función','Gratis','Pro'],labels:['Incluido','Requiere Pro','Marca de agua de Sky Studio','Sin marca de agua','Sin créditos incluidos','Sin consumir créditos','Consume créditos','Mediante IA','En la app o mediante IA'],
    free:['Gratis','$0 Gratis para siempre'],monthly:['Mensual','$19 / mes','Sin créditos incluidos'],yearly:['Anual','$12.42 / mes','Facturado anualmente $149 / año','1 000 créditos de Sky Studio por cada año pagado'],
    buy:'Inicia sesión en Sky Studio para comprar',devices:'Pro es para una persona en hasta 2 Macs',
    cost:['Cuánto cuesta','Pro cuesta $19 al mes o $149 al año'],
    account:['Necesito una cuenta de Sky Studio','No para editar La edición con IA funciona sin cuenta La necesitas para comprar y usar Pro y para los servicios de Sky Studio'],
    connect:'Para usar Pro en este Mac o cualquier servicio de Sky Studio, haz clic en Conectar Sky Studio',paste:'También puedes elegir Pegar una clave.'},
  ja:{columns:['機能','無料版','Pro'],labels:['使えます','Pro が必要','Sky Studio の透かし入り','透かしなし','クレジットは付きません','クレジット不要','クレジットを使用','AI を通して','アプリからも AI からも'],
    free:['無料版','$0 ずっと無料'],monthly:['月払い','$19 / 月','クレジットは付きません'],yearly:['年払い','$12.42 / 月','年額一括 $149 / 年','1 年分の支払いごとに Sky Studio クレジット 1,000'],
    buy:'Sky Studio にログインして購入',devices:'Pro は 1 人用で 最大 2 台の Mac で使えます',
    cost:['料金はいくらですか','Pro は月額 $19 または年額 $149 米ドルです'],
    account:['Sky Studio のアカウントは必要ですか','編集だけなら不要です AI 編集もアカウントなしで使えます Pro の購入と利用 そして Sky Studio のサービスにはアカウントが必要です'],
    connect:'この Mac で Pro を使うとき、または Sky Studio のサービスを使うときは、「Settings → Sky Studio」で「Connect Sky Studio」を押します',paste:'代わりに「Paste a key instead」からキーを貼り付けることもできます。'},
  fr:{columns:['Fonction','Gratuit','Pro'],labels:['Inclus','Pro requis','Filigrane Sky Studio','Sans filigrane','Aucun crédit inclus','Aucun crédit consommé','Consomme des crédits','Par l’IA','Dans l’app ou par l’IA'],
    free:['Gratuit','$0 Gratuit pour toujours'],monthly:['Mensuel','$19 / mois','Aucun crédit inclus'],yearly:['Annuel','$12.42 / mois','Facturé à l’année $149 / an','1 000 crédits Sky Studio par année payée'],
    buy:'Connectez-vous à Sky Studio pour acheter',devices:'Pro est prévu pour une personne sur 2 Mac maximum',
    cost:['Combien coûte SkyCut','Pro coûte $19 par mois ou $149 par an'],
    account:['Me faut-il un compte Sky Studio','Pas pour monter Le montage par IA fonctionne sans compte Il vous en faut un pour acheter et utiliser Pro et pour les services Sky Studio'],
    connect:'Pour utiliser Pro sur ce Mac ou un service Sky Studio, cliquez sur « Connect Sky Studio »',paste:'Vous pouvez aussi coller une clé avec « Paste a key instead ».'},
  tr:{columns:['Özellik','Ücretsiz','Pro'],labels:['Dahil','Pro gerekir','Sky Studio filigranı','Filigransız','Kredi dahil değil','Kredi harcamaz','Kredi harcar','Yapay zekâ ile','Uygulamada veya yapay zekâ ile'],
    free:['Ücretsiz','$0 Her zaman ücretsiz'],monthly:['Aylık','$19 / ay','Kredi dahil değildir'],yearly:['Yıllık','$12.42 / ay','Yıllık faturalandırılır $149 / yıl','Ödenen her yıl için 1.000 Sky Studio kredisi'],
    buy:'Satın almak için Sky Studio’da oturum açın',devices:'Pro tek kişi içindir ve en fazla 2 Mac’te kullanılabilir',
    cost:['Ne kadar','Pro ayda $19 veya yılda $149'],
    account:['Sky Studio hesabı gerekli mi','Düzenlemek için gerekmez Yapay zekâyla düzenleme hesapsız çalışır Pro’yu satın almak ve kullanmak için hesap gerekir Sky Studio hizmetleri için de gerekir'],
    connect:'Bu Mac’te Pro’yu ya da herhangi bir Sky Studio hizmetini kullanmak için “Settings → Sky Studio” bölümünde “Connect Sky Studio” düğmesine tıklayın',paste:'Bunun yerine “Paste a key instead” ile bir anahtar da yapıştırabilirsiniz.'},
  de:{columns:['Funktion','Kostenlos','Pro'],labels:['Enthalten','Erfordert Pro','Sky Studio Wasserzeichen','Ohne Wasserzeichen','Keine Credits enthalten','Ohne Credits','Nutzt Credits','Über KI','In der App oder über KI'],
    free:['Kostenlos','$0 Für immer kostenlos'],monthly:['Monatlich','$19 / Monat','Keine Credits enthalten'],yearly:['Jährlich','$12.42 / Monat','Jährliche Abrechnung $149 / Jahr','1 000 Sky Studio Credits pro bezahltem Jahr'],
    buy:'Zum Kauf bei Sky Studio anmelden',devices:'Pro gilt für eine Person auf bis zu 2 Macs',
    cost:['Was kostet SkyCut','Pro kostet $19 im Monat oder $149 im Jahr'],
    account:['Brauche ich ein Sky Studio-Konto','Nicht zum Schneiden KI-Schnitt funktioniert ohne Konto Du brauchst eines für Kauf und Nutzung von Pro und für Sky Studio Dienste'],
    connect:'Um Pro auf diesem Mac oder einen Sky Studio-Dienst zu nutzen, klicke unter Einstellungen → Sky Studio auf „Connect Sky Studio“',paste:'Du kannst stattdessen auch einen Key einfügen („Paste a key instead“).'},
};
// Text as a reader gets it: no tags, one kind of space.
const plain=html=>readable(html).replace(/<[^>]+>/g,' ').replace(/&#39;/g,"'").replace(/&quot;/g,'"').replace(/&amp;/g,'&').replace(/[\s ]+/g,' ').trim();
const one=(html,pattern,what)=>{const found=[...html.matchAll(pattern)];assert.equal(found.length,1,`exactly one ${what}`);return found[0];};

test('the plan facts are written out for every site language',()=>assert.deepEqual(Object.keys(FACTS).sort(),[...SITE_LANGUAGES].sort()));

for(const language of SITE_LANGUAGES) {
  const facts=FACTS[language];
  test(`${language}: every cell of the comparison stands under its plan and says what it means, read or heard`,async()=>{
    const table=one(render(await copyOf(language)),/<table>([\s\S]*?)<\/table>/g,'comparison table')[1];
    assert.deepEqual([...one(table,/<thead>([\s\S]*?)<\/thead>/g,'table head')[1].matchAll(/<th[^>]*>([\s\S]*?)<\/th>/g)].map(match=>plain(match[1])),facts.columns);
    const [included,locked,watermark,clean,noneIncluded,free,paid,ai,both]=facts.labels,credits=facts.yearly.at(-1);
    assert.equal(new Set(facts.labels).size,facts.labels.length,'no two labels read the same');
    // A cell: a tick or a cross, how that is read out, and the labels under it.
    const tick=(...labels)=>['tick',included,...labels],cross=label=>['cross',label,label],same=cell=>[cell,cell];
    const want={watermark:[cross(watermark),tick(clean)],skyStudioStyles:[cross(locked),tick(ai)],annualCredits:[cross(noneIncluded),tick(credits)],
      cloudAI:same(tick(ai,paid)),characterRead:same(tick(ai,free)),characterManage:same(tick(ai,free)),
      characterGenerate:same(tick(ai,paid)),characterCreate:same(tick(ai,paid)),characterHeadshot:same(tick(ai,paid)),voiceChange:same(tick(both,paid)),
      speech:same(tick(both,free)),translation:same(tick(both,free)),vision:same(tick(ai,free)),shots:same(tick(ai,free)),kokoro:same(tick(ai,free)),synth:same(tick(ai,free))};
    for(const group of cloudModelGroups)want[`model-${group.id}`]=same(tick(group.inApp?both:ai,paid));
    const rows=[...featureGroups.flatMap(group=>group.rows),...characterRows,...localModelRows].map(row=>row.id).concat(cloudModelGroups.map(group=>`model-${group.id}`));
    for(const id of rows) {
      const row=one(table,new RegExp(`<tr data-feature="${id}">([\\s\\S]*?)</tr>`,'g'),id)[1];
      const cells=[...row.matchAll(/<td data-access="[^"]+">([\s\S]*?)<\/td>/g)].map(([,cell])=>[cell.includes(icon('check'))?'tick':cell.includes(icon('close'))?'cross':'neither',plain(cell.match(/role="img" aria-label="([^"]*)"/)[1]),...[...cell.matchAll(/<span>([\s\S]*?)<\/span>/g)].map(match=>plain(match[1]))]);
      assert.deepEqual(cells,want[id]??same(tick()),id);
    }
  });

  test(`${language}: each price card carries its own name, amount, period and credits, and the offers in JSON-LD agree`,async()=>{
    const page=render(await copyOf(language)),lines=(html,pattern)=>[...html.matchAll(pattern)].map(match=>plain(match[1]));
    const free=one(page,/<article class="pricing-card pricing-free"[\s\S]*?<\/article>/g,'Free card')[0];
    assert.deepEqual([...lines(free,/<h3[^>]*>([\s\S]*?)<\/h3>/g),...lines(free,/<p class="pricing-price">([\s\S]*?)<\/p>/g)],facts.free);
    const pro=one(page,/<article class="pricing-card pricing-pro"[\s\S]*?<\/article>/g,'Pro card')[0];
    assert.deepEqual(lines(pro,/<h3[^>]*>([\s\S]*?)<\/h3>/g),[facts.columns[2]]);
    const billing=[...pro.matchAll(/<div class="pricing-billing ([^"]*)">([\s\S]*?)<\/div>/g)];
    assert.deepEqual(billing.map(([,kind])=>kind),['','pricing-yearly']);
    const card=html=>[...html.matchAll(/<(?:h4|p class="pricing-(?:price|billed-yearly|credits)")>([\s\S]*?)<\/(?:h4|p)>/g)].map(match=>plain(match[1]));
    assert.deepEqual(card(billing[0][2]),facts.monthly);assert.deepEqual(card(billing[1][2]),facts.yearly);
    assert.deepEqual(lines(pro,/<div class="pricing-purchase">[\s\S]*?<p>([\s\S]*?)<\/p>/g),[facts.buy]);
    assert.equal(plain(one(page,/<p class="pricing-devices">([\s\S]*?)<\/p>/g,'line on who may use Pro')[1]),facts.devices);
    const amount=line=>Number(line.match(/[$¥]([\d.]+)/)[1]),offers=JSON.parse(page.match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/)[1])['@graph'].find(node=>node['@type']==='SoftwareApplication').offers;
    const plan=facts.columns[2];
    assert.deepEqual(offers.map(offer=>[offer.name,offer.category,offer.price,offer.priceSpecification?.billingDuration??null]),[[facts.free[0],'free',0,null],[`${plan} ${facts.monthly[0]}`,'subscription',amount(facts.monthly[1]),'P1M'],[`${plan} ${facts.yearly[0]}`,'subscription',amount(facts.yearly[2]),'P1Y']]);
    assert.ok(facts.monthly[1].startsWith(`${facts.yearly[2].match(/[$¥]/)[0]}`),'one currency');
  });

  test(`${language}: each question gets its own answer, seen and in JSON-LD, and step 3 says what Connect is for`,async()=>{
    const copy=await copyOf(language),page=render(copy);
    const seen=[...page.matchAll(/<details><summary>([\s\S]*?)<\/summary><p>([\s\S]*?)<\/p><\/details>/g)].map(match=>[plain(match[1]),plain(match[2])]);
    const data=JSON.parse(page.match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/)[1])['@graph'].find(node=>node['@type']==='FAQPage').mainEntity.map(item=>[plain(item.name),plain(item.acceptedAnswer.text)]);
    for(const [where,answers] of [['page',new Map(seen)],['JSON-LD',new Map(data)]]) {
      for(const [question,says] of [facts.cost,facts.account])assert.ok(answers.get(question)?.includes(says),`${where}: "${question}" answers "${says}"`);
      assert.deepEqual([...answers].filter(([,answer])=>/[$¥]/.test(answer)).map(([question])=>question),[facts.cost[0]],`${where}: one answer gives prices`);
      assert.deepEqual(answers.get(facts.cost[0]).match(/[$¥][\d.,]+/g),facts.cost[1].match(/[$¥][\d.,]+/g),`${where}: and no other amount`);
    }
    const steps=[...render(copy,'docs').matchAll(/<article><span class="step-number">\d<\/span><div><h2>[\s\S]*?<\/h2><p>([\s\S]*?)<\/p>/g)].map(match=>plain(match[1]));
    assert.equal(steps.length,4);assert.ok(steps[2].includes(facts.connect),steps[2]);assert.ok(steps[2].includes(facts.paste),steps[2]);
  });
}
