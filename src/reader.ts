import {formatChapters,preserveChapterOffsets} from './chapter-layout.mjs';
import {adjustWideApostrophes} from './epub-apostrophe-fallback.mjs';
import {markLatinProse} from './epub-prose-spacing.mjs';
import {pagePreviewReader,type PagePreview} from './epub-page-preview';
import {pageZoom} from './epub-page-zoom';
import type { RangeResolver } from './annotations';
import type {EpubLabel} from './epub-reading';
import {sourcePageMap} from './epub-source-pages';
import DOMPurify from 'dompurify';
import type { Position } from './store';
import { ebookTheme,type Theme } from './themes';
export const labels:Record<string,string>={epub:'EPUB',pdf:'PDF',mobi:'MOBI',azw3:'AZW3',fb2:'FB2',cbz:'CBZ',txt:'TXT',md:'Markdown',html:'HTML',docx:'DOCX'};
const extensions = (s:string) => s.toLowerCase().split('.').pop() || '';
export function format(name:string){const ext=extensions(name);return ext==='htm'?'html':ext;}
const mobiTypes=['mobi','azw3'];
const foliateTypes=['epub','mobi','azw3','fb2','cbz'];
const textTypes=['txt','md','html','fb2'];
const archiveTypes=['epub','cbz','docx'];
const MiB=1024*1024;
function fail(text:string):never{throw new Error(text);}
function t(v:Uint8Array){return new TextDecoder().decode(v);}
async function validateZip(file:Blob,ext:string){
  const bufEnd=Math.max(0,file.size-65557);
  const fileTail=await file.slice(bufEnd).arrayBuffer();
  const tail=new DataView(fileTail);
  let end=-1;
  for(let i=tail.byteLength-22;i>=0;i--){
    if(tail.getUint32(i,true)===0x06054b50 && i+22+tail.getUint16(i+20,true)===tail.byteLength){end=i;break;}
  }
  if(end<0 || tail.getUint16(end+4,true)!==0 || tail.getUint16(end+6,true)!==0)
    fail('This archive looks damaged or is split into multiple files.');
  const total=tail.getUint16(end+10,true);
  const length=tail.getUint32(end+12,true);
  const start=tail.getUint32(end+16,true);
  if(!total || total>20000 || length>4*MiB || start+length>file.size)
    fail('This archive is larger or more complex than this reader supports.');
  const bytes=await file.slice(start,start+length).arrayBuffer();
  const cv=new DataView(bytes);
  const names=new Set<string>();
  let at=0, expanded=0;
  for(let i=0;i<total;i++){
    if(at+46>cv.byteLength || cv.getUint32(at,true)!==0x02014b50)
      fail('This archive contains an invalid directory.');
    if(cv.getUint16(at+8,true)&1) fail('Encrypted or password-protected archives are not supported.');
    const size=cv.getUint32(at+24,true);
    expanded+=size;
    if(size>80*MiB || expanded>320*MiB)
      fail('This book expands beyond the reader’s safety limit.');
    const nl=cv.getUint16(at+28,true), xl=cv.getUint16(at+30,true), cl=cv.getUint16(at+32,true);
    if(nl<1 || at+46+nl+xl+cl>cv.byteLength) fail('This archive contains an invalid entry.');
    const name=t(new Uint8Array(bytes,at+46,nl)).replaceAll('\\','/');
    if(name.startsWith('/') || name.split('/').includes('..')) fail('This archive has unsupported file paths.');
    names.add(name); at+=46+nl+xl+cl;
  }
  if(ext==='epub'&&!names.has('META-INF/container.xml')) fail('The file is not a valid EPUB.');
  if(ext==='docx'&&!names.has('word/document.xml')) fail('The file is not a valid DOCX.');
  if(ext==='cbz'&&![...names].some(x=>/\.(jpe?g|png|webp|gif|avif)$/i.test(x))) fail('No supported comic images were found.');
}
export async function validate(file:File,ext:string){
  if(!labels[ext]) fail('This file type is not supported.');
  if(!file.size) fail('This file is empty.');
  if(mobiTypes.includes(ext)&&file.size>320*MiB) fail('This Kindle file exceeds the 320 MB in-memory limit.');
  if(textTypes.includes(ext)&&file.size>(ext==='html'?12:48)*MiB) fail('This document exceeds the text parser’s memory limit.');
  if(ext==='docx'&&file.size>320*MiB) fail('This Word document exceeds the 320 MB in-memory limit.');
  if(archiveTypes.includes(ext)) return validateZip(file,ext);
  if(ext==='pdf'){
    if(!t(new Uint8Array(await file.slice(0,1024).arrayBuffer())).includes('%PDF-')) fail('This file is not a PDF.');
  }
  if(mobiTypes.includes(ext)){
    const probe=await file.slice(0,86).arrayBuffer();
    if(probe.byteLength<86||t(new Uint8Array(probe,60,8))!=='BOOKMOBI') fail('This is not a valid MOBI or AZW3 ebook.');
    const record=new DataView(probe).getUint32(78);
    const first=await file.slice(record,record+40).arrayBuffer();
    if(first.byteLength!==40||t(new Uint8Array(first,16,4))!=='MOBI') fail('The ebook header could not be read.');
    if(new DataView(first).getUint16(12)!==0) fail('This ebook is encrypted. Open a DRM-free copy.');
    if(ext==='azw3' && new DataView(first).getUint32(36)!==8)
      fail('This file does not contain a standalone Kindle KF8 (AZW3) book.');
  }
  if(ext==='fb2'){
    const ps=new DOMParser().parseFromString(await file.text(),'application/xml');
    if(ps.documentElement.localName!=='FictionBook'||ps.querySelector('parsererror')) fail('This file is not a valid FictionBook (FB2).');
  }
}

const contentCSP = "default-src 'none'; script-src 'none'; style-src 'unsafe-inline' blob:; img-src data: blob:; font-src data: blob:; connect-src 'none'; media-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none'; object-src 'none'";
const risky=['script','frame','iframe','embed','object','form','input','button','base','meta','video','audio','source','foreignObject','animate','set'];
const opts = { FORBID_TAGS:risky, FORBID_ATTR:['srcset','ping','action','formaction','background'], ALLOW_UNKNOWN_PROTOCOLS:false };
DOMPurify.addHook('uponSanitizeAttribute', (_node, val) => {
  const attr=val.attrName.toLowerCase(), text=val.attrValue.trim();
  if(attr==='src' || attr==='poster'){
    if(!/^(blob:|data:image\/(?:png|jpe?g|gif|webp|avif|svg\+xml)[;,])/i.test(text)) val.keepAttr=false;
    else if(text.startsWith('blob:')) val.forceKeepAttr=true;
  }
  if(attr==='xlink:href'){
    if(text.startsWith('blob:')) val.forceKeepAttr=true;
    else if(!text.startsWith('#')) val.keepAttr=false;
  }
  if(attr==='href'){
    if(/^(?:https?:|\/\/|mailto:|tel:|javascript:|data:)/i.test(text)) val.keepAttr=false;
    else if(text.startsWith('blob:')) val.forceKeepAttr=true;
  }
});
class Superseded extends Error {}
export type Host={
  surface:HTMLElement;
  viewport:HTMLElement;
  position:(position:Position)=>void;
  alive:()=>boolean;
  theme:()=>Theme;
  originalPdf:()=>boolean;
  readingView:()=>boolean;
  fit:()=>{fit:'page'|'width';zoom:number};
  ebookLocation?:(label:EpubLabel)=>void;
  initialPdfPage?:{page:number;editionId:string};
  initialPdfPageResult?:(accepted:boolean)=>void;
  onSource?:(doc:Document, frame?:Element, getRangePlace?:(r:Range)=>Position,resolveMark?:RangeResolver)=>void;
};
export type View={
  prev:()=>void|Promise<unknown>;
  next:()=>void|Promise<unknown>;
  seek:(p:number)=>void|Promise<unknown>;
  destroy:()=>void;
  recolor?:()=>void;
  readLayout?:()=>void;
  atEnd?:()=>boolean;
  gotoSourcePage?:(n:number)=>Promise<boolean>;
  previewPageFlip?:(value:number,signal:AbortSignal)=>Promise<PagePreview|undefined>;
  reframe?:()=>void;
  pages?:number;
  paginated?:boolean;
  rtl?:boolean;
};
const clamp=(n:number,lo:number,hi:number)=>Math.min(hi,Math.max(lo,n));
function check(host:Host){if(!host.alive()) throw new Superseded();}

async function documentReader(file:File,ext:string,pos:Position,host:Host):Promise<View>{
  const paper=document.createElement('article'); paper.className='paper';
  if(ext==='txt'){
    const pre=document.createElement('div'); pre.style.whiteSpace='pre-wrap'; pre.textContent=await file.text(); paper.append(pre);
  }else{
    let html:string;
    if(ext==='docx'){
      const mammoth=await import('mammoth');
      html=(await mammoth.convertToHtml({arrayBuffer:await file.arrayBuffer()},{externalFileAccess:false})).value;
    } else if(ext==='md'){
      const { marked }=await import('marked'); html=await marked.parse(await file.text(),{gfm:true});
    } else html=await file.text();
    paper.innerHTML=DOMPurify.sanitize(html,{...opts,FORBID_TAGS:[...risky,'style','link'],FORBID_ATTR:[...opts.FORBID_ATTR,'style']});
    paper.addEventListener('click',e=>{if((e.target as Element).closest('a'))e.preventDefault();});
  }
  if(!paper.textContent?.trim()&&!paper.querySelector('img')) fail('No readable content was found.');
  check(host); host.surface.className='surface mode-document'; host.surface.replaceChildren(paper);
  host.onSource?.(document);
  const range=()=>Math.max(0,host.viewport.scrollHeight-host.viewport.clientHeight);
  const progress=()=>host.position({fraction:range()===0?1:host.viewport.scrollTop/range()});
  const go=(p:number)=>{host.viewport.scrollTop=clamp(p,0,1)*range();progress();};
  host.viewport.addEventListener('scroll',progress,{passive:true});
  go(pos.fraction??0);
  return {prev:()=>{host.viewport.scrollTop-=host.viewport.clientHeight*.83;},next:()=>{host.viewport.scrollTop+=host.viewport.clientHeight*.83;},seek:go,destroy:()=>host.viewport.removeEventListener('scroll',progress)};
}

const codeKeyboards=new WeakSet<Document>();
function bindCodeKeyboardPan(doc:Document){
  if(codeKeyboards.has(doc))return;codeKeyboards.add(doc);
  // Native overflow remains in charge of touch; only focus-scoped keys pan here.
  doc.addEventListener('keydown',e=>{
    if(e.defaultPrevented||e.altKey||e.ctrlKey||e.metaKey||e.shiftKey||
       !['ArrowLeft','ArrowRight'].includes(e.key))return;
    const target=e.target as Element|null,code=target?.nodeType===1?target.closest<HTMLElement>('pre.luma-code'):null;
    if(!code||code.scrollWidth-code.clientWidth<7||doc.getSelection()?.toString())return;
    e.preventDefault();e.stopPropagation();
    code.scrollBy({left:e.key==='ArrowLeft'?-32:32,behavior:'instant'});
  },{capture:true});
}
// A zero-sized marker may be inside the leading spread while all readable
// content belongs to the next. Require painted text or a decoded artwork
// rect clipped by the actual reader viewport and chapter frame.
function sourceContent(view:any,host:Host,pages:ReturnType<typeof sourcePageMap>,page:number){
  const href=pages?.href(page);
  if(!href||!host.alive())return;
  const path=href.split('#')[0],outer=host.viewport.getBoundingClientRect();
  try{
    for(const chapter of view.renderer?.getContents?.()??[]){
      if(view.book?.sections?.[chapter.index]?.id!==path)continue;
      const doc=chapter.doc as Document,marker=doc?.getElementById('page-'+page);
      const frame=doc?.defaultView?.frameElement as HTMLElement|null,fr=frame?.getBoundingClientRect();
      if(!marker||marker.getAttribute('role')!=='doc-pagebreak'||!doc.body||!fr||!frame||
        fr.width<=0||fr.height<=0)continue;
      const sx=frame.clientWidth>0?fr.width/frame.clientWidth:1,sy=frame.clientHeight>0?fr.height/frame.clientHeight:1;
      const visible=(rects:DOMRectList)=>Array.from(rects).some(r=>
        Math.min(innerWidth,outer.right,fr.right,fr.left+r.right*sx)-
          Math.max(0,outer.left,fr.left,fr.left+r.left*sx)>4&&
        Math.min(innerHeight,outer.bottom,fr.bottom,fr.top+r.bottom*sy)-
          Math.max(0,outer.top,fr.top,fr.top+r.top*sy)>4);
      const walker=doc.createTreeWalker(doc.body,NodeFilter.SHOW_ELEMENT|NodeFilter.SHOW_TEXT);
      walker.currentNode=marker;let first:Range|undefined;
      for(let i=0;i<20000;i++){
        const node=walker.nextNode();
        if(!node||node.nodeType===1&&(node as Element).getAttribute('role')==='doc-pagebreak')break;
        const el=node.nodeType===1?node as Element:node.parentElement;
        if(!el||/^(SCRIPT|STYLE|NOSCRIPT)$/.test(el.tagName)||el.closest('figure.luma-facsimile figcaption'))continue;
        const style=doc.defaultView!.getComputedStyle(el);
        if(style.display==='none'||style.visibility!=='visible'||Number(style.opacity)===0)continue;
        let anchor:Range,rects:DOMRectList;
        if(node.nodeType===3){
          const text=node as Text,start=text.data.search(/\S/);if(start<0)continue;
          const full=doc.createRange();full.selectNodeContents(text);rects=full.getClientRects();
          anchor=doc.createRange();anchor.setStart(text,start);anchor.setEnd(text,Math.min(text.length,start+24));
        }else if(el.localName==='img'&&(el as HTMLImageElement).complete&&(el as HTMLImageElement).naturalWidth>0){
          rects=el.getClientRects();anchor=doc.createRange();anchor.selectNode(el);
        }else continue;
        if(!first&&Array.from(anchor.getClientRects()).some(r=>r.width>0&&r.height>0))first=anchor;
        if(visible(rects))return {index:chapter.index as number,first,visible:true};
      }
      return {index:chapter.index as number,first,visible:false};
    }
  }catch{}
}
function sourceAnchorInRange(range:Range|undefined,pages:ReturnType<typeof sourcePageMap>,preferred:number|undefined,view:any,host:Host){
  if(!range||!pages)return;
  try{
    const doc=range.startContainer.ownerDocument;if(!doc)return;
    let before:number|undefined;
    const visible:number[]=[];
    for(const node of doc.querySelectorAll('[id^="page-"][role="doc-pagebreak"]')){
      const match=/^page-([1-9][0-9]*)$/.exec(node.id),page=match?Number(match[1]):0;
      if(!pages.href(page))continue;
      const side=range.comparePoint(node,0);
      if(side<0)before=page;else if(side===0)visible.push(page);
    }
    const candidates=[preferred,before,...visible].filter((n):n is number=>n!==undefined);
    for(const page of new Set(candidates)){
      if(sourceContent(view,host,pages,page)?.visible)return {page,total:pages.total};
    }
  }catch{}
}
async function alignSourceContent(view:any,host:Host,pages:ReturnType<typeof sourcePageMap>,page:number){
  let target=sourceContent(view,host,pages,page);
  for(let i=0;i<12&&host.alive()&&!target?.first&&!target?.visible;i++){
    await new Promise<void>(resolve=>requestAnimationFrame(()=>resolve()));
    target=sourceContent(view,host,pages,page);
  }
  if(!host.alive())return false;
  if(target?.visible)return true;
  if(!target?.first)return false;
  const cfi=view.getCFI(target.index,target.first);
  if(typeof cfi!=='string'||!cfi.startsWith('epubcfi(')||cfi.length>4096)return false;
  await view.goTo(cfi);
  for(let i=0;i<12&&host.alive();i++){
    if(sourceContent(view,host,pages,page)?.visible)return true;
    await new Promise<void>(resolve=>requestAnimationFrame(()=>resolve()));
  }
  return false;
}
async function foliate(file:File,pos:Position,host:Host,epub=false):Promise<View>{
  const { makeBook }=await import('foliate-js/view.js');
  const book=await makeBook(file);
  if(!book.sections?.length) fail('No readable chapters or pages were found.');
  const sourcePages=epub?sourcePageMap(book):undefined;
  // The parser rewrites embedded assets to blob URLs. Sanitize each section
  // again before assigning it to Foliate’s script-disabled iframe.
  const local=new Map<any,Promise<string>>(),zoom=pageZoom();
  for(const section of book.sections){
    const original=section.load.bind(section);
    const unload=section.unload?.bind(section);
    section.load=()=>{
      if(!local.has(section)){
        local.set(section,(async()=>{
          const url=await original();
          if(typeof url!=='string'||!url.startsWith('blob:')) fail('An ebook section could not be loaded locally.');
          const res=await fetch(url);
          const raw=await res.text();
          const clean=DOMPurify.sanitize(raw,{...opts,WHOLE_DOCUMENT:true,ADD_TAGS:['link']});
          const csp='<meta http-equiv="Content-Security-Policy" content="'+contentCSP+'">';
          const withCsp=/<head\b[^>]*>/i.test(clean)?clean.replace(/<head\b[^>]*>/i,x=>x+csp):csp+clean;
          return URL.createObjectURL(new Blob([withCsp],{type:'text/html;charset=utf-8'}));
        })());
      }
      return local.get(section);
    };
    section.unload=()=>{
      local.get(section)?.then(URL.revokeObjectURL).catch(()=>{});
      local.delete(section); unload?.();
    };
    // Never create media-overlay audio from an imported file.
    delete section.mediaOverlay;
  }
  check(host);
  const view=document.createElement('foliate-view') as any;
  host.surface.className='surface mode-book';
  // Preserve the decoded outgoing sheet until the next batch is positioned.
  const bridge=host.surface.querySelector(':scope > [data-section-bridge]');
  if(bridge)host.surface.insertBefore(view,bridge);else host.surface.replaceChildren(view);
  view.addEventListener('external-link',(ev:Event)=>ev.preventDefault());
  let fixedPage=0;
  let initialized=false;
  let preferredSourcePage=host.initialPdfPage?.page;
  let lastPosition:Position|undefined,suppressPosition=false;
  const fixed=book.rendition?.layout==='pre-paginated';
  view.addEventListener('load',(ev:CustomEvent)=>{
    fixedPage=ev.detail.index;
    if(fixed) host.position({page:fixedPage+1,fraction:book.sections.length>1?fixedPage/(book.sections.length-1):1});
    const source=ev.detail.doc as Document,index=ev.detail.index as number;
    if(!fixed){formatChapters(source);markLatinProse(source);void adjustWideApostrophes(source).catch(()=>{});}
    zoom.attach(source);
    if(epub)bindCodeKeyboardPan(source);
    const resolveMark:RangeResolver=cfi=>{
      const pos=view.resolveCFI(cfi);
      if(pos?.index!==index||typeof pos.anchor!=='function')return;
      const result=pos.anchor(source);
      if(result&&typeof result.getClientRects==='function'&&result.startContainer)return result as Range;
    };
    host.onSource?.(source,source.defaultView?.frameElement??undefined,range=>({cfi:view.getCFI(index,range),...(fixed?{page:index+1}:{})}),resolveMark);
  });
  // Foliate creates one header slot per displayed page, including after reflow.
  const syncSpread=()=>{
    const spread=!fixed&&view.renderer?.heads?.length===2;
    if(view.hasAttribute('data-spread')!==spread)view.toggleAttribute('data-spread',spread);
  };
  view.addEventListener('relocate',(ev:CustomEvent)=>{
    syncSpread();
    if(!fixed){
      const source=sourcePages?.locate(ev.detail.pageItem,ev.detail.section?.current);
      if(epub)host.ebookLocation?.({page:ev.detail.pageItem?.label,chapter:ev.detail.tocItem?.label,source});
      const anchor=sourceAnchorInRange(ev.detail.range,sourcePages,preferredSourcePage,view,host);
      if(initialized&&!suppressPosition&&preferredSourcePage!==undefined&&anchor?.page!==preferredSourcePage)preferredSourcePage=undefined;
      lastPosition={cfi:ev.detail.cfi,fraction:ev.detail.fraction??0,...(anchor?{sourcePage:anchor.page,sourceTotal:anchor.total}:{})};
      if(!suppressPosition)host.position(lastPosition);
    }
  });
  const recolor=()=>{if(!fixed)view.renderer?.setStyles?.(ebookTheme(host.theme()));};
  if(!fixed&&epub)preserveChapterOffsets(view);
  await view.open(book);
  if(epub&&!fixed)view.renderer?.setAttribute('data-luma-epub-turn','');
  recolor();
  const requested=host.initialPdfPage;
  const sourceHref=requested&&book.metadata?.identifier==='urn:luma:pdf:'+requested.editionId
    ?sourcePages?.href(requested.page):undefined;
  preferredSourcePage=sourceHref?requested?.page:pos.sourcePage;
  const localLocation=fixed?Math.max(0,(pos.page??1)-1):pos.cfi;
  async function restoreLocal(){
    await view.init({lastLocation:localLocation,showTextStart:true});
    if(!pos.cfi&&pos.page===undefined&&Number.isFinite(pos.fraction)&&pos.fraction!>0){
      if(fixed)await view.goTo(Math.round(clamp(pos.fraction!,0,1)*(book.sections.length-1)));
      else await view.goToFraction(clamp(pos.fraction!,0,.999999));
    }
  }
  function actualTarget(page:number):Position|undefined{
    if(!sourcePages||!sourceContent(view,host,sourcePages,page)?.visible)return;
    const cfi=view.lastLocation?.cfi??lastPosition?.cfi;
    if(typeof cfi!=='string'||!cfi.startsWith('epubcfi(')||cfi.length>4096)return;
    return {...lastPosition,cfi,fraction:view.lastLocation?.fraction??lastPosition?.fraction??0,
      sourcePage:page,sourceTotal:sourcePages.total};
  }
  if(requested&&sourceHref){
    suppressPosition=true;
    try{
      let accepted:Position|undefined;
      try{
        await view.init({lastLocation:sourceHref,showTextStart:true});
        accepted=await alignSourceContent(view,host,sourcePages,requested.page)?actualTarget(requested.page):undefined;
      }catch{}
      if(accepted){lastPosition=accepted;host.initialPdfPageResult?.(true);}
      else{
        preferredSourcePage=pos.sourcePage;await restoreLocal();host.initialPdfPageResult?.(false);
      }
    }finally{suppressPosition=false;}
    if(lastPosition&&host.alive())host.position(lastPosition);
  }else{
    if(requested)host.initialPdfPageResult?.(false);
    await restoreLocal();
  }
  syncSpread();
  const spreadObserver=new ResizeObserver(syncSpread);
  spreadObserver.observe(view);
  initialized=true;
  return {prev:()=>view.prev(),next:()=>view.next(),seek:p=>{
    if(!initialized)return;
    return fixed?view.goTo(Math.round(clamp(p,0,1)*(book.sections.length-1))):view.goToFraction(clamp(p,0,.999999));
  },atEnd:()=>!!view.renderer?.atEnd,previewPageFlip:epub?pagePreviewReader(book,fixed,sourcePages):undefined,gotoSourcePage:sourcePages?async n=>{
    const href=sourcePages.href(n);
    if(!href||!host.alive())return false;
    const before=lastPosition,prior=preferredSourcePage;
    let accepted:Position|undefined;
    suppressPosition=true;preferredSourcePage=n;
    try{
      try{
        await view.goTo(href);
        accepted=await alignSourceContent(view,host,sourcePages,n)?actualTarget(n):undefined;
      }catch{}
      if(!accepted&&host.alive()){
        preferredSourcePage=prior;
        if(before?.cfi){
          try{
            if(!await view.goTo(before.cfi))throw Error('Previous location unavailable');
          }catch{throw Error('Could not return to the previous visible location. Your saved place was kept.');}
        }
        lastPosition=before;
      }
    }finally{suppressPosition=false;}
    if(!accepted||!host.alive())return false;
    lastPosition=accepted;host.position(accepted);
    return true;
  }:undefined,pages:fixed?book.sections.length:undefined,paginated:true,rtl:book.dir==='rtl',recolor,destroy:()=>{
    spreadObserver.disconnect();zoom.destroy();view.close(); book.destroy?.();
    for(const p of local.values()) p.then(URL.revokeObjectURL).catch(()=>{});
    local.clear();
  }};
}

export async function mount(file:File,ext:string,pos:Position,host:Host):Promise<View>{
  if(ext==='pdf')throw Error('A converted EPUB is required to read this book.');
  if(foliateTypes.includes(ext))return foliate(file,pos,host,ext==='epub');
  return documentReader(file,ext,pos,host);
}
