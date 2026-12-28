// Actual source-anchored rendering of generated v6 checkpoint/final EPUBs.
// Run against the exact synthetic long31 source produced by converter proof.
import assert from 'node:assert/strict';
import {readFile,access} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {createRequire} from 'node:module';
import {fileURLToPath,pathToFileURL} from 'node:url';
import path from 'node:path';
const here=path.dirname(fileURLToPath(import.meta.url));
const require=createRequire(path.resolve(here,'../../../../package.json'));
const {chromium}=require('playwright-core');
assert.equal(process.argv.length,5,'checkpoint EPUB, final EPUB, exact long31 synthetic source required');
const [checkpointPath,finalPath,rawPath]=process.argv.slice(2).map(x=>path.resolve(x));
const raw=await readFile(rawPath);
assert.equal(raw.length,20704);
assert.equal(createHash('sha256').update(raw).digest('hex'),'80f57df4337640c7705e10c6bd77b570939e0064d437f31b68a141a58f60adff');
const asset=path.resolve(here,'../../../assets/epub/reader.html');
const candidates=[process.env.LUMA_CHROMIUM,process.env.CHROMIUM_EXECUTABLE,process.platform==='win32'?path.join(process.env['ProgramFiles(x86)']||'C:/Program Files (x86)','Microsoft/Edge/Application/msedge.exe'):null,process.platform==='win32'?path.join(process.env.ProgramFiles||'C:/Program Files','Google/Chrome/Application/chrome.exe'):null,process.platform==='win32'?null:'/usr/bin/chromium',process.platform==='win32'?null:'/usr/bin/google-chrome'].filter(Boolean);
let executablePath;for(const x of candidates){try{await access(x);executablePath=x;break;}catch{}}
if(!executablePath)throw Error('Hosted Chromium unavailable');
const browser=await chromium.launch({headless:true,executablePath,args:['--no-sandbox','--disable-dev-shm-usage','--disable-gpu']});
try {
 const errors=[],external=[];
 async function open(file,ready,pos){
   const context=await browser.newContext({offline:true,viewport:{width:696,height:610}});
   const page=await context.newPage(),events=[],token='a'.repeat(32),bytes=await readFile(file);
   page.on('pageerror',()=>errors.push('page-error'));page.on('request',r=>{if(/^https?:/.test(r.url()))external.push('network');});
   await page.exposeFunction('__sourceBridge',(handler,e)=>{assert.equal(handler,'lumaEpubEvent');assert.equal(e.token,token);events.push(e);return true;});
   await page.addInitScript(()=>window.flutter_inappwebview={callHandler:(...a)=>window.__sourceBridge(...a)});
   await page.goto(pathToFileURL(asset).href);
   assert.ok(await page.evaluate(({token,count,pos,ready})=>window.lumaEpub.begin(token,count,pos,{fontSize:18,measure:68,derivedPdfDefault:true,hostedV6Fixture:true},false,false,{ready,total:31}),{token,count:bytes.length,pos,ready}));
   for(let i=0;i<bytes.length;i+=192*1024)assert.ok(await page.evaluate(s=>window.lumaEpub.append(s),bytes.subarray(i,i+192*1024).toString('base64')));
   assert.ok(await page.evaluate(()=>window.lumaEpub.finish()));
   async function wait(fn,what){const end=Date.now()+45000;while(Date.now()<end){if(events.some(e=>e.type==='error'))throw Error('renderer error');const e=events.find(fn);if(e)return e;await new Promise(r=>setTimeout(r,50));}throw Error('Missing '+what+'; events: '+events.map(e=>e.type).join(','));}
   async function visible(n){
     const phrase='Page '+n+': The small luminous window faces the garden';
     const end=Date.now()+10000;
     while(Date.now()<end){
       for(const frame of page.frames().filter(f=>f!==page.mainFrame()&&f.url()==='about:srcdoc')){
         const bounds=await frame.frameElement().then(x=>x.boundingBox()).catch(()=>null);
         if(!bounds||bounds.width<=0||bounds.height<=0)continue;
         const rects=await frame.evaluate(phrase=>{
           const tree=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);
           while(tree.nextNode()){const t=tree.currentNode,i=t.data.indexOf(phrase);
             if(i<0)continue;const range=document.createRange();range.setStart(t,i);range.setEnd(t,i+phrase.length);
             return [...range.getClientRects()].map(r=>({left:r.left,top:r.top,right:r.right,bottom:r.bottom}));
           }return [];
         },phrase).catch(()=>[]);
         if(rects.some(r=>Math.min(696,bounds.x+bounds.width,bounds.x+r.right)-Math.max(0,bounds.x,bounds.x+r.left)>4&&Math.min(610,bounds.y+bounds.height,bounds.y+r.bottom)-Math.max(0,bounds.y,bounds.y+r.top)>4))return true;
       }
       await new Promise(r=>setTimeout(r,80));
     }return false;
   }
   async function at(n,moved){
     await wait(e=>e.type==='ready'&&e.sourceAnchors===1,'source anchor ready');
     const position=await wait(e=>e.type==='position'&&e.sourcePage===n&&e.userMoved===moved&&e.cfi?.startsWith('epubcfi('),'source page '+n);
     assert.equal(typeof position.canPrev,'boolean');assert.equal(typeof position.canNext,'boolean');
     assert.ok(await visible(n),'actual visible text for source page '+n);
     await wait(e=>e.type==='fixtureV6Paint'&&e.sourcePage===n&&e.cfi===position.cfi,'matched actual hosted fixture paint');
     return position;
   }
   return {context,page,events,at,cmd:async n=>page.evaluate(n=>window.lumaEpub.command('sourcePage',n),n)};
 }
 const a=await open(checkpointPath,30,{}),first=await a.at(1,false);
 assert.equal(first.fraction,0);assert.equal(first.canPrev,false);
 assert.equal(await a.cmd(31),false,'unavailable next batch not silently clamped');
 assert.equal(await a.cmd(25),true);
 const cut=await a.at(25,true);assert.equal(cut.fraction,24/31);assert.equal(cut.canPrev,true);
 await a.context.close();
 const b=await open(finalPath,31,{cfi:cut.cfi,page:25}),restored=await b.at(25,false);
 assert.equal(restored.cfi,cut.cfi,'exact CFI retained across verified generations');
 assert.equal(await b.cmd(31),true);
 const last=await b.at(31,true);assert.ok(last.fraction>=30/31);assert.equal(last.canPrev,true);
 await b.context.close();
 assert.deepEqual(errors,[]);assert.deepEqual(external,[]);
 console.log(JSON.stringify({test:'actual source-anchored v6 generated EPUB reader',checkpoint30:true,sourcePage25:true,exactCfiCrossGeneration:true,page31AfterFinal:true,unavailablePageRejected:true,visibleTextVerified:true,matchedHostedPaint:true,actualNavFlags:true,networkRequests:0,pageErrors:0}));
}finally{await browser.close();}
