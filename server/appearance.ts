import type { IncomingMessage, ServerResponse } from 'node:http';
import { appearanceProfile, maxAppearanceBytes, type AppearanceProfile } from '../src/appearance-model.js';

type Store={read(owner:string):Promise<unknown>,write(owner:string,profile:AppearanceProfile):Promise<void>};
function send(res:ServerResponse,status:number,data:object){
  res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'private, no-store'});
  res.end(JSON.stringify(data));
}
async function body(req:IncomingMessage){
  const parsed=(req as IncomingMessage&{body?:unknown}).body;
  if(parsed!==undefined){
    const text=typeof parsed==='string'?parsed:JSON.stringify(parsed);
    if(!text||Buffer.byteLength(text)>maxAppearanceBytes)throw Error('Invalid body');
    return JSON.parse(text) as unknown;
  }
  const chunks:Buffer[]=[];
  let size=0;
  for await(const part of req){
    const chunk=Buffer.isBuffer(part)?part:Buffer.from(part);
    size+=chunk.length;
    if(size>maxAppearanceBytes)throw Error('Body too large');
    chunks.push(chunk);
  }
  return JSON.parse(Buffer.concat(chunks).toString('utf8')) as unknown;
}
export async function appearanceRoute(req:IncomingMessage,res:ServerResponse,owner:string|undefined,store:Store,origins:readonly string[]){
  if(!owner)return send(res,401,{code:'SIGN_IN_REQUIRED'});
  if(req.method!=='GET'&&req.method!=='POST'){
    res.setHeader('Allow','GET, POST');return send(res,405,{code:'METHOD_NOT_ALLOWED'});
  }
  if(req.method==='POST'){
    if(typeof req.headers.origin!=='string'||!origins.includes(req.headers.origin))return send(res,403,{code:'UNTRUSTED_ORIGIN'});
    if(typeof req.headers['content-type']!=='string'||!/^application\/json(?:\s*;|$)/i.test(req.headers['content-type']))
      return send(res,415,{code:'JSON_REQUIRED'});
    const candidate=appearanceProfile.safeParse(await body(req).catch(()=>null));
    if(!candidate.success)return send(res,400,{code:'INVALID_APPEARANCE'});
    try{await store.write(owner,candidate.data);return send(res,200,{saved:true});}
    catch{return send(res,503,{code:'APPEARANCE_UNAVAILABLE'});}
  }
  try{
    const data=await store.read(owner);
    return send(res,200,{profile:data==null?null:appearanceProfile.parse(data)});
  }catch{return send(res,503,{code:'APPEARANCE_UNAVAILABLE'});}
}
