import { createRequire } from 'node:module';
import { fileURLToPath,pathToFileURL } from 'node:url';
import { dirname,resolve } from 'node:path';
import { readFile,writeFile } from 'node:fs/promises';
import assert from 'node:assert/strict';
const here=dirname(fileURLToPath(import.meta.url));
const localRequire=createRequire(import.meta.url);
const req=(()=>{try{localRequire.resolve('playwright-core');return localRequire;}catch{return createRequire(resolve(here,'../../../../package.json'));}})();
const { chromium }=req('playwright-core');
import { epub } from './fixture.mjs';
const token='f'.repeat(32);
const b=await chromium.launch({headless:true,executablePath:process.env.CHROMIUM_EXECUTABLE||'/usr/bin/chromium',args:['--no-sandbox','--disable-dev-shm-usage']});
const ctx=await b.newContext({viewport:{width:1000,height:710},offline:true});
const reports=[];
const original=await epub();
await writeFile(resolve(here,'synthetic-local.epub'),original);
const asset=pathToFileURL(resolve(here,'../../../assets/epub/reader.html')).href;
async function run(bytes,{restore=null,negative=false,label='file',data=false,fixed=false}={}){
  const p=await ctx.newPage(), external=[],errors=[], consoleErrors=[];
  p.on('request',r=>{if(/^https?:/.test(r.url()))external.push(r.url());});
  p.on('pageerror',e=>errors.push(String(e)));
  p.on('console',m=>{if(m.type()==='error')consoleErrors.push(m.text());});
  await p.addInitScript(()=>{window.__events=[];window.flutter_inappwebview={callHandler(_name,payload){window.__events.push(payload);return Promise.resolve(true);}};});
  if(data)await p.goto('data:text/html;base64,'+Buffer.from(await readFile(resolve(here,'../../../assets/epub/reader.html'))).toString('base64'));
  else await p.goto(asset);
  assert.equal(await p.evaluate(()=>typeof window.lumaEpub),'object');
  assert.equal(await p.evaluate(({token,length,p})=>window.lumaEpub.begin(token,length,p,{background:0xffede5cc,foreground:0xff222222,fontSize:20}),{token,length:bytes.length,p:restore??{}}),true);
  for(let at=0;at<bytes.length;at+=65536)assert.equal(await p.evaluate(s=>window.lumaEpub.append(s),bytes.subarray(at,at+65536).toString('base64')),true);
  await p.evaluate(()=>window.lumaEpub.finish());
  await p.waitForFunction(()=>window.__events.some(x=>x.type==='ready'||x.type==='error'),{},{timeout:20000});
  let events=await p.evaluate(()=>window.__events);
  if(negative){assert.equal(events.at(-1).type,'error');reports.push({label,events,external,errors});await p.close();return;}
  if(!events.some(x=>x.type==='ready'))throw Error(label+' failed '+JSON.stringify({events,errors,consoleErrors,frames:p.frames().map(f=>f.url())}));
  await p.waitForFunction(()=>window.__events.some(x=>x.type==='position'));
  let f;
  for(let i=0;i<20;i++){f=p.frames().find(x=>x!==p.mainFrame()&&x.url()==='about:srcdoc');if(f)break;await p.waitForTimeout(100);}
  assert.ok(f,'actual local inert srcdoc chapter frame');assert.equal(await f.locator('meta[name="luma-native-chapter"]').count(),1);
  const body=await f.locator('body').innerText();
  const frameSandbox=await f.frameElement().then(el=>el.getAttribute('sandbox'));
  assert.equal(frameSandbox,'allow-same-origin');
  assert.equal(await p.evaluate(()=>window.__epubAttack),undefined);
  assert.equal(external.length,0);assert.equal(errors.length,0);
  assert.ok(body.includes(restore?'Third chapter':'First chapter'),body.slice(0,200));
  let save;
  if(!restore&&!fixed){
    await f.evaluate(()=>{let r=document.createRange();r.selectNodeContents(document.querySelector('#selectme'));let s=window.getSelection();s.removeAllRanges();s.addRange(r);document.dispatchEvent(new Event('selectionchange'));});
    await p.waitForFunction(()=>window.__events.some(x=>x.type==='selection'&&x.text==='Actual selectable local EPUB words.'));
    const selection=await p.evaluate(()=>window.__events.find(x=>x.type==='selection'&&x.text));
    assert.ok(selection.cfi.startsWith('epubcfi('));
    assert.equal(await f.locator('#external').getAttribute('href'),null);
    assert.equal(await f.locator('script,iframe').count(),0);
    const originalCount=await p.evaluate(()=>window.__events.filter(x=>x.type==='position').length);
    await p.evaluate(()=>window.lumaEpub.command('next'));
    await p.waitForFunction(n=>window.__events.filter(x=>x.type==='position').length>n,originalCount);
    await p.evaluate(()=>window.lumaEpub.command('seek',.985));
    await p.waitForFunction(()=>window.__events.some(x=>x.type==='position'&&x.chapter==='Third'));
    save=await p.evaluate(()=>window.__events.filter(x=>x.type==='position').at(-1));
    assert.ok(save.cfi.startsWith('epubcfi('));
    await p.evaluate(()=>window.lumaEpub.theme({background:0xff090909,foreground:0xffffffff,fontSize:24}));
    assert.equal(await p.evaluate(()=>getComputedStyle(document.documentElement).backgroundColor),'rgb(9, 9, 9)');
  }
  events=await p.evaluate(()=>window.__events);
  assert.equal(external.length,0);
  assert.equal(events.some(x=>x.type==='attack'),false);
  reports.push({label,frameSandbox,visibleText:body.slice(0,90),positions:events.filter(x=>x.type==='position').length,selection:events.find(x=>x.type==='selection'&&x.text)||null,external,errors,consoleErrors:consoleErrors.slice(0,10)});
  await p.close();return save;
}
try{
 const save=await run(original,{label:'file actual local reflow/selection/next/seek'});
 await run(original,{restore:save,label:'file exact CFI reopen'});
 await run(await epub({fixed:true}),{label:'file fixed layout',fixed:true});
 await run(await epub({pathTraversal:true}),{negative:true,label:'malformed traversal rejected'});
 await run(Buffer.from('invalid epub'),{negative:true,label:'invalid archive rejected'});
 await writeFile(resolve(here,'epub-renderer-report.json'),JSON.stringify(reports,null,2));
 console.log(JSON.stringify(reports,null,2));
}finally{await b.close();}
