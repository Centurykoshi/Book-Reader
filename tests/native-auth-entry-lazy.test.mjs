import assert from 'node:assert/strict';
import {readFileSync,writeFileSync,mkdirSync,rmSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {resolve} from 'node:path';
import {transpileModule,ModuleKind,ScriptTarget} from 'typescript';
// Use actual ES module transpilation (no mocked route/guard), deliberately
// replace auth.js with a sentinel that throws on import. This proves entry
// loading and every pre-DB rejection never even evaluate legacy auth.ts.
const cache=resolve('.native-auth-entry-lazy-test');
mkdirSync(cache+'/server',{recursive:true});
mkdirSync(cache+'/api/native-auth',{recursive:true});
try{
 for(const name of ['native-auth-model','native-auth-store','native-auth-route','native-auth-entry']){
  const content=readFileSync('server/'+name+'.ts','utf8');
  writeFileSync(cache+'/server/'+name+'.js',transpileModule(content,{compilerOptions:{module:ModuleKind.ESNext,target:ScriptTarget.ES2022}}).outputText+(name==='native-auth-entry'?'\nglobalThis.__nativeEntryInit=(globalThis.__nativeEntryInit??0)+1;':''));
 }
 writeFileSync(cache+'/server/auth.js',"globalThis.__nativeAuthInit=(globalThis.__nativeAuthInit??0)+1; throw Error('intentional synthetic unavailable auth module');");
 writeFileSync(cache+'/api/native-auth/[action].js',transpileModule(readFileSync('api/native-auth/[action].ts','utf8'),{compilerOptions:{module:ModuleKind.ESNext,target:ScriptTarget.ES2022}}).outputText);
 const {default:handler}=await import(pathToFileURL(cache+'/api/native-auth/[action].js').href);
 assert.equal(globalThis.__nativeEntryInit,undefined);
 assert.equal(globalThis.__nativeAuthInit,undefined);
 const native='bookwarmlight.vercel.app';
 const call=async (env,host,path,method='GET',body=undefined,headers={})=>{
   // Only synthetic guard variables assigned; no credentials queried.
   process.env.VERCEL_ENV=env;process.env.BETTER_AUTH_URL='https://'+native;
   const req={url:path,method,headers:{host,...headers},body};
   let status=0,data='';
   const res={writeHead(s){status=s;return this},end(text=''){data=text;return this}};
   await handler(req,res);
   return [status,JSON.parse(data)];
 };
 assert.deepEqual(await call('preview',native,'/api/native-auth/session'),[404,{code:'NATIVE_AUTH_UNAVAILABLE'}]);
 assert.deepEqual(await call('production','wrong.invalid','/api/native-auth/session'),[404,{code:'NATIVE_AUTH_UNAVAILABLE'}]);
 assert.deepEqual(await call('development',native,'/api/native-auth/session'),[404,{code:'NATIVE_AUTH_UNAVAILABLE'}]);
 assert.equal(globalThis.__nativeEntryInit,undefined);
 assert.deepEqual(await call('production',native,'/api/native-auth/session'),[401,{code:'SIGN_IN_REQUIRED'}]);
 assert.equal((await call('production',native,'/api/native-auth/start','POST',{platform:'windows',redirectUri:'https://evil.invalid'},{'content-type':'application/json'}))[0],400);
 assert.equal(globalThis.__nativeAuthInit,undefined);
 assert.equal(globalThis.__nativeEntryInit,1);
 console.log('PASS actual transpiled API/entry imports and rejects preview/wrong host/dev (404), guest (401), malformed production start (400), without initializing auth.ts');
 // A valid bearer would need authentication; failed lazy provider becomes
 // a sanitized service response, not an unhandled invocation error.
 assert.deepEqual(await call('production',native,'/api/native-auth/session','GET',undefined,{authorization:'Bearer '+'a'.repeat(43)}),[503,{code:'NATIVE_AUTH_UNAVAILABLE'}]);
 assert.equal(globalThis.__nativeAuthInit,1);
 console.log('PASS production-only auth initializer failure yields sanitized 503, not unhandled 500');
}finally{rmSync(cache,{recursive:true,force:true});}
