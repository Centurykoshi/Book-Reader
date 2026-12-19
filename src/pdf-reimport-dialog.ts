import type {PdfChoice} from './pdf-reimport';

export function pdfReimportDialog(root:HTMLDialogElement){
  const title=root.querySelector<HTMLElement>('#pdf-choice-title')!;
  const label=root.querySelector<HTMLElement>('#pdf-choice-book')!;
  const detail=root.querySelector<HTMLElement>('#pdf-choice-note')!;
  const saved=root.querySelector<HTMLButtonElement>('#pdf-choice-saved')!;
  const improved=root.querySelector<HTMLButtonElement>('#pdf-choice-improved')!;
  const cancel=root.querySelector<HTMLButtonElement>('#pdf-choice-cancel')!;
  let dismiss:(()=>void)|undefined;
  let choose:((result:PdfChoice)=>void)|undefined;
  function hide(){
    if(root.open)root.close();
    choose=undefined;dismiss=undefined;
  }
  function show(focus:HTMLElement){
    if(!root.open)root.showModal();
    focus.focus({preventScroll:true});
  }
  function cancelCurrent(){if(choose)choose('cancel');else dismiss?.();}
  root.addEventListener('cancel',event=>{event.preventDefault();cancelCurrent();});
  cancel.onclick=cancelCurrent;saved.onclick=()=>choose?.('saved');improved.onclick=()=>choose?.('improved');
  return {
    isOpen:()=>root.open,hide,
    checking(name:string,abort:()=>void){
      title.textContent='Checking this PDF';label.textContent=name;
      detail.textContent='The file stays on this device.';
      saved.hidden=improved.hidden=true;dismiss=abort;show(cancel);
    },
    ask(options:{name:string;hasImproved:boolean;canCreate:boolean},signal:AbortSignal){
      if(signal.aborted)return Promise.resolve<PdfChoice>('cancel');
      title.textContent='You already have this PDF';label.textContent=options.name;
      const actionable=options.hasImproved||options.canCreate;
      saved.hidden=false;improved.hidden=!actionable;
      improved.textContent=options.hasImproved?'Open improved copy':'Create improved copy';
      detail.textContent=options.hasImproved?'Both copies keep their own reading place, notes, and highlights.':
        options.canCreate?'Add a separate reading copy. If the PDF has clear cover art, the new copy uses it. Your saved copy, place, and notes stay as they are.':
        'Your saved copy already uses this conversion version.';
      return new Promise<PdfChoice>(resolve=>{
        const abort=()=>finish('cancel');
        const finish=(value:PdfChoice)=>{signal.removeEventListener('abort',abort);hide();resolve(value);};
        choose=finish;signal.addEventListener('abort',abort,{once:true});
        try{show(saved);}catch{finish('cancel');}
      });
    },
  };
}
