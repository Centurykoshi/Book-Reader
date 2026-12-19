import {assertConverting,whileConverting} from './epub-abort';
import {bookFile,editionBook,editionId,editionState,sourceId,writeEdition,type Book,type EditionState} from './store';
type Status=EditionState|{kind:'working'|'queued'|'saving';message:string};
const queue=new Map<string,Book>(),states=new Map<string,Status>(),listeners=new Set<(id:string,generated:boolean)=>void>();
let running=false,active:{id:string;abort:AbortController;saving:boolean}|undefined;
function mark(id:string,state:Status,generated=false){states.set(id,state);for(const fn of listeners)fn(id,generated);}
export const watchEdition=(fn:(id:string,generated:boolean)=>void)=>listeners.add(fn);
export const bookEditionStatus=(id:string)=>states.get(sourceId(id));
export const originalId=sourceId;
export async function chosenEdition(book:Book){
 if(book.ext!=='pdf')return book;
 const state=await editionState(book.id);
 if(state){mark(book.id,state);if(state.kind==='ready'&&state.preferred!=='pdf')return await editionBook(book.id)??book;}
 return book;
}
export async function preferEdition(id:string,preferred:'epub'|'pdf'){
 const state=await editionState(id);if(state?.kind!=='ready')return;
 const next={...state,preferred};await writeEdition(id,next);mark(id,next);
}
export async function ensureEdition(book:Book,retry=false){
 if(book.ext!=='pdf'||queue.has(book.id)||active?.id===book.id)return;
 const found=await editionState(book.id);
 if(found&&(!retry||found.kind==='ready')){mark(book.id,found);return;}
 if(queue.has(book.id)||active?.id===book.id)return;
 queue.set(book.id,book);mark(book.id,{kind:'queued',message:'EPUB queued on this device.'});void pump(retry?book.id:undefined);
}
const stopped:EditionState={kind:'stopped',message:'EPUB conversion stopped. Your original PDF is unchanged.'};
export async function stopEdition(id:string){
 const book=queue.get(id);
 if(book){queue.delete(id);mark(id,stopped);await writeEdition(id,stopped);}
 if(active?.id===id&&!active.saving)active.abort.abort();
}
async function pump(retryId?:string){
 if(running)return;running=true;
 try{
   while(queue.size){
     const [id,b]=queue.entries().next().value!;queue.delete(id);
     const abort=new AbortController(),job={id,abort,saving:false};active=job;let result:EditionState|undefined;
     try{
       const work=async()=>{
         const saved=await whileConverting(abort.signal,()=>editionState(id));
         if(saved&&(saved.kind==='ready'||id!==retryId&&saved.kind==='original')){mark(id,saved);return;}
         assertConverting(abort.signal);
         const file=await whileConverting(abort.signal,()=>bookFile(id));if(!file)return;
         mark(id,{kind:'working',message:'Preparing a local EPUB. You can keep reading.'});
         const {convertOriginal,OriginalOnly}=await whileConverting(abort.signal,()=>import('./pdf-to-epub'));
         try{
           const out=await whileConverting(abort.signal,()=>convertOriginal(file,id,b.name,abort.signal,(n,total,phase)=>{
             if(abort.signal.aborted)return;
             mark(id,{kind:'working',message:phase==='Finishing'?'Packaging your EPUB…':phase+' page '+n+' of '+total+'…'});
           }));
           assertConverting(abort.signal);
           const edition:Book={id:editionId(id),ext:'epub',name:b.name.replace(/\.pdf$/i,'')+'.epub',size:out.blob.size,added:b.added,opened:0};
           const state:EditionState={kind:'ready',message:'EPUB ready. '+(out.fixed?out.fixed+' of '+out.pages+' source pages kept their original layout.':'Text reflows to fit your screen.')};
           job.saving=true;mark(id,{kind:'saving',message:'Saving your local EPUB…'});
           await writeEdition(id,state,edition,out.blob);mark(id,state,true);
         }catch(e){
           if(e instanceof OriginalOnly){result={kind:'original',message:e.message};}
           else throw e;
         }
       };
       if(navigator.locks)await navigator.locks.request('luma-pdf-epub:'+id,{signal:abort.signal},work);else await work();
     }catch{result=abort.signal.aborted?stopped:{kind:'error',message:'Could not finish the local EPUB. The original PDF is unchanged.'};}
     finally{
       if(result){
         if(result.kind==='stopped'){void writeEdition(id,result).catch(()=>{});mark(id,result);}
         else{try{await writeEdition(id,result);}catch{} mark(id,result);}
       }
       active=undefined;
     }
   }
 }finally{running=false;if(queue.size)void pump();}
}
