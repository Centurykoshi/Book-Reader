import { bookFile,type Book } from './store';
import { localPdfRange } from './pdf-local-range';

const COVER_W=126,COVER_H=168, cacheName='luma-book-cover-v1';
const canGet=(ext:string)=>['pdf','epub','mobi','azw3','fb2','cbz'].includes(ext);
const requestKey=(id:string)=>new Request(new URL('/__local_reader_cover/'+encodeURIComponent(id),location.origin));
export const coverStyle=(id:string)=>{
  let seed=2166136261;for(const c of id)seed=Math.imul(seed^c.charCodeAt(0),16777619)>>>0;
  return String(seed%9);
};
const logo=(name:string)=>name.replace(/\.[^.]*$/,'').trim().split(/\s+/).slice(0,2).map(w=>Array.from(w)[0]??'').join('').toLocaleUpperCase()||'L';
async function rasterThumbnail(image:ImageBitmap,nativeArtwork=false){
  if(nativeArtwork){
    const fit=Math.min(COVER_W/image.width,COVER_H/image.height,1);
    const canvas=document.createElement('canvas');
    canvas.width=Math.max(1,Math.round(image.width*fit));canvas.height=Math.max(1,Math.round(image.height*fit));
    canvas.getContext('2d')!.drawImage(image,0,0,canvas.width,canvas.height);
    return canvas.toDataURL('image/png');
  }
  const canvas=document.createElement('canvas');canvas.width=COVER_W;canvas.height=COVER_H;
  const c=canvas.getContext('2d')!;c.fillStyle='#f9f7ef';c.fillRect(0,0,COVER_W,COVER_H);
  const fit=Math.min(COVER_W/image.width,COVER_H/image.height);
  c.drawImage(image,(COVER_W-image.width*fit)/2,(COVER_H-image.height*fit)/2,image.width*fit,image.height*fit);
  return canvas.toDataURL('image/webp',.77);
}
async function pdfThumbnail(file:Blob){
  const [{getDocument,GlobalWorkerOptions,PDFDataRangeTransport},{default:workerUrl}]=await Promise.all([
    import('pdfjs-dist/legacy/build/pdf.mjs'),import('pdfjs-dist/legacy/build/pdf.worker.min.mjs?url')
  ]);
  GlobalWorkerOptions.workerSrc=workerUrl;
  const range=localPdfRange(PDFDataRangeTransport,file,()=>{void job.destroy();});
  const pdfOptions={range,rangeChunkSize:192*1024,disableStream:true,disableAutoFetch:true,
    isEvalSupported:false,enableXfa:false,maxImageSize:18_000_000,canvasMaxAreaInBytes:12*1024*1024,useWasm:false,
    wasmUrl:new URL('/pdf-codecs/',location.origin).href};
  const job=getDocument(pdfOptions);
  try{
    const pdf=await job.promise,p=await pdf.getPage(1),base=p.getViewport({scale:1});
    const v=p.getViewport({scale:Math.min(COVER_W/base.width,COVER_H/base.height)});
    const canvas=document.createElement('canvas');canvas.width=Math.ceil(v.width);canvas.height=Math.ceil(v.height);
    const context=canvas.getContext('2d',{alpha:false,willReadFrequently:true})!;
    await p.render({canvas,canvasContext:context,viewport:v}).promise;
    const buf=context.getImageData(0,0,canvas.width,canvas.height).data;
    let visible=0,min=255,max=0;
    for(let i=0;i<buf.length;i+=4){
      const low=Math.min(buf[i],buf[i+1],buf[i+2]), high=Math.max(buf[i],buf[i+1],buf[i+2]);
      visible+=Number(low<=224);min=Math.min(min,low);max=Math.max(max,high);
    }
    if(visible<20||max-min<13)return null;
    return canvas.toDataURL('image/webp',.77);
  }finally{await job.destroy();}
}
async function embeddedThumbnail(file:Blob,meta:Book){
  const {makeBook}=await import('foliate-js/view.js');
  const book=await makeBook(new File([file],meta.name,{type:file.type}));
  try{
    const cover=await book.getCover?.();
    if(!(cover instanceof Blob)||!cover.size||cover.size>7*1024*1024)return null;
    const sig=new Uint8Array(await cover.slice(0,12).arrayBuffer());
    const ascii=new TextDecoder().decode(sig);
    if(!(sig[0]===255&&sig[1]===216||sig[0]===137&&ascii.slice(1,4)==='PNG'||ascii.startsWith('GIF8')||ascii.slice(8,12)==='WEBP'))return null;
    const image=await createImageBitmap(cover);
    try{if(image.width*image.height>16_000_000)return null;return await rasterThumbnail(image,meta.ext==='epub'&&meta.pdfSourceKey!==undefined);}
    finally{image.close();}
  }finally{book.destroy?.();}
}
export function coverGallery(root:HTMLElement,busy:()=>boolean){
  type Result=string|null;
  const known=new Map<string,Result>(), pending=new Map<string,Book>();
  const records=new WeakMap<Element,Book>();
  const nodes=new Map<string,HTMLElement>();
  const dead=new Set<string>();
  let working=false,timer=0;
  const note=(id:string,value:Result)=>{
    known.set(id,value);
    while(known.size>90){const oldest=known.keys().next().value;if(oldest===undefined)break;known.delete(oldest);}
    const box=nodes.get(id);
    if(box?.isConnected&&value){
      const img=document.createElement('img');img.src=value;img.alt='';img.width=45;img.height=61;img.decoding='async';
      box.replaceChildren(img);box.dataset.cover='actual';
    }
  };
  function wake(){
    if(working||timer||!pending.size)return;
    timer=window.setTimeout(()=>{timer=0;void next();},busy()?430:145);
  }
  async function next(){
    if(working||!pending.size)return;
    if(busy()){wake();return;}
    const [id,meta]=pending.entries().next().value!;
    pending.delete(id);
    if(known.has(id)||!nodes.get(id)?.isConnected||dead.has(id)){wake();return;}
    working=true;
    let cached:Cache|undefined,result:Result=null;
    try{
      cached=await globalThis.caches?.open(cacheName).catch(()=>undefined);
      const previous=await cached?.match(requestKey(id)).catch(()=>undefined);
      if(previous){
        const text=await previous.text();
        if(text!=='none'&&!/^data:image\/(?:webp|png);base64,/.test(text))throw Error('Invalid local cover cache');
        result=text==='none'?null:text;
      }else{
        const file=await bookFile(id);
        if(file)result=meta.ext==='pdf'?await pdfThumbnail(file):await embeddedThumbnail(file,meta);
        if(!dead.has(id)&&cached){
          await cached.put(requestKey(id),new Response(result??'none')).catch(()=>{});
          const keys=await cached.keys().catch(()=>[]);
          if(keys.length>150)await cached.delete(keys[0]).catch(()=>{});
        }
      }
    }catch{/* A malformed or unreadable cover never affects book opening. */}
    finally{
      if(!dead.has(id))note(id,result);
      working=false;wake();
    }
  }
  const observer=new IntersectionObserver(items=>{
    for(const entry of items){
      const meta=records.get(entry.target);if(!meta||!entry.target.isConnected||nodes.get(meta.id)!==entry.target)continue;
      if(!entry.isIntersecting){pending.delete(meta.id);continue;}
      if(!known.has(meta.id)&&canGet(meta.ext))pending.set(meta.id,meta);
    }
    wake();
  },{root,threshold:.08});
  return {
    reset(){observer.disconnect();nodes.clear();pending.clear();},
    icon(meta:Book,format:string){
      const box=document.createElement('span');box.className='book-icon book-cover';
      box.dataset.cover='illustrated';box.dataset.skin=coverStyle(meta.id);
      const mark=document.createElement('span');mark.textContent=logo(meta.name);mark.className='cover-initial';
      const kind=document.createElement('small');kind.textContent=format.slice(0,4);
      box.setAttribute('aria-hidden','true');box.append(mark,kind);
      records.set(box,meta);nodes.set(meta.id,box);
      if(known.has(meta.id)){
        const result=known.get(meta.id)!;
        if(result){const img=document.createElement('img');img.alt='';img.src=result;img.width=45;img.height=61;img.decoding='async';box.replaceChildren(img);box.dataset.cover='actual';}
      }else if(canGet(meta.ext))observer.observe(box);
      return box;
    },
    remove(id:string){
      dead.add(id);known.delete(id);pending.delete(id);nodes.delete(id);
      void globalThis.caches?.open(cacheName).then(c=>c.delete(requestKey(id))).catch(()=>{});
    }
  };
}
