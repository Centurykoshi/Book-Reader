type Config={total?:number;value:number;select:(value:number)=>void};
const rowHeight=42;
export function bindEpubFooterPicker(panel:HTMLElement,trigger:HTMLElement,onOutside:()=>void){
  const title=panel.querySelector<HTMLElement>('h2')!,list=panel.querySelector<HTMLElement>('[role=listbox]')!;
  const spacer=panel.querySelector<HTMLElement>('.epub-picker-window')!;
  let config:Config|undefined,active=0,frame=0;
  const min=()=>config?.total?1:0,max=()=>config?.total??100;
  const rowId=(n:number)=>'epub-choice-'+n;
  function render(){
    frame=0;if(!config)return;
    const first=Math.max(min(),min()+Math.floor(list.scrollTop/rowHeight)-5);
    const last=Math.min(max(),first+18);
    const rows=[];
    for(let n=first;n<=last;n++){
      const row=document.createElement('div');
      row.id=rowId(n);row.className='epub-picker-row';row.setAttribute('role','option');
      row.setAttribute('aria-selected',String(n===config.value));
      row.setAttribute('aria-posinset',String(n-min()+1));row.setAttribute('aria-setsize',String(max()-min()+1));
      row.textContent=config.total?String(n):n+'%';
      row.style.top=((n-min())*rowHeight)+'px';
      row.style.setProperty('--picker-row-height',rowHeight+'px');
      if(n===active)row.classList.add('is-active');
      row.onclick=()=>choose(n);rows.push(row);
    }
    spacer.replaceChildren(...rows);
    if(active>=first&&active<=last)list.setAttribute('aria-activedescendant',rowId(active));
    else list.removeAttribute('aria-activedescendant');
  }
  function close(focus=true){
    if(!config)return;
    config=undefined;panel.hidden=true;trigger.setAttribute('aria-expanded','false');
    list.removeAttribute('aria-activedescendant');spacer.replaceChildren();
    if(frame){cancelAnimationFrame(frame);frame=0;}
    if(focus&&trigger.getClientRects().length)trigger.focus({preventScroll:true});
  }
  function choose(n:number){
    const state=config;if(!state)return;
    close();state.select(n);
  }
  function open(input:Config){
    config=input;active=Math.max(min(),Math.min(max(),input.value));config.value=active;
    title.textContent=input.total?'Go to page':'Go to position';
    list.setAttribute('aria-label',input.total?'Book pages':'Book position percentage');
    spacer.style.height=((max()-min()+1)*rowHeight)+'px';
    panel.hidden=false;trigger.setAttribute('aria-expanded','true');
    list.scrollTop=Math.max(0,(active-min())*rowHeight-Math.floor(list.clientHeight/2)+rowHeight/2);
    render();list.focus({preventScroll:true});
  }
  list.addEventListener('scroll',()=>{if(config&&!frame)frame=requestAnimationFrame(render);},{passive:true});
  list.addEventListener('keydown',event=>{
    if(!config)return;
    let n:number|undefined;
    switch(event.key){
      case 'ArrowUp':n=active-1;break;
      case 'ArrowDown':n=active+1;break;
      case 'PageUp':n=active-5;break;
      case 'PageDown':n=active+5;break;
      case 'Home':n=min();break;
      case 'End':n=max();break;
      case 'Enter':case ' ':event.preventDefault();choose(active);return;
      default:return;
    }
    event.preventDefault();
    active=Math.max(min(),Math.min(max(),n));
    const offset=(active-min())*rowHeight;
    if(offset<list.scrollTop)list.scrollTop=offset;
    else if(offset+rowHeight>list.scrollTop+list.clientHeight)list.scrollTop=offset+rowHeight-list.clientHeight;
    render();
  });
  panel.querySelector<HTMLButtonElement>('.epub-picker-close')!.onclick=()=>close();
  document.addEventListener('pointerdown',event=>{
    if(config&&!event.composedPath().includes(panel)&&!event.composedPath().includes(trigger)){onOutside();close(false);}
  },true);
  document.addEventListener('keydown',event=>{
    if(!config||event.key!=='Escape')return;event.preventDefault();close();
  },true);
  return {open,close,isOpen:()=>!panel.hidden};
}
