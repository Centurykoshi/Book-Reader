import {chromium} from 'playwright-core';
import {build as viteBuild} from 'vite';
import {createServer as createHttpServer} from 'node:http';
import fs from 'node:fs/promises';
import {createHash} from 'node:crypto';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
import {unzipSync} from 'fflate';
import {createRequire} from 'node:module';
const require=createRequire(import.meta.url);
import {prepareSources} from '../prepare_sources.mjs';
const overall=setTimeout(()=>{console.error('PDF parity overall hard deadline exceeded; no pass claimed.');process.exit(1);},8*60*1000);overall.unref();
const manifest=await prepareSources();
const root=path.resolve('.');
const fixtureRoot=path.resolve(process.env.LUMA_PDF_FIXTURES||'../../test/fixtures/reflow');
const output=path.join(root,'tests/output');await fs.mkdir(output,{recursive:true});
const asset=path.resolve(root,'../../assets/pdf_conversion/converter.html');
const assetDigest=createHash('sha256').update(await fs.readFile(asset)).digest('hex');
if(assetDigest!==manifest.nativeAssetSHA256)throw Error('Checked-in native asset hash mismatch');
const candidates=[process.env.LUMA_CHROMIUM,process.platform==='win32'?path.join(process.env['ProgramFiles(x86)']||'C:/Program Files (x86)','Microsoft','Edge','Application','msedge.exe'):null,
 process.platform==='win32'?path.join(process.env.ProgramFiles||'C:/Program Files','Google','Chrome','Application','chrome.exe'):null,
 process.platform==='win32'?path.join(process.env.ProgramFiles||'C:/Program Files','Microsoft','Edge','Application','msedge.exe'):null,
 process.platform==='win32'?path.join(process.env.LOCALAPPDATA||'C:/Users/runneradmin/AppData/Local','Google','Chrome','Application','chrome.exe'):null,
 process.platform==='win32'?null:'/usr/bin/chromium',process.platform==='win32'?null:'/usr/bin/google-chrome'].filter(Boolean);
let executablePath;
for(const candidate of candidates){try{await fs.access(candidate);executablePath=candidate;break;}catch{}}
if(!executablePath)throw Error('No authorized Chromium/Edge executable available; parity cannot be claimed.');
const browser=await chromium.launch({executablePath,headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});
const referenceOut=path.join(output,'web-reference-dist');
await viteBuild({root,configFile:false,logLevel:'error',build:{outDir:referenceOut,emptyOutDir:true,
 rollupOptions:{input:path.join(root,'reference.html')}},plugins:[{
 name:'existing-web-pdf-codecs',
 async generateBundle(){
  for(const file of ['jbig2_nowasm_fallback.js','openjpeg_nowasm_fallback.js'])
   this.emitFile({type:'asset',fileName:'pdf-codecs/'+file,source:await fs.readFile(require.resolve('pdfjs-dist/wasm/'+file))});
 }
}]});
const mime={'.html':'text/html; charset=utf-8','.js':'text/javascript; charset=utf-8','.mjs':'text/javascript; charset=utf-8','.css':'text/css','.json':'application/json'};
const server=createHttpServer(async(req,res)=>{
 try{
  const pathname=decodeURIComponent(new URL(req.url,'http://127.0.0.1:5178').pathname);
  const target=path.resolve(referenceOut,'.'+pathname);
  if(!target.startsWith(referenceOut+path.sep)){res.writeHead(403).end();return;}
  const data=await fs.readFile(target);
  res.writeHead(200,{'Content-Type':mime[path.extname(target)]||'application/octet-stream'});res.end(data);
 }catch{res.writeHead(404).end();}
});
await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(5178,'127.0.0.1',resolve);});
function identity(buf){
 const digest=createHash('sha256');const h=Buffer.alloc(8);h.writeBigUInt64BE(BigInt(buf.length));digest.update(h);
 for(let i=0;i<buf.length;i+=4*1024*1024)digest.update(createHash('sha256').update(buf.subarray(i,i+4*1024*1024)).digest());
 return 'pdf-epub-v1:'+digest.digest('hex');
}
function semantic(data){
 const zip=unzipSync(data),o={};
 for(const k of Object.keys(zip).sort()){
  let value=zip[k];if(k.endsWith('.opf')){
   const str=Buffer.from(value).toString().replace(/(<meta[^>]*property="dcterms:modified"[^>]*>)[^<]*(<\/meta>)/g,'$1TIME$2');
   value=Buffer.from(str);
  }
  o[k]=createHash('sha256').update(value).digest('hex');
 }
 return o;
}
async function within(label,promise,ms=60000){
 let timer;
 try{return await Promise.race([promise,new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error(label+' exceeded '+ms+'ms')),ms);})]);}
 finally{clearTimeout(timer);}
}
let produced=0,fallback=0;
try{
 for(const name of ['prose.pdf','two-prose.pdf','formatting.pdf','columns.pdf','mixed.pdf','image.pdf','text-and-image.pdf','text-and-jpx.pdf','broken.pdf']){
  const file=path.join(fixtureRoot,name);
  const buf=await fs.readFile(file); // every listed fixture is required
  const id=identity(buf);
  console.log('PARITY START',name,'original web reference');
  const ref=await browser.newPage();
  await ref.route('**/*',r=>r.request().url().startsWith('http://127.0.0.1:5178')||/^(blob|data):/.test(r.request().url())?r.continue():r.abort());
  ref.on('pageerror',e=>console.warn('Reference page error',e.message));
  ref.on('console',m=>{if(m.text().startsWith('WEB PROGRESS')||m.type()==='error')console.log(name,m.text().slice(0,300));});
  await ref.goto('http://127.0.0.1:5178/reference.html');
  await ref.locator('#pdf').setInputFiles(file);
  await ref.waitForFunction(()=>typeof globalThis.webReferenceConvert==='function');
  const web=await within(name+' original web conversion',ref.evaluate(({id,name})=>globalThis.webReferenceConvert(id,name),{id,name}));
  console.log('PARITY WEB RESULT',name,web.status,web.pages,web.fixed,web.message||'');
  await ref.close();
  console.log('PARITY START',name,'native local conversion');
  const native=await browser.newPage();
  let nativeResult,readCalls=0,maxRead=0,total=0,lastPhase='initialization';const writes=[];
  await native.route('**/*',r=>/^(file|blob|data):/.test(r.request().url())?r.continue():r.abort());
  native.on('pageerror',e=>console.warn('Native page error',e.message));
  native.on('console',m=>{if(m.type()==='error'||m.text().startsWith('LUMA_CONVERSION_STAGE'))console.warn('Native console',m.text().slice(0,350));});
  await native.exposeFunction('__localPdfBridge',async(method,token,...args)=>{
   if(token!=='0123456789abcdef0123456789abcdef')throw Error('Unexpected conversion token');
   if(method==='pdfReadRange'){const [a,b]=args;if(!(a>=0&&b<=buf.length&&b>a&&b-a<=131072))throw Error('Bridge bounds');readCalls++;maxRead=Math.max(maxRead,b-a);return buf.subarray(a,b).toString('base64');}
   if(method==='pdfWriteChunk'){const [offset,s]=args;if(offset!==total)throw Error('Bad output offset');const bytes=Buffer.from(s,'base64');if(bytes.length>131072)throw Error('Oversized chunk');writes.push(bytes);total+=bytes.length;return true;}
   if(method==='pdfComplete'){nativeResult={status:'ok',...args[0]};return true;}
   if(method==='pdfFailed'){nativeResult={status:'fallback',message:args[0]};return true;}
   if(method==='pdfProgress'){lastPhase=args.join(' ');console.log(name,'NATIVE PROGRESS',lastPhase);return true;}
   throw Error('unexpected bridge method');
  });
  await native.addInitScript(()=>{globalThis.flutter_inappwebview={callHandler:(...a)=>globalThis.__localPdfBridge(...a)};});
  await native.goto(pathToFileURL(path.resolve(root,'../../assets/pdf_conversion/converter.html')).href);
  await native.waitForFunction(()=>typeof globalThis.lumaNativePdfConverter?.start==='function');
  try{
   await within(name+' native local conversion',native.evaluate(({id,name,size})=>globalThis.lumaNativePdfConverter.start({id,name,size,token:'0123456789abcdef0123456789abcdef'}),{id,name,size:buf.length}));
  }catch(error){
   throw Error(String(error)+'; last native phase '+lastPhase+'; range calls '+readCalls+'; max read '+maxRead+'; emitted bytes '+total);
  }
  await native.close();
  if(!nativeResult)throw Error(name+': no native result');
  if(['prose.pdf','two-prose.pdf','formatting.pdf','text-and-image.pdf','text-and-jpx.pdf'].includes(name)&&web.status!=='ok')throw Error(name+': reference did not produce required actual EPUB: '+web.message);
  if(['image.pdf','broken.pdf'].includes(name)&&web.status!=='fallback')throw Error(name+': reference must preserve Original for this fixture');
  if(['text-and-image.pdf','text-and-jpx.pdf'].includes(name)&&web.fixed!==1)throw Error(name+': reference must preserve the image page in the actual EPUB');
  if(web.status!==nativeResult.status)throw Error(name+': web '+JSON.stringify(web).slice(0,170)+' native '+JSON.stringify(nativeResult));
  if(web.status==='ok'){
   produced++;
   const a=Buffer.from(web.bytes),b=Buffer.concat(writes);
   if(nativeResult.pages!==web.pages||nativeResult.fixed!==web.fixed||b.length!==nativeResult.bytes)throw Error(name+' metadata differs');
   const sa=semantic(a),sb=semantic(b);
   if(JSON.stringify(sa)!==JSON.stringify(sb))throw Error(name+' actual EPUB ZIP semantics differ: '+JSON.stringify({sa,sb}).slice(0,1500));
   await fs.writeFile(path.join(output,name+'.web.epub'),a);
   await fs.writeFile(path.join(output,name+'.native.epub'),b);
   console.log(name,'MATCH actual EPUB',web.pages,'source pages',web.fixed,'fixed pages',Object.keys(sa).length,'ZIP entries; range calls',readCalls,'max',maxRead);
  }else{
   fallback++;
   // The original converter's domain fallback reason is retained verbatim.
   // Malformed parser errors are intentionally surfaced as a safe generic
   // Native message, but both paths must reject the same broken file.
   if(name!=='broken.pdf'&&web.message!==nativeResult.message)throw Error(name+' fallback reason differs: '+web.message+' vs '+nativeResult.message);
   if(name==='broken.pdf'&&!/original PDF is available/i.test(nativeResult.message))throw Error('Missing readable Original fallback');
   console.log(name,'MATCH original fallback',web.message,'range calls',readCalls,'max',maxRead);
  }
 }
 if(produced<5||fallback<2)throw Error('Required actual conversion/fallback coverage missing');
 console.log('REAL ORIGINAL/NATIVE EPUB PARITY '+produced+' generated EPUB pairs; '+fallback+' original fallback pairs.');
}finally{try{await within('Close browser',browser.close(),15000);}finally{await within('Close production reference server',new Promise((resolve,reject)=>server.close(err=>err?reject(err):resolve())),15000);clearTimeout(overall);}}
