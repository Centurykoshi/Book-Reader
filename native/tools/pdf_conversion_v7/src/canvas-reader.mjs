// Isolated native-only OCR runtime candidate: local worker options supplied
// by existing trusted offline asset boundary. A page timeout recycles only
// its lane; conversion cancellation closes and invalidates the lane.
import {recognizeWithPolicy} from './canvas-policy.mjs';
import {createWorker} from 'tesseract.js';
export function qualityScanReader(signal,workerOptions,{baselineMs=45000,retryMs=12000,totalMs=60000}={}){
 let worker,closed=false,epoch=0,pending=null,initializing=null,retiring=null;
 function recycle(){
  epoch++;const old=worker;worker=undefined;
  if(old){const job=old.terminate().catch(()=>{});retiring=job;void job.finally(()=>{if(retiring===job)retiring=null;});}
 }
 function close(){if(closed)return;closed=true;recycle();pending?.();signal.removeEventListener('abort',close);}
 signal.addEventListener('abort',close,{once:true});
 async function recognize(canvas,ms){
  signal.throwIfAborted();if(closed||ms<=0)return null;
  if(pending)throw Error('Concurrent OCR lane');
  // If prior timed-out initialization/termination remains pending, do not
  // spawn another worker in this lane. Preserve the source page instead.
  if(initializing||retiring)return null;
  const serial=epoch;let timer;
  const guard=new Promise(resolve=>{pending=()=>resolve(null);timer=setTimeout(()=>{recycle();pending?.();},ms);});
  const work=(async()=>{
   if(!worker){
     const opt=await workerOptions();
     if(closed||epoch!==serial)return null;
     const init=createWorker('eng',1,{...opt,errorHandler:()=>{if(epoch===serial){recycle();pending?.();}}});
     initializing=init;
     try{
      const w=await init;
      if(closed||serial!==epoch){await w.terminate();return null;}worker=w;
     }finally{if(initializing===init)initializing=null;}
   }
   // Tesseract 6 internally awaits canvas.toBlob/FileReader before posting to its
   // Worker. Termination during that async load races a late null-worker post.
   // Encode first, then recheck epoch, and submit already-owned local bytes.
   const png=await new Promise(resolve=>canvas.toBlob(resolve,'image/png'));
   if(!png||closed||epoch!==serial||!worker)return null;
   const encoded=new Uint8Array(await png.arrayBuffer());
   if(closed||epoch!==serial||!worker)return null;
   const result=await worker.recognize(encoded,{}, {tsv:true,text:false});
   return closed||epoch!==serial?null:result.data;
  })().catch(()=>{if(epoch===serial)recycle();return null;});
  try{return await Promise.race([work,guard]);}
  finally{clearTimeout(timer);pending=null;signal.throwIfAborted();}
 }
 async function read(canvas){
  signal.throwIfAborted();if(closed)return null;
  try{
   const start=performance.now(),raw=await recognize(canvas,Math.min(baselineMs,totalMs));
   if(!raw)return {blocks:null,baseline:null,choice:'fallback',reason:'baseline-timeout'};
   return await recognizeWithPolicy(canvas,raw,(next)=>recognize(next,Math.min(retryMs,totalMs-(performance.now()-start))),signal);
  }catch(e){signal.throwIfAborted();return {blocks:null,baseline:null,choice:'fallback',reason:'local-ocr-error'};}
 }
 return {read,close};
}
