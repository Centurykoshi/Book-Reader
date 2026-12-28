import type {PDFDocumentProxy,RenderTask} from 'pdfjs-dist';

// Share the converter's range-backed PDF. Only the displayed page is retained.
export function importPreview(doc:PDFDocumentProxy,host:HTMLElement,signal:AbortSignal){
  const panel=document.createElement('section');
  panel.className='import-preview';
  panel.setAttribute('aria-label','Read while the EPUB is prepared');
  panel.innerHTML='<div class="import-paper" tabindex="0"></div><nav aria-label="PDF preview"><button type="button" class="plain" aria-label="Previous page">‹</button><label>Page <input aria-label="Jump to page" type="number" min="1" inputmode="numeric"> of '+doc.numPages+'</label><button type="button" class="plain" aria-label="Next page">›</button></nav>';
  const paper=panel.querySelector<HTMLElement>('.import-paper')!;
  const input=panel.querySelector('input')!;
  const [prev,next]=panel.querySelectorAll('button');
  input.max=String(doc.numPages);
  const notice=document.createElement('span');
  notice.setAttribute('role','status');
  notice.style.fontSize='.85rem';
  const nav=panel.querySelector('nav')!;
  nav.style.flexWrap='wrap';nav.append(notice);
  let processed=0,requested=0;
  function progress(n:number){
    processed=n;
    if(requested)notice.textContent='Page '+requested+' is being prepared. '+processed+' of '+doc.numPages+' processed.';
  }
  let displayed=1,wanted=1,revision=0,task:RenderTask|undefined,closed=false;
  function controls(n:number){
    input.value=String(n);prev.disabled=n===1;next.disabled=n===doc.numPages;
  }
  async function show(n:number){
    if(closed||signal.aborted)return;
    wanted=Math.max(1,Math.min(doc.numPages,Math.round(n)||displayed));
    // The cover is visible immediately, but a jump must not bypass the EPUB queue.
    if(wanted>1){
      requested=wanted;wanted=displayed;controls(displayed);progress(processed);return;
    }
    controls(wanted);
    const id=++revision;
    task?.cancel();
    try{
      const page=await doc.getPage(wanted);
      if(id!==revision)return;
      const base=page.getViewport({scale:1});
      const scale=Math.min(3,1800/Math.max(base.width,base.height));
      const viewport=page.getViewport({scale});
      const canvas=document.createElement('canvas');
      canvas.width=Math.ceil(viewport.width);canvas.height=Math.ceil(viewport.height);
      canvas.setAttribute('aria-label','Original page '+wanted);
      task=page.render({canvas,viewport,background:'white'});
      await task.promise;
      if(id!==revision||signal.aborted)return;
      displayed=wanted;
      paper.replaceChildren(canvas);paper.scrollTop=0;
      if(!panel.isConnected){host.prepend(panel);host.classList.add('is-previewing');}
    }catch{
      if(id===revision){wanted=displayed;controls(displayed);}
    }
  }
  prev.onclick=()=>void show(wanted-1);next.onclick=()=>void show(wanted+1);
  input.onchange=()=>void show(input.valueAsNumber);
  input.onkeydown=e=>{if(e.key==='Enter')input.blur();};
  function keys(e:KeyboardEvent){
    if(!panel.isConnected||e.target===input||e.altKey||e.ctrlKey||e.metaKey)return;
    if(e.key==='ArrowRight'||e.key==='ArrowLeft'){
      e.preventDefault();e.stopPropagation();void show(wanted+(e.key==='ArrowRight'?1:-1));
    }
  }
  function close(){
    if(closed)return;
    closed=true;revision++;task?.cancel();panel.remove();
    host.classList.remove('is-previewing');
    window.removeEventListener('keydown',keys,true);
    signal.removeEventListener('abort',close);
  }
  window.addEventListener('keydown',keys,true);
  signal.addEventListener('abort',close,{once:true});
  void show(1);
  return {close,progress,get page(){return displayed;}};
}
