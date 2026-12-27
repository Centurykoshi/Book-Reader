import fs from 'node:fs/promises';
import {Worker as NodeWorker} from 'node:worker_threads';
import {createCanvas} from '@napi-rs/canvas';
import * as pdfjs from 'pdfjs-dist/legacy/build/pdf.mjs';
const text=await fs.readFile('src/native-worker-text.ts','utf8');
const match=text.match(/export const pdfWorkerText=(.+);\nexport const packWorkerText=/s);
if(!match)throw Error('No exact built worker text');
const workerCode=JSON.parse(match[1]);
const prelude=`
const {parentPort}=require('node:worker_threads');
const savedProcess=globalThis.process;
globalThis.process=undefined;globalThis.self=globalThis;self.onmessage=null;
self.postMessage=(data,transfer=[])=>parentPort.postMessage(data,transfer);
const listeners=new Map();
self.addEventListener=(type,handler)=>{if(type!=='message')return;const wrap=data=>handler({data});listeners.set(handler,wrap);parentPort.on('message',wrap)};
self.removeEventListener=(type,handler)=>{const wrap=listeners.get(handler);if(wrap)parentPort.off('message',wrap);listeners.delete(handler)};
`;
class DirectPort{
 constructor(){
  this.child=new NodeWorker(prelude+workerCode,{eval:true});
  this.listeners=new Map();
 }
 postMessage(data,transfer=[]){this.child.postMessage(data,transfer);}
 addEventListener(type,handler){
  const wrapped=type==='message'?data=>handler({data}):handler;this.listeners.set(handler,{type,wrapped});this.child.on(type,wrapped);
 }
 removeEventListener(type,handler){const x=this.listeners.get(handler);if(x)this.child.off(x.type,x.wrapped);this.listeners.delete(handler);}
 terminate(){return this.child.terminate();}
}
globalThis.Worker=DirectPort;
const port=new DirectPort();
await new Promise((resolve,reject)=>{
 const timer=setTimeout(()=>reject(Error('direct classic worker did not announce ready')),12000);
 const ready=e=>{if(e.data?.action==='ready'){clearTimeout(timer);resolve();}};
 port.addEventListener('message',ready);port.addEventListener('error',reject);
});
console.log('Actual direct classic PDF.js worker announced ready.');
pdfjs.GlobalWorkerOptions.workerPort=port;
const source=new Uint8Array(await fs.readFile('fixtures/text-and-jpx.pdf'));
const task=pdfjs.getDocument({data:source,isEvalSupported:false,enableXfa:false,useSystemFonts:true,useWasm:false});
try{
 const doc=await task.promise;
 const page=await doc.getPage(1);const tc=await page.getTextContent();
 if(!tc.items.some(x=>x.str?.includes('luminous window')))throw Error('Missing real text');
 const jpx=await doc.getPage(2),vp=jpx.getViewport({scale:.3});
 const canvas=createCanvas(Math.ceil(vp.width),Math.ceil(vp.height));
 await jpx.render({canvas,viewport:vp,background:'white'}).promise;
 const ctx=canvas.getContext('2d'),pixels=ctx.getImageData(0,0,canvas.width,canvas.height).data;
 const colors=new Set();for(let i=0;i<pixels.length;i+=4)colors.add((pixels[i]<<16)|(pixels[i+1]<<8)|pixels[i+2]);
 if(colors.size<100)throw Error('Embedded OpenJPEG decode produced blank or flattened raster: '+colors.size);
 console.log('Actual direct worker text + embedded OpenJPEG JPX render PASS: '+doc.numPages+' pages, '+colors.size+' distinct rendered colors.');
}finally{await task.destroy().catch(()=>{});pdfjs.GlobalWorkerOptions.workerPort=null;await port.terminate();}
