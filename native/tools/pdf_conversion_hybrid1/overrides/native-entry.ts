import {convertOriginal,OriginalOnly} from './native-converter.generated';
import {bindOcrAssets,releaseOcrAssets} from './offline-ocr';
const CHUNK=128*1024,MAX=128*1024*1024,REVISION='english-scan-v6-hybrid1';
type Stats={recognized:number;fixed:number;textChars:number};
function validStats(s:Stats,ready:number){return !!s&&[s.recognized,s.fixed,s.textChars].every(x=>Number.isSafeInteger(x)&&x>=0)&&s.recognized+s.fixed<=ready&&s.textChars<=7500001;}
let running:AbortController|undefined, activeToken='';
const bridge=(method:string,...args:unknown[])=>{
 const target=(globalThis as any).flutter_inappwebview;if(!target||typeof target.callHandler!=='function')throw Error('Native local bridge unavailable');
 return target.callHandler(method,activeToken,...args);
};
function decode(value:string,n:number){if(typeof value!=='string'||value.length>4*Math.ceil(n/3))throw Error('Invalid chunk');if((Uint8Array as any).fromBase64){
          const bytes=(Uint8Array as any).fromBase64(value);
          if(bytes.length!==n)throw Error('Truncated chunk');
          return bytes as Uint8Array;
        }const s=atob(value);if(s.length!==n)throw Error('Truncated chunk');return Uint8Array.from(s,c=>c.charCodeAt(0));}
function encode(bytes:Uint8Array){if((bytes as any).toBase64)return (bytes as any).toBase64();let s='';for(let i=0;i<bytes.length;i+=8192)s+=String.fromCharCode(...bytes.subarray(i,i+8192));return btoa(s);}
async function read(method:string,start:number,end:number,abort:AbortSignal){
 const data=new Uint8Array(end-start);for(let off=start;off<end;){abort.throwIfAborted();const stop=Math.min(off+CHUNK,end);const part=decode(await bridge(method,off,stop),stop-off);data.set(part,off-start);off=stop;}return data;
}
async function send(file:Blob,kind:'checkpoint'|'final',ready:number,total:number,abort:AbortSignal,stats:Stats){
 abort.throwIfAborted();if(!validStats(stats,ready))throw Error('Invalid cumulative conversion receipt');if(file.size<=0||file.size>MAX)throw new OriginalOnly('Reading copy exceeds local storage budget. The original is available.');
 if(await bridge('pdfOutputStart',{revision:REVISION,kind,ready,total,bytes:file.size,stats})!==true)throw Error('Output rejected');
 for(let offset=0;offset<file.size;offset+=CHUNK){abort.throwIfAborted();const data=new Uint8Array(await file.slice(offset,offset+CHUNK).arrayBuffer());if(await bridge('pdfWriteChunk',offset,encode(data))!==true)throw Error('Output chunk rejected');}
 abort.throwIfAborted();
 if(await bridge('pdfOutputCommit',{revision:REVISION,kind,ready,total,bytes:file.size,stats})!==true)throw Error('Output not committed');
}
(globalThis as any).lumaNativePdfConverter={
 revision:REVISION,
 cancel(){running?.abort();},
 async start(input:{revision:string;id:string;name:string;size:number;token:string;progressive?:boolean;targetPage?:number;resume?:{revision:string;ready:number;total:number;bytes:number;stats:Stats}}){
  if(running||input.revision!==REVISION||!/^[0-9a-f]{32}$/.test(input.token)||!/^pdf-epub-v1:[0-9a-f]{64}$/.test(input.id)||!Number.isSafeInteger(input.size)||input.size<=0||input.size>200*1024*1024||typeof input.name!=='string'||input.name.length>500)throw Error('Invalid source');
  const controller=new AbortController(),abort=controller.signal;running=controller;activeToken=input.token;
  const local={size:input.size,slice(begin:number,end:number){if(!Number.isSafeInteger(begin)||!Number.isSafeInteger(end)||begin<0||end<=begin||end>input.size)throw Error('Invalid PDF range');return {async arrayBuffer(){return (await read('pdfReadRange',begin,end,abort)).buffer;}};}} as Blob;
  bindOcrAssets((name,start,end)=>bridge('pdfReadOcrAsset',name,start,end),abort);
  try{
   let resume;
   if(input.resume){const r=input.resume;if(r.revision!==REVISION||!input.progressive||!Number.isSafeInteger(r.ready)||!Number.isSafeInteger(r.total)||r.ready<10||r.ready>=r.total||r.total>8000||!Number.isSafeInteger(r.bytes)||r.bytes<=0||r.bytes>MAX||!validStats(r.stats,r.ready))throw Error('Invalid checkpoint metadata');
    const data=await read('pdfReadCheckpoint',0,r.bytes,abort);resume={ready:r.ready,total:r.total,file:new Blob([data],{type:'application/epub+zip'}),stats:r.stats};
   }
   const out=await convertOriginal(local,input.id,input.name,abort,(n,total,phase)=>{void bridge('pdfProgress',n,total,phase).catch(()=>controller.abort());},input.progressive?(file,n,total,stats)=>send(file,'checkpoint',n,total,abort,stats):undefined,resume,Number.isSafeInteger(input.targetPage)?input.targetPage:1);
   await send(out.blob,'final',out.pages,out.pages,abort,out.stats);
   await bridge('pdfComplete',{revision:REVISION,bytes:out.blob.size,pages:out.pages,fixed:out.fixed,recognized:out.recognized,stats:out.stats,resumed:resume?.ready??0});
   return true;
  }catch(error){
   await bridge('pdfFailed',abort.aborted?'Cancelled; committed checkpoint preserved.':error instanceof OriginalOnly?String(error.message):'Reading copy could not be prepared. The original PDF is available.');return false;
  }finally{releaseOcrAssets();running=undefined;activeToken='';}
 }
};
