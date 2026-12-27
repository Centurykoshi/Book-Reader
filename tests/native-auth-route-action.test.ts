import assert from 'node:assert/strict';
import type {IncomingMessage,ServerResponse} from 'node:http';
import {nativeAuthRoute} from '../server/native-auth-route.js';
import {nativeOrigin} from '../server/native-auth-model.js';
let calls=0;
const flowId='a'.repeat(43);
const store={
 flow:async(id:string)=>{calls++;return id===flowId?{id}:null;},
 session:async()=>{calls++;return null;}
};
async function invoke(path:string,method='GET',headers:Record<string,string>={}){
 const req={url:'/api/native-auth/'+path,method,headers,body:{invalid:true}} as unknown as IncomingMessage;
 let status=0,data='';
 const res={writeHead(s:number){status=s;return this},end(v:string){data=v;return this}} as unknown as ServerResponse;
 await nativeAuthRoute(req,res,store as any,async()=>null,()=>{throw Error('unexpected rate query')});
 return {status,data};
}
assert.deepEqual(await invoke('session?action=session'),{status:401,data:'{"code":"SIGN_IN_REQUIRED"}'});
for(const path of ['session?action=session&action=session','session?action=session&%61ction=session','session?action=refresh','session?action=','session?action=session&accessToken=secret','session?action=session&state=state','session?code=secret']){
 assert.equal((await invoke(path)).status,400);
}
assert.equal((await invoke('session?action=session','GET',{cookie:'synthetic'})).status,400);
assert.equal((await invoke('session?action=session','GET',{origin:nativeOrigin})).status,400);
assert.equal((await invoke('unknown?action=session')).status,404);
assert.equal((await invoke('start?action=start','POST',{'content-type':'application/json'})).status,400);
assert.equal((await invoke('authorize?action=authorize&flowId='+flowId+'&flowId='+flowId)).status,400);
assert.equal((await invoke('authorize?action=authorize&flowId='+flowId+'&state=unexpected')).status,400);
assert.equal(calls,0);
const auth=await invoke('authorize?action=authorize&flowId='+flowId);
assert.equal(auth.status,200);assert.match(auth.data,/Continue with Google/);assert.equal(calls,1);
const bearer=await invoke('session?action=session','GET',{authorization:'Bearer '+'x'.repeat(43)});
assert.equal(bearer.status,401);assert.equal(calls,2);
console.log('PASS actual route handler accepts only one exact matching Vercel action; malformed/extra/duplicate/query credentials/mixed auth fail before DB; valid authorize and bearer route unchanged.');
