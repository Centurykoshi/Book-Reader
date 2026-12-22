import type { IncomingMessage, ServerResponse } from 'node:http'

export default async function entry(req:IncomingMessage,res:ServerResponse){
  res.setHeader('Cache-Control','private, no-store')
  const missing:string[]=[]
  if(!process.env.DATABASE_URL)missing.push('DATABASE_URL')
  if((process.env.BETTER_AUTH_SECRET?.length??0)<32)missing.push('BETTER_AUTH_SECRET')
  function fail(code:string){
    res.writeHead(503,{'Content-Type':'application/json'})
    res.end(JSON.stringify({code,missing}))
  }
  if(missing.length)return fail('AUTH_CONFIGURATION')
  try{
    const {default:handle}=await import('./auth.js')
    return await handle(req,res)
  }catch(error){
    console.error('Auth endpoint failed',error instanceof Error?error.name:'unknown')
    if(!res.headersSent)fail('AUTH_SERVER')
    else res.end()
  }
}
