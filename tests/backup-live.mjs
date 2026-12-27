import {createTRPCClient,httpLink} from '@trpc/client'
import assert from 'node:assert/strict'
import {digestOf,download} from '../src/backup-data.mjs'
const origin=process.env.BETTER_AUTH_URL
async function reader(name,create=true){
  let cookie='',id=''
  async function auth(path,body){
    const response=await fetch(origin+'/api/auth/'+path,{method:body?'POST':'GET',headers:{cookie,origin,'content-type':'application/json'},body:body?JSON.stringify(body):undefined})
    if(!response.ok)throw Error(path+' '+response.status+' '+(await response.text()).slice(0,130))
    cookie=response.headers.getSetCookie().map(k=>k.split(';')[0]).join('; ')||cookie
    return response.json()
  }
  const details={email:name+'@example.com',password:'isolated-Shelf-123',name}
  await auth(create?'sign-up/email':'sign-in/email',details)
  const user=(await auth('shelf')).user
  assert.equal(user.email,details.email)
  id=user.id
  const api=createTRPCClient({links:[httpLink({url:origin+'/api',headers:()=>({cookie,'x-luma-user':id})})]})
  return {api,auth,details,id,setId:v=>id=v,request:(path,body,override={})=>fetch(origin+path,{method:body?'POST':'GET',headers:{cookie,origin,'content-type':'application/json','x-luma-user':id,...override},body:body?JSON.stringify(body):undefined})}
}
const page=await fetch(origin)
assert.equal(page.status,200)
const html=await page.text()
assert.match(html,/id="vault-title">Welcome back/)
assert.match(html,/manifest-src 'self'/)
assert.match(html,/id="google-login"/)
const keys=['DATABASE_URL','BETTER_AUTH_SECRET']
for(const k of keys){
  const old=process.env[k]
  delete process.env[k]
  const r=await fetch(origin+'/api/auth/shelf')
  assert.equal(r.status,503)
  assert.deepEqual((await r.json()).missing,[k])
  process.env[k]=old
}
console.log('PASS login markup, manifest policy and missing configuration diagnostics')
console.log('PASS production HTML served')
const a=await reader('one'),b=await reader('two')
assert.notEqual(a.id,b.id)
console.log('PASS distinct Better Auth accounts and sessions')
const file=new File(['synthetic existing file content'.repeat(40000)],'luma-test.txt')
const digest=await digestOf(file),meta={digest,name:file.name,size:file.size}
if(typeof globalThis.seedLegacyBackup!=='function')throw Error('Use isolated fixture runner; never seed production');
await globalThis.seedLegacyBackup(a.id,digest,file.name,new Uint8Array(await file.arrayBuffer()));
assert((await a.api.list.query()).some(r=>r.digest===digest && r.complete))
assert.equal((await b.api.list.query()).length,0)
await assert.rejects(b.api.read.query({digest,part:0}))
assert.equal((await b.api.remove.mutate({digest})).count,0)
b.setId(a.id)
await assert.rejects(b.api.list.query())
b.setId(b.id)
await assert.rejects(a.api.put.mutate({...meta,part:0,data:'eA=='}))
await a.auth('sign-out',{})
await assert.rejects(a.api.list.query())
await a.auth('sign-in/email',a.details)
assert.equal(await (await download(meta,p=>a.api.read.query(p))).text(),await file.text())
assert.equal((await a.api.remove.mutate({digest})).count,Math.ceil(file.size/1000000))
console.log('PASS existing backup restore/delete, sign-in, other-owner blocked, new full-file upload forbidden')
