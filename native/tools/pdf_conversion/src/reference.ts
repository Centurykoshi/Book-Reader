import {convertOriginal} from './pdf-to-epub';
(globalThis as any).webReferenceConvert=async(id:string,name:string)=>{
 const file=(document.querySelector('#pdf') as HTMLInputElement).files![0];
 try{
  const out=await convertOriginal(file,id,name,new AbortController().signal,(page,total,phase)=>console.log('WEB PROGRESS',phase,page,total));
  return {status:'ok',pages:out.pages,fixed:out.fixed,bytes:Array.from(new Uint8Array(await out.blob.arrayBuffer()))};
 }catch(error){return {status:'fallback',message:String((error as Error).message)};}
};
