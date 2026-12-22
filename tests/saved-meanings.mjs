import net from 'node:net'
import {readFileSync} from 'node:fs'
import {PGlite} from '@electric-sql/pglite'
import {randomBytes} from 'node:crypto'
import {preview} from 'vite'
const pg=await PGlite.create()
for(const file of ['luma','auth','saved-meanings'])await pg.exec(readFileSync('prisma/'+file+'.sql','utf8'))
const bridge=net.createServer(socket=>{
  let startup=true,buffer=Buffer.alloc(0),work=Promise.resolve()
  socket.on('error',()=>{})
  socket.on('data',chunk=>{
    buffer=Buffer.concat([buffer,chunk])
    while(buffer.length>=5){
      const length=startup?buffer.readUInt32BE(0):1+buffer.readUInt32BE(1)
      if(buffer.length<length)return
      const frame=buffer.subarray(0,length)
      buffer=buffer.subarray(length)
      if(startup){
        startup=false
        socket.write(Buffer.from('5200000008000000005a0000000549','hex'))
      }else if(frame[0]!==88){
        work=work.then(async()=>{const output=await pg.execProtocolRaw(frame);if(output.length)socket.write(output)}).catch(e=>{console.error(e.message);socket.destroy()})
      }
    }
  })
})
await new Promise(ok=>bridge.listen(0,'127.0.0.1',ok))
process.env.DATABASE_URL='postgresql://postgres@127.0.0.1:'+bridge.address().port+'/postgres'
process.env.BETTER_AUTH_SECRET=randomBytes(40).toString('hex')
process.env.BETTER_AUTH_URL='http://127.0.0.1:4197'
await preview({preview:{host:'127.0.0.1',port:4197,strictPort:true}})

import assert from 'node:assert/strict'
const origin=process.env.BETTER_AUTH_URL
const endpoint=origin+'/api/saved-meanings'
const post=(data)=>({method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(data)})
const testName='the blue observatory'
const meaning={id:'synthetic-book',book:'Synthetic EPUB',word:'observatory',term:'observatory',
  passage:testName,place:{cfi:'epubcfi(/6/2!/4/2/1:0)'},sense:{pos:'noun',
  definition:'A place for making observations.',synonyms:[],hi:[],source:'WordNet 3.0'},stored:Date.now(),separateHindi:[]}
async function reader(name,signIn=false){
  const details={email:name+'@example.com',password:'Isolated-Meaning-123',name}
  const auth=await fetch(origin+'/api/auth/'+(signIn?'sign-in':'sign-up')+'/email',{
    ...post(details),headers:{origin,'content-type':'application/json'}
  })
  assert.equal(auth.status,200,await auth.clone().text())
  const cookie=auth.headers.getSetCookie().map(x=>x.split(';')[0]).join('; ')
  const shelf=await fetch(origin+'/api/auth/shelf',{headers:{cookie}})
  assert.equal(shelf.status,200)
  const id=(await shelf.json()).user.id
  const call=(data,overrides={})=>{
    const init=data?post(data):{}
    return fetch(endpoint,{...init,headers:{...init.headers,cookie,'x-luma-user':id,...overrides}})
  }
  const list=async()=>{
    const r=await call();assert.equal(r.status,200,await r.clone().text())
    assert.match(r.headers.get('cache-control'),/private, no-store/)
    return (await r.json()).entries
  }
  return {id,call,list,cookie}
}
try{
  assert.equal((await fetch(endpoint)).status,401)
  const a=await reader('meaning-a'),b=await reader('meaning-b'),a2=await reader('meaning-a',true)
  assert.equal(a.id,a2.id)
  assert.notEqual(a.id,b.id)
  assert.deepEqual(await a.list(),[])
  assert.equal((await a.call({op:'save',data:{...meaning,owner:b.id}})).status,400)
  assert.equal((await a.call({op:'save',data:meaning},{'sec-fetch-site':'cross-site'})).status,403)
  assert.equal((await a.call({op:'save',data:{...meaning,word:'x'.repeat(300)}})).status,400)
  assert.equal((await a.call({op:'save',data:{...meaning,word:'x'.repeat(100000)}})).status,413)
  for(let i=0;i<2;i++)assert.equal((await a.call({op:'import',data:[meaning]})).status,200)
  const [item]=await a2.list()
  assert.equal(item.payload.passage,testName)
  assert.equal((await a2.list()).length,1)
  assert.deepEqual(await b.list(),[])
  assert.equal((await b.call(undefined,{'x-luma-user':a.id})).status,401)
  assert.equal((await b.call({op:'remove',key:item.key})).status,200)
  assert.equal((await a.list()).length,1)
  assert.equal((await a2.call({op:'remove',key:item.key})).status,200)
  assert.deepEqual(await a.list(),[])
  assert.equal((await a.call({op:'import',data:[meaning]})).status,200)
  assert.deepEqual(await a2.list(),[])
  assert.equal((await a.call({op:'save',data:meaning})).status,200)
  assert.equal((await a2.list()).length,1)
  if(process.env.LUMA_BROWSER){
    const {chromium}=await import('playwright-core')
    const browser=await chromium.launch({executablePath:process.env.LUMA_BROWSER,headless:true,args:['--no-sandbox','--disable-dev-shm-usage','--no-zygote','--single-process']})
    try{
      const p=await browser.newPage()
      await p.route('https://freedictionaryapi.com/**',route=>route.abort())
      await p.goto(origin);await p.locator('#library-dictionary').click()
      await p.getByText('No saved meanings yet.',{exact:false}).waitFor()
      await p.getByRole('button',{name:'Close',exact:true}).click()
      await p.locator('#files').setInputFiles({name:'offline-dictionary-proof.txt',mimeType:'text/plain',buffer:Buffer.from('cat waits beside the telescope.')})
      const line=p.locator('.paper div').first()
      await line.waitFor()
      await line.dblclick({position:{x:8,y:12}})
      await p.getByRole('button',{name:'Save meaning',exact:true}).first().click()
      await p.getByRole('button',{name:'Meaning saved',exact:true}).waitFor()
      await p.reload();await p.locator('#library-dictionary').click()
      await p.getByText('cat',{exact:true}).first().waitFor()
      assert.equal((await a2.list()).some(x=>x.payload.word==='cat'),false)
      console.log('PASS guest explicit save survives reload without cloud upload')
      const authenticated=await browser.newPage()
      await authenticated.context().addCookies(a2.cookie.split('; ').map(pair=>{
        const [name,...value]=pair.split('=');return {name,value:value.join('='),url:origin};
      }))
      await authenticated.goto(origin);await authenticated.locator('#library-dictionary').click()
      await authenticated.getByText('observatory',{exact:true}).waitFor()
      await authenticated.reload();await authenticated.locator('#library-dictionary').click()
      await authenticated.getByText('observatory',{exact:true}).waitFor()
      console.log('PASS account list appears in a separate browser context and on reload')
    }finally{await browser.close()}
  }
  console.log('PASS authenticated Prisma saves, independent sign-in, isolation, spoof rejection, size limits, idempotent migration, delete tombstone, deliberate re-save')
  process.exit(0)
}catch(e){console.error(e);process.exit(1)}
