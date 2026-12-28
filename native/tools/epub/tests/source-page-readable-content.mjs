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
const asset=process.env.LUMA_PROOF_ASSET||path.resolve(here,'../../../assets/epub/reader.html');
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
 for(const dims of [{width:1028,height:490},{width:1028,height:500},{width:1028,height:580}]){
  const a=await open(dims,{page:17,pageCount:31,fraction:16/30});
  let initial=await a.wait(e=>e.type==='fixtureV6Paint'&&e.sourcePage===17);
  assert.equal(initial.historicalSource17Visible,true);assert.ok(initial.cfi.includes('page-17'));
  assert.equal(await a.run('command','next',null,1),true);
  const next=await a.wait(e=>e.type==='fixtureV6Paint'&&e.sourcePage>17);
  assert.equal(await a.run('command','prev',null,2),true);
  const prev=await a.wait(e=>e.type==='fixtureV6Paint'&&e.sourcePage<next.sourcePage&&e.historicalSource17Visible&&a.events.indexOf(e)>a.events.indexOf(next));
  assert.equal(await a.run('previewStart',22,11),true);
  const preview=await a.wait(e=>e.type==='previewReady'&&e.requestId===11);
  assert.equal(preview.ok,true);assert.equal(a.last().cfi,prev.cfi);
  await a.run('previewCancel',11);
  assert.equal(await a.run('command','sourcePage',22,3),true);
  assert.equal((await a.wait(e=>e.type==='commandResult'&&e.requestId===3)).ok,true);
  const target=a.last();
  assert.equal(target.sourcePage,22);assert.ok(target.cfi.includes('page-22'));
  const painted=await a.wait(e=>e.type==='fixtureV6Paint'&&e.sourcePage===22);
  assert.equal(painted.cfi,target.cfi);
  assert.ok(a.events.some(e=>e.type==='position'&&e.userMoved===true&&e.sourcePage===22&&e.cfi===target.cfi));
  await a.page.screenshot({path:'target22-'+dims.height+'.png'});
  await a.context.close();
  const restored=await open(dims,{page:22,pageCount:31,cfi:target.cfi});
  const r=await restored.wait(e=>e.type==='fixtureV6Paint'&&e.sourcePage===22);
  assert.equal(r.cfi,target.cfi);assert.equal(restored.last().userMoved,false);
  assert.equal(await restored.run('command','sourcePage',31,9),false);
  await restored.context.close();
  console.log(JSON.stringify({viewport:dims,initialPage:17,actualNext:next.sourcePage,actualPrevious:prev.sourcePage,previewDidNotMove:true,target22Visible:true,markerCfiRestored:true,pendingPageRejected:true}));
 }
 assert.equal(requests,0);assert.equal(errors,0);
 console.log('PASS exact target22 actual text painted across pane heights, marker CFI reopened and preview unchanged');
}finally{await browser.close();}
