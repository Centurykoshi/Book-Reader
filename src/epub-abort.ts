export const conversionCancelled=()=>new DOMException('Conversion cancelled.','AbortError');
export function assertConverting(signal:AbortSignal){
  if(signal.aborted)throw conversionCancelled();
}
// PDF.js may leave a destroyed request pending. Settle our side of each await
// on abort, even if its worker never replies; still consume late rejections.
export function whileConverting<T>(signal:AbortSignal,work:()=>PromiseLike<T>):Promise<T>{
  return new Promise((resolve,reject)=>{
    if(signal.aborted){reject(conversionCancelled());return;}
    const abort=()=>reject(conversionCancelled());
    const clean=()=>signal.removeEventListener('abort',abort);
    signal.addEventListener('abort',abort,{once:true});
    try{
      Promise.resolve(work()).then(value=>{clean();resolve(value);},error=>{clean();reject(error);});
    }catch(error){clean();reject(error);}
  });
}
