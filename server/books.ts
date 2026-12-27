import { db,session } from './auth.js'
import { initTRPC, TRPCError } from '@trpc/server'
import { z } from 'zod'
import { nodeHTTPRequestHandler } from '@trpc/server/adapters/node-http'
import type { IncomingMessage, ServerResponse } from 'node:http'

const t = initTRPC.context<{owner:string}>().create()
const book = z.object({digest:z.string().regex(/^[a-f0-9]{64}$/)})
const piece = book.extend({part:z.number().int().min(0).max(9)})
const router = t.router({
  // Retain the old endpoint as an explicit rejection for cached clients. No new book bytes are stored.
  put:t.procedure.mutation(()=>{throw new TRPCError({code:'FORBIDDEN',message:'Book file uploads are disabled. Files stay on this device.'})}),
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
  res.setHeader('Cache-Control','private, no-store')
  const owner=(await session(req))?.user.id
  if(!owner || req.headers['x-luma-user']!==owner){
    res.writeHead(401).end()
    return
  }
  const path=(req.url??'').split('?')[0]!.split('/').pop()!
  await nodeHTTPRequestHandler({req,res,router,path,maxBodySize:1_400_000,createContext:()=>({owner})})
}

