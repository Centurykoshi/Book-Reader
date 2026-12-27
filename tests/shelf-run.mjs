import net from 'node:net'
import {readFileSync} from 'node:fs'
import {PGlite} from '@electric-sql/pglite'
import {randomBytes} from 'node:crypto'
import {preview} from 'vite'
const pg=await PGlite.create()
for(const file of ['luma','auth','appearance','shelf','vocabulary'])await pg.exec(readFileSync('prisma/'+file+'.sql','utf8'))
// Test-only synthetic legacy backup fixture; no public upload route.
globalThis.seedLegacyBackup=async(owner,digest,name,data)=>{
 for(let start=0;start<data.length;start+=1000000)await pg.query('INSERT INTO "LumaPart"(owner,digest,part,name,size,data) VALUES($1,$2,$3,$4,$5,$6)',[owner,digest,start/1000000,name,data.length,data.subarray(start,start+1000000)]);
};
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
process.env.BETTER_AUTH_URL='http://127.0.0.1:4191'
await preview({preview:{host:'127.0.0.1',port:4191,strictPort:true}})
if(process.env.LUMA_BASELINE_DIST)await preview({build:{outDir:process.env.LUMA_BASELINE_DIST},preview:{host:'127.0.0.1',port:4192,strictPort:true}});
console.log('Luma isolated shelf test ready')

try{await import('./shelf.mjs');process.exit(0)}catch(e){console.error(e);process.exit(1)}
