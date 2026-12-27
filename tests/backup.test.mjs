import test from 'node:test'
import assert from 'node:assert/strict'
import {digestOf,download} from '../src/backup-data.mjs'
for(const size of [1,999999,1000001,9999999,10000000]){
  test('existing backup '+size+' bytes',async()=>{
    const data=new Uint8Array(size)
    for(let i=0;i<size;i++)data[i]=i%251
    const file=new File([data],'legacy.pdf')
    const digest=await digestOf(file)
    const read=({part})=>Buffer.from(data.slice(part*1000000,(part+1)*1000000)).toString('base64')
    const restored=await download({digest,name:file.name,size},read)
    assert.deepEqual(new Uint8Array(await restored.arrayBuffer()),data)
    await assert.rejects(download({digest,name:file.name,size},()=> 'YQ=='))
  })
}
