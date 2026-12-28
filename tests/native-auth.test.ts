import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {Readable} from 'node:stream';
import type {IncomingMessage,ServerResponse} from 'node:http';
import {PGlite} from '@electric-sql/pglite';
import {NativeAuthStore,type NativeSql} from '../server/native-auth-store.js';
import {nativeAuthRoute,authenticatedNative} from '../server/native-auth-route.js';
import {token,tokenHash,challengeFor,nativeOrigin,androidRedirect,nativeTiming,nativeBridgeEnabled} from '../server/native-auth-model.js';
const source=(name:string)=>readFileSync(new URL('../prisma/'+name,import.meta.url),'utf8');
let now=Date.now();
const pg=new PGlite();
await pg.exec(source('luma.sql')+source('auth.sql')+source('shelf.sql')+source('appearance.sql')+source('vocabulary.sql'));
await pg.query('INSERT INTO public.luma_users(id,name,email,"updatedAt") VALUES($1,$2,$3,now()),($4,$5,$6,now())',['synthetic-a','Test A','a@example.invalid','synthetic-b','Test B','b@example.invalid']);
const oldRows=JSON.stringify((await pg.query('SELECT id,name,email FROM public.luma_users ORDER BY id')).rows);
await pg.exec('BEGIN;'+source('native-auth.sql')+'COMMIT;');
const from=(driver:{query:Function},tx?:Function):NativeSql=>({
 async query<T extends object>(sql:string,params:readonly unknown[]=[]){return (await driver.query(sql,[...params])).rows as T[]},
 async transaction<T>(work:(tx:NativeSql)=>Promise<T>){if(!tx)throw Error();return tx((t:typeof driver)=>work(from(t)))}
});
const sql=from(pg,pg.transaction.bind(pg));
const store=new NativeAuthStore(sql,()=>now);
const accounts:Record<string,{id:string;email:string;sessionId:string}>={
 a:{id:'synthetic-a',email:'<script>test</script>@example.invalid',sessionId:'web-a-1'},
 a2:{id:'synthetic-a',email:'a@example.invalid',sessionId:'web-a-2'},
 b:{id:'synthetic-b',email:'b@example.invalid',sessionId:'web-b-1'}
};
const browser=async(req:IncomingMessage)=>accounts[req.headers.cookie??'']??null;
let checks=0;
const pass=(label:string)=>{checks++;console.log('PASS '+label)};
function req(path:string,method:string,body?:unknown,headers:Record<string,string>={}){
 const r=Readable.from([]) as unknown as IncomingMessage&{body?:unknown};
 r.url='/api/native-auth/'+path;r.method=method;r.headers=headers;
 if(body!==undefined)r.body=body;
 return r;
}
async function route(path:string,method='GET',body?:unknown,headers:Record<string,string>={},rk=tokenHash(token())){
 let status=0,h:Record<string,string>={},data='';
 const response={writeHead(s:number,headers:Record<string,string>){status=s;h=headers;return this;},end(s=''){data=s;return this;}} as unknown as ServerResponse;
 await nativeAuthRoute(req(path,method,body,headers),response,store,browser,()=>rk);
 return {status,h,data,json(){return JSON.parse(data)}};
}
const json={'content-type':'application/json'};
const htmlPost={origin:nativeOrigin,'content-type':'application/x-www-form-urlencoded',cookie:'a'};
function make(platform:'windows'|'android'='windows'){
 const verifier=token(),state=token(),redirectUri=platform==='windows'?'http://127.0.0.1:45231/luma-native/callback':androidRedirect;
 return {verifier,state,redirectUri,start:{platform,codeChallenge:challengeFor(verifier),codeChallengeMethod:'S256' as const,state,redirectUri}};
}
async function start(m=make()){
 const r=await route('start','POST',m.start,json);assert.equal(r.status,200);
 const p=r.json();assert.equal(new URL(p.authorizeUrl).origin,nativeOrigin);assert.equal(new URL(p.authorizeUrl).pathname,'/api/native-auth/authorize');
 assert.equal(Date.parse(p.expiresAt)-now,nativeTiming.flow);
 return {...m,flowId:p.flowId,authorizePath:'authorize?flowId='+p.flowId};
}
async function issue(f:Awaited<ReturnType<typeof start>>,cookie='a'){
 const page=await route(f.authorizePath,'GET',undefined,{cookie});
 assert.equal(page.status,200);assert.match(page.data,/Approve this device/);
 const approval=page.data.match(/name="approval" value="([A-Za-z0-9_-]{43})"/)?.[1];assert(approval);
 return approval;
}
async function approve(f:Awaited<ReturnType<typeof start>>,approval:string,cookie='a'){
 return route('authorize','POST',{flowId:f.flowId,approval},{...htmlPost,cookie});
}
function callback(page:{data:string},f:Awaited<ReturnType<typeof start>>){
 const url=page.data.match(/href="([^"]+)">Open Luma Book Reader/);
 assert(url);const u=new URL(url[1].replaceAll('&amp;','&'));
 assert.equal(u.origin,new URL(f.redirectUri).origin);assert.equal(u.pathname,new URL(f.redirectUri).pathname);
 assert.equal(u.searchParams.get('state'),f.state);assert.equal(u.searchParams.get('flowId'),f.flowId);
 assert.deepEqual([...u.searchParams.keys()].sort(),['code','flowId','state']);const code=u.searchParams.get('code');assert(code);
 return {flowId:f.flowId,code,codeVerifier:f.verifier,redirectUri:f.redirectUri,state:f.state};
}
function assertNoCallback(r:{data:string}){assert(!r.data.includes('Open Luma Book Reader'));}
try{
 const host={headers:{host:'bookwarmlight.vercel.app'}};
 assert(nativeBridgeEnabled(host,{VERCEL_ENV:'production'}));
 assert(nativeBridgeEnabled(host,{VERCEL_ENV:'production',BETTER_AUTH_URL:nativeOrigin+'/'}));
 for(const bad of [
  {VERCEL_ENV:'preview'},{VERCEL_ENV:'development'},{},{VERCEL_ENV:'production',BETTER_AUTH_URL:'https://evil.invalid'},
  {VERCEL_ENV:'production',BETTER_AUTH_URL:nativeOrigin+'/path'},{VERCEL_ENV:'production',BETTER_AUTH_URL:nativeOrigin+'?q=x'},
 ])assert(!nativeBridgeEnabled(host,bad));
 assert(!nativeBridgeEnabled({headers:{host:'evil.invalid'}},{VERCEL_ENV:'production'}));
 pass('native auth and sync shared guard: canonical production only; preview and wrong origin/host fail');
 const f=await start();
 const guest=await route(f.authorizePath);assert.match(guest.data,/Continue with Google/);assert.match(guest.data,/sign-in\/social/);
 assert(!guest.data.includes('approval" value'));assert(guest.h['Content-Security-Policy'].includes("frame-ancestors 'none'"));
 assert.equal(guest.h['Referrer-Policy'],'no-referrer');assert.equal(guest.h['Cache-Control'],'private, no-store');
 const authPage=await route(f.authorizePath,'GET',undefined,{cookie:'a'});
 assert(authPage.data.includes('&lt;script&gt;test&lt;/script&gt;'));assert(!authPage.data.includes('<script>test</script>'));
 assert.equal(authPage.h['Referrer-Policy'],'strict-origin');
 assert.equal(authPage.h['Cache-Control'],'private, no-store');
 assert(authPage.h['Content-Security-Policy'].includes("form-action 'self'"));
 const a=authPage.data.match(/name="approval" value="([A-Za-z0-9_-]{43})"/)?.[1];assert(a);
 pass('real authorize route: existing Google endpoint, explicit consent, escaping, CSP; only approval form uses origin-only referrer');
 // Cookie/session/Origin/approval mismatch never issues a code.
 for(const origin of ['null','https://attacker.invalid',nativeOrigin+'.attacker.invalid']){
  const rejected=await route('authorize','POST',{flowId:f.flowId,approval:a},{...htmlPost,origin});
  assert.equal(rejected.status,403);assert.equal(rejected.json().code,'UNTRUSTED_ORIGIN');assertNoCallback(rejected);
 }
 const missing=await route('authorize','POST',{flowId:f.flowId,approval:a},{'content-type':htmlPost['content-type'],cookie:htmlPost.cookie});
 assert.equal(missing.status,403);assert.equal(missing.json().code,'UNTRUSTED_ORIGIN');assertNoCallback(missing);
 assert.equal((await route('authorize','POST',{flowId:f.flowId,approval:a},{...htmlPost,cookie:'unknown'})).status,401);
 assertNoCallback(await approve(f,a,'a2'));assertNoCallback(await approve(f,a,'b'));assertNoCallback(await approve(f,token(),'a'));
 assert.equal((await route('authorize','POST','flowId='+f.flowId+'&approval='+a+'&approval='+a,htmlPost)).status,400);
 const approved=await approve(f,a);
 assert.equal(approved.h['Referrer-Policy'],'no-referrer');
 const cb=callback(approved,f);assertNoCallback(await approve(f,a));
 pass('wrong Origin, missing web session, other owner/session, wrong nonce, duplicate form and reapproval rejected');
 const [rawFlow]=await sql.query<any>('SELECT * FROM public.luma_native_auth_flow WHERE id=$1',[f.flowId]);
 assert.equal(rawFlow.code_hash,tokenHash(cb.code));assert.equal(rawFlow.approval_hash,null);assert(!JSON.stringify(rawFlow,(_,v)=>typeof v==='bigint'?String(v):v).includes(cb.code));
 assert.equal((await route('exchange','POST',{...cb,state:token()},json)).status,401);
 assert.equal((await route('exchange','POST',{...cb,codeVerifier:token()},json)).status,401);
 assert.equal((await route('exchange','POST',{...cb,redirectUri:'http://127.0.0.1:45232/luma-native/callback'},json)).status,401);
 assert.equal((await route('exchange','POST',{...cb,code:token()},json)).status,401);
 assert.equal((await route('exchange','POST',{...cb,ownerId:'synthetic-b'},json)).status,400);
 const both=await Promise.all([route('exchange','POST',cb,json),route('exchange','POST',cb,json)]);
 assert.deepEqual(both.map(x=>x.status).sort(),[200,401]);const cred=both.find(x=>x.status===200)!.json();
 assert.equal(cred.ownerId,'synthetic-a');assert.equal(cred.email,'a@example.invalid');assert.equal(Date.parse(cred.accessExpiresAt)-now,nativeTiming.access);
 assert.equal(Date.parse(cred.refreshExpiresAt)-now,nativeTiming.refresh);
 const [count]=await sql.query<{n:number}>('SELECT count(*)::int AS n FROM public.luma_native_auth_session');assert.equal(count.n,1);
 const again=await route('exchange','POST',cb,json);assert.equal(again.status,401);
 const stored=await sql.query<any>('SELECT * FROM public.luma_native_auth_session');
 assert.equal(stored[0].access_hash,tokenHash(cred.accessToken));assert.equal(stored[0].refresh_hash,tokenHash(cred.refreshToken));
 assert(!JSON.stringify(stored,(_,v)=>typeof v==='bigint'?String(v):v).includes(cred.accessToken));
 pass('PKCE/state/code/redirect binding, strict payload; concurrent requests and replay produce exactly one session, hashes only');
 const b=await start(make('android'));const bcb=callback(await approve(b,await issue(b,'b'),'b'),b);
 const bc=(await route('exchange','POST',bcb,json)).json();assert.equal(bc.ownerId,'synthetic-b');
 const header={authorization:'Bearer '+cred.accessToken};
 assert.equal((await route('session','GET',undefined,header)).json().ownerId,'synthetic-a');
 assert.equal((await route('session','GET',undefined,{authorization:'Bearer '+bc.accessToken})).json().ownerId,'synthetic-b');
 assert.equal((await route('session','GET',undefined,{...header,'x-luma-user':'synthetic-b'})).json().ownerId,'synthetic-a');
 assert.equal((await route('session','GET',undefined,{authorization:'Bearer '+token()})).status,401);
 assert.equal((await route('session','GET',undefined,{...header,cookie:'a'})).status,400);
 assert.equal((await route('session','GET',undefined,{...header,origin:nativeOrigin})).status,400);
 assert.equal(await authenticatedNative(req('session','GET',undefined,{...header,cookie:'a'}),store),null);
 assert.equal(await authenticatedNative(req('session','GET',undefined,{...header,origin:nativeOrigin}),store),null);
 assert.equal((await route('session?accessToken='+cred.accessToken,'GET')).status,400);
 pass('Android and Windows callbacks exact, distinct token-derived account ownership, invalid bearer/cookie/Origin/query tokens rejected');
 const refreshed=(await route('refresh','POST',{refreshToken:cred.refreshToken},json)).json();
 assert.equal(refreshed.ownerId,cred.ownerId);assert.equal(refreshed.sessionId,cred.sessionId);
 assert.notEqual(refreshed.accessToken,cred.accessToken);assert.notEqual(refreshed.refreshToken,cred.refreshToken);
 assert.equal(refreshed.refreshExpiresAt,cred.refreshExpiresAt);assert.equal(await store.session(cred.accessToken),null);
 assert.equal((await route('revoke','POST',{refreshToken:bc.refreshToken},json)).status,200);
 assert.equal(await store.session(bc.accessToken),null);assert.equal((await route('refresh','POST',{refreshToken:bc.refreshToken},json)).status,401);
 assert.equal((await route('refresh','POST',{refreshToken:cred.refreshToken},json)).status,401);assert.equal(await store.session(refreshed.accessToken),null);
 pass('refresh rotation invalidates previous access, replay revokes family, logout revokes, no account B crossover');
 const stale=await start();const staleCb=callback(await approve(stale,await issue(stale)),stale);
 now+=nativeTiming.code+1;assert.equal((await route('exchange','POST',staleCb,json)).status,401);
 const expire=await start();const expA=await issue(expire);now+=nativeTiming.approval+1;assertNoCallback(await approve(expire,expA));
 now+=nativeTiming.flow;assertNoCallback(await route(expire.authorizePath));
 pass('code, approval and flow expiry using deterministic clock');
 const invalid=make();
 for(const redirectUri of ['https://attacker.invalid/callback','http://localhost:45231/luma-native/callback','http://127.0.0.2:45231/luma-native/callback','http://127.0.0.1:45231/luma-native/callback?x=1','http://127.0.0.1:65536/luma-native/callback',androidRedirect]){
  assert.equal((await route('start','POST',{...invalid.start,redirectUri},json)).status,400);
 }
 assert.equal((await route('start','POST',{...invalid.start,codeChallengeMethod:'plain'},json)).status,400);
 assert.equal((await route('start','POST',invalid.start,{...json,cookie:'a'})).status,400);
 assert.equal((await route('start','POST',invalid.start,{...json,origin:nativeOrigin})).status,400);
 assert.equal((await route('start','POST',JSON.stringify(invalid.start)+'x'.repeat(5000),json)).status,400);
 assert.equal((await route('start','POST',{...invalid.start,extra:true},json)).status,400);
 assert.equal((await route('start?refreshToken='+token(),'POST',invalid.start,json)).status,400);
 pass('redirect allowlist, S256-only, bounded and strict native input, no query credentials');
 const rk=tokenHash(token());for(let i=0;i<12;i++)assert.equal((await route('start','POST',make().start,json,rk)).status,200);assert.equal((await route('start','POST',make().start,json,rk)).status,429);
 pass('transaction-serialized start rate cap');
 // Rollback branch: force a primary key collision after actual flow consumption.
 const fail=await start();const failCb=callback(await approve(fail,await issue(fail)),fail);
 const doomed=new NativeAuthStore(sql,()=>now,()=>cred.sessionId);
 await assert.rejects(doomed.exchange(failCb));
 const [unc]=await sql.query<any>('SELECT consumed_at FROM public.luma_native_auth_flow WHERE id=$1',[fail.flowId]);assert.equal(unc.consumed_at,null);
 assert.equal((await route('exchange','POST',failCb,json)).status,200);
 pass('forced post-consumption insert failure rolls back; same code valid for subsequent correct exchange');
 assert.equal(JSON.stringify((await pg.query('SELECT id,name,email FROM public.luma_users ORDER BY id')).rows),oldRows);
 for(const t of ['luma_shelf','luma_appearance','luma_vocabulary','luma_sessions','luma_accounts','LumaPart']){
  const [r]=await sql.query<any>('SELECT count(*)::int AS n FROM public."'+t+'"');assert.equal(r.n,0);
 }
 await assert.rejects(pg.exec('BEGIN;'+source('native-auth.sql')+'COMMIT;'));await pg.exec('ROLLBACK');
 assert.equal(JSON.stringify((await pg.query('SELECT id,name,email FROM public.luma_users ORDER BY id')).rows),oldRows);
 assert.equal((await pg.query("SELECT count(*)::int AS n FROM information_schema.tables WHERE table_schema='public' AND table_name IN ('luma_native_auth_session','luma_native_auth_flow')")).rows[0].n,2);
 pass('migration adds two native tables only, repeated migration fails closed; original auth and data unchanged');
 console.log('Total '+checks+' suites passed (synthetic PostgreSQL and actual handler, no external accounts or database).');
}finally{await pg.close();}
