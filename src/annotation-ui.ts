import {sameMarkAnchor,type MarkTarget,type MarksUI} from './annotations';
import type { Book,Position } from './store';
import { anchorBoxes,lookupRoom,visualWindow,type SelectionAnchor } from './inline-lookup';
const el=<K extends keyof HTMLElementTagNameMap>(tag:K,cls?:string,text?:string):HTMLElementTagNameMap[K]=>{
  const node=document.createElement(tag);if(cls)node.className=cls;if(text)node.textContent=text;return node;
};
const action=(label:string,fn:()=>unknown,cls='mark-button')=>{
  const b=el('button',cls,label);b.type='button';b.onclick=()=>void fn();return b;
};
export function annotationUI(args:{
  marks:MarksUI;viewport:HTMLElement;current:()=>Book|undefined;
  openAt:(id:string,position:Position)=>Promise<boolean>;dismissLookup:()=>void;
}){
  const {marks}=args;
  const bar=el('nav','reader-selection-actions inline-lookup-panel');
  bar.setAttribute('aria-label','Selection actions');bar.hidden=true;
  const sheet=el('aside','dictionary-panel reading-marks-dialog');sheet.hidden=true;
  sheet.dataset.mode='settings';sheet.setAttribute('role','dialog');sheet.setAttribute('aria-labelledby','reading-marks-title');
  const live=el('div','dictionary-sr');live.setAttribute('role','status');live.setAttribute('aria-live','polite');
  document.body.append(bar,sheet,live);
  let candidate:MarkTarget|undefined,creating=false;
  let editorOpen=false,shelfWaiting=false,anchor:SelectionAnchor|undefined,previous:HTMLElement|undefined;
  let draft:{target:MarkTarget,value:string}|undefined;
  const tell=(s:string)=>live.textContent=s;
  const close=()=>{
    if(!sheet.hidden&&sheet.contains(document.activeElement)){
      if(previous?.isConnected&&!previous.closest('[hidden]'))previous.focus({preventScroll:true});
      else args.viewport.focus({preventScroll:true});
    }
    editorOpen=false;shelfWaiting=false;sheet.hidden=true;
  };
  function open(title:string){
    const focus=document.activeElement;
    previous=focus instanceof HTMLElement&&!sheet.contains(focus)?focus:previous;
    sheet.replaceChildren();sheet.hidden=false;
    const head=el('header','dictionary-head');
    const heading=el('h3','',title);heading.id='reading-marks-title';
    head.append(heading,action('Close',close,'plain'));sheet.append(head);
    return sheet;
  }
  function editNote(target:MarkTarget,back?:()=>void){
    args.dismissLookup();editorOpen=true;
    const old=marks.match(target);
    const targetSheet=open(old?.note?'Edit note':'Add note');
    const excerpt=el('blockquote','mark-quote',target.excerpt);targetSheet.append(excerpt);
    const title=el('label','mark-note-label','Your note');title.htmlFor='luma-reader-note-entry';
    const field=el('textarea','mark-note-field');field.id=title.htmlFor;field.rows=4;field.maxLength=4000;
    field.value=draft?.target.bookId===target.bookId&&sameMarkAnchor(draft.target.anchor,target.anchor)?draft.value:old?.note??'';
    const message=el('p','dictionary-muted');message.setAttribute('aria-live','polite');
    const group=el('div','mark-note-actions');
    const complete=()=>{draft=undefined;editorOpen=false;if(back)back();else close();};
    const save=action('Save note',async()=>{
      const value=field.value.trim();if(!value)return;
      save.disabled=true;
      try{await marks.edit(target,{note:value});tell('Note saved on this device.');complete();}
      catch{message.textContent='Could not save the note in this browser.';save.disabled=false;}
    },'mark-button mark-primary');
    save.disabled=!field.value.trim();
    field.oninput=()=>{draft={target,value:field.value};save.disabled=!field.value.trim();};
    group.append(save,action('Cancel',complete));
    if(old?.note)group.append(action('Delete note',async()=>{
      if(!confirm('Delete this note? Any highlight will stay.'))return;
      try{await marks.edit(target,{note:''});tell('Note deleted.');complete();}
      catch{message.textContent='Could not delete this note.';}
    }));
    targetSheet.append(title,field,group,message);
    field.focus({preventScroll:true});
  }
  function showShelf(restore=true){
    args.dismissLookup();editorOpen=false;shelfWaiting=false;
    const body=open('Notes & highlights');
    if(restore)body.querySelector<HTMLButtonElement>('header button')?.focus({preventScroll:true});
    const current=args.current();
    body.append(el('p','dictionary-muted',current?.name??'Open a book to see its marks.'));
    if(!current)return;
    if(marks.pending()){shelfWaiting=true;body.append(el('p','dictionary-muted','Loading local reading marks…'));return;}
    const found=marks.list();
    if(!found.length){
      body.append(el('p','dictionary-muted','Select readable text to add a highlight or note. Both stay in this browser.'));
      return;
    }
    for(const m of found){
      const item=el('article','mark-saved');
      const summary=m.position.page?'Page '+m.position.page:m.anchor.kind==='epub'?'Saved passage':'Saved text';
      item.append(el('small','dictionary-muted',summary),el('blockquote','mark-quote',m.excerpt));
      if(m.anchor.kind==='flow'&&m.anchor.page)item.append(el('p','dictionary-muted','Made in PDF Reading View. Turn it on to see the exact mark.'));
      if(m.note)item.append(el('p','mark-note-preview',m.note));
      const actions=el('div','mark-note-actions');
      const go=action('Go to passage',async()=>{
        go.disabled=true;
        if(await args.openAt(m.bookId,m.position)){close();requestAnimationFrame(()=>marks.reveal(m));}
        else {go.disabled=false;tell('This passage is unavailable.');}
      },'mark-button mark-primary');
      actions.append(go,action(m.note?'Edit note':'Add note',()=>editNote(m,()=>showShelf())));
      if(m.highlight)actions.append(action('Remove highlight',async()=>{
        try{await marks.edit(m,{highlight:false});tell('Highlight removed.');showShelf();}
        catch{tell('Could not remove the highlight.');}
      }));
      item.append(actions);body.append(item);
    }
  }
  function hide(){
    bar.hidden=true;bar.style.visibility='';candidate=undefined;anchor=undefined;
    if(bar.parentElement!==document.body)document.body.append(bar);
  }
  function closeAll(){hide();close();}
  function renderBar(){
    const target=candidate;
    if(!target||bar.hidden)return;
    const existing=marks.match(target);
    const highlight=action(existing?.highlight?'Remove highlight':'Highlight',async()=>{
      if(creating||marks.pending())return;
      creating=true;highlight.disabled=true;
      try{
        const next=!(marks.match(target)?.highlight);
        await marks.edit(target,{highlight:next});
        tell(next?'Highlight saved on this device.':'Highlight removed.');
      }catch{tell('Could not update the highlight in this browser.');}
      finally{
        creating=false;
        refreshButtons();
      }
    });
    highlight.disabled=marks.pending();highlight.dataset.highlight='true';
    const note=action(existing?.note?'Edit note':'Note',()=>editNote(target));
    note.disabled=marks.pending();note.dataset.note='true';
    bar.replaceChildren(highlight,note);
  }
  // Preserve the browser's selected range on action presses. The editor itself
  // takes focus only when the reader explicitly asks to write a note.
  bar.onpointerdown=e=>e.preventDefault();
  function refreshButtons(){
    if(bar.hidden||!candidate)return;
    const m=marks.match(candidate),h=bar.querySelector<HTMLButtonElement>('[data-highlight]'),n=bar.querySelector<HTMLButtonElement>('[data-note]');
    if(h){h.textContent=m?.highlight?'Remove highlight':'Highlight';h.disabled=marks.pending()||creating;}
    if(n){n.textContent=m?.note?'Edit note':'Note';n.disabled=marks.pending();}
  }
  function place(source=anchor,card?:HTMLElement):boolean{
    if(!source||bar.hidden)return false;
    if(bar.parentElement!==document.body)document.body.append(bar);
    bar.dataset.embedded='no';
    const room=lookupRoom(visualWindow(),args.viewport.getBoundingClientRect());
    bar.style.maxWidth=Math.max(0,room.width-12)+'px';
    const boxes=anchorBoxes(source,args.viewport);
    if(!boxes.length){bar.style.visibility='hidden';return false;}
    bar.style.visibility='';
    const a=boxes[0],top=Math.min(...boxes.map(r=>r.top)),bottom=Math.max(...boxes.map(r=>r.bottom));
    const h=bar.offsetHeight,w=bar.offsetWidth,gap=8,pad=6;
    const clamp=(n:number,min:number,max:number)=>Math.max(min,Math.min(max,n));
    const left=clamp(a.left,room.left+pad,room.right-pad-w);
    const above=top-gap-h,below=bottom+gap,cardRect=card?.getBoundingClientRect();
    const valid=(y:number)=>y>=room.top+pad&&y+h<=room.bottom-pad&&
      (!cardRect||y+h+3<cardRect.top||y-3>cardRect.bottom||left+w+3<cardRect.left||left-3>cardRect.right);
    const order=card?.dataset.side==='below'?[above,below]:[below,above];
    const y=order.find(valid);
    if(y===undefined&&card){
      // In an unusually tight viewport put the controls into the same popover
      // instead of overlaying the definition, the selected word, or chrome.
      bar.dataset.embedded='yes';bar.style.left=bar.style.top='';card.prepend(bar);return true;
    }
    if(y===undefined){
      // Large selections can occupy both sides. Offer the small controls on
      // the far edge until the word panel can host them.
      bar.style.top=room.top+pad+'px';bar.style.left=left+'px';return false;
    }
    bar.style.left=left+'px';bar.style.top=y+'px';return false;
  }
  function show(source:SelectionAnchor,target?:MarkTarget){
    if(!target||editorOpen){hide();return;}
    const same=candidate?.bookId===target.bookId&&anchor?.range.startContainer===source.range.startContainer&&
      anchor?.range.startOffset===source.range.startOffset&&anchor?.range.endContainer===source.range.endContainer&&anchor?.range.endOffset===source.range.endOffset;
    candidate=target;anchor=source;bar.hidden=false;
    if(!same)renderBar();else refreshButtons();
  }
  marks.subscribe(()=>{refreshButtons();if(shelfWaiting&&!marks.pending()&&!sheet.hidden)showShelf(false);});
  sheet.addEventListener('keydown',e=>{
    if(e.key==='Escape'){e.preventDefault();close();}
    // Keep ordinary editor selection and caret movement away from reader gestures.
    e.stopPropagation();
  });
  return {show,hide,place,showShelf,closeAll,closeEditor:close,visible:()=>!bar.hidden,
    active:()=>!sheet.hidden,owns:(event:Event)=>event.composedPath().includes(bar)||event.composedPath().includes(sheet),
    focus:()=>bar.querySelector<HTMLButtonElement>('button:not(:disabled)')?.focus({preventScroll:true}),
  };
}
