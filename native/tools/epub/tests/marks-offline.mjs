// Actual offline trusted Foliate annotation proof, including genuine pointer
// selection, rendered CSS ranges, real cross-chapter go-to-passage, replay on
// reopened document, independent note/highlight removal and theme refresh.
// Optional LUMA_MARKS_DART runs the actual local Dart store in fresh processes.
import assert from 'node:assert/strict';
import {access,mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {createHash} from 'node:crypto';
import {spawnSync} from 'node:child_process';
import {createRequire} from 'node:module';
import {fileURLToPath,pathToFileURL} from 'node:url';
import path from 'node:path';
const here=path.dirname(fileURLToPath(import.meta.url)),native=path.resolve(here,'../../..');
const require=createRequire(path.resolve(here,'../../../../package.json'));
const {chromium}=require('playwright-core'),{zipSync,strToU8}=require('fflate');
const fixture=zipSync({
 mimetype:[strToU8('application/epub+zip'),{level:0}],
 'META-INF/container.xml':strToU8('<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'),
 'book.opf':strToU8('<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Field Notes</dc:title><dc:identifier id="id">luma-test</dc:identifier><dc:language>en</dc:language></metadata><manifest><item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/><item id="c1" href="chapter1.xhtml" media-type="application/xhtml+xml"/><item id="c2" href="chapter2.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c1"/><itemref idref="c2"/></spine></package>'),
 'nav.xhtml':strToU8('<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body><nav epub:type="toc"><ol><li><a href="chapter1.xhtml">First</a></li><li><a href="chapter2.xhtml">Second</a></li></ol></nav></body></html>'),
 'chapter1.xhtml':strToU8('<html xmlns="http://www.w3.org/1999/xhtml"><head><title>First</title></head><body><h1>First</h1><p>I walked through the quiet garden before sunrise.</p></body></html>'),
 'chapter2.xhtml':strToU8('<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Second</title></head><body><h1>Second</h1><p id="passage">The shadows shortened as the sun came up.</p><p>Two small birds landed beneath the old gate.</p></body></html>'),
},{level:4});
const id=createHash('sha256').update(fixture).digest('hex');
const asset=path.resolve(native,'assets/epub/reader.html');
const candidates=[process.env.LUMA_CHROMIUM,process.env.CHROMIUM_EXECUTABLE,process.platform==='win32'?path.join(process.env['ProgramFiles(x86)']||'C:/Program Files (x86)','Microsoft/Edge/Application/msedge.exe'):null,process.platform==='win32'?path.join(process.env.ProgramFiles||'C:/Program Files','Google/Chrome/Application/chrome.exe'):null,process.platform==='win32'?null:'/usr/bin/chromium',process.platform==='win32'?null:'/usr/bin/google-chrome'].filter(Boolean);
let executablePath;for(const x of candidates){try{await access(x);executablePath=x;break;}catch{}}
if(!executablePath)throw Error('Hosted Chromium unavailable');
const storeRoot=await mkdtemp(path.join(tmpdir(),'luma-annotation-renderer-'));
let persisted=[],storedNoteVerified=false,nativeStoreReopenVerified=false;
function store(action,selection){
 if(process.env.LUMA_MARKS_DART){
   const result=spawnSync(process.env.LUMA_MARKS_DART,[
     '--packages='+path.resolve(native,'.dart_tool/package_config.json'),
     path.resolve(native,'test/marks_renderer_reopen_probe.dart'),storeRoot,id,action,
   ],{cwd:native,input:selection?JSON.stringify(selection):undefined,encoding:'utf8',timeout:15000});
   assert.equal(result.status,0,'standalone actual local annotation store failed');
   const output=JSON.parse(result.stdout.trim());
   if(action==='load')nativeStoreReopenVerified=output.storedNoteVerified&&output.storedColorVerified;
   if(action==='save')assert.ok(output.storedNoteVerified&&output.storedColorVerified);
   storedNoteVerified=output.storedNoteVerified;
   return output.rows;
 }
 if(action==='save'){persisted=[{anchor:{kind:'epub',cfi:selection.cfi},highlight:true,highlightColor:'#add7f3',hasNote:true}];}
 if(action==='remove-highlight')persisted=persisted.map(x=>({...x,highlight:false}));
 if(action==='remove-note')persisted=[];
 return JSON.parse(JSON.stringify(persisted));
}
const browser=await chromium.launch({headless:true,executablePath,args:['--no-sandbox','--disable-dev-shm-usage']});
try{
 const context=await browser.newContext({offline:true,viewport:{width:696,height:610}}),errors=[],external=[];
 const appearance={background:0xfffffef9,foreground:0xff202927,fontSize:18,measure:68};
 async function open(){
   const page=await context.newPage(),events=[],token='b'.repeat(32);
   page.on('pageerror',()=>errors.push('page-error'));page.on('request',r=>{if(/^https?:/.test(r.url()))external.push('request');});
   await page.exposeFunction('__markBridge',(handler,e)=>{assert.equal(handler,'lumaEpubEvent');assert.equal(e.token,token);events.push(e);return true;});
   await page.addInitScript(()=>window.flutter_inappwebview={callHandler:(...a)=>window.__markBridge(...a)});
   await page.goto(pathToFileURL(asset).href);
   assert.ok(await page.evaluate(({token,count,appearance})=>window.lumaEpub.begin(token,count,{},appearance),{token,count:fixture.length,appearance}));
   assert.ok(await page.evaluate(s=>window.lumaEpub.append(s),Buffer.from(fixture).toString('base64')));
   assert.ok(await page.evaluate(()=>window.lumaEpub.finish()));
   async function wait(fn,what){const end=Date.now()+30000;while(Date.now()<end){const got=events.find(fn);if(got)return got;if(events.some(x=>x.type==='error'))throw Error('Reader error');await new Promise(r=>setTimeout(r,60));}throw Error('Missing '+what);}
   await wait(e=>e.type==='ready'&&e.markPaint===true,'actual annotation-capable reader');
   async function chapter(selector){
     const end=Date.now()+12000;
     while(Date.now()<end){for(const f of page.frames().filter(x=>x!==page.mainFrame()&&x.url()==='about:srcdoc')){try{const el=f.locator(selector);if(!(await el.count()))continue;const box=await el.boundingBox();if(box&&box.x>=0&&box.x<696&&box.y>=0&&box.y<610)return f;}catch(e){if(!String(e).includes('detached')&&!String(e).includes('destroyed'))throw e;}}await new Promise(r=>setTimeout(r,80));}
     throw Error('Missing actual chapter');
   }
   let revision=0;
   async function paint(rows){
     const rev=++revision;
     assert.ok(await page.evaluate(({rev,n})=>window.lumaEpub.marksBegin(rev,n),{rev,n:rows.length}));
     for(let i=0;i<rows.length;i+=32)assert.ok(await page.evaluate(({rev,offset,rows})=>window.lumaEpub.marksAppend(rev,offset,rows),{rev,offset:i,rows:rows.slice(i,i+32)}));
     assert.ok(await page.evaluate(rev=>window.lumaEpub.marksCommit(rev),rev));
   }
   return {page,events,wait,chapter,paint};
 }
 async function ranges(f){
   return await f.evaluate(()=>({highlight:[...CSS.highlights.get('luma-reader-highlight-add7f3')??[]].map(r=>r.toString()),note:[...CSS.highlights.get('luma-reader-note')??[]].map(r=>r.toString())}));
 }
 let a=await open();
 await a.page.mouse.click(530,390);await a.page.keyboard.press('ArrowRight');
 await a.wait(e=>e.type==='position'&&e.chapter==='Second'&&e.userMoved===true,'actual keyboard navigation');
await a.page.waitForTimeout(1150);
const f=await a.chapter('#passage');
 const rect=await f.locator('#passage').evaluate(el=>{const t=el.firstChild,r=document.createRange();r.setStart(t,4);r.setEnd(t,11);const x=r.getBoundingClientRect();return {x:x.x+x.width/2,y:x.y+x.height/2};});
 const frameBox=await f.frameElement().then(el=>el.boundingBox());assert.ok(frameBox);
 await a.page.mouse.dblclick(frameBox.x+rect.x,frameBox.y+rect.y,{delay:60});
 const selection=await a.wait(e=>e.type==='selection'&&e.text==='shadows'&&e.cfi,'real actual pointer-selected CFI');
 let rows=store('save',{text:selection.text,cfi:selection.cfi});
 assert.deepEqual(Object.keys(rows[0]).sort(),['anchor','hasNote','highlight','highlightColor'].sort());
 await a.paint(rows);assert.deepEqual(await ranges(f),{highlight:['shadows'],note:['shadows']});
 await f.evaluate(()=>getSelection().removeAllRanges());
 if(process.env.MARK_SCREENSHOT)await a.page.screenshot({path:process.env.MARK_SCREENSHOT});
 // No note body or quote is passed to the trusted renderer.
 assert.ok(await a.page.evaluate(()=>window.lumaEpub.marksBegin(999,1)));
 assert.equal(await a.page.evaluate(m=>window.lumaEpub.marksAppend(999,0,[{...m,note:'not permitted'}]),rows[0]),false);
 assert.equal(await a.page.evaluate(()=>window.lumaEpub.marksCommit(999)),false);
 assert.deepEqual(await ranges(f),{highlight:['shadows'],note:['shadows']},'uncommitted invalid rows preserve existing paint');
 await a.page.close();
 a=await open();rows=store('load');await a.paint(rows);
 assert.ok(await a.page.evaluate(cfi=>window.lumaEpub.revealMark(cfi,1),selection.cfi));
 assert.ok(await a.wait(e=>e.type==='markReveal'&&e.requestId===1&&e.ok===true,'actual cross-chapter go-to-passage'));
 const reopened=await a.chapter('#passage');
 assert.deepEqual(await ranges(reopened),{highlight:['shadows'],note:['shadows']});
 await a.page.evaluate(()=>window.lumaEpub.theme({background:0xff222222,foreground:0xffeeeeee,fontSize:24}));
 await a.page.waitForTimeout(400);assert.deepEqual(await ranges(reopened),{highlight:['shadows'],note:['shadows']});
 rows=store('remove-highlight');await a.paint(rows);assert.deepEqual(await ranges(reopened),{highlight:[],note:['shadows']});
 rows=store('remove-note');await a.paint(rows);assert.deepEqual(await ranges(reopened),{highlight:[],note:[]});
 assert.deepEqual(errors,[]);assert.deepEqual(external,[]);
 console.log(JSON.stringify({test:'actual offline EPUB annotation renderer',pointerSelection:true,highlightRangePaint:true,noteUnderlinePaint:true,actualGoToPassage:true,exactReopenPaint:true,themeRefresh:true,independentRemoval:true,nativeStoreReopenVerified,networkRequests:0,pageErrors:0}));
}finally{await browser.close();await rm(storeRoot,{recursive:true,force:true});}
