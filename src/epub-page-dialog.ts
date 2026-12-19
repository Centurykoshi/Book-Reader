export type JumpOptions={
  page?:number;total?:number;fraction:number;previousDisabled:boolean;nextDisabled:boolean;
  go:(number:number)=>void;turn:(direction:'prev'|'next')=>void;
};
const historyKey='lumaEpubPageDialog';
export function epubJumpValue(raw:string,maximum:number,first:number){
  const text=raw.trim(),value=Number(text);
  return /^\d+$/.test(text)&&Number.isSafeInteger(value)&&value>=first&&value<=maximum?value:undefined;
}
export function bindEpubPageDialog(dialog:HTMLDialogElement,trigger:HTMLElement){
  const byId=<T extends HTMLElement>(id:string)=>dialog.querySelector<T>('#'+id)!;
  const form=byId<HTMLFormElement>('epub-jump-form'),input=byId<HTMLInputElement>('epub-jump-target');
  const cancel=byId<HTMLButtonElement>('epub-jump-cancel'),go=byId<HTMLButtonElement>('epub-jump-go');
  const prev=byId<HTMLButtonElement>('epub-prev'),next=byId<HTMLButtonElement>('epub-next');
  const clue=byId('epub-jump-hint'),error=byId('epub-jump-error');
  const viewport=window.visualViewport;
  let config:JumpOptions|undefined,token:string|undefined,unwinding=false,pointerOutside=false,seq=0;
  function pin(){
    if(!dialog.open)return;
    const w=viewport?.width??innerWidth,h=viewport?.height??innerHeight;
    dialog.style.setProperty('--jump-x',((viewport?.offsetLeft??0)+w/2)+'px');
    dialog.style.setProperty('--jump-y',((viewport?.offsetTop??0)+h/2)+'px');
    dialog.style.setProperty('--jump-w',Math.max(160,w-28)+'px');
    dialog.style.setProperty('--jump-h',Math.max(96,h-28)+'px');
  }
  viewport?.addEventListener('resize',pin,{passive:true});
  viewport?.addEventListener('scroll',pin,{passive:true});
  window.addEventListener('resize',pin,{passive:true});
  const clearError=()=>{input.removeAttribute('aria-invalid');error.textContent='';};
  const outside=(event:MouseEvent)=>{
    if(event.target!==dialog)return false;
    const b=dialog.getBoundingClientRect();
    return event.clientX<b.left||event.clientX>b.right||event.clientY<b.top||event.clientY>b.bottom;
  };
  function close(restore=true,fromBack=false){
    if(!dialog.open)return;
    const old=token;token=undefined;config=undefined;pointerOutside=false;
    if(document.activeElement===input)input.blur();
    dialog.close();
    trigger.setAttribute('aria-expanded','false');
    if(restore&&trigger.getClientRects().length)trigger.focus({preventScroll:true});
    if(!fromBack&&old&&history.state?.[historyKey]===old){
      unwinding=true;history.back();
      setTimeout(()=>{unwinding=false;},240);
    }
  }
  window.addEventListener('popstate',()=>{
    unwinding=false;
    if(dialog.open&&(!token||history.state?.[historyKey]!==token))close(true,true);
    if(!dialog.open&&history.state?.[historyKey]){
      const { [historyKey]:_ignored,...state}=history.state;
      history.replaceState(state,'');
    }
  });
  function open(options:JumpOptions){
    if(dialog.open||unwinding)return;
    config=options;
    const real=!!options.total;
    byId('epub-jump-title').textContent=real?'Go to page':'Go to position';
    byId('epub-jump-label').textContent=real?'Page number':'Book progress (%)';
    clue.textContent=real?'Pages 1–'+options.total:'Enter 0–100%.';
    input.value=String(real?options.page??1:Math.round(Math.max(0,Math.min(1,options.fraction))*100));
    prev.disabled=options.previousDisabled;next.disabled=options.nextDisabled;
    clearError();byId<HTMLDetailsElement>('epub-jump-steps').open=false;dialog.showModal();pin();trigger.setAttribute('aria-expanded','true');
    cancel.focus({preventScroll:true});
    try{
      const stamp='luma-'+Date.now()+'-'+(++seq);
      history.pushState({...history.state,[historyKey]:stamp},'');
      token=stamp;
    }catch{} // Native dialog cancel still handles Android Back where supported.
  }
  cancel.onclick=()=>close();
  dialog.addEventListener('cancel',event=>{event.preventDefault();close();});
  dialog.addEventListener('pointerdown',event=>{pointerOutside=outside(event);});
  dialog.addEventListener('click',event=>{if(pointerOutside&&outside(event))close();pointerOutside=false;});
  input.addEventListener('input',clearError);
  form.onsubmit=event=>{
    event.preventDefault();
    const target=config;if(!target||go.disabled)return;
    const n=epubJumpValue(input.value,target.total??100,target.total?1:0);
    if(n===undefined){
      input.setAttribute('aria-invalid','true');
      error.textContent=target.total?'Enter a whole page number from 1 to '+target.total+'.':'Enter a whole percentage from 0 to 100.';
      input.focus({preventScroll:true});return;
    }
    close();target.go(n);
  };
  prev.onclick=()=>{const c=config;if(c){close();c.turn('prev');}};
  next.onclick=()=>{const c=config;if(c){close();c.turn('next');}};
  return {open,close,isOpen:()=>dialog.open};
}
