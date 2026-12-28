import {scanProse,fromTsv} from './scan-prose.mjs';
import {assertConverting,whileConverting} from './epub-abort';
import type {Worker as OcrWorker} from 'tesseract.js';

export function scanReader(signal:AbortSignal){
  let worker:OcrWorker|undefined,closed=false;
  let failed=()=>{};
  function close(){
    closed=true;
    if(worker)void worker.terminate().catch(()=>{});
    worker=undefined;
    signal.removeEventListener('abort',close);
  }
  signal.addEventListener('abort',close,{once:true});
  async function read(canvas:HTMLCanvasElement){
    assertConverting(signal);
    if(closed)return null;
    let timer:ReturnType<typeof setTimeout>|undefined;
    const failure=new Promise<null>(resolve=>{failed=()=>{close();resolve(null);};});
    try{
      return await whileConverting(signal,()=>Promise.race([
        failure,
        (async()=>{
          if(!worker){
            const {createWorker}=await import('tesseract.js');
            if(closed)return null;
            const base=new URL('/ocr-v1/',location.origin).href;
            const ready=await createWorker('eng',1,{
              workerPath:base+'worker.min.js',workerBlobURL:false,
              corePath:base,langPath:base.slice(0,-1),errorHandler:()=>failed()
            });
            if(closed){await ready.terminate();return null;}
            worker=ready;
            // A later recognition error must settle the active page, not the initialization call.
            (ready as unknown as {worker?:EventTarget}).worker?.addEventListener?.('error',()=>failed(),{once:true});
          }
          const result=await worker.recognize(canvas,{}, {tsv:true,text:false});
          return closed?null:scanProse(fromTsv(result.data),canvas);
        })(),
        new Promise<null>(resolve=>{timer=setTimeout(()=>{close();resolve(null);},60000);})
      ]));
    }catch{
      assertConverting(signal);
      close();
      return null;
    }finally{clearTimeout(timer);}
  }
  return {read,close};
}
