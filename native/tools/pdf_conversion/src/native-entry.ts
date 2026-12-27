import {convertOriginal,OriginalOnly} from './native-converter.generated';
const chunk=128*1024;
let running:AbortController|undefined;
let activeToken:string|undefined;
type Bridge=(method:string,...data:unknown[])=>Promise<any>;
const bridge:Bridge=(method,...data)=>{
 const target=(globalThis as any).flutter_inappwebview;
 if(!target||typeof target.callHandler!=='function')throw Error('Native local conversion bridge unavailable.');
 return target.callHandler(method,activeToken,...data);
};
function fromBase64(s:string,n:number){
 if(typeof s!=='string'||s.length>4*Math.ceil(n/3)+4)throw Error('Invalid source chunk');
 const raw=atob(s);if(raw.length!==n)throw Error('Source byte length mismatch');
 const result=new Uint8Array(raw.length);
 for(let i=0;i<raw.length;i++)result[i]=raw.charCodeAt(i);
 return result;
}
function base64(bytes:Uint8Array){
 let binary='';for(let i=0;i<bytes.length;i+=8192)binary+=String.fromCharCode(...bytes.subarray(i,i+8192));
 return btoa(binary);
}
(globalThis as any).lumaNativePdfConverter={
 cancel(){running?.abort();},
 async start(input:{id:string;name:string;size:number;token:string}){
  if(running)throw Error('Conversion already active');
  if(!/^[0-9a-f]{32}$/.test(input.token)||!/^pdf-epub-v1:[0-9a-f]{64}$/.test(input.id)||!Number.isSafeInteger(input.size)||input.size<=0||input.size>200*1024*1024||
     typeof input.name!=='string'||input.name.length>500)throw Error('Invalid source metadata');
  const abort=new AbortController();running=abort;activeToken=input.token;console.info('LUMA_CONVERSION_STAGE Bridge active');
  const local={
   size:input.size,
   slice(begin:number,end:number){
    if(!Number.isSafeInteger(begin)||!Number.isSafeInteger(end)||begin<0||end<=begin||end>input.size)throw Error('Invalid source range');
    return {async arrayBuffer(){
      const data=new Uint8Array(end-begin);
      for(let off=begin;off<end;){
       if(abort.signal.aborted)throw Error('Cancelled');
       const finish=Math.min(end,off+chunk);
       const piece=fromBase64(await bridge('pdfReadRange',off,finish),finish-off);
       data.set(piece,off-begin);off=finish;
      }
      return data.buffer;
    }};
   }
  } as Blob;
  try{
   const out=await convertOriginal(local,input.id,input.name,abort.signal,
     (page,total,phase)=>{void bridge('pdfProgress',page,total,phase).catch(()=>abort.abort());});
   if(out.blob.size>128*1024*1024)throw new OriginalOnly('The reading copy exceeds local storage budget. The original is available.');
   console.info('LUMA_CONVERSION_STAGE Saving EPUB');
   for(let offset=0;offset<out.blob.size;offset+=chunk){
    if(abort.signal.aborted)throw Error('Cancelled');
    const bytes=new Uint8Array(await out.blob.slice(offset,offset+chunk).arrayBuffer());
    const ok=await bridge('pdfWriteChunk',offset,base64(bytes));if(ok!==true)throw Error('Reading copy could not be written');
   }
   await bridge('pdfComplete',{bytes:out.blob.size,pages:out.pages,fixed:out.fixed});
   return true;
  }catch(error){
   await bridge('pdfFailed',error instanceof OriginalOnly?String(error.message):'Reading copy could not be prepared. The original PDF is available.');
   return false;
  }finally{running=undefined;activeToken=undefined;}
 }
};
