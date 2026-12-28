// Actual packaged reader and exact synthetic long31 checkpoint. Run with
// LUMA_CHECKPOINT_EPUB=/path/to/long-mixed31.pdf.checkpoint-30.epub.
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {createRequire} from 'node:module';
import {fileURLToPath,pathToFileURL} from 'node:url';
import path from 'node:path';
const here=path.dirname(fileURLToPath(import.meta.url));
const require=createRequire(path.resolve(here,'../../../../package.json'));
const {chromium}=require('playwright-core');
const asset=path.resolve(here,'../../../assets/epub/reader.html');
if(!process.env.LUMA_CHECKPOINT_EPUB)throw Error('Synthetic checkpoint path is required.');
const bytes=await readFile(process.env.LUMA_CHECKPOINT_EPUB);
const browser=await chromium.launch({headless:true,executablePath:process.env.LUMA_CHROMIUM||'/tmp/chromium',args:['--no-sandbox','--disable-dev-shm-usage']});
let requests=0,errors=0;
async function open(viewport,position={}){
 const context=await browser.newContext({viewport,offline:true,reducedMotion:'reduce'});
 const page=await context.newPage(),events=[],token='1'.repeat(32);
 page.on('pageerror',()=>errors++);page.on('request',r=>{if(/^https?:/.test(r.url()))requests++;});
 await page.exposeFunction('__bridge',(h,e)=>{assert.equal(h,'lumaEpubEvent');assert.equal(e.token,token);events.push(e);return true;});
 await page.addInitScript(()=>window.flutter_inappwebview={callHandler:(...a)=>window.__bridge(...a)});
 await page.goto(pathToFileURL(asset).href);
 const run=(n,...a)=>page.evaluate(([n,a])=>window.lumaEpub[n](...a),[n,a]);
 assert.equal(await run('begin',token,bytes.length,position,{fontSize:18,measure:68,lineHeight:1.65,derivedPdfDefault:true,reduceMotion:true,hostedV6Fixture:true},false,false,{ready:30,total:31}),true);
 assert.equal(await run('append',bytes.toString('base64')),true);
 assert.equal(await run('finish'),true);
 async function wait(f){for(let i=0;i<160;i++){const e=events.filter(f).at(-1);if(e)return e;await page.waitForTimeout(50);}throw Error('Missing genuine renderer event '+JSON.stringify(events.map(e=>({type:e.type,sourcePage:e.sourcePage,ok:e.ok}))));}
 return {context,page,events,run,wait,last:()=>events.filter(e=>e.type==='position').at(-1)};
}
try{
 for(const dims of [{width:696,height:610},{width:1028,height:580}]){
  const a=await open(dims,{page:17,pageCount:31,fraction:16/30});
  let initial=await a.wait(e=>e.type==='fixtureV6Paint'&&e.sourcePage===17);
  assert.equal(initial.historicalSource17Visible,true);assert.ok(initial.cfi.includes('page-17'));
  assert.equal(a.last().sourcePage,17);assert.equal(a.last().userMoved,false);
  if(dims.width===696){
   await a.page.setViewportSize({width:1028,height:580});await a.page.waitForTimeout(700);
   assert.equal(a.last().sourcePage,17);initial=a.events.filter(e=>e.type==='fixtureV6Paint').at(-1);
   assert.equal(initial.sourcePage,17);assert.equal(initial.historicalSource17Visible,true);
  }
  assert.equal(await a.run('command','next',null,1),true);
  const next=await a.wait(e=>e.type==='fixtureV6Paint'&&e.sourcePage>17);
  assert.notEqual(next.spreadCfi,initial.spreadCfi);
  assert.equal(await a.run('command','prev',null,2),true);
  const prev=await a.wait(e=>e.type==='fixtureV6Paint'&&e.sourcePage<next.sourcePage&&e.historicalSource17Visible&&a.events.indexOf(e)>a.events.indexOf(next));
  assert.equal(prev.spreadCfi,initial.spreadCfi);assert.notEqual(prev.cfi,next.cfi);
  assert.ok(a.events.some(e=>e.type==='position'&&e.userMoved&&e.sourcePage===next.sourcePage));
  assert.ok(a.events.some(e=>e.type==='position'&&e.userMoved&&e.sourcePage===prev.sourcePage));
  // Explicit nearby markers in the same chapter require distinct true CFI
  // anchors and a real moved event; parent's collapsed CFI is not sufficient.
  assert.equal(await a.run('command','sourcePage',17,3),true);
  assert.equal((await a.wait(e=>e.type==='commandResult'&&e.requestId===3)).ok,true);
  const target17=a.last();assert.ok(target17.cfi.includes('page-17'));
  assert.equal(await a.run('command','sourcePage',18,4),true);
  assert.equal((await a.wait(e=>e.type==='commandResult'&&e.requestId===4)).ok,true);
  const target18=a.last();assert.equal(target18.sourcePage,18);assert.ok(target18.cfi.includes('page-18'));assert.notEqual(target17.cfi,target18.cfi);
  assert.ok(a.events.some(e=>e.type==='position'&&e.userMoved&&e.sourcePage===18&&e.cfi===target18.cfi));
  await a.context.close();
  // Preserve exact new marker CFI and previously shipped parent CFI when reopening.
  const modern=await open(dims,{page:18,pageCount:31,cfi:target18.cfi});
  const m=await modern.wait(e=>e.type==='fixtureV6Paint'&&e.sourcePage===18);
  assert.equal(m.cfi,target18.cfi);await modern.context.close();
  const oldCfi='epubcfi(/6/8!/4/2)';
  const legacy=await open(dims,{page:17,pageCount:31,cfi:oldCfi});
  const l=await legacy.wait(e=>e.type==='fixtureV6Paint'&&e.sourcePage===17);
  assert.equal(l.cfi,oldCfi);assert.equal(l.historicalSource17Visible,true);
  await legacy.context.close();
  console.log(JSON.stringify({viewport:dims,source17Painted:true,source17AfterResize:true,nextPage:next.sourcePage,previousPage:prev.sourcePage,historicalSpreadReturned:true,actualSpreadCfiSame:true,distinctMarkerCfis:true,newAndLegacyCfiReopened:true}));
 }
 assert.equal(requests,0);assert.equal(errors,0);
 console.log('PASS actual historical source resume, real spread turns and compatible exact marker CFI');
}finally{await browser.close();}
