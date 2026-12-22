import { PrismaClient } from '@prisma/client'
import { PrismaPg } from '@prisma/adapter-pg'
import { betterAuth } from 'better-auth'
import { prismaAdapter } from 'better-auth/adapters/prisma'
import { fromNodeHeaders,toNodeHandler } from 'better-auth/node'
import type { IncomingMessage,ServerResponse } from 'node:http'

const { DATABASE_URL, BETTER_AUTH_SECRET, GOOGLE_CLIENT_ID, GOOGLE_CLIENT_SECRET }=process.env
const previewOrigins=process.env.VERCEL_ENV==='preview'
  ? [process.env.VERCEL_BRANCH_URL,process.env.VERCEL_URL].filter(Boolean).map(host=>'https://'+host)
  : []
const BETTER_AUTH_URL=previewOrigins[0] || process.env.BETTER_AUTH_URL || (process.env.VERCEL_ENV==='production'?'https://bookwarmlight.vercel.app':undefined)
if(!DATABASE_URL || !BETTER_AUTH_URL || !BETTER_AUTH_SECRET || BETTER_AUTH_SECRET.length<32)
  throw Error('Set DATABASE_URL, BETTER_AUTH_URL and a strong BETTER_AUTH_SECRET on the server')
export const db=new PrismaClient({adapter:new PrismaPg({connectionString:DATABASE_URL,max:3})})
const google=!!(GOOGLE_CLIENT_ID && GOOGLE_CLIENT_SECRET)
const auth=betterAuth({
  baseURL:BETTER_AUTH_URL,secret:BETTER_AUTH_SECRET,
  trustedOrigins:[BETTER_AUTH_URL,...previewOrigins],
  database:prismaAdapter(db,{provider:'postgresql'}),
  emailAndPassword:{enabled:true,minPasswordLength:10},
  socialProviders:google?{google:{clientId:GOOGLE_CLIENT_ID!,clientSecret:GOOGLE_CLIENT_SECRET!}}:{},
  account:{accountLinking:{enabled:false}},
  advanced:{cookiePrefix:'luma'}
})
export const session=(req:IncomingMessage)=>auth.api.getSession({headers:fromNodeHeaders(req.headers)})
export default async function handler(req:IncomingMessage,res:ServerResponse){
  res.setHeader('Cache-Control','private, no-store')
  if(req.url?.split('?')[0]==='/api/auth/shelf'){
    const user=(await session(req))?.user
    res.setHeader('Content-Type','application/json')
    res.end(JSON.stringify({google,user:user?{id:user.id,email:user.email}:null}))
    return
  }
  return toNodeHandler(auth)(req,res)
}

