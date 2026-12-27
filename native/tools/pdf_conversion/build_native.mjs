import {prepareSources} from './prepare_sources.mjs';
const manifest=await prepareSources();
import fs from 'node:fs/promises';
import {build,transform} from 'esbuild';
import path from 'node:path';
import {createRequire} from 'node:module';
import {createHash} from 'node:crypto';
const require=createRequire(import.meta.url);
const root=path.dirname(require.resolve('./build_native.mjs'));
const original=await fs.readFile(path.join(root,'src/pdf-to-epub.ts'),'utf8');
const packed=await build({entryPoints:[path.join(root,'src/epub-pack.worker.ts')],bundle:true,write:false,platform:'browser',format:'iife',target:'chrome110',minify:true,legalComments:'inline'});
let workerModule=await fs.readFile(require.resolve('pdfjs-dist/legacy/build/pdf.worker.min.mjs'),'utf8');
let embeddedCodecs='';
for(const [filename,globalName] of [
 ['jbig2_nowasm_fallback.js','__lumaJbig2Codec'],
 ['openjpeg_nowasm_fallback.js','__lumaOpenJpegCodec']
]){
 const codecPath=require.resolve('pdfjs-dist/wasm/'+filename);
 if(createHash('sha256').update(await fs.readFile(codecPath)).digest('hex')!==manifest.codecSHA256[filename])throw Error('Locked PDF.js codec bytes changed: '+filename);
 const codec=await build({entryPoints:[codecPath],bundle:true,write:false,
   platform:'browser',format:'iife',globalName,target:'chrome110',minify:true,legalComments:'inline'});
 embeddedCodecs+=codec.outputFiles[0].text+'\n';
 // Exactly one existing codec-specific dynamic import now uses the same
 // embedded no-WASM module. Preserve the actual PDF.js decoder and function.
 const start=workerModule.indexOf(filename);
 if(start<0||workerModule.indexOf(filename,start+1)>=0)throw Error('Unexpected PDF.js codec source');
 const suffix=workerModule.slice(start);
 const found=suffix.match(/n=\(await import\(\s*\/\*webpackIgnore: true\*\/\s*\/\*@vite-ignore\*\/\s*t\)\)\.default\(\)/);
 if(!found)throw Error('Exact decoder import pattern changed: '+filename);
 const offset=start+found.index;
 if(offset-start>500)throw Error('Unrelated decoder import');
 workerModule=workerModule.slice(0,offset)+'n='+globalName+'.default()'+workerModule.slice(offset+found[0].length);
}
const classic=await transform(embeddedCodecs+workerModule,{loader:'js',format:'iife',target:'chrome110',minify:true,legalComments:'inline'});
const workerText=classic.code;

let converter=original;
const substitutions=[
 ["export async function convertOriginal(file:Blob,id:string,name:string,signal:AbortSignal,report:Update){","export async function convertOriginal(file:Blob,id:string,name:string,signal:AbortSignal,report:Update){"],
 ["const [lib,{default:url}]=await whileConverting(signal,()=>Promise.all([import('pdfjs-dist/legacy/build/pdf.mjs'),import('pdfjs-dist/legacy/build/pdf.worker.min.mjs?url')]));","const lib = pdfjs; const url=URL.createObjectURL(new Blob([pdfWorkerText],{type:'text/javascript'})); const packUrl=URL.createObjectURL(new Blob([packWorkerText],{type:'text/javascript'}));"],
 ["worker=new Worker(new URL('./epub-pack.worker.ts',import.meta.url),{type:'module'});","console.info('LUMA_CONVERSION_STAGE EPUB pack worker initializing');worker=new Worker(packUrl);worker.addEventListener('error',()=>{packFault=true;});await whileConverting(signal,()=>new Promise<void>((resolve,reject)=>{const w=worker!;const cleanup=()=>{clearTimeout(timer);w.removeEventListener('message',ready);w.removeEventListener('error',failed);};const ready=(event:MessageEvent)=>{if(event.data?.__lumaPackReady===true){cleanup();resolve();}};const failed=()=>{packFault=true;cleanup();reject(Error('Local EPUB pack worker failed to initialize.'));};const timer=setTimeout(failed,12000);w.addEventListener('message',ready);w.addEventListener('error',failed,{once:true});}));console.info('LUMA_CONVERSION_STAGE EPUB pack worker ready');"],
 ["wasmUrl:new URL('/pdf-codecs/',location.origin).href,",""],
 ["let worker:Worker|undefined, disposed=false;","let worker:Worker|undefined,pdfPort:Worker|undefined,packFault=false,disposed=false;"],
 ["rng.abort();worker?.terminate();","rng.abort();worker?.terminate();pdfPort?.terminate();lib.GlobalWorkerOptions.workerPort=null;URL.revokeObjectURL(url);URL.revokeObjectURL(packUrl);"],
 ["try{\n    task=lib.getDocument(","try{\n    console.info('LUMA_CONVERSION_STAGE PDF worker initializing');\n    pdfPort=new Worker(url);\n    await whileConverting(signal,()=>new Promise<void>((resolve,reject)=>{const w=pdfPort!;const cleanup=()=>{clearTimeout(timer);w.removeEventListener('message',ready);w.removeEventListener('error',failed);};const ready=(event:MessageEvent)=>{if(event.data?.action==='ready'){cleanup();resolve();}};const failed=()=>{cleanup();reject(Error('Local PDF worker failed to initialize.'));};const timer=setTimeout(failed,12000);w.addEventListener('message',ready);w.addEventListener('error',failed,{once:true});}));\n    lib.GlobalWorkerOptions.workerPort=pdfPort;console.info('LUMA_CONVERSION_STAGE PDF worker ready');\n    task=lib.getDocument("],
 ["const active=worker!;\n    active.onmessage=e=>{e.data?.error?reject(Error('EPUB packaging failed.')):resolve(e.data);};\n    active.onerror=()=>{reject(Error('The background converter stopped.'));};\n    active.postMessage(message,transfer);","const active=worker!;if(packFault){reject(Error('Local EPUB worker did not initialize.'));return;}const cleanup=()=>{clearTimeout(timer);active.onmessage=null;active.onerror=null;};const fail=()=>{cleanup();reject(Error('The background EPUB converter stopped or timed out.'));};const timer=setTimeout(fail,30000);active.onmessage=e=>{cleanup();e.data?.error?reject(Error('EPUB packaging failed.')):resolve(e.data);};active.onerror=fail;try{active.postMessage(message,transfer);}catch{fail();}"],
 ["const doc=await whileConverting(signal,()=>task!.promise), total=doc.numPages;","const doc=await whileConverting(signal,()=>task!.promise), total=doc.numPages;console.info('LUMA_CONVERSION_STAGE PDF document ready');"],
 ["const page=await whileConverting(signal,()=>doc.getPage(n));","if(n===1)console.info('LUMA_CONVERSION_STAGE Loading source page');const page=await whileConverting(signal,()=>doc.getPage(n));"],
 ["const tc=await whileConverting(signal,()=>page.getTextContent({includeMarkedContent:true,disableNormalization:true}));","if(n===1)console.info('LUMA_CONVERSION_STAGE Extracting page text');const tc=await whileConverting(signal,()=>page.getTextContent({includeMarkedContent:true,disableNormalization:true}));if(n===1)console.info('LUMA_CONVERSION_STAGE Page text extracted');"],
 ["const {fnArray,argsArray}=await whileConverting(signal,()=>page.getOperatorList());","if(n===1)console.info('LUMA_CONVERSION_STAGE Inspecting source graphics');const {fnArray,argsArray}=await whileConverting(signal,()=>page.getOperatorList());if(n===1)console.info('LUMA_CONVERSION_STAGE Source graphics inspected');"],
 ["accepted=await rpc({type:'text',n,items:text,box:page.view,rotation:page.rotate,fonts,folio,confirmedCropBody:outsidePaints.size>0})==='text';","if(n===1)console.info('LUMA_CONVERSION_STAGE Laying out EPUB page');accepted=await rpc({type:'text',n,items:text,box:page.view,rotation:page.rotate,fonts,folio,confirmedCropBody:outsidePaints.size>0})==='text';if(n===1)console.info('LUMA_CONVERSION_STAGE EPUB page laid out');"],
 ["report(total,total,'Finishing');","console.info('LUMA_CONVERSION_STAGE Packing EPUB');report(total,total,'Finishing');"],


];
for(const [from,to] of substitutions){
 const occurrences=converter.split(from).length-1;if(occurrences!==1)throw Error('Unexpected source shape for native transport: '+from);
 converter=converter.replace(from,to);
}
converter="import * as pdfjs from 'pdfjs-dist/legacy/build/pdf.mjs';\nimport {pdfWorkerText,packWorkerText} from './native-worker-text';\n"+converter;
await fs.writeFile(path.join(root,'src/native-converter.generated.ts'),converter);
await fs.writeFile(path.join(root,'src/native-worker-text.ts'),
 'export const pdfWorkerText='+JSON.stringify(workerText)+';\nexport const packWorkerText='+JSON.stringify(packed.outputFiles[0].text+'\nself.postMessage({__lumaPackReady:true});')+';\n');
const result=await build({entryPoints:[path.join(root,'src/native-entry.ts')],bundle:true,write:false,platform:'browser',format:'iife',target:'chrome110',minify:true,legalComments:'inline',external:['node:*'],logLevel:'warning'});
const text=result.outputFiles[0].text.replace(/<\/script/gi,'<\\/script');
const html='<!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'nonce-lumaNativePdfConverterV1\' blob:; worker-src blob:; img-src data: blob:; font-src data: blob:; style-src \'unsafe-inline\'; connect-src blob:; object-src \'none\'; base-uri \'none\'; form-action \'none\'"><title>Luma local PDF conversion</title></head><body><script nonce="lumaNativePdfConverterV1">'+text+'<\/script></body></html>';
await fs.writeFile(path.resolve(root,'../../assets/pdf_conversion/converter.html'),html);
console.log('Native converter bundle',html.length,'chars; exact original logic plus mechanically changed worker transport.');
