import {scoped} from './shelf';
import {highlightKey,highlightPaint,pdfHighlightPaint,markHighlightColor,validHighlightColor} from './highlight-colors.mjs';
import type { Book, PdfRect, Position } from './store';
export type Offset={start:number;end:number;quote:string};
export type MarkAnchor=
  |{kind:'pdf';page:number;rects:PdfRect[]}
  |{kind:'flow';offset:Offset;page?:number}
  |{kind:'epub';cfi:string};
export type MarkTarget={bookId:string;anchor:MarkAnchor;position:Position;excerpt:string};
export type ReadingMark=MarkTarget&{id:string;highlight:boolean;highlightColor?:string;note:string;created:number;updated:number};
export type RangeResolver=(cfi:string)=>Range|undefined;
type Input={range:Range;document:Document;place:Position};
let db:Promise<IDBDatabase>|undefined;
function marksDb(){
  return db??=new Promise((resolve,reject)=>{
    const r=indexedDB.open(scoped('luma-reading-marks-v1'),1);
    r.onupgradeneeded=()=>{
      const s=r.result.createObjectStore('marks',{keyPath:'id'});
      s.createIndex('bookId','bookId');
    };
    r.onerror=()=>reject(r.error);
    r.onsuccess=()=>resolve(r.result);
  }).catch(e=>{db=undefined;throw e;}) as Promise<IDBDatabase>;
}
export async function loadMarks(bookId:string):Promise<ReadingMark[]>{
  const conn=await marksDb();
  return new Promise((ok,no)=>{
    const req=conn.transaction('marks','readonly').objectStore('marks').index('bookId').getAll(bookId);
    req.onsuccess=()=>ok(req.result as ReadingMark[]);req.onerror=()=>no(req.error);
  });
}
async function writeMark(mark:ReadingMark,remove=false){
  const conn=await marksDb();
  await new Promise<void>((ok,no)=>{
    const tx=conn.transaction('marks','readwrite');
    tx.oncomplete=()=>ok();tx.onerror=tx.onabort=()=>no(tx.error);
    const s=tx.objectStore('marks');if(remove)s.delete(mark.id);else s.put(mark);
  });
}
export function sameMarkAnchor(a:MarkAnchor,b:MarkAnchor){
  if(a.kind==='epub'&&b.kind==='epub')return a.cfi===b.cfi;
  if(a.kind==='flow'&&b.kind==='flow')return a.page===b.page&&a.offset.start===b.offset.start&&a.offset.end===b.offset.end;
  if(a.kind==='pdf'&&b.kind==='pdf'){
    const close=(x:number,y:number)=>Math.abs(x-y)<.003;
    return a.page===b.page&&a.rects.length===b.rects.length&&a.rects.every((r,i)=>{
      const s=b.rects[i];return close(r.x,s.x)&&close(r.y,s.y)&&close(r.w,s.w)&&close(r.h,s.h);
    });
  }
  return false;
}
export function extractOffset(root:Element,selected:Range):Offset|undefined{
  if(!root.contains(selected.startContainer)||!root.contains(selected.endContainer))return;
  const quote=selected.toString();
  if(!quote.trim()||quote.length>5000)return;
  const prefix=root.ownerDocument.createRange();prefix.selectNodeContents(root);
  prefix.setEnd(selected.startContainer,selected.startOffset);
  const start=prefix.toString().length;
  return {start,end:start+quote.length,quote};
}
export function recoverOffset(text:string,offset:Offset){
  const {start,end,quote}=offset;
  if(!quote||start<0||end<=start)return undefined;
  if(text.slice(start,end)===quote)return {start,end};
  // If sanitized markup changes, fall back only to a unique exact quotation.
  const earlier=Math.max(0,start-1500),later=Math.min(text.length,end+1500);
  const around=text.slice(earlier,later),at=around.indexOf(quote);
  if(at<0||around.indexOf(quote,at+1)!==-1)return undefined;
  return {start:earlier+at,end:earlier+at+quote.length};
}
export function restoreOffset(root:Element,offset:Offset):Range|undefined{
  const target=recoverOffset(root.textContent??'',offset);if(!target)return;
  const doc=root.ownerDocument,walker=doc.createTreeWalker(root,4);
  let node:Node|null,base=0,begin:Node|undefined,finish:Node|undefined,b=0,e=0;
  while(node=walker.nextNode()){
    const n=node.textContent?.length??0;
    if(!n)continue;
    if(!begin&&target.start<base+n){begin=node;b=target.start-base;}
    if(target.end<=base+n){finish=node;e=target.end-base;break;}
    base+=n;
  }
  if(!begin||!finish||b<0||e<0)return;
  const r=doc.createRange();r.setStart(begin,b);r.setEnd(finish,e);
  return r.toString()===offset.quote?r:undefined;
}
function fixedRects(range:Range,sheet:Element):PdfRect[]{
  const b=sheet.getBoundingClientRect();if(!b.width||!b.height)return [];
  const clamp=(n:number)=>Math.max(0,Math.min(1,n));
  const raw=Array.from(range.getClientRects()).filter(r=>r.width>0&&r.height>0);
  if(raw.length>150)return []; // Do not silently save only part of an exceptionally large selection.
  return raw.map(r=>{
    const x=clamp((r.left-b.left)/b.width),y=clamp((r.top-b.top)/b.height);
    return {x,y,w:clamp((r.right-b.left)/b.width)-x,h:clamp((r.bottom-b.top)/b.height)-y};
  }).filter(r=>r.w>0&&r.h>0);
}
const inside=(root:Element|null,range:Range):root is Element=>!!root&&root.contains(range.startContainer)&&root.contains(range.endContainer);
export function captureMark(book:Book,surface:HTMLElement,source:Input):MarkTarget|undefined{
  const {range,place}=source;
  const raw=range.toString();
  if(!raw.trim()||raw.length>5000||book.ext==='cbz')return;
  let anchor:MarkAnchor|undefined;
  const position:Position={...place};delete position.pdfRects;
  if(source.document!==surface.ownerDocument){
    const cfi=place.cfi;
    if(cfi?.startsWith('epubcfi(')&&cfi.length<5000)anchor={kind:'epub',cfi};
  }else if(book.ext==='pdf'){
    const flow=surface.querySelector('.pdf-reading-text:not([hidden])'),sheet=surface.querySelector('.pdf-sheet');
    if(!place.page)return;
    if(inside(flow,range)){
      const start=range.startContainer.nodeType===1?range.startContainer as Element:range.startContainer.parentElement;
      if(start?.closest('.pdf-reading-note'))return;
      const off=extractOffset(flow,range);if(off)anchor={kind:'flow',offset:off,page:place.page};
    }else if(sheet&&inside(sheet.querySelector('.textLayer'),range)){
      const rects=fixedRects(range,sheet);
      if(rects.length){anchor={kind:'pdf',page:place.page,rects};position.pdfRects=rects.slice(0,8);}
    }
  }else{
    const paper=surface.querySelector('.paper');
    if(inside(paper,range)){
      const off=extractOffset(paper,range);if(off)anchor={kind:'flow',offset:off};
    }
  }
  return anchor?{bookId:book.id,anchor,position,excerpt:raw.replace(/\s+/g,' ').trim().slice(0,420)}:undefined;
}
type Painted={registry:{set:(n:string,h:unknown)=>void;delete:(n:string)=>void};make:new(...r:Range[])=>unknown};
const textKeys=['luma-reader-highlight','luma-reader-note'] as const;
function paintEngine(doc:Document):Painted|undefined{
  const w=doc.defaultView as (Window&{CSS?:{highlights?:Painted['registry']};Highlight?:Painted['make']})|null;
  if(!w?.CSS?.highlights||!w.Highlight)return;
  if(!doc.getElementById('luma-mark-style')){
    const style=doc.createElement('style');style.id='luma-mark-style';
    style.textContent='::highlight(luma-reader-highlight){background-color:#e5b74470}::highlight(luma-reader-note){text-decoration:underline #597fe1 solid 2px}';
    doc.head?.append(style);
  }
  return {registry:w.CSS.highlights,make:w.Highlight};
}
export function readingMarks(args:{surface:HTMLElement;viewport:HTMLElement;position:()=>Position;highlightColor?:()=>string}){
  let id:string|undefined,loaded:ReadingMark[]=[],seq=0,tick=0,busy=false,lastPage:number|undefined;
  const docs=new Map<Document,RangeResolver>();
  const colorKeys=new Map<Document,Set<string>>();
  const listeners=new Set<()=>void>();
  function notify(){for(const fn of listeners)fn();}
  function wipe(doc:Document){const api=paintEngine(doc);for(const k of [...textKeys,...(colorKeys.get(doc)??[])])api?.registry.delete(k);colorKeys.delete(doc);}
  function kinds(doc:Document,items:{r:Range,m:ReadingMark}[]){
    const api=paintEngine(doc);if(!api)return;
    const legacy:Range[]=[],notes:Range[]=[],colored=new Map<string,Range[]>();
    for(const {r,m} of items){
      if(m.note)notes.push(r);
      if(!m.highlight)continue;
      const color=validHighlightColor(m.highlightColor);
      if(!color){legacy.push(r);continue;}
      const list=colored.get(color)??[];list.push(r);colored.set(color,list);
    }
    if(legacy.length)api.registry.set(textKeys[0],new api.make(...legacy));else api.registry.delete(textKeys[0]);
    if(notes.length)api.registry.set(textKeys[1],new api.make(...notes));else api.registry.delete(textKeys[1]);
    const next=new Set<string>(),styles:string[]=[];
    const paper=args.surface.style.getPropertyValue('--page'),ink=args.surface.style.getPropertyValue('--ink');
    for(const [color,ranges] of colored){
      const key=highlightKey(color);next.add(key);api.registry.set(key,new api.make(...ranges));
      const painted=highlightPaint(color,paper,ink);
      styles.push('::highlight('+key+'){background-color:'+painted.background+(painted.color?';color:'+painted.color:'')+(painted.edge?';text-decoration:underline '+painted.edge+' solid 1px':'')+'}');
    }
    for(const k of colorKeys.get(doc)??[])if(!next.has(k))api.registry.delete(k);
    colorKeys.set(doc,next);
    const style=doc.getElementById('luma-mark-style');
    const rules='::highlight(luma-reader-highlight){background-color:#e5b74470}::highlight(luma-reader-note){text-decoration:underline #597fe1 solid 2px}'+styles.join('');
    if(style&&style.textContent!==rules)style.textContent=rules;
  }
  const flowRoot=(mark:MarkAnchor)=>mark.kind==='flow'?
    args.surface.querySelector(mark.page?'.pdf-reading-text:not([hidden])':'.paper'):null;
  function paint(){
    const page=args.position().page;lastPage=page;
    const marks=loaded;
    const normal:{r:Range,m:ReadingMark}[]=[];
    for(const m of marks){
      const a=m.anchor;
      if(a.kind==='flow'&&(!a.page||a.page===page)){
        const root=flowRoot(a),r=root&&restoreOffset(root,a.offset);if(r)normal.push({r,m});
      }
    }
    kinds(document,normal);
    for(const [doc,resolve] of docs){
      if(!doc.defaultView?.frameElement?.isConnected){wipe(doc);docs.delete(doc);continue;}
      const chosen:{r:Range,m:ReadingMark}[]=[];
      for(const m of marks){
        if(m.anchor.kind!=='epub')continue;
        try{const r=resolve(m.anchor.cfi);if(r?.startContainer.isConnected)chosen.push({r,m});}catch{}
      }
      kinds(doc,chosen);
    }
    const sheet=args.surface.querySelector<HTMLElement>('.pdf-sheet');
    if(sheet){
      const values=marks.filter(m=>m.anchor.kind==='pdf'&&m.anchor.page===page);
      let layer=sheet.querySelector<HTMLElement>('.reader-mark-layer');
      if(!values.length){layer?.remove();return;}
      if(!layer){layer=document.createElement('div');layer.className='reader-mark-layer';layer.setAttribute('aria-hidden','true');sheet.append(layer);}
      const nodes:HTMLElement[]=[];
      for(const m of values){
        if(m.anchor.kind!=='pdf')continue;
        for(const r of m.anchor.rects){
          if(![r.x,r.y,r.h,r.w].every(n=>Number.isFinite(n)&&n>=0&&n<=1))continue;
          const node=document.createElement('i');
          node.className=(m.highlight?'has-highlight':'')+(m.note?' has-note':'');
          Object.assign(node.style,{left:r.x*100+'%',top:r.y*100+'%',width:r.w*100+'%',height:r.h*100+'%'});
          const paint=m.highlight?pdfHighlightPaint(m.highlightColor):undefined;if(paint){node.classList.add('has-color-highlight');node.style.setProperty('--mark-color',paint.background);node.style.setProperty('--mark-edge-light',paint.edgeLight);node.style.setProperty('--mark-edge-dark',paint.edgeDark);}
          nodes.push(node);
        }
      }
      layer.replaceChildren(...nodes);
    }
  }
  function refresh(){
    if(tick)return;
    tick=requestAnimationFrame(()=>{tick=0;paint();});
  }
  const observer=new MutationObserver(items=>{
    if(items.some(x=>{
      if(x.target instanceof Element&&x.target.closest('.reader-mark-layer'))return false;
      return [...x.addedNodes,...x.removedNodes].some(n=>!(n instanceof Element&&n.matches('.reader-mark-layer')));
    }))refresh();
  });
  observer.observe(args.surface,{childList:true,subtree:true});
  function clear(){
    ++seq;id=undefined;loaded=[];busy=false;
    for(const doc of docs.keys())wipe(doc);docs.clear();
    wipe(document);refresh();notify();
  }
  async function activate(book:Book){
    id=book.id;const v=++seq;loaded=[];busy=true;notify();
    try{const found=await loadMarks(book.id);if(v===seq)loaded=found;}
    catch{if(v===seq)loaded=[];}
    finally{if(v===seq){busy=false;notify();refresh();}}
  }
  const match=(target:MarkTarget)=>loaded.find(m=>m.bookId===target.bookId&&sameMarkAnchor(m.anchor,target.anchor));
  async function edit(target:MarkTarget,change:{highlight?:boolean;note?:string}){
    if(busy||id!==target.bookId)throw new Error('The source book is not ready.');
    const old=match(target),now=Date.now(),v=seq;
    if(!old&&loaded.length>=3000)throw new Error('This book’s mark limit has been reached.');
    const entry:ReadingMark={...target,id:old?.id??crypto.randomUUID(),created:old?.created??now,updated:now,
      highlight:change.highlight??old?.highlight??false,note:(change.note??old?.note??'').trim().slice(0,4000)};
    const color=markHighlightColor(old,change.highlight,args.highlightColor?.());
    if(color)entry.highlightColor=color;
    const remove=!entry.highlight&&!entry.note;
    await writeMark(entry,remove);
    if(v===seq){
      loaded=loaded.filter(m=>m.id!==entry.id);
      if(!remove)loaded.push(entry);notify();refresh();
    }
    return entry;
  }
  function reveal(m:ReadingMark){
    if(m.anchor.kind!=='flow')return;
    const root=flowRoot(m.anchor),r=root&&restoreOffset(root,m.anchor.offset);
    if(r){
      const box=r.getBoundingClientRect(),outer=args.viewport.getBoundingClientRect();
      args.viewport.scrollTop+=box.top-outer.top-60;
    }
  }
  return {activate,clear,refresh,positionChanged:()=>{if(lastPage!==args.position().page)refresh();},match,edit,reveal,list:()=>[...loaded].sort((a,b)=>b.updated-a.updated),pending:()=>busy,
    subscribe:(fn:()=>void)=>{listeners.add(fn);return()=>listeners.delete(fn);},
    bind:(doc:Document,resolver?:RangeResolver)=>{if(resolver){docs.set(doc,resolver);refresh();}},
  };
}
export type MarksUI=ReturnType<typeof readingMarks>;

