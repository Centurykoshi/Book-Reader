import type {IncomingMessage,ServerResponse} from 'node:http';
import {db,session} from './auth.js';
import {maxShelfBody,shelfKey,shelfRecord,type ShelfRecord} from '../src/shelf-model.js';

function reply(res:ServerResponse,status:number,data:object){
  res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'private, no-store'});
  res.end(JSON.stringify(data));
}
async function readBody(req:IncomingMessage){
  let value=(req as IncomingMessage&{body?:unknown}).body;
  if(value!==undefined){
    const raw=typeof value==='string'?value:JSON.stringify(value);
    if(Buffer.byteLength(raw)>maxShelfBody)throw Error('Request too large');
    return JSON.parse(raw) as unknown;
  }
  const parts:Buffer[]=[];let size=0;
  for await(const part of req){
    const b=Buffer.isBuffer(part)?part:Buffer.from(part);
    if((size+=b.length)>maxShelfBody)throw Error('Request too large');
    parts.push(b);
  }
  return JSON.parse(Buffer.concat(parts).toString('utf8')) as unknown;
}
export default async function handler(req:IncomingMessage,res:ServerResponse){
  const owner=(await session(req))?.user.id;
  if(!owner||req.headers['x-luma-user']!==owner)return reply(res,401,{code:'SIGN_IN_REQUIRED'});
  if(req.method==='GET'){
    const query=new URL(req.url??'/api/shelf','http://localhost').searchParams;
    const after=query.get('after')??'';
    if(after&&!shelfKey.safeParse(after).success)return reply(res,400,{code:'INVALID_CURSOR'});
    try{
      const rows=await db.$queryRaw<ShelfRecord[]>`SELECT key,name,ext,size,progress FROM luma_shelf
        WHERE owner=${owner} AND key COLLATE "C">${after} ORDER BY key COLLATE "C" LIMIT 201`;
      return reply(res,200,{books:rows.slice(0,200),next:rows.length>200?rows[199]?.key:null});
    }catch{return reply(res,503,{code:'SHELF_UNAVAILABLE'});}
  }
  if(req.method!=='POST'){res.setHeader('Allow','GET, POST');return reply(res,405,{code:'METHOD_NOT_ALLOWED'});}
  const configured=process.env.BETTER_AUTH_URL??(process.env.VERCEL_ENV==='production'?'https://bookwarmlight.vercel.app':undefined);
  const allowed=configured?[new URL(configured).origin]:[];
  if(process.env.VERCEL_ENV==='preview')for(const host of [process.env.VERCEL_BRANCH_URL,process.env.VERCEL_URL])
    if(host)allowed.push('https://'+host);
  if(typeof req.headers.origin!=='string'||!allowed.includes(req.headers.origin))return reply(res,403,{code:'UNTRUSTED_ORIGIN'});
  if(!/^application\/json(?:\s*;|$)/i.test(req.headers['content-type']??''))return reply(res,415,{code:'JSON_REQUIRED'});
  const input=shelfRecord.safeParse(await readBody(req).catch(()=>null));
  if(!input.success)return reply(res,400,{code:'INVALID_SHELF_RECORD'});
  const {key,name,ext,size,progress}=input.data;
  const now=Date.now(), at=progress?Math.min(now,progress.at):0;
  const data=progress?JSON.stringify({...progress,at}):null;
  try{
    const [book]=await db.$queryRaw<ShelfRecord[]>`INSERT INTO luma_shelf(owner,key,name,ext,size,progress,progress_at)
       VALUES(${owner},${key},${name},${ext},${size},${data}::jsonb,${BigInt(at)})
       ON CONFLICT(owner,key) DO UPDATE SET
       progress=CASE WHEN EXCLUDED.progress_at>luma_shelf.progress_at THEN EXCLUDED.progress ELSE luma_shelf.progress END,
       progress_at=GREATEST(EXCLUDED.progress_at,luma_shelf.progress_at)
       RETURNING key,name,ext,size,progress`;
    return reply(res,200,{book});
  }catch{return reply(res,503,{code:'SHELF_UNAVAILABLE'});}
}
