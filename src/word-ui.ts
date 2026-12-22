import {signedIn,accountUnknown,guestValues,saveGuest,removeGuest,cachedMeanings,fetchMeanings,migrateAccountLocal,saveAccount,removeAccount,syncMessage} from './saved-meanings';
import type {SavedMeaning} from './saved-meaning-data';
import { classifyText,lookup,lookupPassage,type Sense,type Definition } from './dictionary';
import type { Book,Position,PdfRect } from './store';
import { anchorBoxes,fitPopup,lookupRoom,makeSettler,sameRange,visualWindow,type SelectionAnchor } from './inline-lookup';
import { captureMark,type MarkTarget,type MarksUI } from './annotations';
import { annotationUI } from './annotation-ui';
type Snap=SelectionAnchor&{mark?:MarkTarget;word:string;query:ReturnType<typeof classifyText>;passage:string;book:string;id:string;place:Position};
const buildEl=<K extends keyof HTMLElementTagNameMap>(tag:K,text?:string,cls?:string):HTMLElementTagNameMap[K]=>{
  const e=document.createElement(tag);if(text)e.textContent=text;if(cls)e.className=cls;return e;
};
function createButton(label:string,run:()=>unknown,cls='plain'){
  const b=buildEl('button',label,cls);b.type='button';b.onclick=()=>void run();return b;
}
export function wordUI(args:{surface:HTMLElement;viewport:HTMLElement;marks:MarksUI;button:HTMLElement;libraryButton:HTMLElement;current:()=>Book|undefined;position:()=>Position;book:(id:string)=>Book|undefined;openAt:(id:string,place:Position)=>Promise<boolean>}){
  const panel=buildEl('aside',undefined,'dictionary-panel');panel.hidden=true;panel.setAttribute('role','dialog');panel.setAttribute('aria-labelledby','dictionary-popup-title');panel.tabIndex=-1;
  const announcement=buildEl('div',undefined,'dictionary-sr');announcement.setAttribute('role','status');announcement.setAttribute('aria-live','polite');
  const caret=buildEl('span',undefined,'dictionary-caret');caret.hidden=true;caret.setAttribute('aria-hidden','true');
  document.body.append(panel,caret,announcement);
  let controller:AbortController|undefined,generation=0,frameRequest=0;
  let from:HTMLElement|undefined;
  let interactingUntil=0,dismissed:SelectionAnchor|undefined;
  const bound=new WeakSet<Document>();
  const marksUI=annotationUI({marks:args.marks,viewport:args.viewport,current:args.current,openAt:args.openAt,dismissLookup:()=>reset()});
  const popupEvent=(e:Event)=>e.composedPath().includes(panel)||marksUI.owns(e);
  const settle=makeSettler<Snap>({begin:s=>void define(s),cancel:()=>{
    controller?.abort();++generation;panel.hidden=caret.hidden=true;panel.style.visibility='';announcement.textContent='';marksUI.hide();
  }});
  function reset(restore=false){
    const source=settle.current();if(source)dismissed=source;
    if(restore&&panel.contains(document.activeElement)){
      if(panel.dataset.mode==='inline')args.viewport.focus({preventScroll:true});
      else from?.focus({preventScroll:true});
    }
    settle.reset();
  }
  function move(source:Snap){
    if(panel.hidden||panel.dataset.mode!=='inline'){marksUI.place(source);return;}
    const visual=lookupRoom(visualWindow(),args.viewport.getBoundingClientRect());
    const expanded=panel.dataset.details==='open';
    panel.style.width=Math.min(expanded?344:292,Math.max(0,visual.width-16))+'px';
    const rects=anchorBoxes(source,args.viewport);
    const details=expanded?panel.querySelector<HTMLElement>('.dictionary-full'):null;
    const previousOffset=details?.scrollTop??0;
    // Detach a toolbar that was previously embedded to measure the card by itself.
    marksUI.place(source);
    const setup=()=>{
      // Do not temporarily lift the height limit: a real scrollport could
      // become non-scrollable and reset to zero before the limit is restored.
      const outer=panel.offsetHeight;
      const overflow=details?Math.max(0,details.scrollHeight-details.clientHeight):0;
      const natural=Math.max(outer,panel.scrollHeight+2)+overflow;
      const fixedHeight=details?Math.max(0,outer-details.offsetHeight):0;
      const target=fitPopup(rects,visual,natural,panel.offsetWidth,expanded,fixedHeight);
      panel.style.visibility=target?'':'hidden';
      if(!target)return;
      panel.style.left=target.left+'px';panel.style.top=target.top+'px';
      panel.style.maxHeight=Math.floor(target.maxHeight)+'px';panel.dataset.side=target.side;
      return target;
    };
    caret.hidden=true;
    let target=setup();
    if(!target)return;
    if(marksUI.place(source,panel))target=setup()??target;
    // Reanchoring may transfer the selection actions into/out of the card.
    // Retain the reader's position, bounded by the final details scrollport.
    if(details){
      const offset=Math.max(0,Math.min(previousOffset,details.scrollHeight-details.clientHeight));
      if(details.scrollTop!==offset)details.scrollTop=offset;
    }
    const card=panel.getBoundingClientRect();
    const above=target.side==='above';
    const edge=above?card.bottom:card.top;
    const gap=above?target.selectionEdge-edge:edge-target.selectionEdge;
    const point=Math.max(card.left+17,Math.min(target.anchorX,card.right-17));
    if(gap>=7&&gap<=14&&card.width>=80){
      caret.dataset.side=target.side;
      caret.style.left=point+'px';caret.style.top=edge+'px';caret.hidden=false;
    }
  }
  function queueMove(){
    if(frameRequest)return;
    frameRequest=requestAnimationFrame(()=>{frameRequest=0;const s=settle.current();if(s)move(s);});
  }
  function start(title:string,subtitle:string,source?:Snap){
    const restore=panel.contains(document.activeElement);
    if(!source){panel.removeAttribute('style');caret.hidden=true;}
    panel.dataset.mode=source?'inline':'settings';delete panel.dataset.details;
    if(source)marksUI.place(source);
    panel.replaceChildren();panel.hidden=false;panel.scrollTop=0;
    const head=buildEl('header',undefined,'dictionary-head');
    const labels=buildEl('div');const heading=buildEl('h3',title);heading.id='dictionary-popup-title';
    labels.append(heading);if(subtitle)labels.append(buildEl('p',subtitle,'dictionary-muted'));
    const close=createButton(source?'×':'Close',()=>reset(true),source?'dictionary-close':'plain');
    if(source)close.setAttribute('aria-label','Close');
    head.append(labels,close);panel.append(head);
    if(source)move(source);
    if(restore)close.focus({preventScroll:true});
    return panel;
  }
  function links(container:HTMLElement,term:string,kind:'online'|'offline'){
    const row=buildEl('p',undefined,'dictionary-muted');
    const link=buildEl('a',kind==='online'?'Wiktionary':'WordNet & FreeDict notices');
    link.href=kind==='online'?'https://en.wiktionary.org/wiki/'+encodeURIComponent(term):'/dictionary/NOTICE.txt';
    link.target='_blank';link.rel='noopener noreferrer';
    row.append(link);
    if(kind==='online')row.append(' via FreeDictionaryAPI.com · CC BY-SA 4.0');
    container.append(row);
  }
  function detail(s:Sense){
    const box=buildEl('article',undefined,'dictionary-sense');
    if(s.pos)box.append(buildEl('small',s.pos,'dictionary-pos'));
    box.append(buildEl('p',s.definition));
    const syn=buildEl('p',undefined,'dictionary-muted');
    syn.append(buildEl('strong','Synonyms: '),s.synonyms.length?s.synonyms.join(', '):'None listed for this sense.');
    box.append(syn);
    if(s.hi.length){const h=buildEl('p');h.lang='hi';h.append(buildEl('strong','Hindi: '),s.hi.join(' · '));box.append(h);}
    return box;
  }
  function saveButton(s:Sense,source:Snap,result:Definition,primary=false){
    const button=createButton(primary?'Save':'Save meaning',async()=>{
      if(button.getAttribute('aria-disabled')==='true')return;
      const record:SavedMeaning={book:source.book,id:source.id,word:source.word,term:result.term,
        passage:source.passage,place:source.place,sense:s,stored:Date.now(),separateHindi:result.hi};
      button.setAttribute('aria-disabled','true');
      if(signedIn)button.textContent='Saving…';
      try{
        if(accountUnknown)throw Error('Account session unavailable');
        if(signedIn)await saveAccount(record);
        else if(!saveGuest(record))throw Error('Local storage is unavailable');
        button.textContent='Saved';
        if(primary)button.setAttribute('aria-label','Meaning saved');
      }catch(error){
        button.setAttribute('aria-disabled','false');
        button.textContent='Try again';
        const note=signedIn||accountUnknown?syncMessage(error):'Local storage is unavailable.';
        button.setAttribute('aria-label',note);button.title=note;
        if(button.isConnected)announcement.textContent=note;
      }
      queueMove();
    },'dictionary-save');
    if(primary)button.setAttribute('aria-label','Save meaning');
    return button;
  }
  function addResult(target:HTMLElement,source:Snap,result:Definition,limit?:number,skipFirstSave=false){
    result.senses.slice(0,limit??result.senses.length).forEach((s,i)=>{
      const box=detail(s);
      if(i||!skipFirstSave)box.append(saveButton(s,source,result));
      target.append(box);
    });
    if(result.hi.length){
      const row=buildEl('p',undefined,'dictionary-muted');
      row.append(buildEl('strong','Hindi suggestions (FreeDict word list): '),result.hi.join(' · '),'. Coverage and quality vary; not matched to English senses.');
      target.append(row);
    }else if(result.senses.length&&!result.senses.some(x=>x.hi.length)){
      target.append(buildEl('p','No Hindi equivalent was available for this entry.','dictionary-muted'));
    }
  }
  function compact(target:HTMLElement,source:Snap,primary:Definition,rest:Definition[]=[]){
    const first=primary.senses[0];
    if(!first)return;
    const excerpt=buildEl('p',first.definition,'dictionary-excerpt');
    const actions=buildEl('div',undefined,'dictionary-actions');
    const detailArea=buildEl('section',undefined,'dictionary-full');detailArea.hidden=true;
    detailArea.id='dictionary-inline-details';detailArea.setAttribute('aria-label','Full dictionary entry');detailArea.tabIndex=0;
    let built=false;
    const more=createButton('More',()=>{
      const open=detailArea.hidden;
      if(open&&!built){
        addResult(detailArea,source,primary,rest.length?1:undefined,true);
        for(const entry of rest){
          detailArea.append(buildEl('h4',entry.term));
          addResult(detailArea,{...source,word:entry.term},entry,1);
        }
        links(detailArea,primary.term,primary.online?'online':'offline');
        if(primary.online&&primary.hi.length)links(detailArea,primary.term,'offline');
        built=true;
      }
      detailArea.hidden=!open;
      excerpt.hidden=open;
      panel.dataset.details=open?'open':'closed';
      more.textContent=open?'Less':'More';
      more.setAttribute('aria-expanded',String(open));
      detailArea.scrollTop=0;
      move(settle.current()??source);
    },'dictionary-more');
    more.setAttribute('aria-controls',detailArea.id);
    more.setAttribute('aria-expanded','false');
    actions.append(saveButton(first,source,primary,true),more);
    target.append(excerpt,actions,detailArea);
  }
  async function define(source:Snap){
    if(marksUI.active())return;
    marksUI.show(source,source.mark);
    controller?.abort();const active=new AbortController();controller=active;const rev=++generation;
    const query=source.query,isWord=query.kind==='word';
    const title=isWord?source.word:'Passage help';
    const target=start(title,isWord?'Looking up this word…':'Checking the selection…',source);
    announcement.textContent=isWord?'Looking up '+source.word:'Checking your selection locally.';
    const stale=()=>active.signal.aborted||rev!==generation||!source.range.startContainer.isConnected||!source.range.endContainer.isConnected||args.current()?.id!==source.id;
    try{
      if(query.kind==='word'){
        const result=await lookup(query.key,active.signal);
        if(stale())return;
        const pos=result.senses[0]?.pos?.toLowerCase();
        const next=start(title,pos||'',source);
        if(!result.senses.length){
          next.append(buildEl('p',result.offlineUnavailable?'No definition is available right now.':'No English entry for this word.'));
        }
        if(result.senses.length)compact(next,source,result);
        announcement.textContent=result.senses.length?'Definition ready: '+source.word:'No definition available for '+source.word;
      }else{
        const result=await lookupPassage(query,active.signal);
        if(stale())return;
        if(result.kind==='phrase'){
          const next=start(result.meaning.term,'Dictionary phrase',source);
          compact(next,{...source,word:result.meaning.term},result.meaning);
          announcement.textContent='Offline dictionary phrase found.';
        }else{
          const [first,...rest]=result.entries;
          const next=start(first?first.term:title,'Vocabulary from this selection',source);
          if(result.unavailable){
            next.append(buildEl('p','No definitions are available for this selection right now.'));
          }else if(!result.entries.length){
            next.append(buildEl('p','No English glossary entries were found for this selection.'));
          }else{
            compact(next,{...source,word:first.term},{...first,senses:first.senses.slice(0,1)},rest);
          }
          announcement.textContent=result.entries.length?'Offline vocabulary ready.':'No local vocabulary available for this selection.';
        }
      }
      move(source);
    }catch{
      if(!stale()){
        target.append(buildEl('p',isWord?'The word lookup could not be completed.':'Local passage help could not be completed.'));
        announcement.textContent='Dictionary lookup unavailable.';move(source);
      }
    }
  }
  function capture(d:Document,frame?:Element,getRangePlace?:(r:Range)=>Position):Snap|undefined{
    const current=args.current(),sel=d.getSelection();
    if(!current||args.surface.hidden||!args.viewport.getClientRects().length||frame&&!frame.isConnected||!sel||sel.isCollapsed||!sel.rangeCount)return;
    const range=sel.getRangeAt(0);
    if(!range.startContainer.isConnected||!range.endContainer.isConnected)return;
    if(d===document&&!args.surface.contains(range.commonAncestorContainer))return;
    const raw=sel.toString(),word=raw.slice(0,600).trim();
    if(!word)return;
    const query=classifyText(word,raw.length>600);
    const node=range.startContainer;
    let passage='';
    if(node.nodeType===Node.TEXT_NODE){
      const text=node.textContent??'';
      const end=range.endContainer===node?range.endOffset:range.startOffset+word.length;
      passage=text.slice(Math.max(0,range.startOffset-100),Math.min(text.length,end+125));
    }
    if(query.kind==='passage')passage=word;
    passage=(passage||word).replace(/\s+/g,' ').trim().slice(0,220);
    let place:Position={...args.position()};delete place.pdfRects;
    try{place=getRangePlace?.(range)??place;}catch{}
    if(current.ext==='pdf'&&place.page&&d===document){
      const base=args.surface.querySelector('.pdf-sheet')?.getBoundingClientRect();
      if(base?.width&&base.height){
        const clamp=(n:number)=>Math.max(0,Math.min(1,n));
        const boxes=Array.from(range.getClientRects()).slice(0,8).map((r):PdfRect=>{
          const x=clamp((r.left-base.left)/base.width),y=clamp((r.top-base.top)/base.height);
          return {x,y,w:clamp((r.right-base.left)/base.width)-x,h:clamp((r.bottom-base.top)/base.height)-y};
        }).filter(x=>x.w>0&&x.h>0);
        if(boxes.length)place.pdfRects=boxes;
      }
    }
    const mark=args.book(current.id)?captureMark(current,args.surface,{document:d,range,place}):undefined;
    return {word,query,passage,document:d,frame,range:range.cloneRange(),book:current.name,id:current.id,place,mark};
  }
  function bind(doc:Document,frame?:Element,getRangePlace?:(r:Range)=>Position){
    if(bound.has(doc))return;bound.add(doc);
    let selecting=false;
    const read=()=>capture(doc,frame,getRangePlace);
    const inspect=(force=false)=>{
      if(marksUI.active()||selecting&&!force)return;
      const source=read();
      if(!source&&(performance.now()<interactingUntil||panel.contains(document.activeElement)))return;
      if(!force&&source&&sameRange(dismissed,source))return;
      if(!source&&dismissed?.document===doc)dismissed=undefined;
      if(!source&&panel.dataset.mode==='settings'&&!panel.hidden)return;
      settle.observe(source,doc,read,force);
      if(source){marksUI.show(source,source.mark);move(source);}
    };
    const inReader=(e:Event)=>doc!==document||e.composedPath().includes(args.surface);
    doc.addEventListener('selectionchange',()=>inspect());
    doc.addEventListener('pointerdown',e=>{
      if(popupEvent(e)){interactingUntil=performance.now()+650;return;}
      if(marksUI.active())return;
      if(!panel.hidden||settle.pending()||marksUI.visible())reset();
      if(inReader(e)&&e.button===0){selecting=true;interactingUntil=0;}
    },true);
    doc.addEventListener('pointerup',e=>{
      if(popupEvent(e))return;
      if(selecting||inReader(e)){selecting=false;requestAnimationFrame(()=>inspect());}
    },true);
    doc.addEventListener('pointercancel',()=>{selecting=false;requestAnimationFrame(()=>inspect());});
    doc.defaultView?.addEventListener('blur',()=>{selecting=false;});
    doc.addEventListener('scroll',e=>{
      // Only reader/viewport scrolling moves the anchor. The popup's own
      // scroll, including native touch momentum and keyboard, never does.
      if(!e.composedPath().includes(panel))queueMove();
    },true);
    doc.addEventListener('keyup',e=>{
      if(e.key==='Shift'||e.shiftKey||e.key.startsWith('Arrow')||e.key==='a'&&(e.ctrlKey||e.metaKey))inspect();
    });
    doc.addEventListener('keydown',e=>{
      if(marksUI.active())return;
      if(e.key==='Escape'&&(!panel.hidden||settle.pending()||marksUI.visible())){e.preventDefault();reset(true);return;}
      if((e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==='d'&&read()){
        e.preventDefault();dismissed=undefined;
        if(panel.hidden)inspect(true);
        panel.focus({preventScroll:true});
      }else if(e.key==='Tab'&&!e.shiftKey&&(!panel.hidden&&panel.dataset.mode==='inline'||marksUI.visible())&&!popupEvent(e)&&settle.current()?.document===doc){
        const el=e.target instanceof Element?e.target:null;
        if(doc!==document||!el?.closest('button,a,input,select,textarea,[contenteditable]')){
          e.preventDefault();if(marksUI.visible())marksUI.focus();else panel.querySelector<HTMLButtonElement>('header button')?.focus({preventScroll:true});
        }
      }
    });
    doc.defaultView?.addEventListener('resize',()=>{
      if(settle.pending()&&settle.current()?.document===doc){settle.reset();inspect();}
      else queueMove();
    });
  }
  function usableLocation(place:Position|undefined):place is Position{
    return !!place && ((typeof place.page==='number'&&Number.isInteger(place.page)&&place.page>0)||
      (typeof place.cfi==='string'&&place.cfi.startsWith('epubcfi(')&&place.cfi.length<5000)||
      (typeof place.fraction==='number'&&Number.isFinite(place.fraction)&&place.fraction>=0&&place.fraction<=1));
  }
  function savedList(){
    from=document.activeElement instanceof HTMLElement&&!panel.contains(document.activeElement)?document.activeElement:args.button;
    reset();
    const body=start('Saved meanings','');
    panel.focus({preventScroll:true});

    const listing=buildEl('div');body.append(listing);
    const render=(entries:{payload:SavedMeaning,key?:string}[],note='')=>{
    if(!listing.isConnected)return;
    listing.replaceChildren();
    if(note)listing.append(buildEl('p',note,'dictionary-muted'));
    if(!entries.length&&!note)listing.append(buildEl('p','No saved meanings yet. Select a word; when the dictionary opens, choose Save meaning.','dictionary-muted'));
    for(const {payload:item,key} of entries){
      const box=detail(item.sense);
      box.prepend(buildEl('strong',item.word,'dictionary-entry'));
      box.append(buildEl('p',item.book+' · '+item.passage,'dictionary-muted'));
      if(item.separateHindi?.length)box.append(buildEl('p','Hindi word equivalents: '+item.separateHindi.join(' · '),'dictionary-muted'));
      links(box,item.term,item.sense.source==='Wiktionary'?'online':'offline');
      const activeBook=args.book(item.id), place=item.place;
      const note= !activeBook ? 'The original book is no longer in this library.' :
        !usableLocation(place) ? 'This older entry has no known saved location.' :
        place.page&&!place.pdfRects?.length ? 'Opens the saved page. This entry did not record the exact word position.' :
        !place.page&&!place.cfi ? 'Opens near the saved passage.' : '';
      const open=createButton('Open original passage',async()=>{
        if(!usableLocation(place)||!args.book(item.id))return;
        open.disabled=true;
        if(!await args.openAt(item.id,place)){open.disabled=false;}
      },'dictionary-save');
      open.disabled=!activeBook||!usableLocation(place);
      if(note){
        const help=buildEl('p',note,'dictionary-muted');
        help.id='saved-location-'+item.stored+'-'+entries.findIndex(x=>x.payload===item);
        open.setAttribute('aria-describedby',help.id);
        box.append(help);
      }
      box.append(open);
      const remove=createButton('Remove',async()=>{
        remove.disabled=true;
        try{
          if(signedIn&&key)await removeAccount(key);
          else if(!removeGuest(item))throw Error('Local storage denied');
          if(listing.isConnected&&!panel.hidden)savedList();
        }catch(error){
          remove.disabled=false;remove.textContent='Retry remove';
          if(listing.isConnected)announcement.textContent=signedIn?syncMessage(error):'Local storage is unavailable.';
        }
      },'dictionary-save');
      box.append(remove);listing.append(box);
    }
    };
    if(accountUnknown){render([],'Couldn’t confirm your account. Reconnect and reload to see saved meanings.');return;}
    if(!signedIn){render(guestValues().map(payload=>({payload})));return;}
    render(cachedMeanings(),'Checking your account…');
    void (async()=>{
      let migrationNote='';
      try{await migrateAccountLocal();}catch(error){migrationNote='Previous local meanings on this device haven’t all synced. '+syncMessage(error);}
      try{render(await fetchMeanings(),migrationNote);}
      catch{render(cachedMeanings(),'Showing the last synced copy on this device. Reconnect to update it.');}
    })();
  }
  args.button.onclick=savedList;
  args.libraryButton.onclick=savedList;
  window.visualViewport?.addEventListener('resize',queueMove);
  window.visualViewport?.addEventListener('scroll',queueMove);
  bind(document);
  return {bind,reset:()=>{marksUI.closeAll();reset();},refresh:queueMove,showMarks:()=>{if(args.current())marksUI.showShelf();}};
}

