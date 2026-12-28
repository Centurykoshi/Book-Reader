// Actual offline Chromium navigation of exact existing authored EPUB fixture.
// No fake position calls: click the visible chapter and press real page keys.
// Native Windows additionally verifies the app-private saved and reopened CFI.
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
const bytes=await readFile(path.resolve(here,'../../../test/fixtures/native_sample/original/little-window.epub'));
assert.equal(bytes.length,1817);
assert.equal(createHash('sha256').update(bytes).digest('hex'),'e72eeda32d6026a81fe1b79f4a2c08785f6ffe47f9e45015496c25c52e9ef443');
const candidates=[process.env.LUMA_CHROMIUM,process.env.CHROMIUM_EXECUTABLE,
 process.platform==='win32'?path.join(process.env['ProgramFiles(x86)']||'C:/Program Files (x86)','Microsoft/Edge/Application/msedge.exe'):null,
 process.platform==='win32'?path.join(process.env.ProgramFiles||'C:/Program Files','Google/Chrome/Application/chrome.exe'):null,
 process.platform==='win32'?null:'/usr/bin/chromium',process.platform==='win32'?null:'/usr/bin/google-chrome'].filter(Boolean);
let executablePath;for(const x of candidates){try{await access(x);executablePath=x;break;}catch{}}
if(!executablePath)throw Error('Hosted offline Chromium unavailable.');
const browser=await chromium.launch({headless:true,executablePath,args:['--no-sandbox','--disable-dev-shm-usage']});
try{
 const errors=[],external=[];
 async function open(pos,enabled){
   const context=await browser.newContext({viewport:{width:696,height:610},offline:true});
   const page=await context.newPage(),events=[],token='1'.repeat(32);
   page.on('pageerror',()=>errors.push('page-error'));
   page.on('request',r=>{if(/^https?:/.test(r.url()))external.push('network-request');});
   await page.exposeFunction('__trustedNavigationBridge',(handler,e)=>{assert.equal(handler,'lumaEpubEvent');assert.equal(e.token,token);events.push(e);return true;});
   await page.addInitScript(()=>window.flutter_inappwebview={callHandler:(...a)=>window.__trustedNavigationBridge(...a)});
   await page.goto(pathToFileURL(asset).href);
   assert.equal(await page.evaluate(({token,count,pos,enabled})=>window.lumaEpub.begin(token,count,pos,{fontSize:18,measure:68,pageTurnSound:enabled},false,true),{token,count:bytes.length,pos,enabled}),true);
   assert.equal(await page.evaluate(s=>window.lumaEpub.append(s),bytes.toString('base64')),true);
   assert.equal(await page.evaluate(()=>window.lumaEpub.finish()),true);
   async function wait(test,what){const end=Date.now()+15000;while(Date.now()<end){const found=events.find(test);if(found)return found;await new Promise(r=>setTimeout(r,50));}throw Error('Missing '+what+'; events: '+events.map(x=>x.type).join(','));}
   async function chapter(n,moved){
     await wait(e=>e.type==='ready'&&e.sections===2,'two-section renderer');
     const paint=await wait(e=>e.type==='fixtureNavigationPaint'&&e.chapter===n,'visible chapter '+n);
     assert.ok(paint.cfi?.startsWith('epubcfi('),'real chapter CFI');
     await wait(e=>e.type==='position'&&e.cfi===paint.cfi&&e.userMoved===moved,'matching real relocation');
     return paint.cfi;
   }
   async function turn(key){await page.mouse.click(530,390);await page.keyboard.press(key);}
   return {context,events,wait,chapter,turn};
 }
 const a=await open({},true),first=await a.chapter(1,false);
 await a.turn('ArrowRight');const second=await a.chapter(2,true);assert.notEqual(first,second);
 const sound=await a.wait(e=>e.type==='fixtureTurnSound','enabled turn commit');assert.equal(sound.enabled,true);assert.equal(typeof sound.started,'boolean');
 await a.context.close();
 const b=await open({cfi:second},false),restore=await b.chapter(2,false);assert.equal(restore,second);
 await b.turn('ArrowLeft');const reverse=await b.chapter(1,true);assert.notEqual(reverse,restore);
 const muted=await b.wait(e=>e.type==='fixtureTurnSound','disabled turn commit');assert.equal(muted.enabled,false);assert.equal(muted.started,false);
 assert.equal(a.events.some(e=>e.type==='error')||b.events.some(e=>e.type==='error'),false);
 await b.context.close();
 assert.deepEqual(errors,[]);assert.deepEqual(external,[]);
 console.log(JSON.stringify({test:'actual offline packaged EPUB keyboard navigation',firstChapter:true,secondChapter:true,realUserRelocation:true,cfiReopen:true,reverseTurn:true,soundScheduled:sound.started,mutedSuppressed:true,physicalAudioOutputVerified:false,networkRequests:0,pageErrors:0}));
}finally{await browser.close();}
