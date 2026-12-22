import {createHash} from 'node:crypto';
import type {IncomingMessage,ServerResponse} from 'node:http';
import {Prisma} from '@prisma/client';
import {identity,meaningLimit,meaningOp,importBatch,recordByteLimit,type SavedMeaning} from '../src/saved-meaning-data.js';
import {db,session} from './auth.js';

const recordsMax=5_000;  // Bound both meaningful records and small delete markers per account.
const bodyMax=importBatch*(recordByteLimit+32)+150;
const rowKey=(value:SavedMeaning)=>createHash('sha256').update(identity(value)).digest('hex');
class Limit extends Error {}
function reply(res:ServerResponse,status:number,body:unknown){
  res.writeHead(status,{'Content-Type':'application/json; charset=utf-8'}).end(JSON.stringify(body));
}
async function readBody(req:IncomingMessage&{body?:unknown}){
  const supplied=Number(req.headers['content-length']);
  if(supplied>bodyMax)throw new Limit();
  if(req.body!==undefined){
    const raw=Buffer.isBuffer(req.body)?req.body.toString('utf8'):typeof req.body==='string'?req.body:JSON.stringify(req.body);
    if(Buffer.byteLength(raw)>bodyMax)throw new Limit();
    return JSON.parse(raw);
  }
  const chunks:Buffer[]=[];let count=0;
  for await(const piece of req.iterator({destroyOnReturn:false})){
    const b=Buffer.isBuffer(piece)?piece:Buffer.from(piece);
    count+=b.length;if(count>bodyMax){req.resume();throw new Limit();}
    chunks.push(b);
  }
  return JSON.parse(Buffer.concat(chunks).toString('utf8'));
}

export default async function handle(req:IncomingMessage,res:ServerResponse){
  res.setHeader('Cache-Control','private, no-store');
  res.setHeader('Vary','Cookie');
  try{
    const owner=(await session(req))?.user.id;
    // A stale tab can't write to a different newly signed-in session. The
    // cookie-derived ID, never this check header, scopes every DB operation.
    if(!owner||req.headers['x-luma-user']!==owner)return reply(res,401,{code:'SIGN_IN'});
    if(req.method==='GET'){
      const rows=await db.lumaSavedMeaning.findMany({where:{owner,deleted:false},
        orderBy:[{position:'desc'},{key:'asc'}],take:meaningLimit,select:{key:true,payload:true}});
      return reply(res,200,{entries:rows});
    }
    if(req.method!=='POST'){
      res.setHeader('Allow','GET, POST');
      return reply(res,405,{code:'METHOD'});
    }
    if(req.headers['sec-fetch-site']&&req.headers['sec-fetch-site']!=='same-origin')return reply(res,403,{code:'ORIGIN'});
    if(!/^application\/json(?:\s*;|$)/i.test(req.headers['content-type']||''))return reply(res,415,{code:'JSON'});
    let raw:unknown;
    try{raw=await readBody(req);}catch(e){return reply(res,e instanceof Limit?413:400,{code:'INVALID_BODY'});}
    const parsed=meaningOp.safeParse(raw);
    if(!parsed.success)return reply(res,400,{code:'INVALID_MEANING'});
    const op=parsed.data;
    const result=await db.$transaction(async tx=>{
      // One owner's writes, imports and deletions are serialized so their
      // limits and tombstone guards also hold across concurrent devices.
      await tx.$queryRaw`SELECT "id" FROM "luma_users" WHERE "id"=${owner} FOR UPDATE`;
      if(op.op==='remove'){
        await tx.lumaSavedMeaning.updateMany({where:{owner,key:op.key,deleted:false},data:{deleted:true,payload:Prisma.DbNull}});
        return {ok:true};
      }
      const values=op.op==='import'?op.data:[op.data];
      const keyed=new Map(values.map(value=>[rowKey(value),value]));
      const matches=await tx.lumaSavedMeaning.findMany({where:{owner,key:{in:[...keyed.keys()]}},select:{key:true,deleted:true}});
      const exists=new Map(matches.map(row=>[row.key,row]));
      let active=await tx.lumaSavedMeaning.count({where:{owner,deleted:false}});
      let total=await tx.lumaSavedMeaning.count({where:{owner}});
      let retained=0;
      for(const [key,value] of keyed){
        const old=exists.get(key);
        if(op.op==='import'&&old)continue; // Keep canonical account data and delete markers.
        if(((!old||old.deleted)&&active>=meaningLimit)||(!old&&total>=recordsMax)){
          retained++;continue;
        }
        const position=op.op==='save'?new Date():new Date(Math.min(Date.now(),value.stored));
        const payload={...value,stored:position.getTime()} as Prisma.InputJsonValue;
        await tx.lumaSavedMeaning.upsert({where:{owner_key:{owner,key}},create:{owner,key,position,payload},
          update:{deleted:false,position,payload}});
        if(!old)total++;
        if(!old||old.deleted)active++;
      }
      return {ok:retained===0,retained};
    });
    return reply(res,result.ok?200:409,result.ok?result:{code:'LIMIT'});
  }catch(error){
    console.error('Saved meanings endpoint failed',error instanceof Error?error.name:'unknown');
    return reply(res,503,{code:'SAVED_MEANINGS_UNAVAILABLE'});
  }
}
