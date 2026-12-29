import {bookFile,findBook,originalPdfFile,saveBook,type Book} from './store';
import {validate} from './reader';

const jobs=new Map<string,AbortController>();
export const isBuilding=(id:string)=>jobs.has(id);
export const cancelBuild=(id:string)=>jobs.get(id)?.abort();
export const buildLock=(id:string)=>'luma-epub-import:'+id;

export function progressiveImports(changed:(book:Book)=>void){
  const counts=new Map<string,number>();
  const lastPaint=new Map<string,number>();
  function progress(book:Book,n:number){
    if(!book.build||!jobs.has(book.id))return;
    counts.set(book.id,n);
    const now=performance.now();
    if(now-(lastPaint.get(book.id)??-Infinity)<120)return;
    lastPaint.set(book.id,now);
    changed(book);
  }
  function processed(book:Book){
    return Math.max(book.build?.ready??0,counts.get(book.id)??0);
  }
  function track(book:Book,controller:AbortController){
    jobs.set(book.id,controller);
    changed(book);
    return ()=>{
      if(jobs.get(book.id)!==controller)return;
      jobs.delete(book.id);counts.delete(book.id);lastPaint.delete(book.id);
      changed(book);
    };
  }
  async function advance(book:Book,data:Blob,signal:AbortSignal,ready?:number){
    signal.throwIfAborted();
    const previous=book.build;
    if(!previous||ready!==undefined&&ready<=previous.ready)return;
    const file=new File([data],book.name,{type:'application/epub+zip'});
    await validate(file,'epub');
    signal.throwIfAborted();
    const build=ready===undefined?undefined:{...previous,ready};
    const next={...book,size:file.size,build};
    await saveBook(next,file,false,{advance:previous.token});
    book.size=file.size;book.build=build;
    changed(book);
  }
  // Continue from the last committed EPUB, including its original page anchors.
  function resume(book:Book,waiting?:{
    progress:(n:number)=>void;
    ready:()=>void;
  }){
    if(!book.build||jobs.has(book.id)||!book.pdfSourceKey)return;
    const controller=new AbortController(),signal=controller.signal;
    const done=track(book,controller);
    const run=async()=>{
      const row=await findBook(book.id);
      if(!row)return;
      book.size=row.size;book.build=row.build;changed(book);
      if(!row.build||!row.pdfSourceKey)return;
      const [file,partial]=await Promise.all([originalPdfFile(row.pdfSourceKey),bookFile(row.id)]);
      if(!file||!partial)return;
      await validate(new File([partial],row.name,{type:'application/epub+zip'}),'epub');
      const {makeImportedBook}=await import('./pdf-book-import');
      const final=await makeImportedBook(file,book.id,signal,
        (n,_total,phase)=>{if(phase==='Converted'){progress(book,n);waiting?.progress(n);}},
        async(part,n)=>{await advance(book,part,signal,n);waiting?.ready();},
        {file:partial,ready:row.build.ready,total:row.build.total},book.pendingPdfPage?.page);
      await advance(book,final,signal);
    };
    const task=navigator.locks?navigator.locks.request(buildLock(book.id),{signal},run):run();
    return task.catch(()=>{}).finally(done);
  }
  return {track,advance,resume,progress,processed};
}
