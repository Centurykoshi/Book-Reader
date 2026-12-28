import {digestOf} from './backup-data.mjs';
import {shelf,scoped} from './shelf';
import {safeShelfName,shelfRecord,shelfPosition,shelfKey,type ShelfSource,type ShelfRecord} from './shelf-model';
import type {Book,Position} from './store';

export async function epubShelfSource(file:File):Promise<ShelfSource>{
  return {key:'file:'+await digestOf(file),ext:'epub',size:file.size,name:safeShelfName(file.name,'epub')};
}
export function pdfShelfSource(file:File,sourceId:string):ShelfSource{
  return {key:'pdf:'+sourceId.split(':').pop(),ext:'pdf',size:file.size,name:safeShelfName(file.name,'pdf')};
}
const noteFor=(book:Book)=>book.pdfConversionRevision?'reflow-'+book.pdfConversionRevision:book.ext;
export const portablePdfVariant='pdf-source-page-v1';
const positivePage=(n:unknown):n is number=>Number.isInteger(n)&&Number(n)>0&&Number(n)<=1_000_000;
function hasSamePdfSource(book:Book,remote?:ShelfSource){
  const source=book.shelfSource;
  if(!source||source.ext!=='pdf'||!/^pdf:[0-9a-f]{64}$/.test(source.key))return false;
  if(remote&&(remote.ext!=='pdf'||remote.key!==source.key||remote.size!==source.size))return false;
  // The derived edition's exact raw fingerprint, not its title or EPUB bytes,
  // determines whether its explicit PDF source-page anchors can be shared.
  return book.ext==='pdf'||(book.ext==='epub'&&book.pdfSourceKey==='pdf-epub-v1:'+source.key.slice(4));
}
export function shelfLocation(book:Book){
  const p=book.pos;
  if(!p||book.pendingPdfPage)return null;
  if(hasSamePdfSource(book)){
    const page=book.ext==='pdf'?p.page:p.sourcePage;
    const total=p.sourceTotal;
    if(positivePage(page)){
      const fraction=positivePage(total)&&page<=total?(total===1?1:(page-1)/(total-1)):p.fraction;
      const pos={variant:portablePdfVariant,page,fraction};
      return shelfPosition.safeParse({...pos,at:1}).success?pos:null;
    }
    // No physical marker available: a portable fraction is only approximate.
    const pos={variant:portablePdfVariant,fraction:p.fraction};
    return shelfPosition.safeParse({...pos,at:1}).success?pos:null;
  }
  const cfi=p.cfi&&/^epubcfi\([^\r\n]+\)$/.test(p.cfi)&&p.cfi.length<=1800?p.cfi:undefined;
  const pos={variant:noteFor(book),page:p.page,fraction:p.fraction,cfi};
  return shelfPosition.safeParse({...pos,at:1}).success?pos:null;
}
export function adoptShelfLocation(book:Book,remote:ShelfRecord|undefined,explicit=false){
  const progress=remote?.progress,source=book.shelfSource;
  if(!progress||!source||remote.key!==source.key||remote.ext!==source.ext||remote.size!==source.size)return;
  const localAt=Math.max(book.pendingPdfPage?.at??0,book.shelfProgressAt??(book.pos?book.opened:0));
  if((!explicit||localAt>0)&&progress.at<=localAt)return;
  const {page,cfi,fraction,variant,at}=progress;
  if(variant===portablePdfVariant){
    if(!hasSamePdfSource(book,remote))return;
    if(page!==undefined){
      if(!positivePage(page)||book.build&&page>book.build.total)return;
      const localPage=book.ext==='pdf'?book.pos?.page:book.pos?.sourcePage;
      if(localPage===page){
        // Same physical page: retain the local exact CFI and within-page place.
        delete book.pendingPdfPage;book.shelfProgressAt=at;return;
      }
      // Keep the old local edition location until this page really mounts.
      // A progressive checkpoint may not contain it yet.
      book.pendingPdfPage={page,at};return;
    }
    if(fraction===undefined)return;
    delete book.pendingPdfPage;book.pos={fraction};book.shelfProgressAt=at;return;
  }
  // Legacy exact CFI remains compatible only with the same conversion revision.
  // A different representation may resume approximately by its fraction.
  const pos:Position=variant===noteFor(book)?{page,cfi,fraction}:{fraction};
  if(pos.page===undefined&&!pos.cfi&&pos.fraction===undefined)return;
  delete book.pendingPdfPage;
  book.pos=pos;book.shelfProgressAt=at;
}

export function createShelfSync(change:()=>void,status:(error:boolean)=>void){
  const user=shelf.user;
  const cache=scoped('luma-shelf-v1-cache');
  const prefix=scoped('luma-shelf-v1-pending')+':';
  const remote=new Map<string,ShelfRecord>(), volatile=new Map<string,ShelfRecord>();
  const headers=()=>({'x-luma-user':user?.id??''});
  const endpoint='/api/shelf';
  let reading:Promise<void>|undefined, writing:Promise<void>|undefined,lastRefresh=0,retry=0,timer=0;
  function reconcile(book:ShelfRecord){
    const existing=remote.get(book.key);
    if(!existing||(book.progress?.at??0)>=(existing.progress?.at??0))remote.set(book.key,book);
  }
  function readCache(){
    try{
      const rows=JSON.parse(localStorage.getItem(cache)??'[]');
      if(Array.isArray(rows))for(const row of rows){
        const parsed=shelfRecord.safeParse(row);if(parsed.success)reconcile(parsed.data);
      }
    }catch{}
  }
  function remember(){try{localStorage.setItem(cache,JSON.stringify([...remote.values()]));}catch{}}
  function pending(){
    const items=new Map(volatile);
    try{
      for(let i=0;i<localStorage.length;i++){
        const id=localStorage.key(i);
        if(!id?.startsWith(prefix))continue;
        const item=shelfRecord.safeParse(JSON.parse(localStorage.getItem(id)??'null'));
        if(item.success&&(item.data.progress?.at??0)>=(items.get(item.data.key)?.progress?.at??0))
          items.set(item.data.key,item.data);
      }
    }catch{}
    return items;
  }
  function later(){
    if(!user||timer)return;
    timer=window.setTimeout(()=>{timer=0;void refresh(true);},Math.min(60000,2500*2**Math.min(retry++,5)));
  }
  function sendQueued(){
    if(!user||writing)return writing;
    const next=pending();if(!next.size)return;
    writing=(async()=>{
      for(const [key,book] of next){
        const json=JSON.stringify(book);
        const res=await fetch(endpoint,{method:'POST',headers:{...headers(),'Content-Type':'application/json'},
          keepalive:true,cache:'no-store',signal:AbortSignal.timeout(6000),body:json});
        if(!res.ok)throw Error('Shelf write failed');
        reconcile(shelfRecord.parse((await res.json()).book));
        try{if(JSON.stringify(JSON.parse(localStorage.getItem(prefix+key)??'null'))===json)localStorage.removeItem(prefix+key);}catch{}
        if(JSON.stringify(volatile.get(key))===json)volatile.delete(key);
      }
      remember();retry=0;status(false);change();
    })().catch(()=>{status(true);later();}).finally(()=>{
      writing=undefined;
      if(!timer&&pending().size)void sendQueued();
    });
    return writing;
  }
  function refresh(force=false){
    if(!user)return Promise.resolve();
    if(reading)return reading;
    if(!force&&Date.now()-lastRefresh<15000)return Promise.resolve();
    lastRefresh=Date.now();
    reading=(async()=>{
      let cursor:string|null='',pages=0;
      while(cursor!==null&&pages++<50){
        const res=await fetch(endpoint+(cursor?'?after='+encodeURIComponent(cursor):''),{
          headers:headers(),signal:AbortSignal.timeout(4500),cache:'no-store'});
        if(!res.ok)throw Error('Shelf unavailable');
        const data=await res.json();
        if(!Array.isArray(data.books))throw Error('Invalid shelf');
        for(const item of data.books)reconcile(shelfRecord.parse(item));
        cursor=data.next===null?null:shelfKey.parse(data.next);
      }
      remember();retry=0;status(false);change();
      void sendQueued();
    })().catch(()=>{status(true);later();}).finally(()=>{reading=undefined;});
    return reading;
  }
  if(user){
    readCache();
    window.addEventListener('online',()=>{if(timer){clearTimeout(timer);timer=0;}void refresh(true);});
    window.addEventListener('focus',()=>void refresh());
    window.addEventListener('storage',e=>{if(e.key===cache){readCache();change();}});
  }
  return {
    enabled:!!user,
    refresh,
    all:()=>[...remote.values()],
    get:(key?:string)=>key?remote.get(key):undefined,
    queue(source:ShelfSource,book?:Book){
      if(!user)return;
      const loc=book?shelfLocation(book):null, at=book?.shelfProgressAt;
      const progress=loc&&at?{...loc,at}:null;
      const previous=pending().get(source.key);
      const old=remote.get(source.key);
      if(!progress&&(previous||old))return;
      const record=shelfRecord.safeParse({...source,progress});
      if(!record.success)return;
      if((previous?.progress?.at??0)>(record.data.progress?.at??0))return;
      volatile.set(source.key,record.data);
      try{localStorage.setItem(prefix+source.key,JSON.stringify(record.data));}catch{}
      void sendQueued();
    }
  };
}
