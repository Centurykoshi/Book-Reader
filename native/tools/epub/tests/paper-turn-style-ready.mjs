// Actual offline browser regression for the optional native paper mode.
// Generate the exact authored fixture with create-paper-fixture.py first.
// Usage: LUMA_CHROMIUM=/path/to/browser node paper-turn-style-ready.mjs fixture.epub
import assert from 'node:assert/strict';
import {readFile,access} from 'node:fs/promises';
import {createRequire} from 'node:module';
import {createHash} from 'node:crypto';
import {fileURLToPath,pathToFileURL} from 'node:url';
import path from 'node:path';
const here=path.dirname(fileURLToPath(import.meta.url));
const require=createRequire(path.resolve(here,'../../../../package.json'));
const {chromium}=require('playwright-core');
const asset=path.resolve(here,'../../../assets/epub/reader.html');
if(!process.argv[2])throw Error('Supply the exact generated authored paper fixture.');
const bytes=await readFile(process.argv[2]);
assert.equal(bytes.length,49904);
assert.equal(createHash('sha256').update(bytes).digest('hex'),'fa04cd2114ce18af17e7d8741ee9d32d6914cc6176abfb0052a2b20abf0decee');
const candidates=[process.env.LUMA_CHROMIUM,process.env.CHROMIUM_EXECUTABLE,
 process.platform==='win32'?path.join(process.env['ProgramFiles(x86)']||'C:/Program Files (x86)','Microsoft/Edge/Application/msedge.exe'):null,
 process.platform==='win32'?null:'/usr/bin/chromium',process.platform==='win32'?null:'/usr/bin/google-chrome'].filter(Boolean);
let executablePath;
for(const file of candidates){try{await access(file);executablePath=file;break;}catch{}}
if(!executablePath)throw Error('Hosted offline Chromium unavailable.');
const browser=await chromium.launch({headless:true,executablePath,args:['--no-sandbox','--disable-dev-shm-usage']});
const pause=ms=>new Promise(r=>setTimeout(r,ms));
const current=x=>x.events.findLast(e=>e.type==='position'&&e.cfi);
const activeSelector='.st-page-turn[data-engine] .st-page-turn-ready';
const noActive=x=>x.page.waitForSelector('.st-page-turn[data-engine]',{state:'detached',timeout:5000});
let requestId=0;
async function open(style,viewport,generated=false){
 const context=await browser.newContext({viewport,offline:true,reducedMotion:'no-preference'});
 const page=await context.newPage(),events=[],errors=[],external=[],token='1'.repeat(32);
 page.on('pageerror',()=>errors.push('page-error'));
 page.on('request',r=>{if(/^https?:/.test(r.url()))external.push('network-request');});
 await page.exposeFunction('__paperBridge',(handler,e)=>{assert.equal(handler,'lumaEpubEvent');assert.equal(e.token,token);events.push(e);return true;});
 await page.addInitScript(()=>window.flutter_inappwebview={callHandler:(...a)=>window.__paperBridge(...a)});
 await page.goto(pathToFileURL(asset).href);
 const run=(name,...args)=>page.evaluate(([name,args])=>window.lumaEpub[name](...args),[name,args]);
 const config={fontSize:18,lineHeight:1.65,measure:68,fontFamily:'Georgia',autoWideRead:generated,derivedPdfDefault:generated,
   pageTurnSound:true,reduceMotion:false,hostedPaperFixture:true,...(style?{paperTurnStyle:style}:{})};
 async function wait(predicate,label,start=0){
  const deadline=Date.now()+8000;while(Date.now()<deadline){
   const found=events.slice(start).find(predicate);if(found)return found;await pause(50);
  }
  throw Error('Missing '+label+'; events: '+events.map(x=>x.type).join(','));
 }
 assert.equal(await run('begin',token,bytes.length,generated?{page:1}:{},config,false,true,generated?{ready:31,total:31}:null),true);
 assert.equal(await run('append',bytes.toString('base64')),true);
 assert.equal(await run('finish'),true);
 await wait(e=>e.type==='ready','ready');
 const paint=await wait(e=>e.type==='fixturePaperPaint'&&e.cfi?.startsWith('epubcfi('),'actual authored paper paint');
 assert.equal(current({events}).cfi,paint.cfi);
 await page.waitForTimeout(650);
 return {context,page,run,wait,events,config,errors,external};
}
async function turn(x,direction,engine){
 const sentAt=Date.now();
 const first=x.events.length,previous=current(x),id=++requestId;
 assert.equal(await x.run('command',direction,null,id),true);
 assert.equal((await x.wait(e=>e.type==='commandResult'&&e.requestId===id,'real direction result',first)).ok,true);
 const start=await x.wait(e=>e.type==='fixturePaperTurnStart'&&e.engine===engine,'real visible paper activation',first);
 checks.activationMs.push({engine,direction,ms:start.startedAtMs-sentAt});
 if(engine==='luma-lite-paper'){
   assert.equal(await x.page.locator('.luma-lite-stage iframe[data-luma-snapshot]').count(),2);
 }
 const end=await x.wait(e=>e.type==='fixturePaperTurnEnd'&&e.engine===engine,'real completed paper motion',first);
 assert.equal(end.completedAnimation,true);
 assert(end.movingFrames>=2&&end.elapsedMs>=650&&end.elapsedMs<=1800);
 assert(end.medianGapMs>0&&end.p95GapMs>=end.medianGapMs&&end.maxGapMs>=end.p95GapMs);
 const after=current(x);assert(after.cfi!==previous.cfi);
 await x.wait(e=>e.type==='fixturePaperPaint'&&e.cfi===after.cfi,'actual visible destination CFI',first);
 assert.equal(x.events.slice(first).filter(e=>e.type==='fixtureTurnSound').length,1);
 await noActive(x);await x.page.waitForTimeout(250);
 // The fixture has no continuous animation. Count requests during ten idle
 // frames using the original scheduler for the observer itself.
 const idleRequests=await x.page.evaluate(async()=>{
   const raf=window.requestAnimationFrame;
   let count=0;
   window.requestAnimationFrame=fn=>{count++;return raf.call(window,fn);};
   try{
     for(let i=0;i<10;i++)await new Promise(resolve=>raf.call(window,resolve));
   }finally{window.requestAnimationFrame=raf;}
   return count;
 });
 assert.equal(idleRequests,0,'detached page turn is still requesting frames');
 assert.equal(await x.page.locator('.st-page-turn-stage').count(),0);
 assert((await x.page.locator('iframe[data-luma-snapshot]').count())<=1);
 assert.deepEqual(x.errors,[]);assert.deepEqual(x.external,[]);
 return {cfi:after.cfi,engine:start.engine,frames:end.movingFrames,p95GapMs:end.p95GapMs};
}
async function theme(x,changes){
 const before=current(x).cfi;Object.assign(x.config,changes);
 assert.equal(await x.run('theme',x.config),true);
 await x.page.waitForTimeout(350);
 assert.equal(current(x).cfi,before,'effect-only setting must not move the reading position');
}
const checks={activationMs:[]};
try{
 const direct=await open(null,{width:1028,height:490});
 try{
  const forward=await turn(direct,'next','stpageflip');
  const backward=await turn(direct,'prev','stpageflip');
  await theme(direct,{paperTurnStyle:'paper-smooth'});
  const smoothForward=await turn(direct,'next','luma-lite-paper');
  const smoothBackward=await turn(direct,'prev','luma-lite-paper');
  assert.equal(smoothForward.cfi,forward.cfi);
  assert.equal(smoothBackward.cfi,backward.cfi);
  checks.direct={classicDefault:true,styleSwitchSameCfi:true,classic:[forward.frames,backward.frames],smooth:[smoothForward.frames,smoothBackward.frames]};
  // Unknown style retains the original effect, not a silent Smooth default.
  await theme(direct,{paperTurnStyle:'unknown'});
  assert.equal((await turn(direct,'next','stpageflip')).cfi,forward.cfi);
  checks.invalidStyleClassic=true;
 }finally{await direct.context.close();}
 const derived=await open('paper-smooth',{width:1500,height:920},true);
 try{
  await turn(derived,'next','luma-lite-paper');
  // Genuine selection on the real visible chapter, never on a transient face.
  const point=await derived.page.evaluate(()=>{
   for(const {doc} of document.querySelector('foliate-view').renderer.getContents()){
    const fr=doc.defaultView.frameElement.getBoundingClientRect(),walker=doc.createTreeWalker(doc.body,NodeFilter.SHOW_TEXT);
    while(walker.nextNode()){
     const node=walker.currentNode,at=node.data.indexOf('luminous');if(at<0)continue;
     const range=doc.createRange();range.setStart(node,at);range.setEnd(node,at+8);
     for(const r of range.getClientRects()){
      const x=fr.left+(r.left+r.right)/2,y=fr.top+(r.top+r.bottom)/2;
      if(x>10&&x<innerWidth-10&&y>10&&y<innerHeight-10&&x>fr.left&&x<fr.right&&y>fr.top&&y<fr.bottom)return {x,y};
     }
    }
   }
   return null;
  });
  assert(point);
  let first=derived.events.length;await derived.page.mouse.dblclick(point.x,point.y);
  const selected=await derived.wait(e=>e.type==='selection'&&e.text==='luminous'&&e.cfi?.startsWith('epubcfi('),'real word selection',first);
  assert(selected.rect?.width>0);first=derived.events.length;
  assert.equal(await derived.run('clearSelection'),true);
  await derived.wait(e=>e.type==='selection'&&e.text==='','real dismissal',first);
  await derived.page.waitForFunction(()=>document.querySelector('foliate-view').renderer.getContents().every(z=>!z.doc.getSelection()?.toString()));
  checks.actualSelectionAndDismiss=true;
  // Rapid reversal: cancel first effect, allow legitimate second effect to
  // complete, then ensure only normal warm snapshot (at most one) remains.
  assert.equal(await derived.run('command','prev',null,++requestId),true);
  await derived.page.waitForSelector(activeSelector,{state:'visible'});
  const id=++requestId;first=derived.events.length;
  assert.equal(await derived.run('command','next',null,id),true);
  assert.equal((await derived.wait(e=>e.type==='commandResult'&&e.requestId===id,'rapid reverse',first)).ok,true);
  await derived.page.waitForTimeout(1800);await noActive(derived);
  assert.equal(await derived.page.locator('.st-page-turn-stage').count(),0);
  assert((await derived.page.locator('iframe[data-luma-snapshot]').count())<=1);
  checks.rapidReversalNoLeak=true;
  assert.equal(await derived.run('command','prev',null,++requestId),true);
  await derived.page.waitForSelector(activeSelector,{state:'visible'});
  await derived.page.setViewportSize({width:1400,height:850});
  await noActive(derived);await derived.page.waitForTimeout(500);
  assert.equal(await derived.page.locator('.st-page-turn-stage').count(),0);
  assert((await derived.page.locator('iframe[data-luma-snapshot]').count())<=1);
  checks.resizeNoLeak=true;
  await theme(derived,{reduceMotion:true});
  first=derived.events.length;const reducedId=++requestId;
  assert.equal(await derived.run('command','next',null,reducedId),true);
  assert.equal((await derived.wait(e=>e.type==='commandResult'&&e.requestId===reducedId,'reduced navigation',first)).ok,true);
  await derived.page.waitForTimeout(1250);
  assert.equal(derived.events.slice(first).filter(e=>e.type==='fixturePaperTurnStart').length,0);
  assert.equal(await derived.page.locator('.st-page-turn-stage').count(),0);
  checks.reducedMotionNoEffect=true;
  await theme(derived,{reduceMotion:false});
  assert.equal(await derived.run('command','prev',null,++requestId),true);
  await derived.page.waitForSelector(activeSelector,{state:'visible'});
  assert.equal(await derived.run('close'),true);
  await derived.page.waitForTimeout(250);
  assert.equal(await derived.page.locator('iframe[data-luma-snapshot]').count(),0);
  assert.equal(await derived.page.locator('.st-page-turn-stage').count(),0);
  checks.closeNoLeak=true;
  assert.deepEqual(derived.errors,[]);assert.deepEqual(derived.external,[]);
 }finally{await derived.context.close();}
 // Exercise the real chapter boundary with serialized turns. The first
 // spread after a section load must reverse to the same previous CFI.
 const book=await open(null,{width:1028,height:490});
 try{
  await theme(book,{reduceMotion:true});
  async function move(direction){
   const id=++requestId,first=book.events.length;
   assert.equal(await book.run('command',direction,null,id),true);
   assert.equal((await book.wait(e=>e.type==='commandResult'&&e.requestId===id,'section navigation',first)).ok,true);
   return current(book).cfi;
  }
  const section=cfi=>cfi.split('!')[0];
  const initial=section(current(book).cfi);
  for(let n=1;n<=60;n++){
   const before=current(book).cfi,after=await move('next');
   assert.notEqual(after,before);
   if(section(after)===initial)continue;
   assert.equal(await move('prev'),before);
   assert.equal(await move('next'),after);
   checks.sectionRoundTrip=n;
   break;
  }
  assert(checks.sectionRoundTrip);
  assert.deepEqual(book.errors,[]);assert.deepEqual(book.external,[]);
 }finally{await book.context.close();}
 // Stress real ranges and verify live colors after each change. Timings
 // cover synchronous theme handler work only, excluding paint and frame waits.
 const x=await open(null,{width:1028,height:490});
 try{
 checks.palette=await x.page.evaluate(async config=>{
 const app=window.lumaEpub,view=document.querySelector('foliate-view'),{doc,index}=view.renderer.getContents()[0];
 const walker=doc.createTreeWalker(doc.body,NodeFilter.SHOW_TEXT),rows=[];
 for(let t=walker.nextNode();t&&rows.length<3000;t=walker.nextNode()){
  for(let i=0;i+5<=t.length&&rows.length<3000;i+=3){
   const r=doc.createRange();r.setStart(t,i);r.setEnd(t,i+5);
   rows.push({anchor:{kind:'epub',cfi:view.getCFI(index,r)},highlight:true,highlightColor:'#ffee00',hasNote:rows.length%4===0});
  }
 }
 let calls=0;
 const resolve=view.resolveCFI.bind(view);view.resolveCFI=cfi=>{calls++;return resolve(cfi)};
 function set(rev,list){
  if(!app.marksBegin(rev,list.length))throw Error('begin');
  for(let i=0;i<list.length;i+=32)if(!app.marksAppend(rev,i,list.slice(i,i+32)))throw Error('append');
  if(!app.marksCommit(rev))throw Error('commit');
 }
 const start=performance.now();set(1,rows);const commit=performance.now()-start;
 const reg=doc.defaultView.CSS.highlights,key='luma-reader-highlight-ffee00';
 const count=()=>reg.get(key)?.size;
 if(count()!==rows.length)throw Error('bad count '+count()+' '+rows.length);
 const css=()=>[...doc.head.querySelectorAll('style')].flatMap(el=>Array.from(el.sheet?.cssRules??[],rule=>rule.cssText)).find(rule=>rule.includes(key));
 const original=css(),times=[];calls=0;
 for(let i=0;i<12;i++){
   await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
   const t=performance.now();
   app.theme({...config,background:i%2?0xffffffff:0xff666666,foreground:i%2?0xff666666:0xffffffff});
   times.push(performance.now()-t);
   const actual=doc.defaultView.getComputedStyle(doc.body);
   if(actual.backgroundColor!==(i%2?'rgb(255, 255, 255)':'rgb(102, 102, 102)'))throw Error('stale paper '+actual.backgroundColor);
   if(actual.color!==(i%2?'rgb(102, 102, 102)':'rgb(255, 255, 255)'))throw Error('stale ink '+actual.color);
   if(count()!==rows.length||!reg.get('luma-reader-note')?.size)throw Error('lost annotations');
   if(!i&&css()===original)throw Error('paint unchanged');
 }
 const refreshCalls=calls;
 app.theme({...config,fontSize:21,background:0xff112233,foreground:0xffeeeeee});
 await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
 const styled=doc.defaultView.getComputedStyle(doc.body);
 if(styled.fontSize!=='21px'||styled.backgroundColor!=='rgb(17, 34, 51)'||count()!==rows.length)throw Error('typography refresh failed');
 set(2,rows.slice(0,3));if(count()!==3)throw Error('update');
 set(3,[]);if(count()||reg.has('luma-reader-note'))throw Error('clear');
 return {n:rows.length,commit,refreshCalls,times};
 },x.config);
 assert(checks.palette.n>1000);
 assert.equal(checks.palette.refreshCalls,0);
 assert.deepEqual(x.errors,[]);
 }finally{await x.context.close();}
 const portrait=await open('paper-smooth',{width:393,height:700},true);
 try{
  await turn(portrait,'next','stpageflip');checks.portraitClassicFallback=true;
 }finally{await portrait.context.close();}
 console.log(JSON.stringify({checks,external:0,errors:0}));
}finally{await browser.close();}
