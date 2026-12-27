export const step=1_000_000
export async function digestOf(blob){
  const hash=await crypto.subtle.digest('SHA-256',await blob.arrayBuffer())
  return Array.from(new Uint8Array(hash),v=>v.toString(16).padStart(2,'0')).join('')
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

