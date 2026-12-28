import {scanReader} from './scan-reader';
import {pageCompressor,imageTarget,losslessPage,shouldCompress} from './image-compression';
import {localPdfRange} from './pdf-local-range';
import {taggedItems,isPaperDecoration} from './pdf-technical-tags';
import {palettePlan} from './pdf-page-palette';
import {independentRaster} from './pdf-inline-art';
import {coverThumb,frontCoverPages,isCoverCanvas,maxSharedCoverBytes,type GeneratedCover} from './pdf-cover-art';
import {outsideCropBitmapPaints,separateVisibleFolio,visibleCropText} from './pdf-visible-crop';
import {assertConverting,conversionCancelled,whileConverting} from './epub-abort';
export type SavedSection={ready:number;total:number;file:Blob};
export type PublishSection=(file:Blob,ready:number,total:number)=>Promise<void>;
type Update=(n:number,total:number,phase:'Converted'|'Reading'|'Recognizing'|'Preserving'|'Finishing')=>void;
export class OriginalOnly extends Error{}
export const pause=(signal:AbortSignal)=>new Promise<void>((resolve,reject)=>{
  if(signal.aborted){reject(conversionCancelled());return;}
  // Yield to page turns, ink, and paint even without requestIdleCallback.
  const w=window as Window&{requestIdleCallback?:(cb:()=>void,o:{timeout:number})=>number;cancelIdleCallback?:(h:number)=>void};
  const end=()=>{signal.removeEventListener('abort',cancel);resolve();};
  const cancel=()=>{w.cancelIdleCallback?.(h);clearTimeout(h);reject(conversionCancelled());};
  const h=w.requestIdleCallback?w.requestIdleCallback(end,{timeout:150}):setTimeout(end,18);
  signal.addEventListener('abort',cancel,{once:true});
});
export async function convertOriginal(file:Blob,id:string,name:string,signal:AbortSignal,report:Update,publish?:PublishSection,resume?:SavedSection){
  await pause(signal);
  const [lib,{default:url}]=await whileConverting(signal,()=>Promise.all([import('pdfjs-dist/legacy/build/pdf.mjs'),import('pdfjs-dist/legacy/build/pdf.worker.min.mjs?url')]));
  assertConverting(signal);lib.GlobalWorkerOptions.workerSrc=url;
  let task:ReturnType<typeof lib.getDocument>|undefined;
  let worker:Worker|undefined, disposed=false,workerFailed=false;
  const lanes:ReturnType<typeof scanReader>[]=[];
  const rng=localPdfRange(lib.PDFDataRangeTransport,file,()=>dispose());
  function dispose(){
    if(disposed)return;
    disposed=true;for(const lane of lanes)lane.close();rng.abort();worker?.terminate();
    // Fire cleanup once, but never make the queue wait for a shut-down PDF worker.
    try{void task?.destroy().catch(()=>{});}catch{}
  }
  signal.addEventListener('abort',dispose,{once:true});
  const rpc=(message:any,transfer:Transferable[]=[])=>whileConverting(signal,()=>new Promise<any>((resolve,reject)=>{
    const active=worker!;
    active.onmessage=e=>{e.data?.error?reject(Error('EPUB packaging failed: '+e.data.error)):resolve(e.data);};
    active.onerror=()=>{workerFailed=true;reject(Error('The background converter stopped.'));};
    active.postMessage(message,transfer);
  }));
  try{
    task=lib.getDocument({range:rng,length:file.size,rangeChunkSize:file.size>64*1024*1024?1048576:131072,disableStream:true,disableAutoFetch:true,
      isEvalSupported:false,enableXfa:false,useSystemFonts:true,useWasm:false,wasmUrl:new URL('/pdf-codecs/',location.origin).href,maxImageSize:-1,canvasMaxAreaInBytes:48*1024*1024});
    worker=new Worker(new URL('./epub-pack.worker.ts',import.meta.url),{type:'module'});
    const doc=await whileConverting(signal,()=>task!.promise), total=doc.numPages;
    assertConverting(signal);
    const permission=await whileConverting(signal,()=>doc.getPermissions());
    if(permission&&!permission.includes(lib.PermissionFlag.COPY))throw new OriginalOnly('The PDF does not allow text copying. The original is available.');
    if(total>8000)throw new OriginalOnly('This book exceeds the local conversion budget. The original is available.');
    const meta=await whileConverting(signal,()=>doc.getMetadata().catch(()=>null));
    const info=(meta?.info??{}) as {Title?:string;Author?:string};
    const tag=(s:string)=>{const v=meta?.metadata?.get(s);return typeof v==='string'?v:Array.isArray(v)?v[0]:undefined;};
    const title=String(info.Title||tag('dc:title')||name.replace(/\.pdf$/i,'')).slice(0,500), creator=String(info.Author||tag('dc:creator')||'').slice(0,500);
    const language=String(tag('dc:language')||'und');
    const compactPage=pageCompressor();
    let recognized=0,imageBytes=0,cover:GeneratedCover|undefined,chars=0,images=0;
    let endOfCoverSearch=frontCoverPages,leadReflowText=0;
    let completed=0;
    if(resume){
      if(resume.total!==total||resume.ready<1||resume.ready>=total)throw Error('Invalid saved page count.');
      const bytes=new Uint8Array(await whileConverting(signal,()=>resume.file.arrayBuffer()));
      imageBytes=await rpc({type:'restore',bytes,ready:resume.ready,id},[bytes.buffer]);
      completed=resume.ready;
      endOfCoverSearch=0;
    }
    for(let first=completed+1;first<=total;){
      const until=publish?Math.min(total,Math.ceil(first/30)*30):total;
      const fixed:number[]=[],candidates=new Set<number>();
      const ops=lib.OPS;
      for(let n=first;n<=until;n++){
        if(n%16===0)await pause(signal);else assertConverting(signal);
        report(n,total,'Reading');
        const page=await whileConverting(signal,()=>doc.getPage(n));
        try{
          let accepted=false,count=0,itemCount=0;
          try{
            const tc=await whileConverting(signal,()=>page.getTextContent({includeMarkedContent:true,disableNormalization:true}));assertConverting(signal);
            const items=tc.items.filter(i=>'str' in i);
            itemCount=items.length;
            count=items.reduce((sum,i)=>sum+(i.str?.length??0),0);
            // After the text budget is exhausted, retain remaining pages visually.
            chars+=count;
            if(chars<=7_500_000&&count>=45&&items.length<=10000){
              const {fnArray,argsArray}=await whileConverting(signal,()=>page.getOperatorList());assertConverting(signal);
              const outsidePaints=outsideCropBitmapPaints(ops,fnArray,argsArray,page.view);
              const plan=palettePlan(ops,fnArray,argsArray,page.view,outsidePaints);
              // Non-trivial vector artwork, bitmap pages, or an OCR-only layer must not be discarded.
              let fill='',thinClip=false,art=false;
              const gs:Array<[string,boolean]>=[];
              for(let j=0;j<fnArray.length;j++){
                const op=fnArray[j],args=argsArray[j];
                if(op===ops.save){gs.push([fill,thinClip]);continue;}
                if(op===ops.restore){[fill,thinClip]=gs.pop()??['',false];continue;}
                if(op===ops.setFillRGBColor){fill=args?.[0]??'';continue;}
                if(op!==ops.constructPath)continue;
                const box=args?.[2],paint=args?.[0];
                if(box?.length!==4){if(paint!==ops.endPath)art=true;continue;}
                const smaller=Math.min(Math.abs(box[2]-box[0]),Math.abs(box[3]-box[1]));
                if(paint===ops.endPath){
                  if((fnArray[j-1]===ops.clip||fnArray[j-1]===ops.eoClip)&&smaller<2)thinClip=true;
                  continue;
                }
                if(!thinClip&&smaller>6&&!((paint===ops.fill||paint===ops.eoFill)&&(fill==='#ffffff'||isPaperDecoration(fill,args?.[1]?.[0],box,page.view))))art=true;
              }
              if((plan.kind==='text'||plan.kind==='mixed'&&plan.images===1)&&!art){
                const fonts=Object.keys(tc.styles).map(id=>{
                  const f=page.commonObjs.has(id)?page.commonObjs.get(id):null;
                  const s=f?.name??'';
                  return [id,{bold:f?.bold||/bold|demi|heavy/i.test(s),mono:f?.monospace||/mono|courier/i.test(s)||tc.styles[id]?.fontFamily==='monospace',italic:f?.italic||/italic|oblique/i.test(s)}] as const;
                });
                const tree=tc.items.some(i=>'type' in i)?await whileConverting(signal,()=>page.getStructTree().catch(()=>null)):null;
                const monoFonts=new Map(fonts);
                const tagged=taggedItems(tc.items,tree).filter(i=>'str' in i).map(i=>monoFonts.get(i.fontName)?.mono?i:{...i,str:i.str.normalize('NFKC')});
                const readable=outsidePaints.size||plan.kind==='mixed'?visibleCropText(tagged,tc.styles,page.view):tagged;
                if(readable){
                  const {text,folio}=outsidePaints.size?separateVisibleFolio(readable,page.view):{text:readable,folio:undefined};
                  const common={n,items:text,box:page.view,rotation:page.rotate,fonts,folio,confirmedCropBody:outsidePaints.size>0};
                  if(plan.kind==='text')accepted=await rpc({type:'text',...common})==='text';
                  else if(!outsidePaints.size){
                    const artwork=await whileConverting(signal,()=>independentRaster(page,ops,fnArray,argsArray,text,tc.styles,signal));
                    if(artwork&&imageBytes+artwork.bytes.length<=imageTarget){
                      const size=artwork.bytes.length;
                      accepted=await rpc({type:'hybrid',...common,artwork},[artwork.bytes.buffer as ArrayBuffer])==='text';
                      if(accepted)imageBytes+=size;
                    }
                  }
                }
              }
            }
          }catch(error){
            assertConverting(signal);
            if(error instanceof OriginalOnly||workerFailed)throw error;
            // Broken text maps can still render correctly. Preserve this page as an image.
            accepted=false;
          }
          if(accepted){
            report(++completed,total,'Converted');
            if(n<=endOfCoverSearch){
              leadReflowText+=count;
              // Short plain entries can be title/imprint pages, but do not
              // turn art in the book proper into an invented jacket.
              if((count>=270&&itemCount>=5)||leadReflowText>=420)endOfCoverSearch=n-1;
            }
          }else{
            fixed.push(n);
            // A selectable text layer plus unsupported artwork must remain visual;
            // OCR cannot replace the art or introduce guesses from a QR/footer.
            if(count<45)candidates.add(n);
          }
        }finally{page.cleanup();}
      }
      // Workers are reused per import. The packer receives messages in page order
      // even if a later recognition job finishes first.
      const cores=globalThis.navigator?.hardwareConcurrency??2;
      const memory=(globalThis.navigator as Navigator&{deviceMemory?:number})?.deviceMemory??4;
      const limit=memory<4||cores<4?1:cores>=8&&memory>=8?3:2;
      const width=Math.max(1,Math.min(limit,candidates.size));
      while(lanes.length<width)lanes.push(scanReader(signal));
      async function prepare(n:number,lane:number){
        assertConverting(signal);
        const page=await whileConverting(signal,()=>doc.getPage(n)),canvas=document.createElement('canvas');
        try{
          const base=page.getViewport({scale:1});
          const scale=Math.min(3,(total>700?1250:1600)/Math.max(base.width,base.height));
          const viewport=page.getViewport({scale});
          canvas.width=Math.ceil(viewport.width);canvas.height=Math.ceil(viewport.height);
          const paint=page.render({canvas,viewport,background:'white'});
          const kill=()=>{try{paint.cancel();}catch{}};signal.addEventListener('abort',kill,{once:true});
          try{await whileConverting(signal,()=>paint.promise);}finally{signal.removeEventListener('abort',kill);}
          const blocks=candidates.has(n)?await lanes[lane].read(canvas):null;
          return {canvas,blocks};
        }catch(error){canvas.width=canvas.height=1;throw error;}
        finally{page.cleanup();}
      }
      const start=(i:number)=>prepare(fixed[i],i%width).then(value=>({value}),error=>({error}));
      const queue=fixed.slice(0,width).map((_,i)=>start(i));
      for(const [i,n] of fixed.entries()){
        assertConverting(signal);
        report(n,total,candidates.has(n)?'Recognizing':'Preserving');
        const result=await queue.shift()!;
        if('error' in result)throw result.error;
        const {canvas,blocks}=result.value;
        if(i+width<fixed.length)queue.push(start(i+width));
        try{
          if(blocks){
            await rpc({type:'scan',n,blocks});
            recognized++;
            report(++completed,total,'Converted');
            continue;
          }
          const budget=Math.max(20000,Math.floor((imageTarget-imageBytes)/(fixed.length-i+Math.ceil((total-until)*fixed.length/(until-first+1)))));
          const image=await whileConverting(signal,()=>shouldCompress(file)?compactPage(canvas,budget,signal):losslessPage(canvas));
          if(!cover&&n<=endOfCoverSearch){
            try{
              if(isCoverCanvas(canvas)){
                if(image.size<=maxSharedCoverBytes)cover={page:n};
                else{
                  const thumb=await whileConverting(signal,()=>coverThumb(canvas));
                  if(thumb)cover={page:n,thumb};
                }
              }
            }catch{assertConverting(signal);/* Jacket failure never changes reading pages. */}
          }
          imageBytes+=image.size;
          if(imageBytes>138*1024*1024)throw new OriginalOnly('The illustrations exceed the local conversion budget. The original is available.');
          const bytes=new Uint8Array(await whileConverting(signal,()=>image.arrayBuffer()));
          await rpc({type:'image',n,bytes},[bytes.buffer]);
          report(++completed,total,'Converted');
        }finally{canvas.width=canvas.height=1;}
      }
      images+=fixed.length;
      if(publish&&until<total){
        // A snapshot is a real EPUB containing only completed pages. Do not
        // transfer the shared thumbnail, which is needed by later snapshots.
        const bytes=await rpc({type:'snapshot',until,meta:{id,title,creator,language},cover});
        await publish(new Blob([bytes],{type:'application/epub+zip'}),until,total);
        assertConverting(signal);
      }
      first=until+1;
    }
    report(total,total,'Finishing');
    const transfer=cover?.thumb?[cover.thumb.buffer as ArrayBuffer]:[];
    const data=await rpc({type:'finish',until:total,meta:{id,title,creator,language},cover},transfer);
    assertConverting(signal);return {blob:new Blob([data],{type:'application/epub+zip'}),fixed:images-recognized,recognized,pages:total};
  }finally{signal.removeEventListener('abort',dispose);dispose();}
}
