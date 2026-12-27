import type {IncomingMessage,ServerResponse} from 'node:http';
import {nativeSyncKind,nativeSyncRecord,validNativeSyncRecord,validCursor,NativeSyncConflict} from './native-sync-model.js';
import type {NativeSyncStore} from './native-sync-store.js';
import type {NativeSession} from './native-auth-store.js';
import {readNativeBody} from './native-auth-route.js';
import {nativeBridgeEnabled} from './native-auth-model.js';
function reply(res:ServerResponse,status:number,data:object){res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'});res.end(JSON.stringify(data));}
export async function nativeSyncRoute(req:IncomingMessage,res:ServerResponse,store:NativeSyncStore,authenticate:(req:IncomingMessage)=>Promise<NativeSession|null>){
 try{
  if(req.headers.cookie!==undefined)return reply(res,400,{code:'COOKIE_NOT_ALLOWED'});
  const session=await authenticate(req),owner=session?.ownerId;
  if(!owner)return reply(res,401,{code:'SIGN_IN_REQUIRED'});
  if(req.method==='GET'){
   const query=new URL(req.url??'/api/native-sync','http://localhost').searchParams;
   if([...query.keys()].some(k=>k!=='kind'&&k!=='after')||query.getAll('kind').length!==1||query.getAll('after').length>1)return reply(res,400,{code:'INVALID_QUERY'});
   const kind=nativeSyncKind.safeParse(query.get('kind')),cursor=query.get('after')??'';
   if(!kind.success||!validCursor(kind.data,cursor))return reply(res,400,{code:'INVALID_CURSOR'});
   const page=await store.page(owner,kind.data,cursor);
   return reply(res,200,{ownerId:owner,...page});
  }
  if(req.method!=='POST'){res.setHeader('Allow','GET, POST');return reply(res,405,{code:'METHOD_NOT_ALLOWED'});}
  const raw=await readNativeBody(req,26000).catch(()=>null);
  const value=nativeSyncRecord.safeParse(raw);
  if(!value.success||!validNativeSyncRecord(value.data))return reply(res,400,{code:'INVALID_SYNC_RECORD'});
  const size=Buffer.byteLength(JSON.stringify(value.data.record));
  if(size>(value.data.kind==='vocabulary'?24000:value.data.kind==='shelf'?8192:14000))return reply(res,400,{code:'INVALID_SYNC_RECORD'});
  const record=await store.push(owner,value.data);
  return reply(res,200,{ownerId:owner,record});
 }catch(error){
  return error instanceof NativeSyncConflict?reply(res,409,{code:'APPEARANCE_CONFLICT'}):reply(res,503,{code:'NATIVE_SYNC_UNAVAILABLE'});
 }
}

/** Before authentication or any owner/data query, require canonical production. */
export async function nativeSyncEndpoint(req:IncomingMessage,res:ServerResponse,store:NativeSyncStore,authenticate:(req:IncomingMessage)=>Promise<NativeSession|null>,env:Record<string,string|undefined>=process.env){
 if(!nativeBridgeEnabled(req,env))return reply(res,404,{code:'NATIVE_SYNC_UNAVAILABLE'});
 return nativeSyncRoute(req,res,store,authenticate);
}
