import {convertOriginal, OriginalOnly} from './pdf-to-epub';
(globalThis as any).referenceConvert=async(id:string,name:string)=>{
 const file=(document.querySelector('#pdf') as HTMLInputElement).files![0],checkpoints:any[]=[];
 try{const out=await convertOriginal(file,id,name,new AbortController().signal,()=>{},async(blob,ready,total)=>{checkpoints.push({ready,total,bytes:Array.from(new Uint8Array(await blob.arrayBuffer()))})});
 return {ok:true,pages:out.pages,fixed:out.fixed,recognized:out.recognized,bytes:Array.from(new Uint8Array(await out.blob.arrayBuffer())),checkpoints};}
 catch(e){return {ok:false,reason:String(e),original:e instanceof OriginalOnly};}
};
