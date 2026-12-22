import test from 'node:test'
import assert from 'node:assert/strict'
import {upload,download} from '../src/backup-data.mjs'
for(const size of [1,999999,1000001,9999999,10000000,10000001]){
  test(size+' bytes',async()=>{
    const data=new Uint8Array(size)
    for(let i=0;i<size;i++)data[i]=i%251
    const parts=[]
    const sent=await upload(new Blob([data]),'test.pdf',p=>parts.push(p))
    if(size>10000000){
      assert.equal(sent,false)
      assert.equal(parts.length,0)
      return
    }
    assert.equal(parts.length,Math.ceil(size/1000000))
    const file=await download(parts[0],({part})=>parts[part].data)
    assert.deepEqual(new Uint8Array(await file.arrayBuffer()),data)
    await assert.rejects(download(parts[0],()=> 'YQ=='))
  })
}

