import type {IncomingMessage,ServerResponse} from 'node:http';
import {nativeOrigin,nativeStart,nativeExchange,nativeRefresh,nativeApprove,opaque,bearer,token} from './native-auth-model.js';
import type {NativeAuthStore,NativeSession} from './native-auth-store.js';
type BrowserAccount={id:string;email:string;sessionId:string};
const json=(res:ServerResponse,status:number,data:object)=>{res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'});res.end(JSON.stringify(data));};
const safe=(s:string)=>s.replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]!));
export async function readNativeBody(req:IncomingMessage,max:number,form=false){
  const content=req.headers['content-type'];
  if(typeof content!=='string'||!(form?/^application\/x-www-form-urlencoded(?:;|$)/i:/^application\/json(?:;|$)/i).test(content))throw Error('Content type');
  const supplied=(req as IncomingMessage&{body?:unknown}).body;
  let raw='';
  if(supplied!==undefined){
    if(form&&typeof supplied==='object'&&supplied!==null&&!Array.isArray(supplied)){
      if(Object.values(supplied).some(v=>typeof v!=='string'))throw Error('Form shape');
      raw=new URLSearchParams(supplied as Record<string,string>).toString();
    }else raw=typeof supplied==='string'?supplied:JSON.stringify(supplied);
  }else{
    const chunks:Buffer[]=[];let size=0;
    for await(const part of req){const b=Buffer.isBuffer(part)?part:Buffer.from(part);size+=b.length;if(size>max)throw Error('Body size');chunks.push(b);}
    raw=Buffer.concat(chunks).toString('utf8');
  }
  if(Buffer.byteLength(raw)>max)throw Error('Body size');
  if(!form)return JSON.parse(raw);
  const values=new URLSearchParams(raw);
  if(new Set(values.keys()).size!==[...values.keys()].length)throw Error('Repeated form field');
  return Object.fromEntries(values);
}
export async function authenticatedNative(req:IncomingMessage,store:NativeAuthStore):Promise<NativeSession|null>{
  if(req.headers.cookie!==undefined||req.headers.origin!==undefined)return null; // Native bearer only; no browser-cookie/origin fallback.
  const access=bearer(req.headers.authorization);
  return access?await store.session(access):null;
}
// Navigation form POSTs need their same-origin Origin header; no-referrer
// serializes it to null. Only the authenticated approval page opts into an
// origin-only referrer. Guest and final callback pages stay no-referrer.
function browserPage(res:ServerResponse,body:string,script='',referrerPolicy:'no-referrer'|'strict-origin'='no-referrer'){
  const nonce=token();
  res.writeHead(200,{'Content-Type':'text/html; charset=utf-8','Cache-Control':'private, no-store','Referrer-Policy':referrerPolicy,
    'X-Content-Type-Options':'nosniff','X-Frame-Options':'DENY',
    'Content-Security-Policy':"default-src 'none'; style-src 'nonce-"+nonce+"'; script-src 'nonce-"+nonce+"'; connect-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"});
  res.end('<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><meta charset="utf-8"><title>Luma Book Reader sign-in</title><style nonce="'+nonce+'">body{margin:0;background:#edf0eb;color:#202927;font:16px system-ui;display:grid;place-items:center;min-height:100vh}main{max-width:390px;margin:20px;padding:24px;border-radius:16px;background:#fffef9}button{padding:12px;background:#86d6bd;border:0;border-radius:8px;font:inherit;cursor:pointer}p{line-height:1.5}h1{font:27px Georgia,serif}</style></head><body><main><h1>Luma Book Reader</h1>'+body+'</main>'+(script?'<script nonce="'+nonce+'">'+script+'</script>':'')+'</body></html>');
}
export async function nativeAuthRoute(req:IncomingMessage,res:ServerResponse,store:NativeAuthStore,browserSession:(req:IncomingMessage)=>Promise<BrowserAccount|null>,clientRateKey:(req:IncomingMessage)=>string){
  try{
    const u=new URL(req.url??'',nativeOrigin),m=/^\/api\/native-auth\/(start|authorize|exchange|refresh|session|revoke)$/.exec(u.pathname);
    if(u.origin!==nativeOrigin||!m||u.hash)return json(res,404,{code:'UNKNOWN_NATIVE_ROUTE'});
    const route=m[1];
    // Vercel's dynamic [action] function may append its route parameter to
    // req.url. It is only routing metadata: the allowlisted path remains
    // authoritative. Consume exactly one identical value, never duplicates,
    // mismatches, credentials, or other unexpected query keys.
    const actions=u.searchParams.getAll('action');
    if(actions.length>1||(actions.length===1&&actions[0]!==route))return json(res,400,{code:'UNEXPECTED_QUERY'});
    u.searchParams.delete('action');
    if(route==='authorize'&&req.method==='GET'){
      if(u.searchParams.getAll('flowId').length>1||[...u.searchParams.keys()].some(k=>k!=='flowId'))
        return json(res,400,{code:'UNEXPECTED_QUERY'});
    }else if(u.search)return json(res,400,{code:'UNEXPECTED_QUERY'});
    if(route==='authorize'){
      if(req.headers.authorization!==undefined)return json(res,400,{code:'MIXED_AUTH'});
      if(req.method==='GET'){
        const flowId=u.searchParams.get('flowId'),p=opaque.safeParse(flowId);
        if(!p.success||u.searchParams.getAll('flowId').length!==1||[...u.searchParams.keys()].some(k=>k!=='flowId')||!await store.flow(p.data)){
          return browserPage(res,'<p>This sign-in request expired. Return to the Luma app and try again.</p>');
        }
        const user=await browserSession(req);
        if(!user){
          const callback=nativeOrigin+'/api/native-auth/authorize?flowId='+encodeURIComponent(p.data);
          return browserPage(res,'<p>Sign in with your existing Luma Google account, then confirm the device connection.</p><button id="login">Continue with Google</button><p id="status" role="status"></p>',
            "document.getElementById('login').onclick=async()=>{const b=document.getElementById('login'),s=document.getElementById('status');b.disabled=true;try{const r=await fetch('/api/auth/sign-in/social',{method:'POST',credentials:'same-origin',headers:{'Content-Type':'application/json'},body:JSON.stringify({provider:'google',callbackURL:"+JSON.stringify(callback)+"})});if(!r.ok)throw Error();const data=await r.json(),u=new URL(data.url);if(u.origin!=='https://accounts.google.com'||u.username||u.password)throw Error();location.assign(u.href)}catch{b.disabled=false;s.textContent='Google sign-in is unavailable. Return to Luma and try again.'}};");
        }
        const approval=await store.approval(p.data,user.id,user.sessionId);
        if(!approval)return browserPage(res,'<p>This sign-in request expired. Return to Luma and try again.</p>');
        return browserPage(res,'<p>Connect the Luma native app to <strong>'+safe(user.email)+'</strong>?</p><p>Only approve if you just started sign-in in the Luma app. Saved meanings, reading metadata and appearance preferences sync. Books and annotations stay on your device.</p><form action="/api/native-auth/authorize" method="POST"><input type="hidden" name="flowId" value="'+p.data+'"><input type="hidden" name="approval" value="'+approval+'"><button>Approve this device</button></form><p><button id="change" type="button">Use a different account</button></p><p id="status" role="status"></p><p>You can close this page to cancel.</p>',"document.getElementById('change').onclick=async()=>{const s=document.getElementById('status');if(!confirm('Sign out of your current web reader account to choose another?'))return;try{const r=await fetch('/api/auth/sign-out',{method:'POST',credentials:'same-origin',headers:{'Content-Type':'application/json'},body:'{}'});if(!r.ok)throw Error();location.reload()}catch{s.textContent='Unable to switch accounts. Open Luma in your browser to switch.'}};",'strict-origin');
      }
      if(req.method==='POST'){
        if(req.headers.origin!==nativeOrigin)return json(res,403,{code:'UNTRUSTED_ORIGIN'});
        const user=await browserSession(req);
        if(!user)return json(res,401,{code:'SIGN_IN_REQUIRED'});
        const input=nativeApprove.safeParse(await readNativeBody(req,2048,true).catch(()=>null));
        if(!input.success)return json(res,400,{code:'INVALID_APPROVAL'});
        const result=await store.approve(input.data.flowId,user.id,user.sessionId,input.data.approval);
        if(!result)return browserPage(res,'<p>This sign-in request expired. Return to Luma and try again.</p>');
        const destination=result.redirectUri+'?'+new URLSearchParams({flowId:result.flowId,state:result.state,code:result.code});
        return browserPage(res,'<p>Device approved. Returning to Luma Book Reader.</p><p><a href="'+safe(destination)+'">Open Luma Book Reader</a></p><p>If it does not open, return to the app and try signing in again.</p>','location.replace('+JSON.stringify(destination)+');');
      }
      return json(res,405,{code:'METHOD_NOT_ALLOWED'});
    }
    if(req.headers.cookie!==undefined||req.headers.origin!==undefined)return json(res,400,{code:'NATIVE_HEADERS_REQUIRED'});
    if(route==='session'){
      if(req.method!=='GET')return json(res,405,{code:'METHOD_NOT_ALLOWED'});
      const owner=await authenticatedNative(req,store);
      return owner?json(res,200,owner):json(res,401,{code:'SIGN_IN_REQUIRED'});
    }
    if(req.method!=='POST')return json(res,405,{code:'METHOD_NOT_ALLOWED'});
    if(req.headers.authorization!==undefined)return json(res,400,{code:'UNEXPECTED_BEARER'});
    const raw=await readNativeBody(req,4096).catch(()=>null);
    if(route==='start'){
      const input=nativeStart.safeParse(raw);
      if(!input.success)return json(res,400,{code:'INVALID_NATIVE_FLOW'});
      const flow=await store.start(input.data,clientRateKey(req));
      return flow?json(res,200,{...flow,authorizeUrl:nativeOrigin+'/api/native-auth/authorize?flowId='+flow.flowId}):json(res,429,{code:'TRY_LATER'});
    }
    if(route==='exchange'){
      const input=nativeExchange.safeParse(raw);
      if(!input.success)return json(res,400,{code:'INVALID_EXCHANGE'});
      const session=await store.exchange(input.data);
      return session?json(res,200,session):json(res,401,{code:'INVALID_OR_EXPIRED_CODE'});
    }
    if(route==='refresh'||route==='revoke'){
      const input=nativeRefresh.safeParse(raw);
      if(!input.success)return json(res,400,{code:'INVALID_REFRESH'});
      if(route==='revoke'){await store.revoke(input.data.refreshToken);return json(res,200,{revoked:true});}
      const session=await store.refresh(input.data.refreshToken);
      return session?json(res,200,session):json(res,401,{code:'SIGN_IN_REQUIRED'});
    }
    return json(res,404,{code:'UNKNOWN_NATIVE_ROUTE'});
  }catch{
    return json(res,503,{code:'NATIVE_AUTH_UNAVAILABLE'});
  }
}
