import type {NativeSql} from './native-auth-store.js';
import {vocabularyRecord,type VocabularyRecord} from '../src/vocabulary-model.js';
import {shelfRecord,type ShelfRecord} from '../src/shelf-model.js';
import {mergeAppearance,appearanceProjection,defaultAppearance,type NativeSyncKind,type NativeSyncRecord,type AppearancePatch} from './native-sync-model.js';
type WordRow={key:string;at:bigint|number;deleted:boolean;payload:object|null};
type AppearanceRow={settings:unknown;at:bigint|number};
const word=(r:WordRow):VocabularyRecord=>vocabularyRecord.parse({...r.payload,key:r.key,at:Number(r.at),deleted:r.deleted});
const vocab=(r:WordRow):NativeSyncRecord=>({kind:'vocabulary',record:word(r)});
const book=(r:ShelfRecord):NativeSyncRecord=>({kind:'shelf',record:shelfRecord.parse(r)});
export class NativeSyncStore {
 constructor(readonly db:NativeSql,readonly now=()=>Date.now()){}
 async page(owner:string,kind:NativeSyncKind,cursor:string){
  if(kind==='vocabulary'){
   const rows=await this.db.query<WordRow>('SELECT key,at,deleted,payload FROM public.luma_vocabulary WHERE owner=$1 AND key COLLATE "C">$2 ORDER BY key COLLATE "C" LIMIT 201',[owner,cursor]);
   return {records:rows.slice(0,200).map(vocab),next:rows.length>200?rows[199].key:null};
  }
  if(kind==='shelf'){
   const rows=await this.db.query<ShelfRecord>('SELECT key,name,ext,size,progress FROM public.luma_shelf WHERE owner=$1 AND key COLLATE "C">$2 ORDER BY key COLLATE "C" LIMIT 201',[owner,cursor]);
   return {records:rows.slice(0,200).map(book),next:rows.length>200?rows[199].key:null};
  }
  const [row]=await this.db.query<AppearanceRow>('SELECT settings,floor(extract(epoch from "updatedAt")*1000)::bigint AS at FROM public.luma_appearance WHERE owner=$1',[owner]);
  const records:NativeSyncRecord[]=row?[{kind:'appearance',record:appearanceProjection(row.settings,Number(row.at))}]:[];
  return {records,next:null};
 }
 async push(owner:string,value:NativeSyncRecord):Promise<NativeSyncRecord>{
  if(value.kind==='vocabulary'){
   const v=value.record,stamp=BigInt(Math.min(this.now(),v.at));
   const payload=v.deleted===true?null:JSON.stringify({term:v.term,sense:v.sense,separateHindi:v.separateHindi});
   const [row]=await this.db.query<WordRow>(`INSERT INTO public.luma_vocabulary(owner,key,at,deleted,payload) VALUES($1,$2,$3,$4,$5::jsonb)
     ON CONFLICT(owner,key) DO UPDATE SET
     at=CASE WHEN EXCLUDED.at>luma_vocabulary.at OR (EXCLUDED.at=luma_vocabulary.at AND EXCLUDED.deleted) THEN EXCLUDED.at ELSE luma_vocabulary.at END,
     deleted=CASE WHEN EXCLUDED.at>luma_vocabulary.at OR (EXCLUDED.at=luma_vocabulary.at AND EXCLUDED.deleted) THEN EXCLUDED.deleted ELSE luma_vocabulary.deleted END,
     payload=CASE WHEN EXCLUDED.at>luma_vocabulary.at OR (EXCLUDED.at=luma_vocabulary.at AND EXCLUDED.deleted) THEN EXCLUDED.payload ELSE luma_vocabulary.payload END
     RETURNING key,at,deleted,payload`,[owner,v.key,stamp,v.deleted,payload]);
   return vocab(row);
  }
  if(value.kind==='shelf'){
   const {key,name,ext,size,progress}=value.record;
   const at=progress?Math.min(this.now(),progress.at):0,data=progress?JSON.stringify({...progress,at}):null;
   const [row]=await this.db.query<ShelfRecord>(`INSERT INTO public.luma_shelf(owner,key,name,ext,size,progress,progress_at) VALUES($1,$2,$3,$4,$5,$6::jsonb,$7)
     ON CONFLICT(owner,key) DO UPDATE SET
     progress=CASE WHEN EXCLUDED.progress_at>luma_shelf.progress_at THEN EXCLUDED.progress ELSE luma_shelf.progress END,
     progress_at=GREATEST(EXCLUDED.progress_at,luma_shelf.progress_at)
     RETURNING key,name,ext,size,progress`,[owner,key,name,ext,size,data,BigInt(at)]);
   return book(row);
  }
  return this.appearance(owner,value.record);
 }
 private async appearance(owner:string,patch:AppearancePatch):Promise<NativeSyncRecord>{
  const at=Math.min(this.now(),patch.at);
  return this.db.transaction(async tx=>{
   // Row lock serializes with the existing web appearance upsert. Insert only
   // if missing; a failed validation rolls back the default row too.
   await tx.query('INSERT INTO public.luma_appearance(owner,settings,"updatedAt") VALUES($1,$2::jsonb,to_timestamp(0)) ON CONFLICT(owner) DO NOTHING RETURNING owner',[owner,JSON.stringify(defaultAppearance)]);
   const [row]=await tx.query<AppearanceRow>('SELECT settings,floor(extract(epoch from "updatedAt")*1000)::bigint AS at FROM public.luma_appearance WHERE owner=$1 FOR UPDATE',[owner]);
   if(!row)throw Error('Missing local appearance');
   if(Number(row.at)>=at)return {kind:'appearance',record:appearanceProjection(row.settings,Number(row.at))};
   const settings=mergeAppearance(row.settings,patch);
   const [updated]=await tx.query<AppearanceRow>('UPDATE public.luma_appearance SET settings=$2::jsonb,"updatedAt"=to_timestamp($3::double precision/1000) WHERE owner=$1 RETURNING settings,floor(extract(epoch from "updatedAt")*1000)::bigint AS at',[owner,JSON.stringify(settings),at]);
   return {kind:'appearance',record:appearanceProjection(updated.settings,Number(updated.at))};
  });
 }
}
