export const limit=10_000_000
export const step=1_000_000
export async function digestOf(blob){
  const hash=await crypto.subtle.digest('SHA-256',await blob.arrayBuffer())
  return Array.from(new Uint8Array(hash),v=>v.toString(16).padStart(2,'0')).join('')
}
export async function upload(blob,name,send){
  if(!blob.size || blob.size>limit)return false
  const digest=await digestOf(blob)
  for(let start=0;start<blob.size;start+=step){
    const bytes=new Uint8Array(await blob.slice(start,start+step).arrayBuffer())
    let binary=''
    for(let i=0;i<bytes.length;i+=8192)binary+=String.fromCharCode(...bytes.subarray(i,i+8192))
    await send({digest,name,size:blob.size,part:start/step,data:btoa(binary)})
  }
  return true
}
export async function download({digest,name,size},read){
  const parts=[]
  for(let part=0;part<Math.ceil(size/step);part++){
    parts.push(Uint8Array.from(atob(await read({digest,part})),c=>c.charCodeAt(0)))
  }
  const file=new File(parts,name)
  if(file.size!==size || await digestOf(file)!==digest)throw Error('Incomplete backup')
  return file
}

