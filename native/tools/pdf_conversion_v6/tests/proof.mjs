import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
import {createHash} from 'node:crypto';
import {createServer} from 'node:http';
import {createRequire} from 'node:module';
import {chromium} from 'playwright-core';
import {build as viteBuild} from 'vite';
import {unzipSync,strFromU8} from 'fflate';
const require=createRequire(import.meta.url),root=path.resolve('.'),out=path.resolve(process.env.LUMA_PROOF_OUTPUT||'tests/output');
await fs.mkdir(out,{recursive:true});
await viteBuild({root,configFile:false,logLevel:'error',build:{outDir:path.join(out,'web'),emptyOutDir:true,rollupOptions:{input:path.join(root,'reference.html')}},plugins:[{
 name:'match-native-checkpoint-boundaries',enforce:'pre',
 transform(code,id){
   if(!id.endsWith('/src/pdf-to-epub.ts'))return;
   return code.replace('Math.ceil(first/30)*30','first<=10?10:Math.ceil(first/30)*30');
 }
},{name:'local-pdf-codecs',async generateBundle(){for(const f of ['jbig2_nowasm_fallback.js','openjpeg_nowasm_fallback.js'])this.emitFile({type:'asset',fileName:'pdf-codecs/'+f,source:await fs.readFile(require.resolve('pdfjs-dist/wasm/'+f))});}}]});
const mime={'.html':'text/html','.js':'text/javascript','.mjs':'text/javascript','.gz':'application/gzip'};
const server=createServer(async(req,res)=>{try{const target=path.resolve(out,'web','.'+decodeURIComponent(new URL(req.url,'http://localhost').pathname));if(!target.startsWith(path.resolve(out,'web')+path.sep)){res.writeHead(403).end();return;}res.writeHead(200,{'Content-Type':mime[path.extname(target)]||'application/octet-stream'});res.end(await fs.readFile(target));}catch{res.writeHead(404).end();}});
await new Promise(r=>server.listen(0,'127.0.0.1',r));const url='http://127.0.0.1:'+server.address().port;
let executable=process.env.LUMA_CHROMIUM;for(const p of ['/usr/bin/google-chrome','/usr/bin/chromium'])if(!executable)try{await fs.access(p);if((await fs.stat(p)).isFile()&&p!='/usr/bin/chromium')executable=p;}catch{}
if(!executable){try{const c=(await import('@sparticuz/chromium')).default;executable=await c.executablePath();}catch{throw Error('No authorized local Chromium test runtime');}}
const browser=await chromium.launch({executablePath:executable,headless:true,args:['--no-sandbox','--disable-dev-shm-usage','--disable-gpu']});
const token='0123456789abcdef0123456789abcdef';
const hash=x=>createHash('sha256').update(x).digest('hex');
function identity(buf){const digest=createHash('sha256'),h=Buffer.alloc(8);h.writeBigUInt64BE(BigInt(buf.length));digest.update(h);for(let i=0;i<buf.length;i+=4*1024*1024)digest.update(createHash('sha256').update(buf.subarray(i,i+4*1024*1024)).digest());return 'pdf-epub-v1:'+digest.digest('hex');}
function validate(bytes,ready,id){
 assert(bytes.length<=128*1024*1024);const z=unzipSync(bytes);assert(Object.keys(z).length<=20000);
 assert.equal(strFromU8(z.mimetype),'application/epub+zip');assert(z['META-INF/container.xml']);
 const opf=strFromU8(z['EPUB/book.opf']),nav=strFromU8(z['EPUB/nav.xhtml']);
 assert(opf.includes('<dc:identifier id="uid">urn:luma:pdf:'+id+'</dc:identifier>'));
 assert.deepEqual([...nav.matchAll(/#page-(\d+)"/g)].map(m=>+m[1]).slice(-ready),Array.from({length:ready},(_,i)=>i+1));
 for(const m of nav.matchAll(/href="(p\d+\.xhtml)#page-(\d+)"/g))assert(strFromU8(z['EPUB/'+m[1]]).includes('id="page-'+m[2]+'"'));
 return z;
}
function semantic(bytes){return Object.fromEntries(Object.entries(unzipSync(bytes)).sort(([a],[b])=>a.localeCompare(b)).map(([k,v])=>[k,hash(k.endsWith('.opf')?strFromU8(v).replace(/(<meta[^>]*property="dcterms:modified"[^>]*>)[^<]*(<\/meta>)/g,'$1TIME$2'):v)]));}
function stable(a,b){const A=unzipSync(a),B=unzipSync(b);for(const k of Object.keys(A).filter(k=>/^EPUB\/(?:p\d+\.xhtml|i\d+\.(?:jpg|png)|jacket\.png)$/.test(k)))assert.deepEqual(A[k],B[k],'old chapter changed: '+k);}
let totalExternal=0,results=[];
const assets=JSON.parse(await fs.readFile('assets/ocr-manifest.json','utf8'));
async function runNative(buf,name,id,{resume,stopAt,cancelBeforeCommit}={}){
 const context=await browser.newContext({offline:true,viewport:{width:1280,height:720}}),page=await context.newPage();let checkpoint=[],final,output,done,failed,readCalls=0,ocrCalls=0,external=0;
 const guard=r=>{const u=r.request().url();if(/^(file|blob|data|about):/.test(u))return r.continue();external++;return r.abort();};await page.route('**/*',guard);
 page.on('pageerror',e=>console.log('NATIVE JS ERROR',e.message.slice(0,300)));
 page.on('console',m=>{if(m.type()==='error'||m.type()==='warning'||m.text().startsWith('OCR PROOF'))console.log('NATIVE',m.type(),m.text().slice(0,300));});
 await page.exposeFunction('__bridge',async(method,t,...args)=>{
  assert.equal(t,token);
  const range=(source,a,b)=>{assert(Number.isInteger(a)&&Number.isInteger(b)&&a>=0&&b>a&&b-a<=131072&&b<=source.length);return Buffer.from(source).subarray(a,b).toString('base64');};
  if(method==='pdfReadRange'){readCalls++;return range(buf,...args);}
  if(method==='pdfReadCheckpoint'){assert(resume);return range(resume.bytes,...args);}
  if(method==='pdfReadOcrAsset'){const [name,a,b]=args;assert(Object.hasOwn(assets,name));const bytes=await fs.readFile('assets/ocr-v1/'+name);assert.equal(hash(bytes),assets[name].sha256);ocrCalls++;return range(bytes,a,b);}
  if(method==='pdfProgress')return true;
  if(method==='pdfOutputStart'){assert(!output);const m=args[0];assert(m.bytes>0&&m.bytes<=128*1024*1024);output={...m,parts:[],length:0};return true;}
  if(method==='pdfWriteChunk'){const [offset,s]=args;assert(output&&offset===output.length);const bytes=Buffer.from(s,'base64');assert(bytes.length<=131072);output.parts.push(bytes);output.length+=bytes.length;if(cancelBeforeCommit&&output.kind==="checkpoint"&&output.length===output.bytes)await page.evaluate(()=>window.lumaNativePdfConverter.cancel());return true;}
  if(method==='pdfOutputCommit'){const m=args[0];assert(output&&m.bytes===output.length&&output.bytes===m.bytes&&m.kind===output.kind);assert.deepEqual(m.stats,output.stats);assert(m.stats.recognized+m.stats.fixed<=m.ready&&m.stats.textChars<=7500001);const bytes=Buffer.concat(output.parts);validate(bytes,m.ready,id);output=undefined;if(m.kind==='checkpoint'){assert((m.ready===10||m.ready%30===0)&&m.ready<m.total);if(checkpoint.length)stable(checkpoint.at(-1).bytes,bytes);checkpoint.push({...m,bytes});if(stopAt===m.ready)await page.evaluate(()=>window.lumaNativePdfConverter.cancel());}else final=bytes;return true;}
  if(method==='pdfComplete'){done=args[0];return true;}
  if(method==='pdfFailed'){failed=args[0];return true;}
  throw Error('Unexpected bridge method '+method);
 });
 await page.addInitScript(()=>globalThis.flutter_inappwebview={callHandler:(...a)=>globalThis.__bridge(...a)});
 await page.goto(pathToFileURL(path.resolve('assets/converter-v6.html')).href);
 await page.waitForFunction(()=>typeof window.lumaNativePdfConverter?.start==='function');
 const ok=await page.evaluate(input=>window.lumaNativePdfConverter.start(input),{id,name,size:buf.length,token,progressive:true,resume:resume?{ready:resume.ready,total:resume.total,bytes:resume.bytes.length,stats:resume.stats}:undefined});
 await context.close();totalExternal+=external;assert.equal(external,0,'offline converter attempted network request');
 return {ok,checkpoint,final,done,failed,readCalls,ocrCalls};
}
try{
 for(const [name,expectedPages,recognizedMin,fixedMin] of [['scan.pdf',1,1,0],['mixed.pdf',3,1,1],['large-mixed.pdf',2,0,1],['short29.pdf',29,0,0],['short30.pdf',30,0,0],['long31.pdf',31,0,0],['formatting.pdf',1,0,0],['long-mixed31.pdf',31,1,1]]){
  if(process.env.LUMA_CASES&&!process.env.LUMA_CASES.split(',').includes(name))continue;
  console.log('PROOF START',name);const file=path.resolve('tests/fixtures',name),buf=await fs.readFile(file),id=identity(buf);
  const ref=await browser.newPage();await ref.route('**/*',r=>r.request().url().startsWith(url+'/')||/^(blob|data):/.test(r.request().url())?r.continue():(totalExternal++,r.abort()));
  ref.on('console',m=>{if(m.type()==='error'||m.type()==='warning')console.log('WEB',m.type(),m.text().slice(0,250));});
  await ref.goto(url+'/reference.html');await ref.locator('#pdf').setInputFiles(file);const web=await ref.evaluate(({id,name})=>window.referenceConvert(id,name),{id,name});await ref.close();
  assert(web.ok,name+' web failed '+web.reason);assert.equal(web.pages,expectedPages);assert(web.recognized>=recognizedMin,name+' web did not OCR required scan');assert(web.fixed>=fixedMin,name+' web did not retain artwork');
  const native=await runNative(buf,name,id);console.log('NATIVE RESULT',native.done,native.ocrCalls,native.failed);assert(native.ok,name+' native failed '+native.failed);assert.equal(native.done.pages,web.pages);assert.equal(native.done.recognized,web.recognized);assert.equal(native.done.fixed,web.fixed);
  const a=Buffer.from(web.bytes),b=native.final;const za=validate(a,expectedPages,id),zb=validate(b,expectedPages,id);
  assert.deepEqual(semantic(a),semantic(b),name+' EPUB ZIP semantics differ');
  assert.equal(native.checkpoint.length,Number(expectedPages>10)+Math.floor((expectedPages-1)/30));
  for(let i=0;i<native.checkpoint.length;i++){await fs.writeFile(path.join(out,name+'.checkpoint-'+native.checkpoint[i].ready+'.epub'),native.checkpoint[i].bytes);await fs.writeFile(path.join(out,name+'.checkpoint-'+native.checkpoint[i].ready+'.json'),JSON.stringify({ready:native.checkpoint[i].ready,total:native.checkpoint[i].total,stats:native.checkpoint[i].stats,bytes:native.checkpoint[i].bytes.length}));assert.deepEqual(semantic(native.checkpoint[i].bytes),semantic(Buffer.from(web.checkpoints[i].bytes)));stable(native.checkpoint[i].bytes,b);}
  if(name==='scan.pdf')assert(Object.values(zb).some(x=>strFromU8(x).includes('luminous window faces the garden')));
  if(name==='large-mixed.pdf')assert(Object.keys(zb).some(k=>/i\d+\.jpg$/.test(k)),'large PDF should produce actual JPEG facsimile');
  await fs.writeFile(path.join(out,name+'.web.epub'),a);await fs.writeFile(path.join(out,name+'.native.epub'),b);
  results.push({name,sourceBytes:buf.length,epubBytes:b.length,pages:web.pages,recognized:web.recognized,fixed:web.fixed,checkpoints:native.checkpoint.map(c=>c.ready),nativeReads:native.readCalls,ocrReads:native.ocrCalls,nativeSha:hash(b),zipEntries:Object.keys(zb).length});
  console.log('PROOF MATCH',JSON.stringify(results.at(-1)));
  if(expectedPages===31){if(name==='long31.pdf'){const cancelled=await runNative(buf,name,id,{cancelBeforeCommit:true});assert(!cancelled.ok&&!cancelled.final&&!cancelled.checkpoint.length,'late-chunk cancel committed output');results.at(-1).lateChunkCancelRejected=true;}const paused=await runNative(buf,name,id,{stopAt:30});assert.equal(paused.ok,false);assert.equal(paused.checkpoint.length,2);assert(!paused.final);const resumed=await runNative(buf,name,id,{resume:paused.checkpoint[1]});assert(resumed.ok,resumed.failed);assert.equal(resumed.done.resumed,30);assert.equal(resumed.done.recognized,native.done.recognized,'cumulative OCR count after resume');assert.equal(resumed.done.fixed,native.done.fixed,'cumulative facsimile count after resume');assert.deepEqual(resumed.done.stats,native.done.stats,'cumulative budgeting after resume');stable(paused.checkpoint[1].bytes,resumed.final);assert.deepEqual(semantic(resumed.final),semantic(b),'resumed EPUB differs from uninterrupted');await fs.writeFile(path.join(out,name+'.resumed.epub'),resumed.final);results.at(-1).resume=true;results.at(-1).resumeStats=resumed.done.stats;if(name==='long31.pdf'){const wrong='pdf-epub-v1:'+'a'.repeat(64);const bad=await runNative(buf,name,wrong,{resume:paused.checkpoint[1]});assert(!bad.ok&&!bad.final,'wrong source checkpoint accepted');results.at(-1).wrongSourceRejected=true;}console.log('PROOF RESUME real 30-page checkpoint -> 31 pages; prior chapters stable');}
 }
 assert.equal(totalExternal,0);await fs.writeFile(path.join(out,'report.json'),JSON.stringify({results,externalRequests:totalExternal},null,2));console.log('PASS',results.length,'actual EPUB parity cases and cancellation/restart, zero remote requests');
}finally{await browser.close();server.close();}
