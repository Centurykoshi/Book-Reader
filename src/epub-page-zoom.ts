/** Optional, same-origin viewer for a large page image. Never fetch arbitrary
 * imported URLs or enable scripts in any EPUB content frame. */
export function pageZoom(){
  let modal:HTMLDialogElement|undefined,target:HTMLButtonElement|undefined;
  const wired=new WeakSet<Document>();
  function close(restore=true){
    if(!modal)return;
    modal.close();modal.remove();modal=undefined;
    if(restore&&target?.isConnected)target.focus({preventScroll:true});
    target=undefined;
  }
  function open(img:HTMLImageElement,button:HTMLButtonElement){
    const source=img.currentSrc||img.getAttribute('src')||'';
    if(!source.startsWith('blob:'+location.origin+'/'))return;
    close(false);target=button;
    const d=modal=document.createElement('dialog');d.className='epub-page-zoom';
    d.setAttribute('aria-label',img.alt||'Page image');
    const toolbar=document.createElement('div');toolbar.className='epub-page-zoom-tools';
    const scroller=document.createElement('div');scroller.className='epub-page-zoom-scroller';
    scroller.tabIndex=0;scroller.setAttribute('aria-label','Scrollable page image');
    const image=document.createElement('img');image.src=source;image.alt=img.alt;
    let scale=1;
    const label=document.createElement('output');label.setAttribute('aria-live','polite');
    const make=(text:string,fn:()=>void)=>{
      const b=document.createElement('button');b.type='button';b.className='plain';b.textContent=text;b.onclick=fn;return b;
    };
    const set=(s:number)=>{
      scale=Math.max(1,Math.min(3,s));image.style.width=scale*100+'%';
      less.disabled=scale===1;more.disabled=scale===3;label.textContent=scale===1?'Fit':Math.round(scale*100)+'%';
    };
    const back=make('Close',()=>close()),less=make('−',()=>set(scale-.5)),more=make('+',()=>set(scale+.5));
    less.setAttribute('aria-label','Zoom out');more.setAttribute('aria-label','Zoom in');
    toolbar.append(back,less,label,more);scroller.append(image);d.append(toolbar,scroller);
    d.addEventListener('cancel',e=>{e.preventDefault();close();});
    d.addEventListener('keydown',e=>e.stopPropagation());
    document.body.append(d);set(1);d.showModal();back.focus();
  }
  function attach(doc:Document){
    if(wired.has(doc))return;wired.add(doc);
    for(const figure of doc.querySelectorAll<HTMLElement>('figure.luma-facsimile')){
      const img=figure.querySelector('img'), caption=figure.querySelector('figcaption');
      if(!img||!caption)continue;
      const add=()=>{
        const b=doc.createElement('button');b.type='button';b.textContent='Enlarge page';
        b.className='luma-facsimile-enlarge';
        b.addEventListener('click',()=>open(img,b));caption.append(' ',b);
      };
      // The page loader substitutes local object URLs. Don't create an
      // enticing button for a malformed or external asset.
      if((img.currentSrc||img.getAttribute('src')||'').startsWith('blob:'+location.origin+'/'))add();
    }
  }
  return {attach,destroy:()=>close(false)};
}
