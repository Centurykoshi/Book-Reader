import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import {pathToFileURL,fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
import {createRequire} from 'node:module';
const here=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..'),v6=path.join(here,'../pdf_conversion_v6'),root=path.resolve(here,'../../assets'),out=path.resolve(process.env.LUMA_V7_PROOF_OUTPUT||path.join(here,'tests/output'));
const require=createRequire(path.join(v6,'package.json')), {chromium}=require('playwright-core'),{unzipSync,strFromU8}=require('fflate');
await fs.mkdir(out,{recursive:true});
let executable=process.env.LUMA_CHROMIUM;
if(!executable)try{await fs.access('/usr/bin/google-chrome');executable='/usr/bin/google-chrome';}catch{}
if(!executable)throw Error('Use vetted hosted/local Chromium path via LUMA_CHROMIUM');
const browser=await chromium.launch({executablePath:executable,headless:true,args:['--no-sandbox','--disable-dev-shm-usage','--disable-gpu']});
const hash=b=>createHash('sha256').update(b).digest('hex'),token='0123456789abcdef0123456789abcdef',revision='english-scan-v7';
const assets=JSON.parse(await fs.readFile(path.join(root,'pdf_conversion_v6/ocr-manifest.json'),'utf8'));
function identity(buf){const d=createHash('sha256'),h=Buffer.alloc(8);h.writeBigUInt64BE(BigInt(buf.length));d.update(h);for(let i=0;i<buf.length;i+=4*1024*1024)d.update(createHash('sha256').update(buf.subarray(i,i+4*1024*1024)).digest());return 'pdf-epub-v1:'+d.digest('hex');}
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
function stable(a,b){const A=unzipSync(a),B=unzipSync(b);for(const k of Object.keys(A).filter(k=>/^EPUB\/(?:p\d+\.xhtml|i\d+\.(?:jpg|png)|jacket\.png)$/.test(k)))assert.deepEqual(A[k],B[k],'prior chapter changed');}
function body(z,n){
 const file=Object.keys(z).filter(k=>/^EPUB\/p\d+\.xhtml$/.test(k)).find(k=>strFromU8(z[k]).includes('id="page-'+n+'"'));assert(file);
 const text=strFromU8(z[file]),anchor=text.indexOf('id="page-'+n+'"');
 const body=text.slice(text.indexOf('</span>',anchor)+7);return body.split(/<span id="page-\d+"|<\/section>/)[0];
}
let externalRequests=0,allErrors=[];
async function runNative(ver,buf,name,{resume,stopAt,cancelBeforeCommit,cancelOcr,wrongRevision,wrongResumeRevision}={}){
 const context=await browser.newContext({offline:true,viewport:{width:1280,height:720}}),page=await context.newPage();
 let checkpoints=[],final,output,done,failed,readCalls=0,ocrCalls=0,external=0,errors=[],cancelIssued=false,rejected=false;
 await page.route('**/*',r=>/^(file|blob|data|about):/.test(r.request().url())?r.continue():(external++,r.abort()));
 page.on('pageerror',e=>{errors.push(e.message);console.log('JS ERROR',e.message.slice(0,160));});
 const id=identity(buf);
 await page.exposeFunction('__bridge',async(method,t,...args)=>{
  assert.equal(t,token);
  const range=(source,a,b)=>{assert(Number.isInteger(a)&&Number.isInteger(b)&&a>=0&&b>a&&b-a<=131072&&b<=source.length);return Buffer.from(source).subarray(a,b).toString('base64');};
  const cancel=async()=>{cancelIssued=true;await page.evaluate(()=>window.lumaNativePdfConverter.cancel());};
  if(method==='pdfReadRange'){readCalls++;return range(buf,...args);}
  if(method==='pdfReadCheckpoint'){assert(resume);return range(resume.bytes,...args);}
  if(method==='pdfReadOcrAsset'){const [n,a,b]=args;assert(Object.hasOwn(assets,n));const raw=await fs.readFile(path.join(root,'pdf_conversion_v6/ocr-v1',n));assert.equal(hash(raw),assets[n].sha256);ocrCalls++;if(cancelOcr&&!cancelIssued)await cancel();return range(raw,a,b);}
  if(method==='pdfProgress')return true;
  if(method==='pdfOutputStart'){
   assert(!output);const m=args[0];if(ver===7)assert.equal(m.revision,revision);else assert(!('revision'in m));
   assert(m.bytes>0&&m.bytes<=128*1024*1024);assert(m.stats.recognized+m.stats.fixed<=m.ready);output={...m,parts:[],length:0};return true;
  }
  if(method==='pdfWriteChunk'){const [offset,s]=args;assert(output&&offset===output.length);const bytes=Buffer.from(s,'base64');assert(bytes.length<=131072);output.parts.push(bytes);output.length+=bytes.length;if(cancelBeforeCommit&&output.length===output.bytes&&!cancelIssued)await cancel();return true;}
  if(method==='pdfOutputCommit'){
   const m=args[0];if(ver===7)assert.equal(m.revision,revision);assert(output&&m.bytes===output.length&&output.bytes===m.bytes&&m.kind===output.kind);assert.deepEqual(m.stats,output.stats);
   const bytes=Buffer.concat(output.parts);validate(bytes,m.ready,id);output=undefined;
   if(m.kind==='checkpoint'){assert(m.ready%30===0&&m.ready<m.total);if(checkpoints.length)stable(checkpoints.at(-1).bytes,bytes);checkpoints.push({...m,bytes});if(stopAt===m.ready)await cancel();}else final=bytes;
   return true;
  }
  if(method==='pdfComplete'){done=args[0];if(ver===7)assert.equal(done.revision,revision);return true;}
  if(method==='pdfFailed'){failed=args[0];return true;}
  throw Error('Unexpected bridge method '+method);
 });
 await page.addInitScript(()=>globalThis.flutter_inappwebview={callHandler:(...a)=>globalThis.__bridge(...a)});
 const file=path.join(root,'pdf_conversion_v'+ver,'converter-v'+ver+'.html');
 try{
  await page.goto(pathToFileURL(file).href);await page.waitForFunction(()=>typeof window.lumaNativePdfConverter?.start==='function');
  if(ver===7)assert.equal(await page.evaluate(()=>window.lumaNativePdfConverter.revision),revision);
  const input={id,name,size:buf.length,token,progressive:true,...(ver===7?{revision:wrongRevision||revision}:{}),resume:resume?{...(ver===7?{revision:wrongResumeRevision||revision}:{}),ready:resume.ready,total:resume.total,bytes:resume.bytes.length,stats:resume.stats}:undefined};
  let ok=false;
  try{ok=await page.evaluate(input=>window.lumaNativePdfConverter.start(input),input);}catch(e){if(wrongRevision)rejected=true;else throw e;}
  assert.equal(external,0);assert.deepEqual(errors,[]);
  return {ok,checkpoints,final,done,failed,readCalls,ocrCalls,rejected,cancelIssued,outputCommitted:!!final};
 }finally{externalRequests+=external;allErrors.push(...errors);await context.close();}
}
try{
 const results={};
 const file=path.join(here,'tests/fixtures/original-scan20.pdf'),buf=await fs.readFile(file),id=identity(buf),manifest=JSON.parse(await fs.readFile(path.join(here,'tests/fixtures/original-scan20.json'),'utf8'));
 console.log('V6 scan corpus actual PDF start',buf.length);const base=await runNative(6,buf,'original-scan20.pdf');assert(base.ok,base.failed);console.log('V6 scan corpus',base.done);
 console.log('V7 scan corpus actual PDF start');const got=await runNative(7,buf,'original-scan20.pdf');assert(got.ok,got.failed);console.log('V7 scan corpus',got.done);
 const A=validate(base.final,20,id),B=validate(got.final,20,id),rows=[];
 for(const [i,f] of manifest.entries()){
  const n=i+1,a=!!A['EPUB/i'+n+'.png']||!!A['EPUB/i'+n+'.jpg'],b=!!B['EPUB/i'+n+'.png']||!!B['EPUB/i'+n+'.jpg'];
  if(f.eligible&&!a)assert.equal(body(A,n),body(B,n),'Already accepted baseline output changed '+f.name);
  if(!f.eligible)assert(b,'Unsafe scan converted: '+f.name);
  rows.push({n,name:f.name,eligible:f.eligible,baseline:!a,v7:!b,baselineBody:body(A,n),v7Body:body(B,n)});
 }
 const eligible=rows.filter(r=>r.eligible),unsafe=rows.filter(r=>!r.eligible);
 assert.equal(eligible.filter(r=>r.baseline).length,8);
 assert.equal(eligible.filter(r=>r.v7).length,12);
 assert.equal(unsafe.filter(r=>r.baseline).length,2);
 assert.equal(unsafe.filter(r=>r.v7).length,0);
 assert.equal(got.done.recognized,12);assert.equal(got.done.fixed,8);
 await fs.writeFile(path.join(out,'original-scan20.v6.epub'),base.final);await fs.writeFile(path.join(out,'original-scan20.v7.epub'),got.final);
 results.scanCorpus={rows,sourceSha256:hash(buf),v6Sha256:hash(base.final),v7Sha256:hash(got.final),baseline:base.done,v7:got.done,ocrCalls:got.ocrCalls};
 console.log('V7 SCAN CORPUS',eligible.filter(r=>r.v7).length,'eligible, unsafe',unsafe.filter(r=>r.v7).length,'prior accepted unchanged');
 const canceled=await runNative(7,buf,'original-scan20.pdf',{cancelOcr:true});assert(!canceled.ok&&canceled.cancelIssued&&!canceled.final&&!canceled.checkpoints.length);results.cancelDuringOcr=true;
 const wrong=await runNative(7,buf,'original-scan20.pdf',{wrongRevision:'english-scan-v6'});assert(wrong.rejected&&wrong.readCalls===0&&!wrong.final);results.wrongRevisionRejected=true;
 const long=await fs.readFile(path.join(v6,'tests/fixtures/long31.pdf')),longId=identity(long);
 console.log('V7 actual progressive31 starts');const v6Long=await runNative(6,long,'long31.pdf');const v7Long=await runNative(7,long,'long31.pdf');assert(v6Long.ok&&v7Long.ok);
 assert.deepEqual(semantic(v6Long.final),semantic(v7Long.final),'born digital layout changed');assert.equal(v7Long.checkpoints.length,1);stable(v7Long.checkpoints[0].bytes,v7Long.final);
 const stop=await runNative(7,long,'long31.pdf',{stopAt:30});assert(!stop.ok&&!stop.final&&stop.checkpoints.length===1);
 const invalid=await runNative(7,long,'long31.pdf',{resume:stop.checkpoints[0],wrongResumeRevision:'english-scan-v6'});assert(!invalid.ok&&!invalid.final&&invalid.readCalls===0);
 const resumed=await runNative(7,long,'long31.pdf',{resume:stop.checkpoints[0]});assert(resumed.ok,resumed.failed);assert.equal(resumed.done.resumed,30);assert.deepEqual(resumed.done.stats,v7Long.done.stats);stable(stop.checkpoints[0].bytes,resumed.final);assert.deepEqual(semantic(v7Long.final),semantic(resumed.final));
 const before=await runNative(7,long,'long31.pdf',{cancelBeforeCommit:true});assert(!before.ok&&!before.final&&!before.checkpoints.length&&before.cancelIssued);
 await fs.writeFile(path.join(out,'long31.v7.checkpoint30.epub'),stop.checkpoints[0].bytes);await fs.writeFile(path.join(out,'long31.v7.final.epub'),v7Long.final);await fs.writeFile(path.join(out,'long31.v7.resumed.epub'),resumed.final);
 results.long31={sourceSha256:hash(long),checkpointSha256:hash(stop.checkpoints[0].bytes),finalSha256:hash(v7Long.final),resumedSha256:hash(resumed.final),bornDigitalV6SemanticEqual:true,wrongResumeRevisionRejected:true,cancelBeforeCommit:true,stats:v7Long.done.stats};
 assert.equal(externalRequests,0);assert.deepEqual(allErrors,[]);
 await fs.writeFile(path.join(out,'report.json'),JSON.stringify({revision,results,externalRequests,allErrors},null,2));
 console.log('PASS actual v7 offline PDF→EPUB 20 scan corpus, 30→31 resume, revision isolation, cancellation; zero external/errors');
}finally{await browser.close();}
