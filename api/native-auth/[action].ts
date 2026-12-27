import type {IncomingMessage,ServerResponse} from 'node:http';
import {nativeBridgeEnabled} from '../../server/native-auth-model.js';

// Gate the actual Vercel invocation before loading any server auth/provider
// implementation. Preview deployments need no web OAuth/database environment.
export default async function handler(req:IncomingMessage,res:ServerResponse){
  if(!nativeBridgeEnabled(req)){
    res.writeHead(404,{'Content-Type':'application/json','Cache-Control':'private, no-store'});
    res.end(JSON.stringify({code:'NATIVE_AUTH_UNAVAILABLE'}));return;
  }
  try{
    const {default:route}=await import('../../server/native-auth-entry.js');
    return await route(req,res);
  }catch{
    res.writeHead(503,{'Content-Type':'application/json','Cache-Control':'private, no-store'});
    res.end(JSON.stringify({code:'NATIVE_AUTH_UNAVAILABLE'}));
  }
}
