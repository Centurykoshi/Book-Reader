import fs from 'node:fs/promises';
import {build,transform} from 'esbuild';
import {createRequire} from 'node:module';
import {createHash} from 'node:crypto';
const require=createRequire(import.meta.url),hash=bytes=>createHash('sha256').update(bytes).digest('hex');
const replace=(s,a,b)=>{if(s.split(a).length!==2)throw Error('Source shape changed: '+a.slice(0,120));return s.replace(a,b)};
const manifest={};
const paths={
 'worker.min.js':'tesseract.js/dist/worker.min.js',
 'tesseract-core-lstm.wasm.js':'tesseract.js-core/tesseract-core-lstm.wasm.js',
 'tesseract-core-simd-lstm.wasm.js':'tesseract.js-core/tesseract-core-simd-lstm.wasm.js',
 'eng.traineddata.gz':'@tesseract.js-data/eng/4.0.0_best_int/eng.traineddata.gz'
};
await fs.mkdir('assets/ocr-v1',{recursive:true});await fs.mkdir('public/ocr-v1',{recursive:true});
for(const [name,packagePath] of Object.entries(paths)){
 const data=await fs.readFile(require.resolve(packagePath));manifest[name]={bytes:data.length,sha256:hash(data),dependency:packagePath};
 await fs.writeFile('assets/ocr-v1/'+name,data);await fs.writeFile('public/ocr-v1/'+name,data);
}
await fs.writeFile('src/ocr-manifest.generated.ts','export const assets='+JSON.stringify(manifest)+' as const;');
await fs.writeFile('assets/ocr-manifest.json',JSON.stringify(manifest,null,2));
const packed=await build({entryPoints:['src/epub-pack.worker.ts'],bundle:true,write:false,platform:'browser',format:'iife',target:'chrome110',minify:true,legalComments:'inline'});
let workerModule=await fs.readFile(require.resolve('pdfjs-dist/legacy/build/pdf.worker.min.mjs'),'utf8'),embedded='';
for(const [filename,globalName,expected] of [
 ['jbig2_nowasm_fallback.js','__lumaJbig2Codec','04c795a6657a4553a64b781ea3e85256203d913c3b71b72b85fa3ce00622f458'],
 ['openjpeg_nowasm_fallback.js','__lumaOpenJpegCodec','0f998419819da4491d8302222aa9e2ff2494685641aa2a6c21c3760c29f3e319']
]){
 const codecPath=require.resolve('pdfjs-dist/wasm/'+filename);
 if(hash(await fs.readFile(codecPath))!==expected)throw Error('PDF.js decoder changed');
 const out=await build({entryPoints:[codecPath],bundle:true,write:false,platform:'browser',format:'iife',globalName,target:'chrome110',minify:true,legalComments:'inline'});
 embedded+=out.outputFiles[0].text+'\n';const start=workerModule.indexOf(filename),suffix=workerModule.slice(start);
 const found=suffix.match(/n=\(await import\(\s*\/\*webpackIgnore: true\*\/\s*\/\*@vite-ignore\*\/\s*t\)\)\.default\(\)/);
 if(start<0||!found||found.index>500)throw Error('Decoder transport mismatch');
 const at=start+found.index;workerModule=workerModule.slice(0,at)+'n='+globalName+'.default()'+workerModule.slice(at+found[0].length);
}
const classic=await transform(embedded+workerModule,{loader:'js',format:'iife',target:'chrome110',minify:true,legalComments:'inline'});
await fs.writeFile('src/native-worker-text.ts','export const pdfWorkerText='+JSON.stringify(classic.code)+';\nexport const packWorkerText='+JSON.stringify(packed.outputFiles[0].text+'\nself.postMessage({__lumaPackReady:true});')+';\n');
let converter=await fs.readFile('src/pdf-to-epub.ts','utf8');
// Apply native checkpoint and scan settings without editing pinned web sources.
converter=replace(converter,"Math.ceil(first/30)*30","first<=10?10:Math.min(Math.ceil(first/30)*30,targetPage>=first?targetPage:total)");
converter=replace(converter,"resume?:SavedSection){","resume?:SavedSection,targetPage=1){");
converter=replace(converter,"total>700?1250:1600","total>700?1250:/Android/i.test(navigator.userAgent)?1440:1600");
converter=replace(converter,"const [lib,{default:url}]=await whileConverting(signal,()=>Promise.all([import('pdfjs-dist/legacy/build/pdf.mjs'),import('pdfjs-dist/legacy/build/pdf.worker.min.mjs?url')]));","const lib=pdfjs,url=URL.createObjectURL(new Blob([pdfWorkerText],{type:'text/javascript'})),packUrl=URL.createObjectURL(new Blob([packWorkerText],{type:'text/javascript'}));");
converter=replace(converter,"let worker:Worker|undefined, disposed=false,workerFailed=false;","let worker:Worker|undefined,pdfPort:Worker|undefined,disposed=false,workerFailed=false;");
converter=replace(converter,"rng.abort();worker?.terminate();","rng.abort();worker?.terminate();pdfPort?.terminate();lib.GlobalWorkerOptions.workerPort=null;URL.revokeObjectURL(url);URL.revokeObjectURL(packUrl);");
converter=replace(converter,"wasmUrl:new URL('/pdf-codecs/',location.origin).href,","");
const waitReady=(port,predicate)=>"await whileConverting(signal,()=>new Promise<void>((resolve,reject)=>{const w="+port+"!;const timer=setTimeout(fail,12000);function cleanup(){clearTimeout(timer);w.removeEventListener('message',ready);w.removeEventListener('error',fail);}function fail(){cleanup();reject(Error('Local worker initialization failed'));}function ready(e:MessageEvent){if("+predicate+"){cleanup();resolve();}}w.addEventListener('message',ready);w.addEventListener('error',fail,{once:true});}));";
converter=replace(converter,"try{\n    task=lib.getDocument(","try{\n    pdfPort=new Worker(url);"+waitReady('pdfPort',"e.data?.action==='ready'")+"lib.GlobalWorkerOptions.workerPort=pdfPort;\n    task=lib.getDocument(");
converter=replace(converter,"worker=new Worker(new URL('./epub-pack.worker.ts',import.meta.url),{type:'module'});","worker=new Worker(packUrl);"+waitReady('worker',"e.data?.__lumaPackReady===true"));
converter=replace(converter,"const active=worker!;\n    active.onmessage=e=>{e.data?.error?reject(Error('EPUB packaging failed: '+e.data.error)):resolve(e.data);};\n    active.onerror=()=>{workerFailed=true;reject(Error('The background converter stopped.'));};\n    active.postMessage(message,transfer);","const active=worker!;if(workerFailed){reject(Error('Local EPUB worker unavailable'));return;}const timer=setTimeout(fail,30000);function cleanup(){clearTimeout(timer);active.onmessage=null;active.onerror=null;}function fail(){workerFailed=true;cleanup();reject(Error('Local EPUB worker stopped'));}active.onmessage=e=>{cleanup();e.data?.error?reject(Error('EPUB packaging failed')):resolve(e.data);};active.onerror=fail;try{active.postMessage(message,transfer);}catch{fail();}");
// Native-only receipt adaptation: exact current web source resets cumulative
// text/recognition counters on resume. Keep its chapter bytes/formatting but
// persist saturated text accounting and cumulative OCR/facsimile counts.
// The native receiver must seal these stats with raw file, revision and digest.
converter=replace(converter,"export type SavedSection={ready:number;total:number;file:Blob};","export type NativeReceiptStats={recognized:number;fixed:number;textChars:number};\nexport type SavedSection={ready:number;total:number;file:Blob;stats:NativeReceiptStats};");
converter=replace(converter,"export type PublishSection=(file:Blob,ready:number,total:number)=>Promise<void>;","export type PublishSection=(file:Blob,ready:number,total:number,stats:NativeReceiptStats)=>Promise<void>;");
converter=replace(converter,"completed=resume.ready;\n      endOfCoverSearch=0;","completed=resume.ready;\n      recognized=resume.stats.recognized;images=resume.stats.recognized+resume.stats.fixed;chars=resume.stats.textChars;\n      endOfCoverSearch=0;");
converter=replace(converter,"await publish(new Blob([bytes],{type:'application/epub+zip'}),until,total);","await publish(new Blob([bytes],{type:'application/epub+zip'}),until,total,{recognized,fixed:images-recognized,textChars:Math.min(chars,7500001)});");
converter=replace(converter,"fixed:images-recognized,recognized,pages:total};","fixed:images-recognized,recognized,pages:total,stats:{recognized,fixed:images-recognized,textChars:Math.min(chars,7500001)}};");
converter="import * as pdfjs from 'pdfjs-dist/legacy/build/pdf.mjs';\nimport {pdfWorkerText,packWorkerText} from './native-worker-text';\n"+converter;
await fs.writeFile('src/native-converter.generated.ts',converter);
// Only transport options differ from exact web scanReader; confidence,
// layout, OCR recognition settings, cancellation remain source-identical.
let scan=await fs.readFile('src/scan-reader.ts','utf8');
scan=replace(scan,"const base=new URL('/ocr-v1/',location.origin).href;","const offline=await offlineOcrOptions();");
scan=replace(scan,"workerPath:base+'worker.min.js',workerBlobURL:false,\n              corePath:base,langPath:base.slice(0,-1),errorHandler:()=>failed()","...offline,errorHandler:()=>failed()");
await fs.writeFile('src/native-scan-reader.generated.ts',"import {offlineOcrOptions} from './offline-ocr';\n"+scan);
converter=replace(converter,"from './scan-reader'","from './native-scan-reader.generated'");await fs.writeFile('src/native-converter.generated.ts',converter);
const result=await build({entryPoints:['src/native-entry.ts'],bundle:true,write:false,platform:'browser',format:'iife',target:'chrome110',minify:true,legalComments:'inline',external:['node:*'],logLevel:'warning'});
const script=result.outputFiles[0].text.replace(/<\/script/gi,'<\\/script');
// Deliberately only trusted PDF conversion document. Executable EPUB chapters
// retain their separate strict nonce/sandbox. WASM is not JavaScript eval.
const csp="default-src 'none'; script-src 'nonce-lumaV6Proof' blob: 'wasm-unsafe-eval'; worker-src blob:; img-src data: blob:; font-src data: blob:; style-src 'unsafe-inline'; connect-src blob:; object-src 'none'; base-uri 'none'; form-action 'none'";
await fs.writeFile('assets/converter-v6.html','<!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="'+csp+'"><title>Local PDF conversion</title></head><body><script nonce="lumaV6Proof">'+script+'<\/script></body></html>');
console.log('v6 converter bytes',Buffer.byteLength(script),'OCR asset bytes',Object.values(manifest).reduce((n,v)=>n+v.bytes,0),manifest);
