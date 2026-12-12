// Manual check of text legibility in real browser engines: headless, on the built site, no window is opened.
// Playwright is not a dependency of this package and CI does not run this. On a Mac, after `npm run build`:
//   npx -y -p playwright@1.65.0 node scripts/check-legibility-browsers.mjs [--engines chromium,webkit,firefox]
// tests/legibility.test.mjs holds the same rules against the stylesheets; this looks at what a browser really lays out.
import {headlessSite,option,tally} from './pinned-playwright.mjs';
import {LANGUAGES,GUIDE_LANGUAGES} from './site-config.mjs';

const engineNames=(option('engines')||'chromium').split(',');
const {launch,base,close}=await headlessSite('check-legibility-browsers.mjs');
const {check,finish}=tally();
const PHONE={width:390,height:844},DESKTOP={width:1440,height:900};

// Runs in the page. Every text node that is really shown inside `scope`: those set below 12 px, and
// those under 4.5:1 against the nearest solid background (3:1 from 24 px). Text drawn over footage
// carries its own shadow and is left out, as is anything faded to near nothing while it waits its turn.
const survey=scope=>{
  const parse=value=>{const match=value.match(/rgba?\(([^)]+)\)/);if(!match)return null;const [r,g,b,a=1]=match[1].split(/[,\s/]+/).filter(Boolean).map(Number);return {r,g,b,a};};
  const blend=(top,under)=>({r:top.r*top.a+under.r*(1-top.a),g:top.g*top.a+under.g*(1-top.a),b:top.b*top.a+under.b*(1-top.a),a:1});
  const luminance=color=>[color.r,color.g,color.b].map(value=>{const v=value/255;return v<=.03928?v/12.92:((v+.055)/1.055)**2.4;}).reduce((total,value,i)=>total+value*[.2126,.7152,.0722][i],0);
  const ratio=(a,b)=>{const [light,dark]=[luminance(a),luminance(b)].sort((x,y)=>y-x);return (light+.05)/(dark+.05);};
  const surface=element=>{
    const layers=[];
    for(let node=element;node;node=node.parentElement){const color=parse(getComputedStyle(node).backgroundColor);if(color&&color.a>0){layers.push(color);if(color.a===1)break;}}
    return layers.reverse().reduce((under,layer)=>blend(layer,under),{r:243,g:240,b:232,a:1});
  };
  const label=element=>`${element.tagName.toLowerCase()}${typeof element.className==='string'&&element.className?`.${element.className.trim().split(/\s+/).join('.')}`:''}`;
  const small=new Set(),faint=new Set(),root=document.querySelector(scope);
  const walker=document.createTreeWalker(root,NodeFilter.SHOW_TEXT);
  for(let node=walker.nextNode();node;node=walker.nextNode()){
    if(!node.textContent.trim())continue;
    const element=node.parentElement,style=getComputedStyle(element),box=element.getBoundingClientRect();
    let shown=box.width>0&&box.height>0,opacity=1;
    for(let up=element;up&&shown;up=up.parentElement){const s=getComputedStyle(up);if(s.display==='none'||s.visibility==='hidden'||up.hidden)shown=false;opacity*=Number(s.opacity);}
    if(!shown||opacity<.2)continue;
    const size=parseFloat(style.fontSize),name=`${label(element.parentElement)} > ${label(element)}`;
    if(size<12)small.add(`${size}px ${name}`);
    if(element.closest('.show-preview-subtitle,.show-transition'))continue;
    const ink=parse(style.color),under=surface(element),value=ratio(blend({...ink,a:ink.a*opacity},under),under);
    if(value<(size>=24?3:4.5))faint.add(`${value.toFixed(2)}:1 ${name}`);
  }
  const visible=heading=>{for(let up=heading;up;up=up.parentElement){const s=getComputedStyle(up);if(s.display==='none'||s.visibility==='hidden')return false;}return true;};
  return {small:[...small],faint:[...faint],headings:[...document.querySelectorAll('h1,h2,h3,h4,h5,h6')].filter(visible).map(heading=>Number(heading.tagName[1]))};
};
// Runs in the page. Text that reaches past the page's column on a phone, where it is cut off: labels that don't wrap can
// push a column wider than the screen, in one language and not in another. The pictured editor window is left out.
const pastTheColumn=()=>{
  const edge=document.querySelector('.container').getBoundingClientRect().right,found=[];
  const walker=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);
  for(let node=walker.nextNode();node;node=walker.nextNode()){
    const element=node.parentElement;
    // Text of a closed menu is laid out by some browsers and shown by none.
    if(!node.textContent.trim()||!element.checkVisibility()||element.closest('.honey,.visually-hidden,caption,.skip-link,.show-window,script,style,dialog,[hidden]'))continue;
    const range=document.createRange();range.selectNodeContents(node);const box=range.getBoundingClientRect();
    if(box.width&&box.height&&box.right>edge+1)found.push(`"${node.textContent.trim().slice(0,30)}" +${Math.round(box.right-edge)}`);
  }
  return found;
};
// Runs in the page. Where Japanese lines break: never before a small kana, ー or a closing mark, and a heading or a table
// label only at a space, after 、 or 。, or at a point its text marks (content/ja.js).
const badJapaneseBreaks=()=>{
  const bad=[],range=document.createRange(),walker=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);
  for(let node=walker.nextNode();node;node=walker.nextNode()){
    const text=node.textContent,element=node.parentElement;let last=null;
    if(!/[\u3040-\u30ff\u4e00-\u9fff]/.test(text)||element.closest('.honey,.visually-hidden,caption,.show-window,script,style,select,dialog,[hidden]'))continue;
    for(let i=0;i<text.length;i++){
      range.setStart(node,i);range.setEnd(node,i+1);const box=range.getClientRects()[0];
      if(!box||!box.width)continue;
      if(last!==null&&box.top>last+4){
        const here=`${text.slice(Math.max(0,i-8),i)}/${text.slice(i,i+6)}`;
        if(/[ぁぃぅぇぉっゃゅょゎァィゥェォッャュョヮー、。」』）]/.test(text[i]))bad.push(`a line starts with "${text[i]}": ${here}`);
        else if(element.closest('h1,h2,h3,.comparison-label,.comparison-access,.pricing-credits')&&!/[\s\u200b、。]/.test(text[i-1]))bad.push(`cut inside a word: ${here}`);
      }
      last=box.top;
    }
  }
  return bad;
};
// Runs in the page, on one demo: text cut inside its box, and cards that leave the preview.
const cutInDemo=demo=>{
  const cut=[...demo.querySelectorAll('.show-chat-steps p,.show-chat-done,.show-user-message')].filter(element=>element.clientHeight&&element.scrollHeight>element.clientHeight+1).map(element=>`"${element.textContent.trim().slice(0,40)}" ${element.scrollHeight}/${element.clientHeight}px`);
  const preview=demo.querySelector('.show-preview').getBoundingClientRect();
  for(const card of demo.querySelectorAll('.show-storyboard,.show-character,.show-job')){
    if(getComputedStyle(card).display==='none')continue;
    const box=card.getBoundingClientRect(),over=Math.round(Math.max(preview.top-box.top,box.bottom-preview.bottom,card.scrollHeight-card.clientHeight));
    if(over>1)cut.push(`${card.className} ${over}px outside the preview`);
  }
  return cut;
};
const skipped=levels=>levels.flatMap((level,i)=>i&&level>levels[i-1]+1?[`h${levels[i-1]} then h${level}`]:[]);
async function open(browser,path,viewport,options={}){
  const context=await browser.newContext({viewport,deviceScaleFactor:2,locale:'en-US',...options});
  const page=await context.newPage();
  await page.goto(`${base}${path}`,{waitUntil:'load'});await page.waitForTimeout(1500);
  return {context,page};
}

for(const engine of engineNames){
  const browser=await launch[engine]();
  // 1. Phone: no page shows text below 12 px, and no page skips a heading level.
  const guide=await (async()=>{const {context,page}=await open(browser,'/en/guides/',PHONE);const href=await page.locator('main a[href*="/guides/"]').first().getAttribute('href');await context.close();return href;})();
  for(const path of [...LANGUAGES.map(language=>`/${language}/`),'/en/docs/','/fr/docs/','/ja/docs/','/en/privacy/','/en/guides/',guide]){
    const {context,page}=await open(browser,path,PHONE,{reducedMotion:'reduce'});
    const found=await page.evaluate(survey,'body');
    check(`${engine} phone ${path}: no text below 12 px`,found.small.length===0,found.small.slice(0,6).join(' | '));
    check(`${engine} phone ${path}: headings do not skip a level`,skipped(found.headings).length===0,skipped(found.headings).join(', '));
    await context.close();
  }
  // 2. The demo area: contrast and sizes hold in every phase, and the chat window keeps one height.
  for(const [name,viewport,language] of [['desktop',DESKTOP,'en'],...LANGUAGES.map(language=>['phone',PHONE,language])]){
    const {context,page}=await open(browser,`/${language}/`,viewport);
    const resting=await page.evaluate(survey,'.showcases');
    check(`${engine} ${name} ${language} demo at rest: contrast of at least 4.5:1`,resting.faint.length===0,resting.faint.slice(0,6).join(' | '));
    const headings=(await page.evaluate(survey,'body')).headings;
    check(`${engine} ${name} ${language}: headings do not skip a level`,skipped(headings).length===0,skipped(headings).join(', '));
    const faint=new Set(),small=new Set(),outside=new Set(),heights=[];
    const sections=page.locator('.showcase');
    for(let s=0;s<await sections.count();s++){
      // The page scrolls smoothly, which WebKit and Playwright's own scroll-then-click do not survive together:
      // jump there and trigger the buttons directly.
      const section=sections.nth(s);await section.evaluate(element=>element.scrollIntoView({block:'start',behavior:'instant'}));
      const chat=()=>section.locator('.show-chat').evaluate(element=>Math.round(element.getBoundingClientRect().height));
      const own=[await chat()],buttons=section.locator('[data-phase-button]');
      // Coming into view starts the demo, which types the prompt for 1.8 s: the window must not change while it does.
      if(name==='phone')for(let sample=0;sample<12;sample++){await page.waitForTimeout(200);own.push(await chat());}
      for(let i=0;i<await buttons.count();i++){
        await buttons.nth(i).evaluate(button=>button.click());await page.waitForTimeout(400);
        const found=await page.evaluate(survey,`.showcase:nth-of-type(${s+1})`);
        found.faint.forEach(item=>faint.add(item));found.small.forEach(item=>small.add(item));own.push(await chat());
        // An overlay on the preview (script, character, progress) must stay inside it.
        if(await section.evaluate(element=>{const preview=element.querySelector('.show-preview').getBoundingClientRect();
          return [...element.querySelectorAll('.show-storyboard,.show-character,.show-job')].filter(overlay=>getComputedStyle(overlay).display!=='none')
            .some(overlay=>{const box=overlay.getBoundingClientRect();return overlay.scrollHeight>overlay.clientHeight+1||box.bottom>preview.bottom+1||box.top<preview.top-1;});}))outside.add(`demo ${s+1} step ${i+1}`);
      }
      heights.push(own);
    }
    check(`${engine} ${name} ${language} demo in every step: contrast of at least 4.5:1`,faint.size===0,[...faint].slice(0,6).join(' | '));
    if(name==='phone'){
      check(`${engine} phone ${language} demo in every step: no text below 12 px`,small.size===0,[...small].slice(0,6).join(' | '));
      check(`${engine} phone ${language} demo: overlays stay inside the preview`,outside.size===0,[...outside].join(', '));
      check(`${engine} phone ${language} demo: the chat window keeps one height while the prompt is typed and from the first step to the end`,heights.every(own=>new Set(own).size===1),heights.map(own=>[...new Set(own)].join('/')).join(' | '));
    }
    await context.close();
  }
  // 3. The hero sits in the same place whether or not the web font has arrived.
  for(const [name,viewport] of [['desktop',DESKTOP],['ipad',{width:834,height:1112}],['phone',PHONE]]){
    const box=async blocked=>{
      const context=await browser.newContext({viewport,deviceScaleFactor:2,reducedMotion:'reduce',locale:'en-US'});
      if(blocked)await context.route(/\.woff2(\?|$)/,route=>route.abort());
      const page=await context.newPage();
      await page.goto(`${base}/en/`,{waitUntil:'load'});await page.waitForTimeout(1500);
      // `document.fonts.check` answers true in WebKit even when the file never arrived; the faces' own status does not.
      const result=await page.evaluate(()=>({box:JSON.stringify(document.querySelector('.hero-visual').getBoundingClientRect()),outfit:[...document.fonts].some(face=>face.status==='loaded')}));
      await context.close();return result;
    };
    const loaded=await box(false),fallback=await box(true);
    check(`${engine} ${name}: the hero does not move when the web font arrives`,loaded.outfit&&!fallback.outfit&&loaded.box===fallback.box,
      loaded.box===fallback.box?'':`${fallback.box} without the font, ${loaded.box} with it`);
  }
  // 4. Every language fits: nothing is cut at the right edge of a phone, and the headline stays clear of the scene.
  for(const language of LANGUAGES){
    for(const path of [`/${language}/`,`/${language}/docs/`]){
      const {context,page}=await open(browser,path,{width:320,height:844},{reducedMotion:'reduce'});
      await page.evaluate(()=>document.querySelectorAll('.faq details').forEach(details=>{details.open=true;}));
      for(const width of [320,360,390]){
        await page.setViewportSize({width,height:844});await page.waitForTimeout(200);
        const found=await page.evaluate(pastTheColumn);
        check(`${engine} ${width}px ${path}: no text past the column`,found.length===0,found.slice(0,5).join(' | '));
      }
      await context.close();
    }
    const {context,page}=await open(browser,`/${language}/`,DESKTOP,{reducedMotion:'reduce'});
    for(const width of [1024,1440]){
      await page.setViewportSize({width,height:900});await page.waitForTimeout(200);
      const {over,columns}=await page.evaluate(()=>{
        const range=document.createRange();range.selectNodeContents(document.querySelector('.hero h1'));
        return {over:Math.round(range.getBoundingClientRect().right-document.querySelector('.hero-copy').getBoundingClientRect().right),
          columns:getComputedStyle(document.querySelector('.hero')).gridTemplateColumns.split(' ').map(value=>Math.round(parseFloat(value)))};
      });
      // A headline that cannot wrap widens its own column and squeezes the scene.
      check(`${engine} ${width}px /${language}/: the headline leaves the scene its width`,over<=0&&columns[1]>columns[0]*1.2,`${columns.join(' + ')} px`);
    }
    await context.close();
  }
  // 5. Japanese, which has no spaces: where its lines may break.
  for(const path of ['/ja/','/ja/docs/']){
    const {context,page}=await open(browser,path,{width:360,height:844},{reducedMotion:'reduce'});
    await page.evaluate(()=>document.querySelectorAll('.faq details').forEach(details=>{details.open=true;}));
    for(const width of [360,390,834,1440]){
      await page.setViewportSize({width,height:844});await page.waitForTimeout(200);
      const bad=await page.evaluate(badJapaneseBreaks);
      check(`${engine} ${width}px ${path}: Japanese lines break where they may`,bad.length===0,bad.slice(0,4).join(' | '));
    }
    await context.close();
  }
  // 6. Every step of the demos shows its whole text on a phone, in every language, and the chat window keeps its height.
  for(const language of LANGUAGES)for(const width of [320,360,390]){
    const {context,page}=await open(browser,`/${language}/`,{width,height:844},{reducedMotion:'reduce'});
    const cut=[],demos=page.locator('.showcase');
    for(let d=0;d<await demos.count();d++){
      const demo=demos.nth(d),steps=demo.locator('[data-phase-button]'),heights=new Set();
      await demo.evaluate(element=>element.scrollIntoView({block:'start',behavior:'instant'}));
      // The static page shows every step at once; measure only once the demo has taken over and painted the step asked for.
      await demo.locator('.show-stage.is-flat,.show-stage.is-3d').waitFor();
      for(let s=0;s<await steps.count();s++){
        await steps.nth(s).evaluate(button=>button.click());
        await demo.locator(`[data-phase-button="${s}"][aria-pressed=true]`).waitFor();await page.waitForTimeout(150);
        cut.push(...(await demo.evaluate(cutInDemo)).map(found=>`demo ${d+1} step ${s+1}: ${found}`));
        heights.add(await demo.locator('.show-chat').evaluate(element=>Math.round(element.getBoundingClientRect().height)));
      }
      if(heights.size>1)cut.push(`demo ${d+1}: the chat window is ${[...heights].join(' / ')}px tall`);
    }
    check(`${engine} ${width}px /${language}/: the demos cut no text in any step`,cut.length===0,cut.slice(0,4).join(' | '));
    await context.close();
  }
  // The last step ends in the same frame in which the closing line takes its place: measured frame by frame, also with reduced
  // motion, where base.css gives every change a moment of its own.
  for(const reducedMotion of ['reduce','no-preference']){
    const {context,page}=await open(browser,'/fr/',{width:390,height:844},{reducedMotion});
    const demo=page.locator('.showcase').first();await demo.evaluate(element=>element.scrollIntoView({block:'start',behavior:'instant'}));
    await demo.locator('.show-stage.is-flat,.show-stage.is-3d').waitFor();
    const heights=await demo.evaluate(async element=>{
      const chat=element.querySelector('.show-chat'),stage=element.querySelector('.show-stage'),seen=new Set(),buttons=[...element.querySelectorAll('[data-phase-button]')];
      buttons.at(-1).click();let done=0;
      for(let frame=0;frame<1200&&done<20;frame++){await new Promise(requestAnimationFrame);seen.add(Math.round(chat.getBoundingClientRect().height));if(stage.dataset.phase==='done')done++;}
      return {seen:[...seen],done};});
    check(`${engine} ${reducedMotion==='reduce'?'reduced motion':'motion'}: the demo ends without moving what is below it`,heights.done>=20&&heights.seen.length===1,`${heights.seen.join(' / ')}px${heights.done?'':', it never ended'}`);
    await context.close();
  }
  // 7. The header: every width has a way to the download, and one menu at a time. Its menus open without the script, too.
  for(const path of [...LANGUAGES.map(language=>`/${language}/docs/`),'/fr/privacy/',guide])for(const javaScriptEnabled of [true,false]){
    const {context,page}=await open(browser,path,{width:600,height:844},{reducedMotion:'reduce',javaScriptEnabled});
    const header=page.locator('header'),button=page.locator('.mobile-menu-button'),panel=page.locator('.mobile-nav'),languages=page.locator('.language-menu'),missing=[];
    const without=javaScriptEnabled?'':' without JavaScript';
    for(const width of [390,600,601,700,701,900]){
      await page.setViewportSize({width,height:844});await page.waitForTimeout(150);
      const opened=await button.isVisible();if(opened)await button.click();
      // The links of the open panel, or of the wide header: each leads somewhere and is what a tap on it would hit.
      const links=header.locator('.desktop-nav a:visible,.header-download:visible,.mobile-nav a:visible'),hrefs=[];
      for(let i=0;i<await links.count();i++)if(await links.nth(i).evaluate(link=>{const box=link.getBoundingClientRect();return link.contains(document.elementFromPoint(box.x+box.width/2,box.y+box.height/2));}))hrefs.push(await links.nth(i).getAttribute('href'));
      const language=path.split('/')[1],guides=GUIDE_LANGUAGES.includes(language)?[`/${language}/guides/`]:[];
      for(const wanted of [`/${language}/#features`,`/${language}/#pricing`,`/${language}/docs/`,...guides,`/${language}/#download`])if(!hrefs.includes(wanted))missing.push(`${width}px ${wanted}`);
      if(opened){await button.click();if(await panel.isVisible())missing.push(`${width}px: the navigation does not close`);}
    }
    check(`${engine} ${path}: the header leads everywhere at every width${without}`,missing.length===0,missing.slice(0,4).join(' | '));
    {
      await page.setViewportSize({width:390,height:844});await page.waitForTimeout(150);
      await button.click();await languages.locator('summary').click();await page.waitForTimeout(150);
      const covered=await languages.locator('a').evaluateAll(links=>links.filter(link=>{const box=link.getBoundingClientRect();return !link.contains(document.elementFromPoint(box.x+box.width/2,box.y+box.height/2));}).map(link=>link.lang));
      const closed=await panel.isHidden();
      await button.click();await page.waitForTimeout(150);
      const other=!await languages.evaluate(menu=>menu.open)&&await panel.isVisible();
      let escaped=true;
      if(javaScriptEnabled){
        await page.keyboard.press('Escape');await page.waitForTimeout(100);escaped=await panel.isHidden();
        // A window drawn wide and back again does not bring the navigation back.
        await button.click();await page.setViewportSize({width:900,height:844});await page.waitForTimeout(150);await page.setViewportSize({width:390,height:844});await page.waitForTimeout(150);
        escaped&&=await panel.isHidden();
      }
      check(`${engine} ${path}: opening one menu closes the other, and no language is covered${without}`,covered.length===0&&closed&&other&&escaped,`covered: ${covered.join(' ')||'none'}${closed?'':', the navigation stays open'}${other?'':', the language menu stays open'}${escaped?'':', Escape or a wide window does not close it'}`);
    }
    await context.close();
  }
  await browser.close();
}
await close();
finish();
