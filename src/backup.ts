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
  const title=dialog.querySelector('h2')!
  const panel=dialog.querySelector<HTMLElement>('#auth-panel')!
  const google=dialog.querySelector<HTMLButtonElement>('#google-login')!
  const submit=dialog.querySelector<HTMLButtonElement>('#login-submit')!
  const password=dialog.querySelector<HTMLInputElement>('#login-password')!
  const reveal=dialog.querySelector<HTMLButtonElement>('#reveal')!
  const mode=dialog.querySelector<HTMLButtonElement>('#switch-mode')!
  let signup=false
  panel.hidden=!!session
  async function post(path:string,data:object){
    status.textContent=''
    const r=await fetch('/api/auth/'+path,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(data)})
    const body=await r.json().catch(()=>null)
    if(!r.ok||!body){
      status.textContent=r.status===404?'The sign-in service could not be found. Please try again later.':
        r.status===429?'Too many attempts. Please wait a few minutes.':
        r.status>=500||!body?'Sign-in is temporarily unavailable. You can still read as a guest.':
        body.code==='INVALID_EMAIL_OR_PASSWORD'?'The email or password is incorrect.':
        r.status===403?'This sign-in request was blocked. Reopen the reader and try again.':
        signup?'Account creation failed. Check your email address or try signing in.':'Unable to sign in. Please try again.'
      return
    }
    if(body.url){location.assign(body.url);return}
    switched()
  }
  if(session){
    title.textContent='My library'
    identity.textContent=shelf.user?.email??''
    toggle.textContent='My cloud library'
    nav.append(button('Sign out',()=>post('sign-out',{})))
  }else{
    google.disabled=!shelf.google
    if(google.disabled)google.querySelector('span')!.textContent='Google sign-in unavailable'
    google.onclick=()=>void task(()=>post('sign-in/social',{provider:'google',callbackURL:'/'}))
    reveal.onclick=()=>{
      password.type=password.type==='password'?'text':'password'
      reveal.textContent=password.type==='password'?'Show':'Hide'
    }
    dialog.addEventListener('close',()=>{
      password.value=''
      password.type='password'
      reveal.textContent='Show'
      status.textContent=''
    })
    mode.onclick=()=>{
      signup=!signup
      title.textContent=signup?'Create your account':'Welcome back'
      identity.textContent=signup?'Keep a private shelf of your favorite books.':'Sign in to access your books on any device.'
      mode.textContent=signup?'Sign in':'Create account'
      dialog.querySelector('.auth-switch span')!.textContent=signup?'Already have an account?':'New to Luma?'
      submit.textContent=signup?'Create account':'Sign in'
      submit.value=signup?'sign-up':'sign-in'
      password.autocomplete=signup?'new-password':'current-password'
      password.minLength=signup?10:1
      password.placeholder=signup?'At least 10 characters':'Enter your password'
      status.textContent=''
    }
    credentials.onsubmit=e=>{
      e.preventDefault()
      if(shelf.unavailable)return
      const form=new FormData(credentials)
      const email=String(form.get('email')).trim()
      void task(()=>post(signup?'sign-up/email':'sign-in/email',
        {email,password:form.get('password'),...(signup?{name:email.split('@')[0]}:{})}))
    }
    if(shelf.unavailable){
      toggle.textContent='Cloud sync unavailable'
      submit.disabled=true
      reveal.disabled=true
      for(const input of credentials.querySelectorAll('input'))input.disabled=true
      const notice=document.createElement('div')
      notice.className='auth-notice'
      notice.textContent='Sign-in is temporarily unavailable. You can still read as a guest. '
      notice.append(button('Retry',async()=>{location.reload()}))
      panel.before(notice)
    }
  }
}
