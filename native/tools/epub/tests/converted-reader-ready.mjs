// Hosted Chromium test of actual packaged reader with genuine converter output.
// This is not a native WebView2 assertion; the native smoke separately waits
// for exact synthetic source identity, real relocation and visible paint.
import assert from 'node:assert/strict';
import {readFile,access} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {createRequire} from 'node:module';
import {fileURLToPath,pathToFileURL} from 'node:url';
import path from 'node:path';
const here=path.dirname(fileURLToPath(import.meta.url));
const req=createRequire(path.resolve(here,'../../../../package.json'));
const {chromium}=req('playwright-core');
const raw=path.resolve(here,'../../../test/fixtures/reflow/prose.pdf');
const expected='375beb5f1e85e42635d905c06cc5f9892fd4237fa6dafe109176147253e06c55';
assert.equal(createHash('sha256').update(await readFile(raw)).digest('hex'),expected,'exact synthetic PDF only');
const converted=path.resolve(process.argv[2]??path.resolve(here,'../../pdf_conversion/tests/output/prose.pdf.native.epub'));
const bytes=await readFile(converted),asset=path.resolve(here,'../../../assets/epub/reader.html');
const candidates=[process.env.LUMA_CHROMIUM,process.env.CHROMIUM_EXECUTABLE,process.platform==='win32'?path.join(process.env['ProgramFiles(x86)']||'C:/Program Files (x86)','Microsoft/Edge/Application/msedge.exe'):null,process.platform==='win32'?path.join(process.env.ProgramFiles||'C:/Program Files','Google/Chrome/Application/chrome.exe'):null,process.platform==='win32'?null:'/usr/bin/chromium',process.platform==='win32'?null:'/usr/bin/google-chrome'].filter(Boolean);
let executablePath;for(const x of candidates){try{await access(x);executablePath=x;break;}catch{}}
if(!executablePath)throw Error('Hosted Chromium not available; reader render not verified.');
const browser=await chromium.launch({headless:true,executablePath,args:['--no-sandbox','--disable-dev-shm-usage']});
try{
 const context=await browser.newContext({viewport:{width:1170,height:720},offline:true});
 const page=await context.newPage(),token='1'.repeat(32),events=[],errors=[],external=[];
 const sanitize=value=>String(value).replace(/(?:blob:|file:|https?:)[^\s"']+/gi,'[local/resource]').replace(/\b[a-f0-9]{32,}\b/gi,'[redacted]').slice(0,240);
 const log=[];
 page.on('pageerror',e=>{errors.push(sanitize(e));console.log('READER PAGE ERROR',sanitize(e));});
 page.on('console',m=>{if(m.text().startsWith('LUMA_EPUB_TRACE')||m.type()==='error'||m.type()==='warning'){const line=sanitize(m.text());if(log.length<50)log.push(line);console.log('READER CONSOLE',m.type(),line);}});
 page.on('request',r=>{if(/^https?:/.test(r.url()))external.push(r.url());});
 await page.exposeFunction('__trustedEpubBridge',(handler,event)=>{
  assert.equal(handler,'lumaEpubEvent');assert.equal(event.token,token);events.push(event);console.log('READER EVENT',event.type);return true;
 });
 // Loader must reject handing any bytes to a module without a native bridge.
 await page.goto(pathToFileURL(asset).href);
 assert.equal(await page.evaluate(({token,length})=>window.lumaEpub.begin(token,length,{},{},true),{token,length:bytes.length}),false);
 // Register trusted bridge, mirroring native handler-first file navigation.
 await page.addInitScript(()=>{window.flutter_inappwebview={callHandler:(...a)=>window.__trustedEpubBridge(...a)};});
 await page.reload();
 assert.equal(await page.evaluate(({token,length})=>window.lumaEpub.begin(token,length,{},{background:0xfffffef9,foreground:0xff202927,fontSize:18,measure:68},true),{token,length:bytes.length}),true);
 for(let i=0;i<bytes.length;i+=192*1024)assert.equal(await page.evaluate(payload=>window.lumaEpub.append(payload),bytes.subarray(i,i+192*1024).toString('base64')),true);
 assert.equal(await page.evaluate(()=>window.lumaEpub.finish()),true);
 const deadline=Date.now()+22000;
 while(Date.now()<deadline&&!events.some(e=>e.type==='fixturePaint')&&!events.some(e=>e.type==='error'))await new Promise(r=>setTimeout(r,50));
 if(!events.some(e=>e.type==='ready')){
   const capability=await page.evaluate(async()=>{
    const blob=URL.createObjectURL(new Blob(['<!doctype html><p>Local inert control</p>'],{type:'text/html'}));
    let fetched=false,loaded=false,sameOrigin=false,bodyPresent=false,fetchError=null;
    try{fetched=(await (await fetch(blob)).text()).includes('Local inert control');}catch(e){fetchError=e.name;}
    const f=document.createElement('iframe');f.setAttribute('sandbox','allow-same-origin');
    const done=new Promise(r=>{f.addEventListener('load',()=>{loaded=true;r();},{once:true});setTimeout(r,1500);});
    f.src=blob;document.body.append(f);await done;
    try{sameOrigin=Boolean(f.contentDocument);bodyPresent=f.contentDocument?.body?.textContent.includes('Local inert control')===true;}catch{}
    f.remove();URL.revokeObjectURL(blob);
    const sd=document.createElement('iframe');sd.setAttribute('sandbox','allow-same-origin');
    let srcdocLoaded=false;const done2=new Promise(r=>{sd.addEventListener('load',()=>{srcdocLoaded=true;r();},{once:true});setTimeout(r,1500);});
    sd.srcdoc='<meta http-equiv="Content-Security-Policy" content="default-src &apos;none&apos;; script-src &apos;none&apos;"><p>Local inert control</p>';document.body.append(sd);await done2;
    let srcdocSameOrigin=false,srcdocBodyPresent=false;try{srcdocSameOrigin=Boolean(sd.contentDocument);srcdocBodyPresent=sd.contentDocument?.body?.textContent.includes('Local inert control')===true;}catch{}sd.remove();
    return {fetched,loaded,sameOrigin,bodyPresent,fetchError,srcdocLoaded,srcdocSameOrigin,srcdocBodyPresent};
   }).catch(e=>({controlError:sanitize(e)}));
   console.log('READER_DIAG_SUMMARY',JSON.stringify({events:events.map(e=>e.type),errors,log,externalRequests:external.length,capability,frameSchemes:page.frames().map(f=>f.url().split(':',1)[0])}));
 }
 assert.ok(events.some(e=>e.type==='ready'&&e.sections===1&&e.fixed===false&&e.positionIntent===1),'real reader ready');
 assert.ok(events.some(e=>e.type==='position'&&e.cfi?.startsWith('epubcfi(')&&e.userMoved===false),'real initial CFI relocation');
 assert.ok(events.some(e=>e.type==='fixturePaint'&&e.visible===true),'actual visible synthetic text range');
 const frame=page.frames().find(f=>f!==page.mainFrame()&&f.url()==='about:srcdoc');assert.ok(frame,'actual inert local srcdoc chapter');
 assert.equal(await frame.locator('meta[name="luma-native-chapter"]').count(),1,'real sanitized chapter marker');
 const body=frame.locator('body');
 assert.ok((await body.innerText()).includes('The small luminous window faces the garden'));
 assert.equal(await frame.frameElement().then(el=>el.getAttribute('sandbox')),'allow-same-origin');
 assert.deepEqual(external,[]);assert.deepEqual(errors,[]);assert.equal(events.some(e=>e.type==='error'),false);
 console.log(JSON.stringify({test:'actual generated EPUB trusted local reader',assetSHA256:createHash('sha256').update(await readFile(asset)).digest('hex'),nativeEpubSHA256:createHash('sha256').update(bytes).digest('hex'),bytes:bytes.length,firstPosition:true,fixtureTextVisible:true,sandbox:'allow-same-origin',externalRequests:0,pageErrors:0},null,2));
}finally{await browser.close();}
