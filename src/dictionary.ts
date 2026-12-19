import { gunzipSync } from 'fflate';
import { dictionaryShard } from './dictionary-cache';
const api='https://freedictionaryapi.com/api/v1/entries/en/';
const posNames:Record<string,string>={adj:'adjective',adv:'adverb',noun:'noun',verb:'verb'};
export type Sense={pos:string;definition:string;synonyms:string[];hi:string[];source:'Wiktionary'|'WordNet 3.0'};
export type Definition={term:string;senses:Sense[];hi:string[];online:boolean;cached?:boolean;offlineUnavailable?:boolean};
type EnglishPart={e:Record<string,number[]>;x:Record<string,string[]>;s:[string,string,string[]][]};
type HindiPart=Record<string,string[]>;
const good=(s:unknown,len:number)=>typeof s==='string'?s.replace(/\s+/g,' ').trim().slice(0,len):'';
export function normalizeWord(raw:string):string|null{
  const s=raw.normalize('NFKC').replaceAll('’',"'").replace(/^["'‘“\(\[]+|["'’”\)\].,;:!?]+$/g,'').trim().toLowerCase();
  return /^[a-z][a-z'-]{0,44}$/.test(s)?s:null;
}
const properHindi=(x:string)=>/[अ-ह]/.test(x) && !/\?/.test(x);
const unique=(list:string[])=>[...new Set(list.filter(Boolean))];
const own=<T>(obj:Record<string,T>,key:string)=>Object.hasOwn(obj,key)?obj[key]:undefined;
const prefix=(word:string)=>/^[a-z]/.test(word)?word[0]:'_';
const cached=new Map<string,{until:number;result:Definition}>();
let retryAt=0;
const recentParts=new Map<string,EnglishPart|HindiPart>();
async function part<T extends EnglishPart|HindiPart>(pack:'english'|'hindi',letter:string):Promise<T|undefined>{
  const cacheKey=pack+':'+letter;
  const ready=recentParts.get(cacheKey);
  if(ready){recentParts.delete(cacheKey);recentParts.set(cacheKey,ready);return ready as T;}
  const raw=await dictionaryShard(pack,letter);
  if(!raw)return;
  const result=JSON.parse(new TextDecoder().decode(gunzipSync(raw)));
  recentParts.set(cacheKey,result);
  if(recentParts.size>7)recentParts.delete(recentParts.keys().next().value!);
  return result;
}
const replacements:[string,string][]=[['s',''],['ses','s'],['xes','x'],['zes','z'],['ches','ch'],['shes','sh'],['men','man'],['ies','y'],['es','e'],['es',''],['ed','e'],['ed',''],['ing','e'],['ing',''],['er',''],['er','e'],['est',''],['est','e']];
async function offline(term:string,phrase=false,signal?:AbortSignal):Promise<Definition>{
  const result:Definition={term,senses:[],hi:[],online:false};
  try{
    signal?.throwIfAborted();
    const shard=await part<EnglishPart>('english',prefix(term));
    signal?.throwIfAborted();
    const origins=shard?own(shard.x,term)??[]:[];
    const replace=replacements.flatMap(([suffix,rep])=>term.length>suffix.length+1&&term.endsWith(suffix)?[term.slice(0,-suffix.length)+rep]:[]);
    const double=replace.filter(x=>/[bcdfgklmnprstz]{2}$/.test(x)&&x.at(-1)===x.at(-2)).map(x=>x.slice(0,-1));
    const variants=phrase?[term]:unique([term,...origins,...replace,...double]);
    let found=term;
    for(const key of variants){
      signal?.throwIfAborted();
      const local=prefix(key)===prefix(term)?shard:await part<EnglishPart>('english',prefix(key));
      const indices=local&&own(local.e,key);
      if(!local||!indices?.length)continue;
      found=key;
      result.senses=indices.slice(0,20).flatMap(i=>{
        const t=local.s[i]; if(!t)return [];
        const [pos,definition,words]=t;
        return [{definition,pos:posNames[pos]??pos,synonyms:unique(words.map(w=>w.replace(/\((p|a|ip)\)$/,'')).filter(w=>w.toLowerCase()!==key)).slice(0,12),hi:[],source:'WordNet 3.0'}];
      });
      break;
    }
    signal?.throwIfAborted();
    const hi=await part<HindiPart>('hindi',prefix(term)).catch(()=>undefined);
    result.hi=hi?(own(hi,term)??own(hi,found)??[]):[];
  }catch{result.offlineUnavailable=true;}
  return result;
}
function terms(input:unknown[]):string[]{
  return unique(input.map((v:any)=>good(typeof v==='string'?v:v?.word,100))).slice(0,14);
}
async function parseBounded(r:Response,limit=3*1024*1024){
  const rd=r.body?.getReader();
  if(!rd){const data=await r.text();if(data.length>limit)throw Error('Dictionary response too large.');return JSON.parse(data);}
  const decoder=new TextDecoder();let text='',size=0;
  while(true){
    const {done,value}=await rd.read();
    if(done)break;
    size+=value.byteLength;
    if(size>limit){void rd.cancel();throw Error('Dictionary response too large.');}
    text+=decoder.decode(value,{stream:true});
  }
  return JSON.parse(text+decoder.decode());
}
async function provider(term:string,signal:AbortSignal):Promise<Definition|null>{
  const existing=cached.get(term);
  if(existing&&existing.until>Date.now())return {...existing.result,cached:true};
  if(Date.now()<retryAt)return null;
  const ctr=new AbortController();
  let timer:ReturnType<typeof setTimeout>|undefined;
  const cancel=()=>ctr.abort();
  if(signal.aborted)return null;
  signal.addEventListener('abort',cancel,{once:true});
  try{
    timer=setTimeout(cancel,2800);
    const response=await fetch(api+encodeURIComponent(term)+'?translations=true',{
      credentials:'omit',signal:ctr.signal,referrerPolicy:'no-referrer',cache:'no-store',redirect:'error',
    });
    if(response.status===429)retryAt=Date.now()+60000;
    if(!response.ok)return null;
    const data=await parseBounded(response);
    if(!Array.isArray(data?.entries))return null;
    const senses:Sense[]=[];
    for(const e of data.entries.slice(0,24)){
      if(!Array.isArray(e?.senses))continue;
      for(const x of e.senses.slice(0,50)){
        const definition=good(x?.definition,1000);
        if(!definition)continue;
        const hi=unique((Array.isArray(x.translations)?x.translations:[]).filter((tr:any)=>['hi','hin'].includes(tr?.language?.code)).map((tr:any)=>good(tr.word,110)).filter(properHindi)).slice(0,8);
        const synonyms=terms(Array.isArray(x.synonyms)?x.synonyms:[]).filter(w=>w.toLowerCase()!==term);
        senses.push({definition,hi,synonyms,pos:good(e?.partOfSpeech,50),source:'Wiktionary'});
      }
    }
    if(!senses.length)return null;
    // Keep the published sense order but make a sense containing requested equivalents discoverable.
    const subset=senses.slice(0,20);
    const laterHi=senses.slice(20).find(x=>x.hi.length);
    if(laterHi&&!subset.some(x=>x.hi.length))subset.push(laterHi);
    const result:Definition={term,senses:subset,hi:[],online:true};
    cached.set(term,{result,until:Date.now()+15*60*1000});
    if(cached.size>64)cached.delete(cached.keys().next().value!);
    return result;
  }catch{return null;}
  finally{clearTimeout(timer);signal.removeEventListener('abort',cancel);}
}
// A hidden settings control is not permission to undo a privacy choice.
// Keep an existing local-only preference honored before any external request.
function legacyLocalOnly(){
  try{return localStorage.getItem('book-reader-offline-lookups')==='true';}catch{return false;}
}
export async function lookup(term:string,signal:AbortSignal):Promise<Definition>{
  signal.throwIfAborted();
  if(!legacyLocalOnly()&&normalizeWord(term)===term&&navigator.onLine){
    const online=await provider(term,signal);
    signal.throwIfAborted();
    if(online){
      if(!online.senses.some(x=>x.hi.length)){
        const hr=await part<HindiPart>('hindi',prefix(term)).catch(()=>undefined);
        if(hr)return {...online,hi:own(hr,term)??[]};
      }
      return online;
    }
  }
  return offline(term,false,signal);
}


const common=new Set(('about above across after again against all am an and any are as at back be because been before being below between both but by can could did do does doing down during each even few first for from further get go had has have having he her here hers him his how i if in into is it its just last let like made make many may me might more most much must my near next no nor not now of off on once one only or other ought our out over own said same say see she should so some still such take than that the their them then there these they this those through to too under until up upon us use very was we were what when where which while who whom why will with would you your').split(' '));
export function classifyText(text:string,truncated=false){
  const key=!truncated?normalizeWord(text):null;
  if(key)return {kind:'word' as const,key};
  const plain=text.normalize('NFKC').replaceAll('’',"'").toLowerCase();
  const tokens=(plain.match(/[a-z]+(?:['-][a-z]+)*/g)??[]).slice(0,48);
  const candidate=plain.replace(/^[‘“"\(\[]+|[’”"\)\].,;:!?]+$/g,'').trim().replace(/\s+/g,' ');
  const phrase=!truncated&&tokens.length>=2&&tokens.length<=5&&candidate===tokens.join(' ')?candidate:undefined;
  return {kind:'passage' as const,tokens,phrase};
}
type PassageResult={kind:'phrase';meaning:Definition}|{kind:'glossary';entries:Definition[];unavailable:boolean};
export async function lookupPassage(selection:Extract<ReturnType<typeof classifyText>,{kind:'passage'}>,signal:AbortSignal):Promise<PassageResult>{
  if(!selection.tokens.length)return {kind:'glossary',entries:[],unavailable:false};
  if(selection.phrase){
    const result=await offline(selection.phrase,true,signal);
    signal.throwIfAborted();
    if(result.senses.length)return {kind:'phrase',meaning:result};
    if(result.offlineUnavailable)return {kind:'glossary',entries:[],unavailable:true};
  }
  const chosen=unique(selection.tokens.filter(word=>word.length>=3&&!common.has(word))).sort((a,b)=>b.length-a.length).slice(0,5);
  let unavailable=false;
  const entries:Definition[]=[];
  for(const term of chosen){
    signal.throwIfAborted();
    const result=await offline(term,false,signal);
    unavailable||=!!result.offlineUnavailable;
    if(result.senses.length)entries.push(result);
    if(entries.length>=3)break;
  }
  signal.throwIfAborted();
  return {kind:'glossary',entries,unavailable:unavailable&&!entries.length};
}
