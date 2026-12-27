import type {IncomingMessage,ServerResponse} from 'node:http';
import {nativeBridgeEnabled} from '../server/native-auth-model.js';

// Deny preview/foreign hosts before loading any production authentication
// configuration, Prisma client, or database adapter.
export default async function handler(req:IncomingMessage,res:ServerResponse){
 if(!nativeBridgeEnabled(req)){
  res.writeHead(404,{'Content-Type':'application/json','Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'});
  res.end(JSON.stringify({code:'NATIVE_SYNC_UNAVAILABLE'}));
  return;
 }
 let entry:typeof import('../server/native-sync-entry.js');
 try{entry=await import('../server/native-sync-entry.js');}
 catch{
  res.writeHead(503,{'Content-Type':'application/json','Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'});
  res.end(JSON.stringify({code:'NATIVE_SYNC_UNAVAILABLE'}));
  return;
 }
 return entry.default(req,res);
}
