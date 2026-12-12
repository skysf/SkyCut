// Audit the real Vite output after build. Missing pages or assets must fail loudly.
import assert from 'node:assert/strict';
import {readFile,access,readdir} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
import {join} from 'node:path';
import {cascadeConflicts} from './css-cascade.mjs';
const dist=fileURLToPath(new URL('../dist/',import.meta.url));
// The site's languages and the hreflang of each, written out here: a language the build lost must fail, not pass unseen.
const hreflang={en:'en',zh:'zh-Hans','zh-hant':'zh-Hant',es:'es',ja:'ja',fr:'fr',tr:'tr',de:'de'};
const languages=Object.keys(hreflang);
// The addresses a page's language menu leads to. Each must be a page of this build.
const menuOf=html=>[...html.match(/<details class="language-menu"[^>]*>[\s\S]*?<\/details>/)[0].matchAll(/<a href="([^"]+)" lang="([^"]+)"/g)].map(match=>({path:match[1],language:match[2]}));
let audited=0;
const sitemap=await readFile(join(dist,'sitemap.xml'),'utf8');
const guideLocations=[...sitemap.matchAll(/<loc>(https:\/\/skycut\.app(\/[a-z-]+\/guides\/[^<]*))<\/loc>\n    <lastmod>([^<]+)<\/lastmod>/g)];
for(const language of languages) {
  for(const kind of ['','docs','privacy']) {
    const html=await readFile(join(dist,language,kind,'index.html'),'utf8');
    assert.equal((html.match(/rel="canonical"/g)||[]).length,1);
    assert.ok(html.includes(`href="https://skycut.app/${language}/${kind?kind+'/':''}"`));
    assert.match(html,/<meta name="author" content="Sky Lu">/);
    assert.match(html,/<meta name="robots" content="index,follow,max-snippet:-1,max-image-preview:large,max-video-preview:-1">/);
    const head=html.split('</head>')[0];
    for(const other of languages)assert.ok(head.includes(`hreflang="${hreflang[other]}" href="https://skycut.app/${other}/${kind?kind+'/':''}"`),`${language}/${kind} has no ${other} alternate`);
    assert.equal((head.match(/hreflang=/g)||[]).length,languages.length+1,'every language and x-default, nothing else');
    assert.deepEqual(menuOf(html),languages.map(other=>({path:`/${other}/${kind?kind+'/':''}`,language:other})),`${language}/${kind}: the menu lists every language`);
    const script=html.match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/)?.[1];
    assert.ok(script,'Vite must preserve static JSON-LD');
    const graph=JSON.parse(script)['@graph'];
    assert.ok(graph.some(node=>node['@type']==='SoftwareApplication' && node.publisher['@id']==='https://skystudioai.com/#organization'));
    const canonical=`https://skycut.app/${language}/${kind?kind+'/':''}`;
    const modified=graph.find(node=>node['@type']==='WebPage').dateModified;
    assert.match(modified,/^20\d{2}-\d{2}-\d{2}$/,'every page says when it last changed');
    assert.ok(sitemap.includes(`<loc>${canonical}</loc>\n    <lastmod>${modified}</lastmod>`),'sitemap lastmod and JSON-LD dateModified are the same recorded day');
    assert.ok(graph.find(node=>node['@type']==='Organization').sameAs.includes('https://www.wikidata.org/wiki/Q139824875'));
    if(kind==='docs') {
      const video=graph.find(node=>node['@type']==='VideoObject');
      assert.ok(video,'docs must expose the installation video in static JSON-LD');
      assert.equal(video['@id'],`https://skycut.app/${language}/docs/#video`);
      assert.equal(video.duration,'PT32.5S');
      assert.equal(video.uploadDate,'2026-11-06');
      assert.equal(video.contentUrl,'https://skycut.app/media/guides/how-to-install-skycut-on-mac.mp4');
      assert.equal(video.thumbnailUrl,'https://skycut.app/media/guides/how-to-install-skycut-on-mac.jpg');
      assert.match(html,/id="video"/);
      assert.equal((html.match(/<track\b/g)||[]).length,1);
      assert.ok(html.includes(`src="${new URL(video.caption.contentUrl).pathname}"`));
      for(const url of [video.contentUrl,video.thumbnailUrl,video.caption.contentUrl]) {
        const path=new URL(url).pathname;
        const bytes=await readFile(join(dist,path));
        assert.ok(bytes.equals(await readFile(new URL(`../public${path}`,import.meta.url))),'built guide assets must match the reviewed public assets');
      }
    }
    if(!kind) {
      const offers=graph.find(node=>node['@type']==='SoftwareApplication').offers;
      // Only the Simplified Chinese site quotes yuan.
      assert.deepEqual(offers.map(offer=>offer.price),language==='zh'?[0,129,999]:[0,19,149]);
      assert.ok(offers.every(offer=>offer.priceCurrency===(language==='zh'?'CNY':'USD')));
      assert.deepEqual(offers.slice(1).map(offer=>offer.priceSpecification.billingDuration),['P1M','P1Y']);
      assert.ok(offers.slice(1).every(offer=>offer.url==='https://skystudioai.com/app/skycut/pro' && offer.priceSpecification.valueAddedTaxIncluded===false));
      assert.match(html,/id="pricing"/);
      const faq=graph.find(node=>node['@type']==='FAQPage');
      assert.ok(faq,'the homepage questions are marked up');
      assert.equal(faq.mainEntity.length,(html.match(/<details><summary>/g)||[]).length,'one marked question per visible question');
      const app=graph.find(node=>node['@type']==='SoftwareApplication');
      assert.ok(app.featureList.length>=20 && app.isAccessibleForFree===true);
      assert.equal(app.softwareVersion,undefined);assert.equal(app.aggregateRating,undefined);
    }
    assert.ok(html.includes(`https://skycut.app/media/og-card-${language}.png`));
    for(const match of html.matchAll(/(?:src|href)="(\/assets\/[^"#]+)"/g))await access(join(dist,match[1]));
    audited++;
  }
  const bytes=await readFile(join(dist,'media',`og-card-${language}.png`));
  assert.equal(bytes.readUInt32BE(16),1200);assert.equal(bytes.readUInt32BE(20),630);
  assert.ok(bytes.equals(await readFile(new URL(`../public/media/og-card-${language}.png`,import.meta.url))),'built social cards must match the current public assets');
}
const root=await readFile(join(dist,'index.html'),'utf8');
for(const [file,size] of [['favicon-32.png',32],['favicon-64.png',64],['apple-touch-icon.png',180]]) {
  const bytes=await readFile(join(dist,file));
  assert.equal(bytes.readUInt32BE(16),size);assert.equal(bytes.readUInt32BE(20),size);
  assert.ok(root.includes(`href="/${file}"`));
}
// iOS fills a touch icon's transparent pixels black, so it must be opaque RGB (PNG colour type 2), full-bleed.
assert.equal((await readFile(join(dist,'apple-touch-icon.png')))[25],2,'apple-touch-icon.png must have no alpha channel');
const favicon=await readFile(join(dist,'favicon.ico'));
assert.equal(favicon.readUInt16LE(2),1);assert.equal(favicon.readUInt16LE(4),3);
assert.match(root,/<link rel="canonical" href="https:\/\/skycut.app\/en\/">/);
assert.match(root,/"@type":"WebSite"/);
const notFound=await readFile(join(dist,'404.html'),'utf8');
assert.match(notFound,/content="noindex,follow"/);
assert.match(notFound,/href="https:\/\/skycut.app\/404.html"/);
assert.deepEqual(menuOf(notFound),languages.map(language=>({path:`/${language}/`,language})),'a lost visitor can go home in every language');
assert.equal((sitemap.match(/<loc>/g)||[]).length,languages.length*3+guideLocations.length);
assert.equal((sitemap.match(/<lastmod>20\d{2}-\d{2}-\d{2}<\/lastmod>/g)||[]).length,languages.length*3+guideLocations.length);
assert.doesNotMatch(sitemap,/404|updates|localhost|vercel\.app/);
// Guides: every address the sitemap lists is a built, indexable page with its dates;
// a guide page the sitemap does not list is a draft and must not be indexable.
for(const [,url,path,modified] of guideLocations) {
  const html=await readFile(join(dist,path,'index.html'),'utf8');
  assert.ok(html.includes(`<link rel="canonical" href="${url}">`));
  // The menu of an article or hub lists the languages it has, each at this page's own address there: the same pairs as its
  // alternates, all built.
  const tag=language=>language==='zh'&&!menuOf(html).some(entry=>entry.language==='zh-hant')?'zh':hreflang[language];
  for(const entry of menuOf(html))assert.equal(entry.path,path.replace(/^\/[^/]+\//,`/${entry.language}/`),`${path}: ${entry.language}`);
  assert.deepEqual(menuOf(html).map(entry=>[tag(entry.language),`https://skycut.app${entry.path}`]),[...html.split('</head>')[0].matchAll(/hreflang="(?!x-default)([^"]+)" href="([^"]+)"/g)].map(match=>[match[1],match[2]]),path);
  const listed=menuOf(html).map(entry=>`https://skycut.app${entry.path}`);
  for(const address of listed)assert.ok(sitemap.includes(`<loc>${address}</loc>`),`${path} offers ${address}, which the sitemap does not have`);
  assert.match(html,/<meta name="robots" content="index,follow,max-snippet:-1,max-image-preview:large,max-video-preview:-1">/);
  const graph=JSON.parse(html.match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/)[1])['@graph'];
  const article=graph.find(node=>node['@type']==='Article');
  if(article) {
    assert.equal(article.dateModified,modified);assert.match(article.datePublished,/^20\d{2}-\d{2}-\d{2}$/);
    assert.equal(article.author['@id'],'https://skylu.ai/#person');
    assert.ok(html.includes('https://skylu.ai/download/skycut'),'a guide ends at the download');
    assert.doesNotMatch(html,/\{\{[a-z.]+\}\}/);
  } else assert.ok(graph.some(node=>node['@type']==='CollectionPage'));
}
for(const language of languages) {
  let hub;
  try {hub=await readFile(join(dist,language,'guides','index.html'),'utf8');} catch {continue;}
  if(!sitemap.includes(`<loc>https://skycut.app/${language}/guides/</loc>`))assert.match(hub,/content="noindex,follow"/,'a draft build of the guides is never indexable');
}
// Nothing public mentions GitHub (owner, 2026-11-11: the repository will go private).
// Every built page, the llms files, the sitemap and robots.txt are searched, in any letter case.
async function htmlFiles(directory) {
  const found=[];
  for(const entry of await readdir(directory,{withFileTypes:true})) {
    if(entry.isDirectory()&&entry.name!=='assets'&&entry.name!=='media')found.push(...await htmlFiles(join(directory,entry.name)));
    else if(entry.name.endsWith('.html'))found.push(join(directory,entry.name));
  }
  return found;
}
const publicTexts=[...await htmlFiles(dist),...['llms.txt','llms-full.txt','sitemap.xml','robots.txt'].map(file=>join(dist,file))];
assert.ok(publicTexts.length>=languages.length*3+2+4);
for(const file of publicTexts) {
  const text=await readFile(file,'utf8');
  assert.doesNotMatch(text,/github/i,`${file.slice(dist.length)} mentions GitHub`);
  // The line-break points of Japanese headings are <wbr>: no page carries an invisible character.
  assert.doesNotMatch(text,/\u200b/,`${file.slice(dist.length)} has a zero-width space`);
  // Windows draws a flag emoji as two letters: the menus use SVG flags (owner, 2026-12-12).
  assert.doesNotMatch(text,/[\u{1F1E6}-\u{1F1FF}]/u,`${file.slice(dist.length)} has a flag emoji`);
}
const robots=await readFile(join(dist,'robots.txt'),'utf8');
assert.match(robots,/Sitemap: https:\/\/skycut.app\/sitemap.xml/);
// Owner, 2026-11-11: AI crawlers for answers and for training are both welcome; /api/ stays closed.
for(const agent of ['OAI-SearchBot','ChatGPT-User','Claude-SearchBot','Claude-User','PerplexityBot','GPTBot','ClaudeBot','Google-Extended','Applebot-Extended','CCBot'])
  assert.match(robots,new RegExp(`^User-agent: ${agent}$`,'m'),`${agent} is named in robots.txt`);
assert.equal((robots.match(/^Disallow: \/api\/$/gm)||[]).length,3,'each group keeps /api/ closed');
assert.doesNotMatch(robots,/^Disallow: \/$/m,'no crawler is shut out');
for(const file of ['llms.txt','llms-full.txt']) {
  const text=await readFile(join(dist,file),'utf8');
  assert.match(text,/^# SkyCut/);assert.match(text,/\$19 per month/);assert.match(text,/no Windows version/);
  assert.doesNotMatch(text,/github|localhost|vercel\.app/i);
  assert.equal(text,await readFile(new URL(`../public/${file}`,import.meta.url),'utf8'),`${file} in the build is the generated one`);
}
// The build groups stylesheets by which pages share them, so a page loads them in an order of the
// build's choosing. In that order, no tablet or phone override may come before the rule it overrides.
let styled=0;
for(const page of [...languages.flatMap(language=>['','docs/','privacy/'].map(kind=>`${language}/${kind}index.html`)),'index.html','404.html',
  ...guideLocations.map(location=>`${location[2].replace(/^\//,'')}index.html`)]) {
  const html=await readFile(join(dist,page),'utf8');
  const links=[...html.matchAll(/<link rel="stylesheet"[^>]*href="(\/assets\/[^"]+\.css)"/g)].map(match=>match[1]);
  assert.ok(links.length>0,`${page} links no stylesheet`);
  const sheets=await Promise.all(links.map(async name=>({name,css:await readFile(join(dist,name),'utf8')})));
  assert.deepEqual(cascadeConflicts(sheets),[],`${page} loads ${links.join(' then ')}: an override loads before its base rule`);
  styled++;
}
console.log(`SEO audit passed for ${audited} localized pages, root, 404, sitemap, robots, llms files and ${languages.length} social cards; stylesheet order holds on ${styled} pages`);
