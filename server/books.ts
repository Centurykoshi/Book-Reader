import { db,session } from './auth.js'
import { initTRPC, TRPCError } from '@trpc/server'
import { z } from 'zod'
import { nodeHTTPRequestHandler } from '@trpc/server/adapters/node-http'
import type { IncomingMessage, ServerResponse } from 'node:http'

const t = initTRPC.context<{owner:string}>().create()
const bad = () => new TRPCError({ code:'BAD_REQUEST' })
const book = z.object({digest:z.string().regex(/^[a-f0-9]{64}$/)})
const piece = book.extend({part:z.number().int().min(0).max(9)})
const write = piece.extend({
  name:z.string().min(1).max(512),
  size:z.number().int().positive().max(10_000_000),
  data:z.string().min(4).max(1_333_336)
})
const router = t.router({
  put:t.procedure.input(write).mutation(async ({ctx:{owner},input})=>{
    const {digest, part, name, size} = input
    const data=Buffer.from(input.data,'base64')
    if(data.length!==Math.min(1_000_000,size-part*1_000_000) ||
       !data.length || data.toString('base64')!==input.data) throw bad()
    const id={owner,digest,part}
    await db.lumaPart.upsert({where:{owner_digest_part:id},
      create:{...id,name,size,data},update:{name,size,data}})
    return true
  }),
  list:t.procedure.query(async ({ctx:{owner}})=>{
    const parts=await db.lumaPart.findMany({where:{owner},select:{digest:true,name:true,size:true,part:true}})
    const groups=new Map<string,typeof parts>()
    for(const row of parts){
      const group=groups.get(row.digest)??[]
      group.push(row)
      groups.set(row.digest,group)
    }
    return Array.from(groups.values(),rows=>{
      const {digest,name,size}=rows[0]!
      const count=Math.ceil(size/1_000_000)
      return {digest,name,size,complete:rows.length===count && rows.every(r=>r.size===size && r.part<count)}
    })
  }),
  read:t.procedure.input(piece).query(async ({ctx:{owner},input})=>{
    const row=await db.lumaPart.findUnique({where:{owner_digest_part:{owner,...input}},select:{data:true}})
    if(!row)throw new TRPCError({code:'NOT_FOUND'})
    return Buffer.from(row.data).toString('base64')
  }),
  remove:t.procedure.input(book).mutation(({ctx:{owner},input})=>
    db.lumaPart.deleteMany({where:{owner,digest:input.digest}}))
})
export type BooksRouter=typeof router

export default async function handle(req:IncomingMessage,res:ServerResponse){
  if(req.url?.split('?')[0]==='/api/saved-meanings')return (await import('./saved-meanings.js')).default(req,res)
  res.setHeader('Cache-Control','private, no-store')
  const owner=(await session(req))?.user.id
  if(!owner || req.headers['x-luma-user']!==owner){
    res.writeHead(401).end()
    return
  }
  const path=(req.url??'').split('?')[0]!.split('/').pop()!
  await nodeHTTPRequestHandler({req,res,router,path,maxBodySize:1_400_000,createContext:()=>({owner})})
}

