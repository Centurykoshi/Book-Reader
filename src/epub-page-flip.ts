import type {PagePreview} from './epub-page-preview';
type Config={availability?:(n:number)=>string;loaded?:number;total?:number;value:number;title:string;preview?:(value:number,signal:AbortSignal)=>Promise<PagePreview|undefined>;select:(value:number)=>void};
export function bindEpubPageFlip(panel:HTMLElement,trigger:HTMLElement,onOutside:()=>void){
  const range=panel.querySelector<HTMLInputElement>('input[type=range]')!;
  const card=panel.querySelector<HTMLElement>('.epub-flip-card')!;
  const sheet=panel.querySelector<HTMLElement>('.epub-flip-preview')!;
  const fraction=panel.querySelector<HTMLOutputElement>('.epub-flip-fraction')!;
  const chapter=panel.querySelector<HTMLElement>('.epub-flip-context')!;
  const go=panel.querySelector<HTMLButtonElement>('.epub-flip-go')!;
  const previewJump=card.querySelector<HTMLButtonElement>('.epub-flip-preview-jump')!;
  let config:Config|undefined,preview:AbortController|undefined,artUrl:string|undefined,delay=0,timeout=0;
  function discard(){
    clearTimeout(delay);clearTimeout(timeout);preview?.abort();preview=undefined;
    if(artUrl){URL.revokeObjectURL(artUrl);artUrl=undefined;}
  }
  function close(focus=true){
    if(!config)return;
    config=undefined;panel.hidden=true;trigger.setAttribute('aria-expanded','false');
    discard();sheet.replaceChildren();previewJump.disabled=true;
    if(focus&&trigger.getClientRects().length)trigger.focus({preventScroll:true});
  }
  function show(result:PagePreview|undefined,state:Config){
    const children:HTMLElement[]=[];
    chapter.textContent=result?.title||state.title;
    if(result?.image){
      const art=document.createElement('img');
      artUrl=URL.createObjectURL(result.image);art.src=artUrl;art.alt='Original page artwork';art.decoding='async';children.push(art);
    }else if(result?.lead||result?.lines?.length){
      if(result.lead){const heading=document.createElement('h3');heading.textContent=result.lead;children.push(heading);}
      for(const line of result.lines??[]){const p=document.createElement('p');p.textContent=line;children.push(p);}
    }else{
      const message=document.createElement('p');message.className='epub-flip-unavailable';message.textContent='Preview unavailable';children.push(message);
    }
    sheet.dataset.mode=result?.image?'image':result?.lead||result?.lines?.length?'text':'unavailable';
    sheet.replaceChildren(...children);
    card.setAttribute('aria-busy','false');
    previewJump.disabled=sheet.dataset.mode==='unavailable';
    previewJump.setAttribute('aria-label',state.total?'Go to previewed page '+range.value+' of '+state.total:
      'Go to previewed position, '+range.value+' percent');
  }
  function status(message:string){
    discard();
    const note=document.createElement('p');
    note.className='epub-flip-unavailable';note.setAttribute('role','status');note.textContent=message;
    sheet.replaceChildren(note);sheet.dataset.mode='unavailable';
    card.setAttribute('aria-busy','false');previewJump.disabled=true;
  }
  function update(){
    if(!config)return;
    const state=config,n=range.valueAsNumber, max=state.total??100,min=state.total?1:0;
    discard();
    const label=state.total?n+' / '+state.total:n+'%';
    fraction.textContent=label;
    range.setAttribute('aria-valuetext',state.total?'Page '+n+' of '+state.total:n+' percent');
    range.style.setProperty('--epub-flip-fill',100*(n-min)/Math.max(1,max-min)+'%');
    const waiting=state.availability?.(n);
    if(waiting){status(waiting);return;}
    if(state.loaded&&n>state.loaded){status('Page '+n+' is ready. Select Go to page to read it.');return;}
    card.setAttribute('aria-busy','true');
    // While the previous page is fading out, it must not commit the new
    // thumb target. The separately labeled Go control is always available.
    previewJump.disabled=true;
    const pending=new AbortController();preview=pending;
    delay=window.setTimeout(async()=>{
      timeout=window.setTimeout(()=>{
        if(config!==state||preview!==pending)return;
        pending.abort();show(undefined,state);
      },1400);
      try{
        const result=await state.preview?.(n,pending.signal);
        if(config===state&&preview===pending&&!pending.signal.aborted){clearTimeout(timeout);show(result,state);}
      }catch{if(config===state&&preview===pending&&!pending.signal.aborted){clearTimeout(timeout);show(undefined,state);}}
    },64);
  }
  function choose(){
    const state=config;if(!state)return;
    const value=range.valueAsNumber;
    if(!Number.isFinite(value))return;
    const waiting=state.availability?.(value);
    if(waiting){status(waiting);return;}
    close();
    if(value!==state.value)state.select(value);
  }
  function open(input:Config){
    if(config)return;
    config=input;
    range.min=input.total?'1':'0';range.max=String(input.total??100);
    range.value=String(input.value);input.value=range.valueAsNumber;
    range.setAttribute('aria-label',input.total?'Preview book page':'Preview reading progress');
    go.textContent=input.total?'Go to page':'Go to position';
    chapter.textContent=input.title;sheet.replaceChildren();sheet.dataset.mode='pending';
    panel.hidden=false;trigger.setAttribute('aria-expanded','true');
    update();range.focus({preventScroll:true});
  }
  range.addEventListener('input',update);
  range.addEventListener('keydown',event=>{
    if(event.key!=='Enter')return;
    event.preventDefault();choose();
  });
  go.addEventListener('click',choose);
  previewJump.addEventListener('click',()=>{if(!previewJump.disabled)choose();});
  panel.querySelector<HTMLButtonElement>('.epub-flip-close')!.addEventListener('click',()=>close());
  document.addEventListener('pointerdown',event=>{
    const path=event.composedPath();
    if(config&&!path.includes(panel)&&!path.includes(trigger)){onOutside();close(false);}
  },true);
  document.addEventListener('keydown',event=>{
    if(!config||event.key!=='Escape')return;
    event.preventDefault();close();
  },true);
  function refreshAvailability(){
    if(config?.loaded&&range.valueAsNumber>config.loaded)update();
  }
  return {open,close,refreshAvailability,isOpen:()=>!panel.hidden};
}
