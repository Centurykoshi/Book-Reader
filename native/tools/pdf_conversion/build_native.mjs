import {prepareSources} from './prepare_sources.mjs';
await prepareSources();
import fs from 'node:fs/promises';
import {build} from 'esbuild';
import path from 'node:path';
import {createRequire} from 'node:module';
const require=createRequire(import.meta.url);
const root=path.dirname(require.resolve('./build_native.mjs'));
const original=await fs.readFile(path.join(root,'src/pdf-to-epub.ts'),'utf8');
const packed=await build({entryPoints:[path.join(root,'src/epub-pack.worker.ts')],bundle:true,write:false,platform:'browser',format:'esm',target:'chrome110',minify:true,legalComments:'inline'});
const workerText=await fs.readFile(require.resolve('pdfjs-dist/legacy/build/pdf.worker.min.mjs'),'utf8');
let converter=original;
const substitutions=[
 ["export async function convertOriginal(file:Blob,id:string,name:string,signal:AbortSignal,report:Update){","export async function convertOriginal(file:Blob,id:string,name:string,signal:AbortSignal,report:Update){"],
 ["const [lib,{default:url}]=await whileConverting(signal,()=>Promise.all([import('pdfjs-dist/legacy/build/pdf.mjs'),import('pdfjs-dist/legacy/build/pdf.worker.min.mjs?url')]));","const lib = pdfjs; const url=URL.createObjectURL(new Blob([pdfWorkerText],{type:'text/javascript'})); const packUrl=URL.createObjectURL(new Blob([packWorkerText],{type:'text/javascript'}));"],
 ["worker=new Worker(new URL('./epub-pack.worker.ts',import.meta.url),{type:'module'});","worker=new Worker(packUrl,{type:'module'});"],
 ["wasmUrl:new URL('/pdf-codecs/',location.origin).href,",""],
 ["rng.abort();worker?.terminate();","rng.abort();worker?.terminate();URL.revokeObjectURL(url);URL.revokeObjectURL(packUrl);"],
];
for(const [from,to] of substitutions){
 const occurrences=converter.split(from).length-1;if(occurrences!==1)throw Error('Unexpected source shape for native transport: '+from);
 converter=converter.replace(from,to);
}
converter="import * as pdfjs from 'pdfjs-dist/legacy/build/pdf.mjs';\nimport {pdfWorkerText,packWorkerText} from './native-worker-text';\n"+converter;
await fs.writeFile(path.join(root,'src/native-converter.generated.ts'),converter);
await fs.writeFile(path.join(root,'src/native-worker-text.ts'),
 'export const pdfWorkerText='+JSON.stringify(workerText)+';\nexport const packWorkerText='+JSON.stringify(packed.outputFiles[0].text)+';\n');
const result=await build({entryPoints:[path.join(root,'src/native-entry.ts')],bundle:true,write:false,platform:'browser',format:'iife',target:'chrome110',minify:true,legalComments:'inline',external:['node:*'],logLevel:'warning'});
const text=result.outputFiles[0].text.replace(/<\/script/gi,'<\\/script');
const html='<!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'nonce-lumaNativePdfConverterV1\' blob:; worker-src blob:; img-src data: blob:; font-src data: blob:; style-src \'unsafe-inline\'; connect-src blob:; object-src \'none\'; base-uri \'none\'; form-action \'none\'"><title>Luma local PDF conversion</title></head><body><script nonce="lumaNativePdfConverterV1">'+text+'<\/script></body></html>';
await fs.writeFile(path.resolve(root,'../../assets/pdf_conversion/converter.html'),html);
console.log('Native converter bundle',html.length,'chars; exact original logic plus mechanically changed worker transport.');
