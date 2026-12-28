// Offline actual native EPUB reader. No synthetic spread attribute or mock DOM.
// Optional LUMA_EPUB_READER_ASSET points to a scratch-only candidate HTML;
// packaged CI uses the actual regenerated asset by default.
import assert from 'node:assert/strict';
import {readFile,access} from 'node:fs/promises';
import {createRequire} from 'node:module';
import {fileURLToPath,pathToFileURL} from 'node:url';
import path from 'node:path';
const here=path.dirname(fileURLToPath(import.meta.url));
const require=createRequire(process.env.LUMA_EPUB_TEST_PACKAGE||path.resolve(here,'../../../../package.json'));
const {chromium}=require('playwright-core');
const {unzipSync,zipSync,strFromU8,strToU8}=require('fflate');
const asset=process.env.LUMA_EPUB_READER_ASSET||path.resolve(here,'../../../assets/epub/reader.html');
const ordinary=await readFile(process.env.LUMA_EPUB_PROSE_FIXTURE||path.resolve(here,'../../../test/fixtures/native_sample/original/little-window.epub'));
const named=unzipSync(ordinary);
named['EPUB/package.opf']=strToU8(strFromU8(named['EPUB/package.opf']).replace('</metadata>','<meta property="rendition:layout">pre-paginated</meta></metadata>'));
for(const n of ['EPUB/one.xhtml','EPUB/two.xhtml'])named[n]=strToU8(strFromU8(named[n]).replace('</head>','<meta name="viewport" content="width=600,height=800"/></head>'));
const fixed=zipSync(Object.fromEntries(Object.entries(named).map(([name,data])=>[name,name==='mimetype'?[data,{level:0}]:data])),{level:4});
const candidates=[process.env.LUMA_CHROMIUM,process.env.CHROMIUM_EXECUTABLE,process.platform==='win32'?path.join(process.env['ProgramFiles(x86)']||'C:/Program Files (x86)','Microsoft/Edge/Application/msedge.exe'):null,process.platform==='win32'?path.join(process.env.ProgramFiles||'C:/Program Files','Google/Chrome/Application/chrome.exe'):null,process.platform==='win32'?null:'/usr/bin/chromium',process.platform==='win32'?null:'/usr/bin/google-chrome'].filter(Boolean);
let executablePath;for(const x of candidates){try{await access(x);executablePath=x;break;}catch{}}
if(!executablePath)throw Error('Hosted Chromium unavailable');
const browser=await chromium.launch({headless:true,executablePath,args:['--no-sandbox','--disable-dev-shm-usage']});
const errors=[],external=[];
try{
 async function open(bytes,viewport,reducedMotion='no-preference'){
  const context=await browser.newContext({offline:true,viewport,reducedMotion}),page=await context.newPage(),events=[],token='8'.repeat(32);
  page.on('pageerror',()=>errors.push('page-error'));
  page.on('request',r=>{if(/^https?:/.test(r.url()))external.push('network-request');});
  await page.exposeFunction('__foldBridge',(handler,e)=>{assert.equal(handler,'lumaEpubEvent');assert.equal(e.token,token);events.push(e);return true;});
  await page.addInitScript(()=>window.flutter_inappwebview={callHandler:(...a)=>window.__foldBridge(...a)});
  await page.goto(pathToFileURL(asset).href);
  assert.equal(await page.evaluate(({token,count})=>window.lumaEpub.begin(token,count,{},{fontSize:18,measure:68,pageTurnSound:false}),{token,count:bytes.length}),true);
  assert.equal(await page.evaluate(s=>window.lumaEpub.append(s),Buffer.from(bytes).toString('base64')),true);
  assert.equal(await page.evaluate(()=>window.lumaEpub.finish()),true);
  const end=Date.now()+18000;while(Date.now()<end&&!events.some(e=>e.type==='ready')&&!events.some(e=>e.type==='error'))await new Promise(r=>setTimeout(r,50));
  assert.ok(events.some(e=>e.type==='ready'),'actual EPUB ready');
  async function snapshot(){return page.locator('#content > foliate-view').evaluate(v=>{const style=getComputedStyle(v,'::after');return {heads:v.renderer?.heads?.length??0,fixed:v.isFixedLayout,spread:v.hasAttribute('data-spread'),content:style.content,width:style.width,background:style.backgroundImage,mask:style.maskImage,pointerEvents:style.pointerEvents,animationName:style.animationName,transitionDuration:style.transitionDuration};});}
  async function waitSpread(expected){await page.waitForFunction(expected=>{const v=document.querySelector('#content > foliate-view');return !!v&&v.hasAttribute('data-spread')===expected&&((!v.isFixedLayout&&v.renderer?.heads?.length===2)===expected);},expected,{timeout:8000});return snapshot();}
  return {context,page,snapshot,waitSpread};
 }
 function present(s){assert.equal(s.heads,2);assert.equal(s.fixed,false);assert.equal(s.spread,true);assert.equal(s.content,'""');assert.match(s.background,/linear-gradient/);assert.match(s.mask,/linear-gradient/);assert.equal(s.pointerEvents,'none');assert.equal(s.animationName,'none');assert.equal(s.transitionDuration,'0s');assert.ok(parseFloat(s.width)>0&&parseFloat(s.width)<=76);}
 function absent(s){assert.equal(s.spread,false);assert.ok(s.content==='none'||s.content==='normal');assert.equal(s.animationName,'none');}
 const desktop=await open(ordinary,{width:1800,height:850});
 const wide=await desktop.waitSpread(true);present(wide);
 await desktop.page.setViewportSize({width:393,height:780});
 const narrowed=await desktop.waitSpread(false);absent(narrowed);assert.notEqual(narrowed.heads,2);
 await desktop.page.setViewportSize({width:1800,height:850});present(await desktop.waitSpread(true));
 await desktop.context.close();
 const mobile=await open(ordinary,{width:393,height:780});const single=await mobile.waitSpread(false);absent(single);await mobile.context.close();
 const reduced=await open(ordinary,{width:1800,height:850},'reduce');present(await reduced.waitSpread(true));await reduced.context.close();
 const prepaginated=await open(fixed,{width:1800,height:850});const f=await prepaginated.waitSpread(false);assert.equal(f.fixed,true);absent(f);await prepaginated.context.close();
 assert.deepEqual(errors,[]);assert.deepEqual(external,[]);
 console.log(JSON.stringify({test:'actual EPUB static spread binding',wide,narrowed,single,fixed:f,reducedMotionPreservesStaticFold:true,resizeBothDirections:true,external:0,errors:0}));
}finally{await browser.close();}
