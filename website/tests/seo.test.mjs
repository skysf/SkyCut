// Public search identity, canonical routes and crawler-visible localization contracts.
import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {render} from '../scripts/template.mjs';
import {renderSitemap,renderRobots} from '../scripts/sitemap.mjs';
import {serializeStructuredData} from '../scripts/structured-data.mjs';
import {INDEX_DIRECTIVES} from '../scripts/seo.mjs';
import {readRevisions} from '../scripts/page-revisions.mjs';
import {SITE_LANGUAGES as languages,PAGE_TAGS as tags,PAGE_HREFLANG as hreflang,PAGE_LOCALE,FOUNDER_PAGE,currencyOf,pricesOf} from './expected-languages.mjs';
const jsonGraph=html=>JSON.parse(html.match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/)[1])['@graph'];
const meta=(html,name)=>html.match(new RegExp(`<meta (?:name|property)="${name}" content="([^"]*)"`))?.[1];
for(const language of languages) {
  test(`${language}: search metadata describes the actual route and the founder product family is visible`,async()=>{
    const {default:c}=await import(`../content/${language}.js`);
    const descriptions=[];
    for(const page of ['','docs','privacy']) {
      const html=render(c,page);const canonical=`https://skycut.app/${language}/${page?page+'/':''}`;
      assert.equal((html.match(/<title>/g)||[]).length,1);
      assert.match(html,new RegExp(`<link rel="canonical" href="${canonical}">`));
      assert.equal(meta(html,'og:url'),canonical);
      assert.equal(meta(html,'author'),'Sky Lu');
      assert.equal(meta(html,'robots'),INDEX_DIRECTIVES);
      assert.equal(INDEX_DIRECTIVES,'index,follow,max-snippet:-1,max-image-preview:large,max-video-preview:-1');
      assert.equal(meta(html,'twitter:title'),meta(html,'og:title'));
      assert.equal(meta(html,'twitter:description'),meta(html,'description'));
      descriptions.push(meta(html,'description'));
      assert.match(html,/rel="author noopener">[^<]*Sky Lu/);
      assert.ok(html.includes(`<html lang="${tags[language]}">`));
      // The line-break points of Japanese headings are <wbr> in the text and nothing anywhere else: no title, attribute, data
      // or copied text carries an invisible character.
      assert.doesNotMatch(html,/\u200b/);assert.doesNotMatch(html.split('</head>')[0],/<wbr>/);assert.doesNotMatch(html,/<[^<>]*<wbr>/);
      assert.equal(/<wbr>/.test(html),language==='ja','only Japanese marks its breaks');
      assert.doesNotMatch(html.split('</head>')[1].replace(/<script[\s\S]*?<\/script>|<[^>]+>/g,' '),/\|/,'a break mark of content/ja.js reached the page as it is written');
      assert.ok(html.includes(`https://skylu.ai/founder/?lang=${FOUNDER_PAGE[language]}"`));
      assert.ok(html.includes(c.seo.familyLabel));
      for(const other of languages)assert.ok(html.includes(`hreflang="${hreflang[other]}" href="https://skycut.app/${other}/${page?page+'/':''}"`));
      assert.equal((html.split('</head>')[0].match(/hreflang=/g)||[]).length,languages.length+1,'every language and x-default, nothing else');
      assert.deepEqual([...html.matchAll(/<meta property="(og:locale(?::alternate)?)" content="([^"]+)">/g)].map(match=>[match[1],match[2]]),[['og:locale',PAGE_LOCALE[language]],...languages.filter(other=>other!==language).map(other=>['og:locale:alternate',PAGE_LOCALE[other]])]);
      assert.ok(html.includes(`<link rel="alternate" hreflang="x-default" href="https://skycut.app/en/${page?`${page}/`:''}">`),'any other language gets English');
      assert.doesNotMatch(html.split('</head>')[0],/hreflang="zh(-CN|-TW)?"/,'each Chinese version names its script, never a region or all of Chinese');
      const site=jsonGraph(html).find(node=>node['@type']==='WebSite');
      assert.deepEqual(site.inLanguage,languages.map(other=>tags[other]),'the site says every language it is written in');
      const graph=jsonGraph(html);
      const person=graph.find(node=>node['@type']==='Person');
      const organization=graph.find(node=>node['@type']==='Organization');
      const app=graph.find(node=>node['@type']==='SoftwareApplication');
      const webpage=graph.find(node=>node['@type']==='WebPage');
      assert.equal(person['@id'],'https://skylu.ai/#person');
      assert.equal(person.name,'Sky Lu');assert.equal(person.alternateName,'陆天宇');
      assert.equal(person.url,'https://skylu.ai/founder/');
      assert.equal(organization['@id'],'https://skystudioai.com/#organization');
      assert.equal(organization.founder['@id'],person['@id']);
      assert.equal(app.creator['@id'],person['@id']);assert.equal(app.publisher['@id'],organization['@id']);
      assert.equal(app.applicationSuite,'Sky Studio');assert.match(app.processorRequirements,/Apple silicon/);
      assert.doesNotMatch(app.operatingSystem,/Windows|Intel/);
      assert.equal(app.aggregateRating,undefined);
      if(page) assert.equal(app.offers,undefined);
      else {
        const currency=currencyOf(language);
        assert.deepEqual(app.offers.map(offer=>offer.price),pricesOf(language));
        assert.ok(app.offers.every(offer=>offer.priceCurrency===currency));
        assert.equal(app.offers[0].url,'https://skylu.ai/download/skycut');
        for(const [i,duration] of [[1,'P1M'],[2,'P1Y']]) {
          const offer=app.offers[i];
          assert.equal(offer.url,'https://skystudioai.com/app/skycut/pro');
          assert.deepEqual(offer.priceSpecification,{'@type':'UnitPriceSpecification',price:offer.price,priceCurrency:currency,billingDuration:duration,valueAddedTaxIncluded:false});
        }
      }
      assert.equal(webpage.url,canonical);assert.equal(webpage.inLanguage,tags[language]);
      assert.doesNotMatch(html,/localhost|127\.0\.0\.1|github|vercel\.app/i,'no page mentions GitHub, a local address or the hosting domain');
    }
    assert.equal(new Set(descriptions).size,3,'home docs and privacy must not reuse one generic description');
  });
}
test('the sitemap contains every public canonical page with reciprocal language links, then published guides',()=>{
  const sitemap=renderSitemap();
  assert.match(sitemap,/xmlns:xhtml="http:\/\/www\.w3\.org\/1999\/xhtml"/);
  const all=[...sitemap.matchAll(/<url>([\s\S]*?)<\/url>/g)].map(m=>m[1]);
  const isGuide=entry=>/<loc>[^<]*\/guides\//.test(entry);
  const entries=all.filter(entry=>!isGuide(entry));
  assert.equal(entries.length,languages.length*3);
  assert.equal(new Set(all.map(entry=>entry.match(/<loc>(.*?)<\/loc>/)[1])).size,all.length);
  // Guide entries: a real day, and every listed alternate is itself an entry (reciprocal links).
  const locations=new Set(all.map(entry=>entry.match(/<loc>(.*?)<\/loc>/)[1]));
  for(const entry of all.filter(isGuide)) {
    assert.match(entry,/<lastmod>20\d{2}-\d{2}-\d{2}<\/lastmod>/);
    assert.match(entry.match(/<loc>(.*?)<\/loc>/)[1],/^https:\/\/skycut\.app\/(en|zh|de|es|zh-hant|ja)\/guides\/([a-z0-9-]+\/)?$/);
    for(const [,href] of entry.matchAll(/href="([^"]+)"/g))assert.ok(locations.has(href),`alternate ${href} is in the sitemap`);
    assert.match(entry,/hreflang="x-default"/);
  }
  for(const entry of entries) {
    const url=entry.match(/<loc>(.*?)<\/loc>/)[1];
    const path=new URL(url).pathname;
    assert.match(path,/^\/(en|zh|zh-hant|es|ja|fr|tr|de)\/(docs\/|privacy\/)?$/);
    assert.equal((entry.match(/<xhtml:link /g)||[]).length,languages.length+1);
    const route=path.split('/')[2];
    for(const language of languages)assert.ok(entry.includes(`hreflang="${hreflang[language]}" href="https://skycut.app/${language}/${route?route+'/':''}"`));
    const stamp=readRevisions()[`${path.split('/')[1]}/${route||'home'}`];
    assert.match(stamp.modified,/^\d{4}-\d{2}-\d{2}$/);
    assert.ok(entry.includes(`<lastmod>${stamp.modified}</lastmod>`),'lastmod is the recorded day the page changed, never a build date');
    assert.ok(entry.includes(`hreflang="x-default" href="https://skycut.app/en/${route?route+'/':''}"`));
  }
  assert.doesNotMatch(sitemap,/404|updates|localhost|vercel|<priority>|<changefreq>/);
  const robots=renderRobots();
  assert.match(robots,/Sitemap: https:\/\/skycut\.app\/sitemap\.xml/);
  assert.match(robots,/Disallow: \/api\//);
  assert.doesNotMatch(robots,/Disallow: \/(?!api\/)/,'noindex pages must remain crawlable');
});
test('the 404 page has its own canonical and cannot be indexed as a homepage',async()=>{
  const {default:c}=await import('../content/en.js');const html=render(c,'error');
  assert.equal(meta(html,'robots'),'noindex,follow');
  assert.match(html,/<link rel="canonical" href="https:\/\/skycut.app\/404.html">/);
  assert.doesNotMatch(html.split('</head>')[0],/hreflang=|application\/ld\+json/);
});
test('every language has its own social card, an actual 1200x630 PNG, and metadata references the right one',async()=>{
  const cards=new Set();
  for(const language of languages) {
    const {default:c}=await import(`../content/${language}.js`);
    const html=render(c);const url=`https://skycut.app/media/og-card-${language}.png`;
    assert.equal(meta(html,'og:image'),url);assert.equal(meta(html,'twitter:image'),url);
    assert.equal(meta(html,'og:image:width'),'1200');assert.equal(meta(html,'og:image:height'),'630');
    assert.ok(meta(html,'og:image:alt').includes('Sky Lu'));
    const bytes=await readFile(new URL(`../public/media/og-card-${language}.png`,import.meta.url));
    assert.deepEqual([...bytes.subarray(0,8)],[137,80,78,71,13,10,26,10]);
    assert.equal(bytes.readUInt32BE(16),1200);assert.equal(bytes.readUInt32BE(20),630);
    cards.add(bytes.toString('base64'));
  }
  assert.equal(cards.size,languages.length,'no two languages share a card');
});
test('structured data preserves valid JSON without prematurely closing its HTML script',()=>{
  const value={name:'</script><script>alert(1)</script>',text:'Sky Lu & Sky Studio'};
  const encoded=serializeStructuredData(value);assert.doesNotMatch(encoded,/<\/script>/);
  assert.deepEqual(JSON.parse(encoded),value);
});
