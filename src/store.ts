import {scoped} from './shelf';
import type {ShelfSource} from './shelf-model';
export type PdfRect = {x:number;y:number;w:number;h:number};
export type Position = {page?:number; cfi?:string; fraction?:number; sourcePage?:number; sourceTotal?:number; pdfRects?:PdfRect[]};
export type Book = { build?:{token:string;ready:number;total:number}; id:string; name:string; ext:string; size:number; added:number; opened:number; pos?:Position; shelfSource?:ShelfSource; shelfProgressAt?:number; pendingPdfPage?:{page:number;at:number}; pdfSourceKey?:string; pdfConversionRevision?:string; pdfOriginalLibraryId?:string };
const db = new Promise<IDBDatabase>((ok, no) => {
  const req = indexedDB.open(scoped('book-reader-v1'), 1);
  req.onupgradeneeded = () => {
    req.result.createObjectStore('library', {keyPath:'id'});
    req.result.createObjectStore('files');
  };
  req.onerror = () => no(req.error);
  req.onsuccess = () => ok(req.result);
});
async function get<T>(store:string,key?:IDBValidKey):Promise<T> {
  const base = await db;
  return new Promise((ok,no)=>{
    const s=base.transaction(store,'readonly').objectStore(store);
    const r=key===undefined?s.getAll():s.get(key);
    r.onsuccess=()=>ok(r.result);
    r.onerror=()=>no(r.error);
  });
}
async function change(stores:string[],callback:(tx:IDBTransaction,fail:(reason:unknown)=>void)=>void) {
  const base=await db;
  return new Promise<void>((ok,no)=>{
    const t=base.transaction(stores,'readwrite');
    t.oncomplete=()=>ok();
    t.onabort=()=>no(t.error??new DOMException('This storage transaction was cancelled.','AbortError'));
    const fail=(reason:unknown)=>{no(reason);try{t.abort();}catch{}};
    try{callback(t,fail);}catch(error){fail(error);}
  });
}
export const allBooks=()=>get<Book[]>('library');
export const findBook=(id:string)=>get<Book|undefined>('library',id);
const MiB=1024*1024;
const chunkKey='pdf-epub-chunk-v1';
const chunkKind='luma-pdf-epub-chunks';
type ChunkManifest={kind:typeof chunkKind;version:1;mime:string;byteLength:number;partBytes:number;partCount:number};
const convertedEpub=(id:string)=>/^pdf-epub-v1:[a-f0-9]{64}$/u.test(id);
const partId=(id:string,i:number)=>[chunkKey,id,i];
const partRange=(id:string)=>IDBKeyRange.bound(partId(id,0),partId(id,150));
function validManifest(value:unknown):value is ChunkManifest{
  const m=value as Partial<ChunkManifest>|null,length=m?.byteLength;
  return !!m&&m.kind===chunkKind&&m.version===1&&m.mime==='application/epub+zip'&&
    typeof length==='number'&&Number.isInteger(length)&&length>=2*MiB&&length<=150*MiB&&
    m.partBytes===MiB&&m.partCount===Math.ceil(length/MiB);
}
export async function bookFile(id:string):Promise<Blob|undefined>{
  const base=await db;
  return new Promise((ok,no)=>{
    const tx=base.transaction('files','readonly'), store=tx.objectStore('files');
    let result:Blob|undefined, failure:Error|undefined;
    tx.oncomplete=()=>failure?no(failure):ok(result);
    tx.onabort=()=>no(tx.error??new Error('This saved book could not be read.'));
    store.get(id).onsuccess=event=>{
      const value=(event.target as IDBRequest<unknown>).result;
      if(value instanceof Blob){result=value;return;}
      if(value===undefined)return;
      if(!convertedEpub(id)||!validManifest(value)){failure=new Error('This saved book is incomplete in this browser.');return;}
      const parts:ArrayBuffer[]=new Array(value.partCount);
      let count=0;
      for(let i=0;i<value.partCount;i++){
        const part=store.get(partId(id,i));
        part.onsuccess=()=>{
          const bytes=part.result as unknown, expected=Math.min(value.partBytes,value.byteLength-value.partBytes*i);
          if(!(bytes instanceof ArrayBuffer)||bytes.byteLength!==expected){failure=new Error('This saved book is incomplete in this browser.');return;}
          parts[i]=bytes;
          if(++count===value.partCount)result=new Blob(parts,{type:value.mime});
        };
      }
    };
  });
}
export async function saveBook(book:Book,file:Blob,newOnly=false,options?:{source?:File;advance?:string}){
  const split=book.ext==='epub'&&convertedEpub(book.id)&&file.size>=2*MiB;
  if(split&&file.size>150*MiB)throw new Error('This book is too large for local storage.');
  const parts:ArrayBuffer[]=[];
  if(split)for(let offset=0;offset<file.size;offset+=MiB)parts.push(await file.slice(offset,offset+MiB).arrayBuffer());
  const info:ChunkManifest|undefined=split?{kind:chunkKind,version:1,mime:'application/epub+zip',byteLength:file.size,partBytes:MiB,partCount:parts.length}:undefined;
  // Some phone/browser storage backends have a per-Blob limit well below
  // their reported quota. Each part and the book metadata commit together.
  return change(['library','files'],(tx,fail)=>{
    const files=tx.objectStore('files'),library=tx.objectStore('library');
    if(options?.advance){
      const current=library.get(book.id);
      current.onsuccess=()=>{
        const row=current.result as Book|undefined;
        if(!row?.build||row.build.token!==options.advance){
          fail(new DOMException('This import was removed or replaced.','AbortError'));return;
        }
        if(book.build&&book.build.ready<=row.build.ready)return;
        // Replace only the bytes and conversion metadata. Keep the most recent
        // position, opened time and shelf state from this same transaction.
        files.delete(partRange(book.id));
        for(const [i,bytes] of parts.entries())files.put(bytes,partId(book.id,i));
        files.put(info??file,book.id);
        library.put({...row,size:file.size,build:book.build});
      };
      return;
    }
    if(newOnly){
      // Guard the stable copy identity even without Web Locks. A conflict or
      // quota failure rolls the whole transaction back; never overwrite a row.
      library.add(book).onsuccess=()=>{
        try{
          if(options?.source&&book.pdfSourceKey)files.put(options.source,originalKey(book.pdfSourceKey));
          for(const [i,bytes] of parts.entries())files.add(bytes,partId(book.id,i));
          files.add(info??file,book.id);
        }catch(error){fail(error);}
      };
      return;
    }
    if(convertedEpub(book.id))files.delete(partRange(book.id));
    for(const [i,bytes] of parts.entries())files.put(bytes,partId(book.id,i));
    files.put(info??file,book.id);
    library.put(book);
  });
}
export const editionId=(id:string)=>id+'~epub';
export const sourceId=(id:string)=>id.endsWith('~epub')?id.slice(0,-5):id;
export const isEdition=(id:string)=>sourceId(id)!==id;
export type EditionState={kind:'ready'|'stopped'|'original'|'error';message:string;preferred?:'pdf'|'epub'};
export const editionState=(id:string)=>get<EditionState|undefined>('files',['edition-state',id]);
export const editionBook=(id:string)=>get<Book|undefined>('files',['edition-book',id]);
export const writeEdition=(id:string,state:EditionState,book?:Book,file?:Blob)=>change(['library','files'],tx=>{
  const lib=tx.objectStore('library'),files=tx.objectStore('files'),r=lib.getKey(id);
  r.onsuccess=()=>{if(r.result===undefined)return;files.put(state,['edition-state',id]);if(file&&book){files.put(file,book.id);files.put(book,['edition-book',id]);}};
});
export const updateBook=(book:Book)=>isEdition(book.id)?change(['library','files'],tx=>{
 const id=sourceId(book.id),r=tx.objectStore('library').get(id);
 r.onsuccess=()=>{if(!r.result)return;tx.objectStore('files').put(book,['edition-book',id]);if(r.result.opened<book.opened)tx.objectStore('library').put({...r.result,opened:book.opened});};
}):change(['library'],t=>{
  // A late progress write from another tab must never resurrect a deleted book.
  const library=t.objectStore('library'),row=library.get(book.id);
  row.onsuccess=()=>{if(row.result&&row.result.opened<=book.opened)library.put({...book,size:row.result.size,build:row.result.build});};
});

// Keep one original per PDF fingerprint, shared by all of its reading copies.
const originalKey=(key:string)=>['pdf-original-v1',key];
export const originalPdfFile=(key:string)=>get<File|undefined>('files',originalKey(key));
export async function originalPdfKeys(){
  const base=await db;
  return new Promise<Set<string>>((ok,no)=>{
    const req=base.transaction('files').objectStore('files').getAllKeys(
      IDBKeyRange.bound(originalKey(''),originalKey('\uffff')));
    req.onsuccess=()=>ok(new Set(req.result.map(key=>(key as string[])[1])));
    req.onerror=()=>no(req.error);
  });
}
export const saveOriginalPdf=(id:string,key:string,file:File)=>change(['library','files'],tx=>{
  const row=tx.objectStore('library').get(id),files=tx.objectStore('files');
  row.onsuccess=()=>{
    if(!row.result||(row.result.pdfSourceKey??row.result.id)!==key)return;
    const record=originalKey(key),exists=files.getKey(record);
    exists.onsuccess=()=>{if(exists.result===undefined)files.put(file,record);};
  };
});
type Memory={page?:number;fraction?:number;at:number};
export const lastPlace=(key:string)=>get<Memory|undefined>('files',['last-place',key]);
export const removeBook=(id:string,memoryKey?:string)=>change(['library','files'],t=>{
  const library=t.objectStore('library'),files=t.objectStore('files'),removed=library.get(id);
  library.delete(id);
  removed.onsuccess=()=>{
    const b=removed.result as Book|undefined;
    if(!b)return;
    if(memoryKey){
      const page=b.pendingPdfPage?.page??b.pos?.sourcePage??b.pos?.page;
      const fraction=b.pos?.fraction;
      if(page||fraction!==undefined)files.put({page,fraction,at:b.pendingPdfPage?.at??b.shelfProgressAt??b.opened},['last-place',memoryKey]);
    }
    if(!convertedEpub(id))return;
    const key=removed.result.pdfSourceKey??id,remaining=library.getAll();
    remaining.onsuccess=()=>{
      if(!remaining.result.some(b=>(b.pdfSourceKey??b.id)===key))files.delete(originalKey(key));
    };
  };
 files.delete(id);if(convertedEpub(id))files.delete(partRange(id));files.delete(editionId(id));files.delete(['edition-book',id]);files.delete(['edition-state',id]);
});
