import type {IncomingMessage,ServerResponse} from 'node:http';
import {nativeDb,nativeStore} from './native-auth-entry.js';
import {authenticatedNative} from './native-auth-route.js';
import {NativeSyncStore} from './native-sync-store.js';
import {nativeSyncEndpoint} from './native-sync-route.js';
const store=new NativeSyncStore(nativeDb);
export default function handler(req:IncomingMessage,res:ServerResponse){
 return nativeSyncEndpoint(req,res,store,req=>authenticatedNative(req,nativeStore));
}
