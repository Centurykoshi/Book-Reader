import {shelf,scoped} from './shelf';
import {vocabularyMeaning,vocabularyRecord,vocabularyKey,vocabularyDigest,vocabularyIdentity,newerVocabulary,type VocabularyMeaning,type VocabularyRecord} from './vocabulary-model';
type Source={term:string;sense:VocabularyMeaning['sense'];separateHindi?:string[];stored:number};
export function createVocabularySync(local:()=>Source[],changed:()=>void){
 const user=shelf.user,cache=scoped('luma-vocabulary-v1-cache'),prefix=scoped('luma-vocabulary-v1-pending')+':';
 const records=new Map<string,VocabularyRecord>(),volatile=new Map<string,VocabularyRecord>(),keys=new Map<string,string>();
 let reading:Promise<void>|undefined,writing:Promise<void>|undefined,timer=0,last=0,retry=0,failed=false;
 const endpoint='/api/vocabulary';
 const headers=()=>({'x-luma-user':user?.id??''});
 const meaning=(s:Source)=>vocabularyMeaning.safeParse({term:s?.term,sense:s?.sense,separateHindi:s?.separateHindi??[]});
 async function identify(v:VocabularyMeaning){const id=vocabularyIdentity(v),key=keys.get(id)??await vocabularyDigest(v);keys.set(id,key);return key;}
 function reconcile(v:VocabularyRecord){if(!v.deleted)keys.set(vocabularyIdentity(v),v.key);if(newerVocabulary(records.get(v.key),v))records.set(v.key,v);}
 function readCache(){try{const values=JSON.parse(localStorage.getItem(cache)??'[]');if(Array.isArray(values))for(const v of values){const p=vocabularyRecord.safeParse(v);if(p.success)reconcile(p.data);}}catch{}}
 function remember(){try{localStorage.setItem(cache,JSON.stringify([...records.values()]));}catch{}}
 function pending(){const all=new Map(volatile);try{for(let i=0;i<localStorage.length;i++){
  const k=localStorage.key(i);if(!k?.startsWith(prefix))continue;
  const p=vocabularyRecord.safeParse(JSON.parse(localStorage.getItem(k)??'null'));if(p.success&&k===prefix+p.data.key&&newerVocabulary(all.get(p.data.key),p.data))all.set(p.data.key,p.data);
 }}catch{}return all;}
 function later(){if(!user||timer)return;timer=window.setTimeout(()=>{timer=0;void refresh(true);},Math.min(60000,2500*2**Math.min(retry++,5)));}
 function enqueue(v:VocabularyRecord){volatile.set(v.key,v);reconcile(v);try{localStorage.setItem(prefix+v.key,JSON.stringify(v));}catch{failed=true;}remember();changed();}
 function sendQueued(){
  if(!user||writing)return writing;
  const items=pending();if(!items.size)return;
  writing=(async()=>{
   for(const [key,v] of items){
    const json=JSON.stringify(v);
    const response=await fetch(endpoint,{method:'POST',headers:{...headers(),'Content-Type':'application/json'},body:json,cache:'no-store',keepalive:true,signal:AbortSignal.timeout(7000)});
    if(!response.ok)throw Error('Vocabulary unavailable');
    const answer=vocabularyRecord.parse((await response.json()).word);if(answer.key!==key)throw Error('Wrong vocabulary key');
    if(JSON.stringify(pending().get(key))===json)records.set(key,answer);else reconcile(answer);
    try{if(JSON.stringify(JSON.parse(localStorage.getItem(prefix+key)??'null'))===json)localStorage.removeItem(prefix+key);}catch{}
    if(JSON.stringify(volatile.get(key))===json)volatile.delete(key);
   }
   remember();failed=false;retry=0;changed();
  })().catch(()=>{failed=true;changed();later();}).finally(()=>{writing=undefined;if(!timer&&pending().size)void sendQueued();});
  return writing;
 }
 function refresh(force=false){
  if(!user)return Promise.resolve();
  if(reading)return reading;
  if(!force&&Date.now()-last<10000)return Promise.resolve();
  last=Date.now();
  reading=(async()=>{
   let cursor:string|null='',pages=0;
   while(cursor!==null&&pages++<50){
    const response=await fetch(endpoint+(cursor?'?after='+encodeURIComponent(cursor):''),{headers:headers(),cache:'no-store',signal:AbortSignal.timeout(6000)});
    if(!response.ok)throw Error('Vocabulary unavailable');
    const data=await response.json();if(!Array.isArray(data.words))throw Error('Invalid vocabulary');
    for(const item of data.words)reconcile(vocabularyRecord.parse(item));
    cursor=data.next===null?null:vocabularyKey.parse(data.next);
   }
   if(cursor!==null)throw Error('Vocabulary pagination incomplete');
   // Old saved meanings remain local with their original book locations. Only
   // the compact term/definition is imported, and never resurrect a tombstone.
   for(const source of local()){
    const p=meaning(source);if(!p.success)continue;
    const key=await identify(p.data);
    if(!records.has(key)&&!pending().has(key))enqueue({...p.data,key,at:Math.min(Date.now(),Math.max(1,source.stored||1)),deleted:false});
   }
   for(const v of pending().values())reconcile(v);
   remember();failed=false;retry=0;changed();void sendQueued();
  })().catch(()=>{failed=true;changed();later();}).finally(()=>{reading=undefined;});
  return reading;
 }
 async function save(source:Source){if(!user)return;const p=meaning(source);if(!p.success){failed=true;changed();return;}
  const key=await identify(p.data),at=Math.max(Date.now(),(records.get(key)?.at??0)+1);enqueue({...p.data,key,at,deleted:false});void sendQueued();}
 async function remove(source:Source){if(!user)return;const p=meaning(source);if(!p.success)return;
  const key=await identify(p.data),at=Math.max(Date.now(),(records.get(key)?.at??0)+1);enqueue({key,at,deleted:true});void sendQueued();}
 if(user){
  readCache();for(const v of pending().values())reconcile(v);
  // Recover the identity of local contexts even offline, including previously removed vocabulary.
  void Promise.all(local().map(source=>{const p=meaning(source);return p.success?identify(p.data):Promise.resolve('');})).then(changed).catch(()=>{});
  window.addEventListener('online',()=>{if(timer){clearTimeout(timer);timer=0;}void refresh(true);});
  window.addEventListener('focus',()=>void refresh());
  window.addEventListener('storage',e=>{if(e.key===cache||e.key?.startsWith(prefix)){readCache();for(const v of pending().values())reconcile(v);changed();}});
 }
 return {enabled:!!user,refresh,save,remove,
   visible(source:Source){const p=meaning(source);if(!p.success)return true;const key=keys.get(vocabularyIdentity(p.data));return !key||records.get(key)?.deleted!==true;},
   remote:()=>[...records.values()].filter((v):v is Extract<VocabularyRecord,{deleted:false}>=>!v.deleted).sort((a,b)=>b.at-a.at),
   status:()=>failed?'Dictionary sync pending. Saved meanings stay on this device.':pending().size?'Syncing saved meanings…':'Saved meanings sync across your devices.'};
 }
