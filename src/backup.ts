import {createTRPCClient,httpLink} from '@trpc/client'
import type {BooksRouter} from '../server/books'
import {allBooks,bookFile,type Book} from './store'
import {upload,download,limit} from './backup-data.mjs'

import {shelf,switched} from './shelf'
function client(id:string){
  return createTRPCClient<BooksRouter>({links:[httpLink({
    url:'/api',headers:()=>({'x-luma-user':id})
  })]})
}
const toggle=document.querySelector<HTMLButtonElement>('#cloud')!
const dialog=document.querySelector<HTMLDialogElement>('#vault')!
const credentials=dialog.querySelector<HTMLFormElement>('#credentials')!
const status=dialog.querySelector('output')!
const list=dialog.querySelector('section')!
const session=shelf.user?client(shelf.user.id):undefined
let busy=false
function say(message:string){
  status.textContent=message
  toggle.textContent=message
}
function button(label:string,run:()=>Promise<void>){
  const b=document.createElement('button')
  b.type='button'
  b.className='plain'
  b.textContent=label
  b.onclick=()=>void task(run)
  return b
}
async function task(run:()=>Promise<void>){
  if(busy)return
  busy=true
  dialog.setAttribute('aria-busy','true')
  try{await run()}
  catch{say('Sync failed · retry')}
  finally{busy=false;dialog.removeAttribute('aria-busy')}
}
async function save(book:Book,file:Blob){
  if(!session || file.size>limit)return
  const api=session
  say('Backing up…')
  if(await upload(file,book.name,(input:Parameters<typeof api.put.mutate>[0])=>api.put.mutate(input)))
    say('Backed up · manage')
}
let queue=Promise.resolve()
export function backupImported(book:Book,file:Blob){
  if(!session)return
  if(file.size>limit){say('Over 10 MB · local only');return}
  const api=session
  queue=queue.then(async()=>{
    if(session===api)await save(book,file)
  }).catch(()=>say('Local only · retry backup'))
}
export function setupBackup(restore:(files:File[])=>Promise<void>){
  async function refresh(){
    list.replaceChildren()
    const api=session
    if(!api)return
    const rows=await api.list.query()
    say('Cloud backup on')
    for(const row of rows){
      const p=document.createElement('p')
      p.textContent=row.name+(row.complete?' ':' · incomplete ')
      if(row.complete)p.append(button('Restore',async()=>{
        const file=await download(row,(input:{digest:string,part:number})=>api.read.query(input))
        dialog.close()
        await restore([file])
      }))
      p.append(button('Delete backup',async()=>{
        if(!confirm('Remove the cloud copy of '+row.name+'? Local copies stay on this device.'))return
        await api.remove.mutate({digest:row.digest})
        await refresh()
      }))
      list.append(p)
    }
    list.prepend(button('Back up existing books up to 10 MB',async()=>{
      for(const b of await allBooks()){
        if(b.size>limit)continue
        const blob=await bookFile(b.id)
        if(blob)await save(b,blob)
      }
      await refresh()
    }))
  }
  toggle.onclick=()=>{dialog.showModal();void task(refresh)}
  const nav=dialog.querySelector('nav')!
  const identity=dialog.querySelector('#identity')!
  credentials.hidden=!!session
  identity.textContent=shelf.user?.email??'Guest library'
  async function post(path:string,data:object){
    const r=await fetch('/api/auth/'+path,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(data)})
    if(!r.ok){status.textContent='Could not complete this request. Check your credentials or connection.';return}
    const response=await r.json()
    if(response.url){location.assign(response.url);return}
    switched()
  }
  if(session){
    toggle.textContent='My cloud library'
    nav.append(button('Sign out',()=>post('sign-out',{})))
  }else{
    credentials.onsubmit=e=>{
      e.preventDefault()
      const form=new FormData(credentials)
      const email=String(form.get('email')).trim()
      void task(()=>post((e.submitter as HTMLButtonElement)?.value==='sign-up'?'sign-up/email':'sign-in/email',
        {email,password:form.get('password'),name:email.split('@')[0]}))
    }
    if(shelf.google)nav.append(button('Continue with Google',()=>post('sign-in/social',{provider:'google',callbackURL:'/'})))
  }
}

