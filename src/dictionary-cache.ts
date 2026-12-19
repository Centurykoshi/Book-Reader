import {dictionaryManifest} from './dictionary-manifest';

type Pack='english'|'hindi';
type Shard={url:string;bytes:number;sha256:string};
const suffix=dictionaryManifest.version;
const dataCache='book-reader-dictionaries-'+suffix;
const legacyCache='book-reader-dictionaries-wn30-fd16-r1';
const readyMarker='/dictionary/local-'+suffix+'-complete';
const packs=dictionaryManifest.packs as Readonly<Record<Pack,Readonly<Record<string,Shard>>>>;
const all=Object.values(packs).flatMap(pack=>Object.values(pack));
const preparing=new Map<string,Promise<Uint8Array<ArrayBuffer>>>();
const validated=new Set<string>();
let setup:Promise<void>|undefined, nextAttempt=0;
const withLock=<T>(key:string,work:()=>Promise<T>)=>navigator.locks
  ? navigator.locks.request('luma-dictionary:'+suffix+':'+key,work):work();
const request=(path:string)=>new Request(new URL(path,location.origin),{credentials:'same-origin'});
const cache=()=>('caches' in window?caches.open(dataCache).catch(()=>undefined):Promise.resolve(undefined));
async function valid(raw:Uint8Array<ArrayBuffer>,asset:Shard){
  if(raw.byteLength!==asset.bytes||raw[0]!==31||raw[1]!==139)return false;
  const bytes=new Uint8Array(await crypto.subtle.digest('SHA-256',raw));
  return Array.from(bytes,n=>n.toString(16).padStart(2,'0')).join('')===asset.sha256;
}
async function getBytes(res:Response|undefined,asset:Shard){
  if(!res||!res.ok)return;
  const raw=new Uint8Array(await res.arrayBuffer());
  if(await valid(raw,asset))return raw;
}
function fetchShard(asset:Shard,req:Request,attempt:AbortSignal){
  return fetch(req,{signal:attempt,priority:'low',redirect:'error'}).then(r=>getBytes(r,asset));
}

export async function dictionaryShard(name:Pack,letter:string){
  const asset=Object.hasOwn(packs[name],letter)?packs[name][letter]:undefined;
  if(!asset)return;
  const found=preparing.get(asset.url);
  if(found)return found;
  const pending=withLock(asset.url,async()=>{
    const req=request(asset.url), db=await cache();
    const res=await db?.match(req).catch(()=>undefined);
    if(res){
      try{
        const bytes=new Uint8Array(await res.arrayBuffer());
        if(bytes.byteLength===asset.bytes&&(validated.has(asset.url)||await valid(bytes,asset))){
          validated.add(asset.url);return bytes;
        }
      }catch{}
      await db?.delete(req).catch(()=>{});
    }
    // Existing downloads can be upgraded without touching the network.
    const old=db?await caches.match(req,{cacheName:legacyCache}).catch(()=>undefined):undefined;
    let bytes=await getBytes(old,asset).catch(()=>undefined);
    if(!bytes){
      if(!navigator.onLine)throw Error('Dictionary data unavailable.');
      const ctrl=new AbortController(),timer=setTimeout(()=>ctrl.abort(),8500);
      try{bytes=await fetchShard(asset,req,ctrl.signal);}finally{clearTimeout(timer);}
      if(!bytes)throw Error('Dictionary file did not match its integrity information.');
    }
    if(db)try{
      await db.put(req,new Response(bytes,{headers:{'content-type':'application/octet-stream'}}));
      validated.add(asset.url);
    }catch{}  // Storage may be full or disabled; one lookup can still work.
    return bytes;
  });
  preparing.set(asset.url,pending);
  try{return await pending;}finally{preparing.delete(asset.url);}
}
const sleep=(ms:number)=>new Promise<void>(r=>setTimeout(r,ms));
async function idle(){
  if('requestIdleCallback' in window)await new Promise<void>(r=>window.requestIdleCallback(()=>r(),{timeout:1400}));
  else await sleep(80);
}
export function keepDictionaryOnDevice(canWarm:()=>boolean){
  // No prompts or status widgets for maintenance. A missing pack only matters
  // if someone tries to use it, and only a subsequent online wake can repair it.
  const schedule=()=>{
    if(setup||!navigator.onLine||Date.now()<nextAttempt||!('caches' in window))return;
    setup=(async()=>{
      await sleep(1100);await idle();
      if(!navigator.onLine)return;
      await withLock('install',async()=>{
        const db=await cache();
        if(!db)return;
        const present=new Set((await db.keys()).map(req=>new URL(req.url).pathname));
        const missing=all.filter(asset=>!present.has(asset.url));
        if(!missing.length){
          if(!present.has(readyMarker))await db.put(request(readyMarker),new Response(suffix));
          return;
        }
        for(const asset of missing){
          await sleep(95);await idle();
          while(!document.hidden&&!canWarm()&&navigator.onLine)await sleep(400);
          if(!navigator.onLine||document.hidden)return;
          await dictionaryShard(
            asset.url.startsWith('/dictionary/english/')?'english':'hindi',
            asset.url.split('/').at(-1)!.split('.')[0]
          );
          if(!await db.match(request(asset.url)))return; // storage denied; no sweep of uncacheable assets
        }
        await db.put(request(readyMarker),new Response(suffix));
      });
    })().catch(()=>{nextAttempt=Date.now()+15*60*1000;}).finally(()=>{setup=undefined;});
  };
  const onOnline=()=>{nextAttempt=0;schedule();};
  window.addEventListener('online',onOnline);
  document.addEventListener('visibilitychange',()=>{if(!document.hidden)schedule();});
  schedule();
}
