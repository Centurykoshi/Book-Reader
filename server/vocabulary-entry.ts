import type {IncomingMessage,ServerResponse} from 'node:http';
import {createHash} from 'node:crypto';
import {db,session} from './auth.js';
import {maxVocabularyBody,vocabularyKey,vocabularyRecord,vocabularyIdentity,type VocabularyRecord} from '../src/vocabulary-model.js';
function reply(res:ServerResponse,status:number,data:object){res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'private, no-store'});res.end(JSON.stringify(data));}
type Row={key:string;at:bigint;deleted:boolean;payload:object|null};
const format=(r:Row):VocabularyRecord=>vocabularyRecord.parse({...r.payload,key:r.key,at:Number(r.at),deleted:r.deleted});
async function readBody(req:IncomingMessage){
 const value=(req as IncomingMessage&{body?:unknown}).body;
 if(value!==undefined){const raw=typeof value==='string'?value:JSON.stringify(value);if(Buffer.byteLength(raw)>maxVocabularyBody)throw Error('size');return JSON.parse(raw);}
 const chunks:Buffer[]=[];let size=0;for await(const part of req){const b=Buffer.isBuffer(part)?part:Buffer.from(part);if((size+=b.length)>maxVocabularyBody)throw Error('size');chunks.push(b);}return JSON.parse(Buffer.concat(chunks).toString('utf8'));
}
export default async function handler(req:IncomingMessage,res:ServerResponse){
 const owner=(await session(req))?.user.id;
 if(!owner||req.headers['x-luma-user']!==owner)return reply(res,401,{code:'SIGN_IN_REQUIRED'});
 if(req.method==='GET'){
  const after=new URL(req.url??'/api/vocabulary','http://localhost').searchParams.get('after')??'';
  if(after&&!vocabularyKey.safeParse(after).success)return reply(res,400,{code:'INVALID_CURSOR'});
  try{const rows=await db.$queryRaw<Row[]>`SELECT key,at,deleted,payload FROM public.luma_vocabulary WHERE owner=${owner} AND key COLLATE "C">${after} ORDER BY key COLLATE "C" LIMIT 201`;
   return reply(res,200,{words:rows.slice(0,200).map(format),next:rows.length>200?rows[199].key:null});}catch{return reply(res,503,{code:'VOCABULARY_UNAVAILABLE'});}
 }
 if(req.method!=='POST'){res.setHeader('Allow','GET, POST');return reply(res,405,{code:'METHOD_NOT_ALLOWED'});}
 const configured=process.env.BETTER_AUTH_URL??(process.env.VERCEL_ENV==='production'?'https://bookwarmlight.vercel.app':undefined);
 const allowed=configured?[new URL(configured).origin]:[];
 if(process.env.VERCEL_ENV==='preview')for(const host of [process.env.VERCEL_BRANCH_URL,process.env.VERCEL_URL])if(host)allowed.push('https://'+host);
 if(typeof req.headers.origin!=='string'||!allowed.includes(req.headers.origin))return reply(res,403,{code:'UNTRUSTED_ORIGIN'});
 if(!/^application\/json(?:\s*;|$)/i.test(req.headers['content-type']??''))return reply(res,415,{code:'JSON_REQUIRED'});
 const parsed=vocabularyRecord.safeParse(await readBody(req).catch(()=>null));if(!parsed.success)return reply(res,400,{code:'INVALID_VOCABULARY'});
 const v=parsed.data;
 if(v.deleted===false&&createHash('sha256').update(vocabularyIdentity(v)).digest('hex')!==v.key)return reply(res,400,{code:'INVALID_KEY'});
 const stamp=BigInt(Math.min(Date.now(),v.at)),payload=v.deleted===true?null:JSON.stringify({term:v.term,sense:v.sense,separateHindi:v.separateHindi});
 try{
  const [row]=await db.$queryRaw<Row[]>`INSERT INTO public.luma_vocabulary(owner,key,at,deleted,payload) VALUES(${owner},${v.key},${stamp},${v.deleted},${payload}::jsonb)
  ON CONFLICT(owner,key) DO UPDATE SET
   at=CASE WHEN EXCLUDED.at>luma_vocabulary.at OR (EXCLUDED.at=luma_vocabulary.at AND EXCLUDED.deleted) THEN EXCLUDED.at ELSE luma_vocabulary.at END,
   deleted=CASE WHEN EXCLUDED.at>luma_vocabulary.at OR (EXCLUDED.at=luma_vocabulary.at AND EXCLUDED.deleted) THEN EXCLUDED.deleted ELSE luma_vocabulary.deleted END,
   payload=CASE WHEN EXCLUDED.at>luma_vocabulary.at OR (EXCLUDED.at=luma_vocabulary.at AND EXCLUDED.deleted) THEN EXCLUDED.payload ELSE luma_vocabulary.payload END
  RETURNING key,at,deleted,payload`;
  return reply(res,200,{word:format(row)});
 }catch{return reply(res,503,{code:'VOCABULARY_UNAVAILABLE'});}
}
