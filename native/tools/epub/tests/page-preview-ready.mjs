// Actual bundled trusted renderer; offline input, no mock view.
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {createRequire} from 'node:module';
import {fileURLToPath,pathToFileURL} from 'node:url';
import path from 'node:path';
const here=path.dirname(fileURLToPath(import.meta.url));
const require=createRequire(path.resolve(here,'../../../../package.json'));
const {chromium}=require('playwright-core');
const asset=path.resolve(here,'../../../assets/epub/reader.html');
const direct=await readFile(path.resolve(here,'../../../test/fixtures/native_sample/original/little-window.epub'));
const browser=await chromium.launch({headless:true,executablePath:process.env.LUMA_CHROMIUM||'/tmp/chromium',args:['--no-sandbox','--disable-dev-shm-usage']});
let errors=0,network=0;
async function open(bytes,source,position={}){
 const context=await browser.newContext({viewport:{width:696,height:610},offline:true});
 const page=await context.newPage(),events=[],token='1'.repeat(32);
 page.on('pageerror',()=>errors++);page.on('request',r=>{if(/^https?:/.test(r.url()))network++;});
 await page.exposeFunction('__bridge',(handler,e)=>{assert.equal(handler,'lumaEpubEvent');assert.equal(e.token,token);events.push(e);return true;});
 await page.addInitScript(()=>window.flutter_inappwebview={callHandler:(...a)=>window.__bridge(...a)});
 await page.goto(pathToFileURL(asset).href);
 const config={fontSize:18,measure:68,reduceMotion:true,hostedV6Fixture:!!source};
 async function run(name,...args){return page.evaluate(([name,args])=>window.lumaEpub[name](...args),[name,args]);}
 assert.equal(await run('begin',token,bytes.length,position,config,false,!source,source??null),true);
 for(let at=0;at<bytes.length;at+=200000)assert.equal(await run('append',bytes.subarray(at,at+200000).toString('base64')),true);
 assert.equal(await run('finish'),true);
 async function wait(test,what){const until=Date.now()+16000;while(Date.now()<until){const found=events.find(test);if(found)return found;await new Promise(r=>setTimeout(r,50));}throw Error('Missing '+what+'; events '+events.map(x=>x.type).join(','));}
 const ready=await wait(e=>e.type==='ready','ready');assert.equal(ready.previewProtocol,1);assert.equal(ready.commandResults,1);
 const first=await wait(e=>e.type==='position'&&e.cfi?.startsWith('epubcfi('),'initial position');
 return {context,page,events,first,run,wait,latest:()=>events.filter(e=>e.type==='position').at(-1)};
}
try{
 const a=await open(direct);
 assert.equal(a.first.canPrev,false);assert.equal(a.first.canNext,true);const original=a.first.cfi;
 assert.equal(await a.run('previewStart',90,1),true);
 const preview=await a.wait(e=>e.type==='previewReady'&&e.requestId===1,'direct preview');
 assert.equal(preview.ok,true);assert.ok(preview.title.length&&preview.lines.length);assert.match(preview.title+' '+preview.lines.join(' '),/lamp/i);
 assert.equal(a.latest().cfi,original); assert.ok(!a.events.some(e=>e.type==='position'&&e.userMoved));
 assert.equal(await a.run('previewStart',0,2),true);
 const p2=await a.wait(e=>e.type==='previewReady'&&e.requestId===2,'new preview');assert.equal(p2.ok,true);
 assert.equal(await a.run('previewRead',1,0,1),null);assert.equal(await a.run('previewCancel',2),true);
 assert.equal(await a.run('command','next',null,3),true);
 const r3=await a.wait(e=>e.type==='commandResult'&&e.requestId===3,'next result');assert.equal(r3.ok,true);
 const moved=await a.wait(e=>e.type==='position'&&e.userMoved&&e.chapter==='The lamp'&&e.cfi!==original,'next chapter CFI');assert.equal(moved.canNext,false);assert.equal(a.events.filter(e=>e.type==='navigationState').at(-1)?.canNext,false);
 assert.equal(await a.run('command','next',null,4),false);
 assert.equal(await a.run('command','prev',null,5),true);
 assert.equal((await a.wait(e=>e.type==='commandResult'&&e.requestId===5,'previous result')).ok,true);
 assert.equal(a.latest().canPrev,false);
 assert.ok(!a.events.some(e=>e.type==='error'));await a.context.close();
 const checkpointPath=process.env.LUMA_CHECKPOINT_EPUB;
 if(checkpointPath){
  const b=await open(await readFile(checkpointPath),{ready:30,total:31});
  assert.equal(b.first.sourcePage,1);const cfi=b.first.cfi;
  assert.equal(await b.run('previewStart',31,11),false);
  assert.equal(await b.run('previewStart',25,12),true);
  const p=await b.wait(e=>e.type==='previewReady'&&e.requestId===12,'source preview');
  assert.equal(p.ok,true);assert.ok(p.title.length&&p.lines.length);
  assert.equal(b.latest().cfi,cfi);assert.ok(!b.events.some(e=>e.type==='position'&&e.userMoved));
  assert.equal(await b.run('command','sourcePage',25,13),true);
  assert.equal((await b.wait(e=>e.type==='commandResult'&&e.requestId===13,'source go result')).ok,true);
  assert.equal(b.latest().sourcePage,25);assert.notEqual(b.latest().cfi,cfi);
  assert.equal(await b.run('command','sourcePage',31,14),false);
  assert.equal(await b.run('command','next',null,15),true);
  assert.equal((await b.wait(e=>e.type==='commandResult'&&e.requestId===15,'checkpoint next')).ok,true);
  const nextPage=b.latest().sourcePage;assert.ok(nextPage>25&&nextPage<=30);await b.wait(e=>e.type==='fixtureV6Paint'&&e.sourcePage===nextPage&&e.cfi===b.latest().cfi,'real next painted source page');
  assert.equal(await b.run('command','prev',null,16),true);
  assert.equal((await b.wait(e=>e.type==='commandResult'&&e.requestId===16,'checkpoint previous')).ok,true);
  assert.ok(b.latest().sourcePage<nextPage);
  assert.ok(!b.events.some(e=>e.type==='error'));await b.context.close();
 }
 assert.equal(errors,0);assert.equal(network,0);
 console.log(JSON.stringify({test:'actual bundled native reader command + detached preview',directPreview:true,independentStagedPosition:true,supersededPreview:true,directionalNavigation:true,boundaryRejection:true,checkpoint:!!checkpointPath,exactSourcePageGo:!!checkpointPath,unavailableSourceRejected:!!checkpointPath,externalRequests:network,pageErrors:errors}));
}finally{await browser.close();}
