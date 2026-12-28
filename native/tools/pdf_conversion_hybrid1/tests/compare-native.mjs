// Regenerate the two synthetic five-page archives for the Dart per-edition
// smoke. Existing canonical and hybrid assets must already be prepared.
// No web deployment, external requests, user files, or hidden paid service.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import {pathToFileURL,fileURLToPath} from 'node:url';
import {createRequire} from 'node:module';
import {createHash} from 'node:crypto';
const here=path.dirname(fileURLToPath(import.meta.url)),native=path.resolve(here,'../../..'),
 parent=path.resolve(here,'../../pdf_conversion_v6'),req=createRequire(path.join(parent,'package.json'));
const {chromium}=req('playwright-core'),{unzipSync,strFromU8}=req('fflate');
if(process.argv.length!==3)throw Error('Pass fixture root containing fixtures/authored-readable-and-footer.pdf');
const root=path.resolve(process.argv[2]),input=path.join(root,'fixtures/authored-readable-and-footer.pdf'),
 raw=await fs.readFile(input),sha=b=>createHash('sha256').update(b).digest('hex');
assert.equal(raw.length,161869);assert.equal(sha(raw),'b6ff3605fac0fcf4888a723f482aacf8e381cb5726c12084d796527835d83df4');
const h=Buffer.alloc(8);h.writeBigUInt64BE(BigInt(raw.length));const id='pdf-epub-v1:'+createHash('sha256').update(h).update(createHash('sha256').update(raw).digest()).digest('hex');
const shared=path.join(native,'assets/pdf_conversion_v6'),manifest=JSON.parse(await fs.readFile(path.join(shared,'ocr-manifest.json'),'utf8'));
const editions=[
 {name:'english-scan-v6',asset:path.join(shared,'converter-v6.html'),sha:'60d54d1914ea6624a37a28ef64021b148c04fe8aa7cbf99dd3b5a94fd1f50cb9',folder:path.join(root,'output'),envelope:false},
 {name:'english-scan-v6-hybrid1',asset:path.join(native,'assets/pdf_conversion_hybrid1/converter-hybrid1.html'),sha:'cf6c4524eb1b783e42837eb61a377038622a4f69eb770e51debbe4b3a85915c7',folder:path.join(root,'candidate/output'),envelope:true},
];
const executable=process.env.LUMA_CHROMIUM;
if(!executable)throw Error('Set LUMA_CHROMIUM to an existing authorized local Chromium/Edge executable (no browser download).');
const browser=await chromium.launch({headless:true,executablePath:executable,args:['--no-sandbox','--disable-dev-shm-usage','--disable-gpu']});
try {
 for(const edition of editions){
  assert.equal(sha(await fs.readFile(edition.asset)),edition.sha,'pinned converter');
  const c=await browser.newContext({offline:true,viewport:{width:1028,height:721}}),page=await c.newPage();
  let external=0,errors=0,output,final,done,failed;
  const token='0123456789abcdef0123456789abcdef';
  page.on('pageerror',()=>errors++);
  await page.route('**/*',r=>/^(file|blob|data|about):/.test(r.request().url())?r.continue():(external++,r.abort()));
  function range(source,a,b){assert(Number.isInteger(a)&&Number.isInteger(b)&&a>=0&&b>a&&b-a<=131072&&b<=source.length);return source.subarray(a,b).toString('base64');}
  function revision(value){if(edition.envelope)assert.equal(value.revision,edition.name);else assert(!Object.hasOwn(value,'revision'));}
  await page.exposeFunction('__bridge',async(method,t,...a)=>{
   assert.equal(t,token);
   if(method==='pdfReadRange')return range(raw,...a);
   if(method==='pdfReadOcrAsset'){const [name,start,end]=a;assert(Object.hasOwn(manifest,name));const data=await fs.readFile(path.join(shared,'ocr-v1',name));assert.equal(sha(data),manifest[name].sha256);return range(data,start,end);}
   if(method==='pdfProgress')return true;
   if(method==='pdfOutputStart'){assert(!output);revision(a[0]);assert.equal(a[0].kind,'final');output={...a[0],parts:[],length:0};return true;}
   if(method==='pdfWriteChunk'){assert(output&&a[0]===output.length);const b=Buffer.from(a[1],'base64');assert(b.length<=131072);output.parts.push(b);output.length+=b.length;return true;}
   if(method==='pdfOutputCommit'){const v=a[0];revision(v);assert(output&&v.bytes===output.length&&v.bytes===output.bytes&&v.ready===5&&v.total===5&&v.kind==='final');assert.deepEqual(v.stats,output.stats);final=Buffer.concat(output.parts);output=null;return true;}
   if(method==='pdfComplete'){done=a[0];revision(done);return true;}
   if(method==='pdfFailed'){failed=a[0];return true;}
   throw Error('Unexpected local converter handler');
  });
  try{
   await page.addInitScript(()=>globalThis.flutter_inappwebview={callHandler:(...a)=>globalThis.__bridge(...a)});
   await page.goto(pathToFileURL(edition.asset).href);
   const ok=await page.evaluate(x=>window.lumaNativePdfConverter.start(x),{id,token,name:path.basename(input),size:raw.length,progressive:true,...(edition.envelope?{revision:edition.name}:{})});
   assert(ok,failed);assert(final&&done&&done.pages===5&&done.bytes===final.length);assert.equal(external,0);assert.equal(errors,0);
   const z=unzipSync(final),opf=strFromU8(z['EPUB/book.opf']);assert.equal(strFromU8(z.mimetype),'application/epub+zip');assert(opf.includes(id));
   const nav=strFromU8(z['EPUB/nav.xhtml']);assert.deepEqual([...nav.matchAll(/#page-(\d+)"/g)].map(m=>+m[1]).slice(-5),[1,2,3,4,5]);
   assert.equal(opf.includes('content="english-scan-v6-hybrid1"'),edition.envelope);
   if(edition.envelope)assert(z['EPUB/a2.png']&&z['EPUB/a3.png']&&z['EPUB/i5.png']&&done.recognized===1&&done.fixed===1);
   await fs.mkdir(edition.folder,{recursive:true});
   await fs.writeFile(path.join(edition.folder,'native-baseline.epub'),final);
   const report={sourcePages:done.pages,recognized:done.recognized,fixed:done.fixed,stats:done.stats,bytes:final.length,sourceSha:sha(raw),archiveSha:sha(final),revision:edition.name,external,errors};
   await fs.writeFile(path.join(edition.folder,'native-baseline.json'),JSON.stringify(report,null,2));console.log(JSON.stringify(report));
  }finally{await c.close();}
 }
}finally{await browser.close();}
