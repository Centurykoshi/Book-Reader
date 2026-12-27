import assert from 'node:assert/strict';
import {readFileSync,writeFileSync,mkdirSync,rmSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {resolve,dirname} from 'node:path';
import {transpileModule,ModuleKind,ScriptTarget} from 'typescript';
const cache=resolve('.native-sync-entry-lazy-test');
const paths=['api/native-sync','server/native-auth-model','server/native-auth-store','server/native-auth-route','server/native-auth-entry','server/native-sync-model','server/native-sync-store','server/native-sync-route','server/native-sync-entry','src/vocabulary-model','src/shelf-model','src/appearance-model'];
try{
 for(const path of paths){
  const target=cache+'/'+path+'.js';
  mkdirSync(dirname(target),{recursive:true});
  const output=transpileModule(readFileSync(path+'.ts','utf8'),{compilerOptions:{module:ModuleKind.ESNext,target:ScriptTarget.ES2022}}).outputText;
  writeFileSync(target,output+(path==='server/native-sync-entry'?'\nglobalThis.__syncEntryInit=1;':''));
 }
 writeFileSync(cache+'/server/auth.js',"globalThis.__nativeAuthInit=1;throw Error('intentional synthetic unavailable auth module');");
 const {default:handler}=await import(pathToFileURL(cache+'/api/native-sync.js').href);
 const call=async(env,host,headers={})=>{
   process.env.VERCEL_ENV=env;process.env.BETTER_AUTH_URL='https://bookwarmlight.vercel.app';
   let status,body;
   await handler({url:'/api/native-sync?kind=vocabulary',method:'GET',headers:{host,...headers}},
     {writeHead(s){status=s;return this},end(x){body=JSON.parse(x);return this}});
   return [status,body.code];
 };
 assert.deepEqual(await call('preview','bookwarmlight.vercel.app',{authorization:'Bearer '+'a'.repeat(43)}),[404,'NATIVE_SYNC_UNAVAILABLE']);
 assert.deepEqual(await call('production','foreign.invalid'),[404,'NATIVE_SYNC_UNAVAILABLE']);
 assert.equal(globalThis.__syncEntryInit,undefined);
 assert.equal(globalThis.__nativeAuthInit,undefined);
 assert.deepEqual(await call('production','bookwarmlight.vercel.app'),[401,'SIGN_IN_REQUIRED']);
 assert.equal(globalThis.__nativeAuthInit,undefined);
 assert.equal(globalThis.__syncEntryInit,1);
 assert.deepEqual(await call('production','bookwarmlight.vercel.app',{authorization:'Bearer '+'a'.repeat(43)}),[503,'NATIVE_SYNC_UNAVAILABLE']);
 assert.equal(globalThis.__nativeAuthInit,1);
 console.log('PASS actual native sync API preview/foreign-host denies before entry or auth; production guest denies before provider; provider failure sanitized');
}finally{rmSync(cache,{recursive:true,force:true});}
