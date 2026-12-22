import {shelf,scoped} from './shelf';
import {identity,importBatch,meaningLimit,recordByteLimit,savedMeaning,type SavedMeaning} from './saved-meaning-data';
export const signedIn=!!shelf.user;
const mode='book-reader-meaning-shelf-mode';
export const accountUnknown=!!shelf.unavailable&&getLocal(mode)==='signed';
if(!shelf.unavailable)try{localStorage.setItem(mode,signedIn?'signed':'guest');}catch{}
const legacy=scoped('book-reader-saved-meanings-v1');
const cached=scoped('book-reader-synced-meanings-v1');
type Entry={key:string;payload:SavedMeaning};
function getLocal(key:string){
  try{return localStorage.getItem(key);}catch{return null;}
}
function setLocal(key:string,value:unknown){
  try{localStorage.setItem(key,JSON.stringify(value));return true;}catch{return false;}
}
function array(text:string|null):unknown[]{
  try{const value=JSON.parse(text??'[]');return Array.isArray(value)?value:[];}catch{return [];}
}
const parseCache=(rows:unknown[])=>rows.flatMap((raw)=>{
  if(!raw||typeof raw!=='object'||!('key'in raw)||typeof raw.key!=='string'||!('payload'in raw))return [];
  const result=savedMeaning.safeParse(raw.payload);
  return result.success?[{key:raw.key,payload:result.data}]:[];
});
export const guestValues=()=>array(getLocal(legacy)) as SavedMeaning[];
export function saveGuest(record:SavedMeaning){
  const list=guestValues();
  const index=list.findIndex(item=>identity(item)===identity(record));
  if(index>=0){
    const old=list[index];
    if((record.place.pdfRects?.length&&!old.place?.pdfRects?.length)||(record.place.cfi&&!old.place?.cfi)){
      list[index]={...old,place:record.place};
      return setLocal(legacy,list);
    }
    return true;
  }
  return setLocal(legacy,[record,...list].slice(0,meaningLimit));
}
export const removeGuest=(record:SavedMeaning)=>setLocal(legacy,guestValues().filter(item=>item.stored!==record.stored));

class SyncError extends Error{constructor(readonly status:number){super('Saved meanings sync failed');}}
async function request(op?:unknown){
  const owner=shelf.user?.id;
  if(!owner)throw new SyncError(401);
  const r=await fetch('/api/saved-meanings',{
    method:op?'POST':'GET',headers:{'x-luma-user':owner,...(op?{'Content-Type':'application/json'}:{})},
    body:op?JSON.stringify(op):undefined,cache:'no-store',credentials:'same-origin',signal:AbortSignal.timeout(7000),
  });
  if(!r.ok)throw new SyncError(r.status);
  return r.json();
}
let migrating:Promise<void>|undefined;
export function migrateAccountLocal(){
  if(!signedIn)return Promise.resolve();
  if(migrating)return migrating;
  const snapshot=getLocal(legacy);
  if(!snapshot)return Promise.resolve();
  migrating=(async()=>{
    const invalid:unknown[]=[],old:SavedMeaning[]=[];
    for(const item of array(snapshot)){
      const res=savedMeaning.safeParse(item);
      if(res.success&&new TextEncoder().encode(JSON.stringify(res.data)).length<=recordByteLimit)old.push(res.data);
      else invalid.push(item);
    }
    if(!old.length)return;
    for(let i=0;i<old.length;i+=importBatch)await request({op:'import',data:old.slice(i,i+importBatch)});
    // A second browser tab from an older build can still be using the old key.
    if(getLocal(legacy)===snapshot){
      if(invalid.length)setLocal(legacy,invalid);
      else try{localStorage.removeItem(legacy);}catch{}
    }
  })().finally(()=>{migrating=undefined;});
  return migrating;
}
export function cachedMeanings():Entry[]{return parseCache(array(getLocal(cached)));}
let revision=0;
export async function fetchMeanings():Promise<Entry[]>{
  const before=revision;
  const response=await request();
  const rows=parseCache(Array.isArray(response.entries)?response.entries:[]);
  if(before===revision){setLocal(cached,rows);return rows;}
  return cachedMeanings();
}
export async function saveAccount(record:SavedMeaning){
  await request({op:'save',data:record});
  revision++;
  void fetchMeanings().catch(()=>{});
}
export async function removeAccount(key:string){
  await request({op:'remove',key});
  revision++;
  setLocal(cached,cachedMeanings().filter(row=>row.key!==key));
}
export const syncMessage=(error:unknown)=>error instanceof SyncError&&error.status===409
 ?'Your saved meanings limit has been reached.' : error instanceof SyncError&&error.status===400
 ?'This meaning is too large or can’t be saved.' : error instanceof SyncError&&error.status===401
 ?'Your sign-in changed. Reload and try again.' : 'Couldn’t sync. Reconnect and try again.';
