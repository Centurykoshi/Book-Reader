import assert from 'node:assert/strict';
import type {IncomingMessage,ServerResponse} from 'node:http';
import {Readable} from 'node:stream';
import {chromium} from 'playwright-core';
import {nativeAuthRoute} from '../server/native-auth-route.js';
import {nativeOrigin,token} from '../server/native-auth-model.js';
import type {NativeAuthStore} from '../server/native-auth-store.js';

// Synthetic intercept only. A fresh offline browser context never contacts the
// live site, Google, the real account store, or the loopback callback.
const legacyDiagnostic=process.argv.includes('--diagnose-legacy');
const flowId=token(),approval=token(),state=token(),code=token();
const session={id:'synthetic-owner',email:'synthetic@example.invalid',sessionId:'synthetic-session'};
const callbackBase='http://127.0.0.1:45231/luma-native/callback';
const callback=callbackBase+'?'+new URLSearchParams({flowId,state,code});
let approvals=0,postOrigin:string|undefined,postReferer:string|undefined,callbackReferer:string|undefined;
let policy:string|undefined,postStatus:number|undefined,callbackPolicy:string|undefined,callbackSeen=false;
let error:unknown;
const store={
  async flow(id:string){assert.equal(id,flowId);return {id};},
  async approval(id:string,owner:string,sessionId:string){assert.deepEqual([id,owner,sessionId],[flowId,session.id,session.sessionId]);return approval;},
  async approve(id:string,owner:string,sessionId:string,nonce:string){
    assert.deepEqual([id,owner,sessionId,nonce],[flowId,session.id,session.sessionId,approval]);
    approvals++;return {flowId,state,code,redirectUri:callbackBase};
  },
} as unknown as NativeAuthStore;
const browser=await chromium.launch({executablePath:process.env.LUMA_CHROMIUM||'/usr/bin/google-chrome',headless:true,args:['--no-sandbox','--disable-dev-shm-usage','--disable-gpu']});
const ctx=await browser.newContext({offline:true,serviceWorkers:'block'});
try{
 await ctx.route('**/*',async r=>{
  try{
   const q=r.request(),u=new URL(q.url()),headers=await q.allHeaders();
   if(q.url()===callback){
    assert.equal(q.method(),'GET');
    callbackSeen=true;callbackReferer=headers.referer;
    return r.fulfill({status:200,contentType:'text/html',body:'<!doctype html><p>Synthetic callback received.</p>'});
   }
   if(u.origin!==nativeOrigin||u.pathname!=='/api/native-auth/authorize'){
    return r.abort('blockedbyclient');
   }
   const method=q.method();
   assert(['GET','POST'].includes(method));
   const req=Readable.from([]) as unknown as IncomingMessage&{body?:unknown};
   req.url=u.pathname+u.search;req.method=method;req.headers=headers;
   if(method==='POST'){
    postOrigin=headers.origin;postReferer=headers.referer;req.body=q.postData();
   }else assert.equal(u.searchParams.get('flowId'),flowId);
   let status=0,head:Record<string,string>={},body='';
   const res={writeHead(s:number,h:Record<string,string>){status=s;head=h;return this;},end(text=''){body=text;return this;}} as unknown as ServerResponse;
   await nativeAuthRoute(req,res,store,async()=>session,()=> 'synthetic-rate-key');
   if(method==='GET')policy=head['Referrer-Policy'];
   else{postStatus=status;callbackPolicy=head['Referrer-Policy'];}
   await r.fulfill({status,headers:head,body});
  }catch(e){error=e;await r.abort().catch(()=>{});}
 });
 const page=await ctx.newPage(),approvalUrl=nativeOrigin+'/api/native-auth/authorize?flowId='+flowId;
 await page.goto(approvalUrl);
 await page.getByRole('button',{name:'Approve this device'}).click();
 if(legacyDiagnostic){
  await page.waitForURL(nativeOrigin+'/api/native-auth/authorize');
  await page.getByText('UNTRUSTED_ORIGIN',{exact:false}).waitFor();
  assert.equal(postOrigin,'null');assert.equal(postStatus,403);assert.equal(approvals,0);
  assert.equal(postReferer,undefined);assert.equal(callbackSeen,false);
  assert.equal(policy,'no-referrer');
 }else{
  await page.waitForURL(callback);
  await page.getByText('Synthetic callback received.').waitFor();
  assert.equal(policy,'strict-origin');assert.equal(postOrigin,nativeOrigin);
  assert.equal(postReferer,nativeOrigin+'/');assert.equal(postStatus,200);assert.equal(approvals,1);
  assert.equal(callbackPolicy,'no-referrer');assert.equal(callbackSeen,true);assert.equal(callbackReferer,undefined);
 }
 if(error)throw error;
 console.log(JSON.stringify({mode:legacyDiagnostic?'legacy':'fixed',policy,canonicalOrigin:postOrigin===nativeOrigin,originNull:postOrigin==='null',originOnlyReferer:postReferer===nativeOrigin+'/',postStatus,approvals,callbackSeen,callbackReferrerAbsent:callbackReferer===undefined}));
 console.log('PASS anonymous actual browser native approval route; offline synthetic session and callback only.');
}finally{await ctx.close();await browser.close();}
