import {db,session} from './auth.js';
import {createHmac} from 'node:crypto';
import {isIP} from 'node:net';
import {nativeBridgeEnabled} from './native-auth-model.js';
export {nativeBridgeEnabled} from './native-auth-model.js';
import type {IncomingMessage,ServerResponse} from 'node:http';
import {NativeAuthStore,type NativeSql} from './native-auth-store.js';
import {nativeAuthRoute} from './native-auth-route.js';

// Raw SQL is static and reviewed; every input is a bound positional value.
export const nativeDb:NativeSql={
  query:<T extends object>(sql:string,values:readonly unknown[]=[])=>db.$queryRawUnsafe<T[]>(sql,...values),
  transaction:<T>(work:(tx:NativeSql)=>Promise<T>)=>db.$transaction(tx=>work({
    query:<R extends object>(sql:string,values:readonly unknown[]=[])=>tx.$queryRawUnsafe<R[]>(sql,...values),
    transaction:async()=>{throw Error('Nested native transaction not supported');}
  }))
};
export const nativeStore=new NativeAuthStore(nativeDb);
// Native authorization is explicitly isolated to the canonical existing production origin.
// Preview/development never issue native tokens or execute native auth SQL.

function rateKey(req:IncomingMessage){
  // Vercel overwrites x-forwarded-for. Never persist raw client IP; use keyed digest.
  const header=req.headers['x-forwarded-for'];
  const first=typeof header==='string'?header.split(',')[0].trim():'';
  const address=isIP(first)?first:'unknown';
  const secret=process.env.BETTER_AUTH_SECRET;
  if(!secret||secret.length<32)throw Error('Native authorization unavailable');
  return createHmac('sha256',secret).update('luma-native-rate-v1:'+address).digest('hex');
}
export default async function handler(req:IncomingMessage,res:ServerResponse){
  if(!nativeBridgeEnabled(req)){
    res.writeHead(404,{'Content-Type':'application/json','Cache-Control':'private, no-store'});
    res.end(JSON.stringify({code:'NATIVE_AUTH_UNAVAILABLE'}));return;
  }
  return nativeAuthRoute(req,res,nativeStore,async req=>{
    const s=await session(req);
    return s?.user&&s.session?.id?{id:s.user.id,email:s.user.email,sessionId:s.session.id}:null;
  },rateKey);
}
