import assert from 'node:assert/strict';
import {readFileSync,existsSync} from 'node:fs';
import {registerHooks} from 'node:module';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
import {PGlite} from '@electric-sql/pglite';
registerHooks({resolve(s,c,n){
 if(s.startsWith('.')&&s.endsWith('.js')&&c.parentURL){
   const t=new URL(s.slice(0,-3)+'.ts',c.parentURL);
   if(existsSync(fileURLToPath(t)))return n(t.href,c);
 }
 return n(s,c);
}});
const {NativeSyncStore}=await import('../server/native-sync-store.ts');
const {nativeSyncRoute,nativeSyncEndpoint}=await import('../server/native-sync-route.ts');
const {vocabularyIdentity}=await import('../src/vocabulary-model.ts');
const db=await PGlite.create();
try{
 for(const file of ['luma','auth','shelf','appearance','vocabulary'])await db.exec(readFileSync('prisma/'+file+'.sql','utf8'));
 await db.exec("INSERT INTO luma_users(id,name,email,\"createdAt\",\"updatedAt\") VALUES ('a','A','a@example.invalid',now(),now()),('b','B','b@example.invalid',now(),now()),('c','C','c@example.invalid',now(),now())");
 const wrap=x=>({query:async(q,args=[]) => (await x.query(q,[...args])).rows,transaction:async work=>db.transaction(t=>work(wrap(t)))});
 let clock=10_000;
 const store=new NativeSyncStore(wrap(db),()=>clock);
 const data={term:'Serene',sense:{pos:'adjective',definition:'Calm and peaceful.',synonyms:['calm'],hi:['शांत'],source:'WordNet 3.0'},separateHindi:['प्रशान्त']};
 const key=createHash('sha256').update(vocabularyIdentity(data)).digest('hex');
 const auth=owner=>async()=>owner?{ownerId:owner,sessionId:'fixture',email:owner+'@example.invalid',displayName:owner,accessExpiresAt:new Date(10000).toISOString()}:null;
 async function request(owner,method,url,body,headers={}){
   let status,output;
   const req={url,method,headers:{'content-type':'application/json',...headers},body};
   const res={writeHead(s){status=s},setHeader(){},end(v){output=JSON.parse(v)}};
   await nativeSyncRoute(req,res,store,auth(owner));
   return {status,output};
 }
 let guardAuthCalls=0,guardDbCalls=0;
 const neverStore={page:async()=>{guardDbCalls++;throw Error('guard failed')},push:async()=>{guardDbCalls++;throw Error('guard failed')}};
 for(const [host,env] of [['bookwarmlight.vercel.app',{VERCEL_ENV:'preview'}],['branch-preview.vercel.app',{VERCEL_ENV:'production'}],['bookwarmlight.vercel.app',{VERCEL_ENV:'production',BETTER_AUTH_URL:'https://wrong.example'}]]){
   let status,output;
   const req={url:'/api/native-sync?kind=vocabulary',method:'GET',headers:{host,authorization:'Bearer '+('a'.repeat(43))}};
   const res={writeHead(s){status=s},end(v){output=JSON.parse(v)}};
   await nativeSyncEndpoint(req,res,neverStore,async()=>{guardAuthCalls++;return {ownerId:'a'}},env);
   assert.equal(status,404);assert.equal(output.code,'NATIVE_SYNC_UNAVAILABLE');
 }
 assert.equal(guardAuthCalls,0);assert.equal(guardDbCalls,0);
 console.log('PASS production host/target guard rejects valid-shaped bearer before authentication or any DB query');
 const send=(owner,kind,record,headers)=>request(owner,'POST','/api/native-sync',{kind,record},headers);
 const get=(owner,kind,headers)=>request(owner,'GET','/api/native-sync?kind='+kind,undefined,headers);
 assert.equal((await get(null,'vocabulary')).status,401);
 assert.equal((await get('a','vocabulary',{cookie:'bad'})).status,400);
 assert.equal((await send('a','vocabulary',{...data,key,at:10,deleted:false,passage:'private text'})).status,400);
 assert.equal((await send('a','vocabulary',{...data,key:'f'.repeat(64),at:10,deleted:false})).status,400);
 assert.equal((await send('a','vocabulary',{...data,key,at:10,deleted:false},{'x-luma-user':'b'})).output.ownerId,'a');
 assert.equal((await get('b','vocabulary')).output.records.length,0);
 assert.equal((await send('a','vocabulary',{key,at:11,deleted:true})).output.record.record.deleted,true);
 assert.equal((await send('a','vocabulary',{...data,key,at:10,deleted:false})).output.record.record.deleted,true);
 assert.equal((await send('a','vocabulary',{...data,key,at:11,deleted:false})).output.record.record.deleted,true);
 assert.equal((await send('a','vocabulary',{...data,key,at:12,deleted:false})).output.record.record.deleted,false);
 assert.equal((await send('b','vocabulary',{key,at:10,deleted:true})).output.record.record.deleted,true);
 assert.equal((await get('a','vocabulary')).output.records[0].record.deleted,false);
 console.log('PASS exact authenticated vocabulary owner scope, strict allowlist, canonical identity, stale/tie tombstone and later resave');
 const shelfKey='pdf:'+'a'.repeat(64),shelf={key:shelfKey,name:'Book.pdf',size:1048576,ext:'pdf',progress:{at:30,variant:'pdf',page:4,fraction:.5}};
 assert.equal((await send('a','shelf',{...shelf,localPath:'/private/book.pdf'})).status,400);
 assert.equal((await send('a','shelf',shelf)).status,200);
 assert.equal((await send('a','shelf',{...shelf,name:'Renamed.pdf',progress:{at:20,variant:'pdf',page:2}})).output.record.record.progress.page,4);
 assert.equal((await send('a','shelf',{...shelf,name:'Renamed.pdf',progress:{at:40,variant:'reflow-v1',fraction:.8}})).output.record.record.name,'Book.pdf');
 assert.equal((await get('a','shelf')).output.records[0].record.progress.fraction,.8);
 assert.equal((await get('b','shelf')).output.records.length,0);
 assert.equal((await request('a','GET','/api/native-sync?kind=shelf&after=bad')).status,400);
 assert.equal((await request('a','GET','/api/native-sync?kind=shelf&ownerId=b')).status,400);
 console.log('PASS existing shelf metadata-only contract, preserved name, owner separation, monotonic progress/variant');
 const p=(id,name)=>({id:'custom-'+id,name,base:'light',paper:'#fffef9',text:'#202927',font:'default',size:18,spacing:1.6,measure:68});
 const a=p('aaaaaaaaaa','Existing A'),b=p('bbbbbbbbbb','Existing B'),native=p('cccccccccc','Native');
 const profile={version:1,selected:a.id,presets:[a,b],highlightColor:'#e5b744',unknownLegacy:'retain'};
 await db.query('INSERT INTO public.luma_appearance(owner,settings,"updatedAt") VALUES($1,$2::jsonb,to_timestamp($3::double precision/1000))',['a',JSON.stringify(profile),100]);
 let appearance={at:200,selected:native.id,preset:native,customHighlightColor:'#f5b8ce'};
 assert.equal((await send('a','appearance',{...appearance,notes:'private'})).status,400);
 assert.equal((await send('a','appearance',appearance)).status,200);
 let row=(await db.query('SELECT settings FROM public.luma_appearance WHERE owner=$1',['a'])).rows[0].settings;
 assert.equal(row.presets.length,3);assert.deepEqual(row.presets.slice(0,2),[a,b]);assert.equal(row.unknownLegacy,'retain');
 assert.equal(row.selected,native.id);assert.equal(row.highlightColor,'#e5b744');
 // Stale native setting cannot overwrite later web settings.
 await db.query('UPDATE public.luma_appearance SET settings=$1::jsonb,"updatedAt"=to_timestamp($2::double precision/1000) WHERE owner=$3',[JSON.stringify({...row,selected:b.id}),300,'a']);
 const stale=await send('a','appearance',{at:250,selected:'dark'});
 assert.equal(stale.output.record.record.selected,b.id);
 const forbidden=await send('c','appearance',{at:100,selected:'custom-dddddddddd'});
 assert.equal(forbidden.status,409);
 assert.equal((await db.query('SELECT owner FROM public.luma_appearance WHERE owner=$1',['c'])).rows.length,0,'rollback default row after conflict');
 assert.equal((await get('b','appearance')).output.records.length,0);
 const projected=(await get('a','appearance')).output.records[0].record;
 assert.equal(projected.selected,b.id);assert.equal(Object.hasOwn(projected,'presets'),false);
 console.log('PASS appearance partial merge, existing web presets preserved, revision conflict, rollback, selected-only projection');
}finally{await db.close()}
