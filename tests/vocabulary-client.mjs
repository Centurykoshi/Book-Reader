// Real production sync state machine, synthetic localStorage and HTTP transport.
// Does not claim browser rendering or actual auth/session verification.
import assert from 'node:assert/strict';
import {registerHooks} from 'node:module';
registerHooks({resolve(specifier,ctx,next){
 if(ctx.parentURL?.includes('/src/')&&specifier.startsWith('./')&&!/\.[a-z0-9]+$/i.test(specifier))return next(specifier+'.ts',ctx);
 return next(specifier,ctx);
}});
const {vocabularyRecord,vocabularyDigest,newerVocabulary}=await import('../src/vocabulary-model.ts');
class Storage {m=new Map();blocked=false;get length(){return this.m.size}key(i){return [...this.m.keys()][i]??null}getItem(k){return this.m.get(k)??null}setItem(k,v){if(this.blocked)throw Error('QuotaExceeded');this.m.set(k,String(v))}removeItem(k){this.m.delete(k)}}
const server=new Map(),requests=[];let online=true;
globalThis.localStorage=new Storage();
globalThis.BroadcastChannel=undefined;globalThis.location={reload(){}};
globalThis.window={addEventListener(){},setTimeout(){return 1}};
globalThis.fetch=async(url,opts={})=>{
 if(url==='/api/auth/shelf')return Response.json({user:{id:'isolated-account',email:'fixture@example.invalid'},google:false});
 if(!online)throw Error('offline');
 assert(url.startsWith('/api/vocabulary'));assert.equal(opts.headers['x-luma-user'],'isolated-account');
 if(opts.method==='POST'){
  const body=JSON.parse(opts.body);for(const k of ['book','passage','id','place','file','data'])assert(!Object.hasOwn(body,k));requests.push(body);
  const v=vocabularyRecord.parse(body);if(newerVocabulary(server.get(v.key),v))server.set(v.key,v);
  return Response.json({word:server.get(v.key)});
 }
 return Response.json({words:[...server.values()],next:null});
};
const {createVocabularySync}=await import('../src/vocabulary-sync.ts');
const source={term:'Serene',sense:{pos:'adjective',definition:'Calm and peaceful.',synonyms:['calm'],hi:['शांत'],source:'Wiktionary'},separateHindi:['शांत'],stored:Date.now()-1000,book:'private filename',passage:'private surrounding text',id:'private-book-id',place:{page:8}};
const key=await vocabularyDigest(source);
const wait=async(fn)=>{for(let i=0;i<100;i++){if(fn())return;await new Promise(r=>setTimeout(r,10));}throw Error('Vocabulary sync condition timed out');};
const aStorage=localStorage,a=createVocabularySync(()=>[source],()=>{});
await a.refresh(true);await wait(()=>server.has(key));
assert.equal(requests.length,1);assert.equal(a.remote().length,1);
const bStorage=new Storage();globalThis.localStorage=bStorage;
const b=createVocabularySync(()=>[],()=>{});await b.refresh(true);assert.equal(b.remote().length,1);assert.equal(b.remote()[0].term,'Serene');
// Explicit second device same meaning/case variant, no duplicate.
await b.save({...source,term:'serene'});await wait(()=>server.get(key).term==='serene');assert.equal(server.size,1);
await b.remove(source);await wait(()=>server.get(key).deleted);assert.equal(b.remote().length,0);
globalThis.localStorage=aStorage;
await a.refresh(true);assert.equal(a.visible(source),false);assert.equal(server.get(key).deleted,true);
const cold=createVocabularySync(()=>[source],()=>{});await wait(()=>cold.visible(source)===false);
await cold.refresh(true);assert.equal(server.get(key).deleted,true,'old context did not resurrect deleted meaning');
await cold.save(source);await wait(()=>!server.get(key).deleted);assert.equal(cold.visible(source),true);
const second={...source,term:'Luminous',sense:{...source.sense,definition:'Giving off light.'},stored:Date.now()};
const secondKey=await vocabularyDigest(second);
online=false;await cold.save(second);await wait(()=>cold.status().includes('pending'));
assert(!server.has(secondKey));assert(cold.remote().some(v=>v.key===secondKey),'offline meaning stays visible');
// Fresh sync object on reconnect retries the persisted queue.
online=true;const reconnect=createVocabularySync(()=>[source,second],()=>{});await reconnect.refresh(true);await wait(()=>server.has(secondKey));
assert.equal(server.size,2);
aStorage.blocked=true;const third={...source,term:'Radiant',sense:{...source.sense,definition:'Shining.'}};await reconnect.save(third);await wait(()=>server.size===3);
console.log('PASS actual production client sync with isolated synthetic transport: no book bytes/context, two device profiles, dedup, stale tombstone, deliberate resave, offline durable queue/reconnect, quota memory fallback');
