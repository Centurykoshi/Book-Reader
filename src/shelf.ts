type Shelf={google:boolean,user:{id:string,email:string}|null}
export const shelf:Shelf=await fetch('/api/auth/shelf',{cache:'no-store',signal:AbortSignal.timeout(5000)})
  .then(r=>r.json()).catch(()=>({google:false,user:null}))
export const scoped=(name:string)=>shelf.user?name+':'+shelf.user.id:name
const changes=typeof BroadcastChannel==='function'?new BroadcastChannel('luma-login'):null
if(changes)changes.onmessage=()=>location.reload()
export function switched(){changes?.postMessage('changed');location.reload()}
window.addEventListener('pageshow',e=>{if(e.persisted)location.reload()})

