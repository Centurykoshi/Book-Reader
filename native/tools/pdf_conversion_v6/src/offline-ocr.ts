import {simd} from 'wasm-feature-detect';
import {assets} from './ocr-manifest.generated';
type Read=(name:string,start:number,end:number)=>Promise<string>;
const base='https://luma-offline.invalid/ocr-v1';
let read:Read|undefined, signal:AbortSignal|undefined, ready:Promise<{workerPath:string,corePath:string,langPath:string,workerBlobURL:boolean,cacheMethod:'none'}>|undefined;
let urls:string[]=[];
export function bindOcrAssets(callback:Read,abort:AbortSignal){
 if(read)throw Error('OCR assets already bound');
 read=callback;signal=abort;
}
export function releaseOcrAssets(){for(const url of urls)URL.revokeObjectURL(url);urls=[];read=undefined;signal=undefined;ready=undefined;}
async function bytes(name:keyof typeof assets){
 const expected=assets[name],cb=read,abort=signal;
 if(!cb||!abort)throw Error('Local OCR bridge absent');
 const data=new Uint8Array(expected.bytes);
 for(let start=0;start<data.length;){
  abort.throwIfAborted();const end=Math.min(start+128*1024,data.length);
  const s=await cb(name,start,end);
  if(typeof s!=='string'||s.length>4*Math.ceil((end-start)/3))throw Error('Invalid OCR resource chunk');
  const raw=atob(s);if(raw.length!==end-start)throw Error('Truncated OCR resource');
  for(let i=0;i<raw.length;i++)data[start+i]=raw.charCodeAt(i);start=end;
 }
 const digest=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',data)),b=>b.toString(16).padStart(2,'0')).join('');
 if(digest!==expected.sha256)throw Error('Invalid local OCR resource digest');
 abort.throwIfAborted();return data;
}
async function options(){
 const core=await simd()?'tesseract-core-simd-lstm.wasm.js':'tesseract-core-lstm.wasm.js';
 const [worker,engine,lang]=await Promise.all([bytes('worker.min.js'),bytes(core),bytes('eng.traineddata.gz')]);
 let binary='';for(let i=0;i<lang.length;i+=8192)binary+=String.fromCharCode(...lang.subarray(i,i+8192));
 // File-origin blob URLs cannot reliably be fetched/imported by another
 // blob worker. Concatenate the unchanged selected core into that worker
 // and supply only the exact English package via a local Response. WASM
 // data is decoded locally as well; no network worker fetch is allowed.
 const prelude='(()=>{const root='+JSON.stringify(base)+', english='+JSON.stringify(btoa(binary))+';'
 +'self.importScripts=()=>{throw Error("Blocked OCR import")};'
 +'self.fetch=(input)=>{const u=typeof input==="string"?input:input?.url;if(u===root+"/eng.traineddata.gz")return Promise.resolve(new Response(Uint8Array.from(atob(english),c=>c.charCodeAt(0)),{headers:{"Content-Type":"application/gzip"}}));if(typeof u==="string"&&u.startsWith("data:application/octet-stream;base64,")){const raw=atob(u.slice(u.indexOf(",")+1));if(raw.length>16*1024*1024)return Promise.reject(Error("OCR wasm too large"));const data=Uint8Array.from(raw,c=>c.charCodeAt(0));return Promise.resolve(new Response(data,{headers:{"Content-Type":"application/wasm"}}));}return Promise.reject(Error("Blocked OCR request"));};})();';
 const workerPath=URL.createObjectURL(new Blob([prelude,'\n',engine,'\n',worker],{type:'text/javascript'}));urls.push(workerPath);
 return {workerPath,corePath:base,langPath:base,workerBlobURL:false,cacheMethod:'none' as const};
}
export function offlineOcrOptions(){return ready??=options();}
