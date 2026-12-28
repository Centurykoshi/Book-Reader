// Actual renderer typography test. Uses generated PDF fixture bytes plus an
// authored synthetic EPUB variant; no fonts or converter bytes are changed.
import assert from 'node:assert/strict';
import {readFile,access} from 'node:fs/promises';
import {createRequire} from 'node:module';
import {fileURLToPath,pathToFileURL} from 'node:url';
import path from 'node:path';
const here=path.dirname(fileURLToPath(import.meta.url));
const req=createRequire(path.resolve(here,'../../../../package.json'));
const {chromium}=req('playwright-core');
const {zipSync,unzipSync,strFromU8,strToU8}=req('fflate');
const generated=await readFile(path.resolve(process.argv[2]??path.resolve(here,'../../pdf_conversion/tests/output/prose.pdf.native.epub')));
const direct=await readFile(path.resolve(here,'../../../test/fixtures/native_sample/original/little-window.epub'));
const ordinary=unzipSync(direct);
ordinary['EPUB/one.xhtml']=strToU8(strFromU8(ordinary['EPUB/one.xhtml']).replace('<body>','<body style="font-family:monospace">'));
const authored=zipSync(Object.fromEntries(Object.entries(ordinary).map(([name,data])=>[name,name==='mimetype'?[data,{level:0}]:data])),{level:4});
const asset=path.resolve(here,'../../../assets/epub/reader.html');
const candidates=[process.env.LUMA_CHROMIUM,process.env.CHROMIUM_EXECUTABLE,process.platform==='win32'?path.join(process.env['ProgramFiles(x86)']||'C:/Program Files (x86)','Microsoft/Edge/Application/msedge.exe'):null,process.platform==='win32'?path.join(process.env.ProgramFiles||'C:/Program Files','Google/Chrome/Application/chrome.exe'):null,process.platform==='win32'?null:'/usr/bin/chromium',process.platform==='win32'?null:'/usr/bin/google-chrome'].filter(Boolean);
let executablePath;for(const x of candidates){try{await access(x);executablePath=x;break;}catch{}}
if(!executablePath)throw Error('Hosted Chromium unavailable');
const browser=await chromium.launch({headless:true,executablePath,args:['--no-sandbox','--disable-dev-shm-usage']});
const base={fontSize:18,measure:68,background:0xfffffef9,foreground:0xff202927,derivedPdfDefault:true,fontFamily:''};
try {
 async function open(bytes,appearance){
  const context=await browser.newContext({offline:true,viewport:{width:696,height:610}}),page=await context.newPage();
  const token='4'.repeat(32),events=[],errors=[],external=[];
  page.on('pageerror',()=>errors.push('page-error'));page.on('request',r=>{if(/^https?:/.test(r.url()))external.push('request');});
  await page.exposeFunction('__fontBridge',(handler,e)=>{assert.equal(handler,'lumaEpubEvent');assert.equal(e.token,token);events.push(e);return true;});
  await page.addInitScript(()=>window.flutter_inappwebview={callHandler:(...a)=>window.__fontBridge(...a)});
  await page.goto(pathToFileURL(asset).href);
  assert.ok(await page.evaluate(({token,count,appearance})=>window.lumaEpub.begin(token,count,{},appearance),{token,count:bytes.length,appearance}));
  for(let i=0;i<bytes.length;i+=192*1024)assert.ok(await page.evaluate(s=>window.lumaEpub.append(s),Buffer.from(bytes.subarray(i,i+192*1024)).toString('base64')));
  assert.ok(await page.evaluate(()=>window.lumaEpub.finish()));
  const end=Date.now()+45000;while(Date.now()<end&&!events.some(e=>e.type==='ready')&&!events.some(e=>e.type==='error'))await new Promise(r=>setTimeout(r,60));
  assert.ok(events.some(e=>e.type==='ready'),'real reader ready');
  const chapter=page.frames().find(f=>f!==page.mainFrame()&&f.url()==='about:srcdoc');
  assert.ok(chapter,'actual sanitized chapter frame');
  async function family(){return await chapter.locator('body p').first().evaluate(el=>getComputedStyle(el).fontFamily);}
  async function theme(appearance){assert.ok(await page.evaluate(x=>window.lumaEpub.theme(x),appearance));await page.waitForTimeout(350);}
  async function platformFonts(){
    const session=await context.newCDPSession(page);
    try {
      await session.send('DOM.enable');await session.send('CSS.enable');
      const {root}=await session.send('DOM.getDocument',{depth:-1,pierce:true});
      function find(n){if(n.nodeName==='P'&&(n.children??[]).some(c=>c.nodeValue?.includes('The small luminous window')))return n.nodeId;
        for(const c of [...(n.children??[]),...(n.shadowRoots??[]),...(n.contentDocument?[n.contentDocument]:[])]){const id=find(c);if(id)return id;}return null;}
      const nodeId=find(root);if(!nodeId)return [];
      const {fonts}=await session.send('CSS.getPlatformFontsForNode',{nodeId});
      return fonts.filter(x=>x.glyphCount>0).map(x=>({family:x.familyName,custom:x.isCustomFont}));
    } finally{await session.detach();}
  }
  return {context,page,events,errors,external,chapter,family,theme,platformFonts};
 }
 const a=await open(generated,base);
 const family=await a.family();
 assert.match(family,/Georgia/i);assert.match(family,/Times New Roman/i);assert.match(family,/Noto Serif/i);assert.match(family,/serif/i);
 assert.match(await a.chapter.locator('body p').first().innerText(),/The small luminous window/);
 const actualFonts=await a.platformFonts();
 assert.ok(actualFonts.length>0,'actual glyph platform font evidence required');
 assert.ok(actualFonts.some(f=>!f.custom&&/Georgia|Times New Roman|Noto Serif|Liberation Serif|DejaVu Serif|serif/i.test(f.family)),'actual glyph rendering uses an installed serif family');
 await a.theme({...base,fontFamily:'Monospace'});
 assert.match(await a.family(),/monospace/i);
 await a.theme({...base,fontFamily:'Noto देवनागरी'});assert.match(await a.family(),/Noto देवनागरी/u,'accepted Unicode combining-mark family survives trusted renderer');
 await a.theme(base);assert.match(await a.family(),/Noto Serif/i);
 assert.deepEqual(a.errors,[]);assert.deepEqual(a.external,[]);await a.context.close();
 const b=await open(authored,{...base,derivedPdfDefault:false});
 assert.match(await b.family(),/monospace/i,'ordinary EPUB retains authored body family');
 assert.deepEqual(b.errors,[]);assert.deepEqual(b.external,[]);await b.context.close();
 console.log(JSON.stringify({test:'actual derived PDF default serif and ordinary EPUB authored font',actualFonts,derivedFallback:true,explicitChoicePreserved:true,unicodeFamilyAccepted:true,ordinaryAuthorFontPreserved:true,networkRequests:0,pageErrors:0}));
}finally{await browser.close();}
