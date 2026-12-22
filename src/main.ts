import {backupImported,setupBackup} from './backup';
import {scoped} from './shelf';
import {keepDictionaryOnDevice} from './dictionary-cache';
import {pdfReimportDialog} from './pdf-reimport-dialog';
import {decidePdfCopy,inspectPdfCopy,isPdfCopyKey,pdfConversionRevision,pdfCopyShelfBadges} from './pdf-reimport';
import {bindEpubPageFlip} from './epub-page-flip';
import {canOpenPageFlip} from './epub-edge-tap';
import {createEpubSwipe,epubFooter,type EpubLabel} from './epub-reading';
import {liftEpubCorner} from './epub-page-curl';
import {captureEpubOutgoing,type OutgoingPage} from './epub-outgoing-slide';
import {epubRustle} from './epub-rustle';
import {watchEdition,bookEditionStatus,originalId,ensureEdition,stopEdition,chosenEdition,preferEdition} from './auto-epub';
import {isEdition,editionBook,editionId,findBook} from './store';
import {assertConverting,whileConverting} from './epub-abort';
import type { ImportedPdf as PdfImportWork } from './pdf-book-import-types';
import {coverGallery} from './covers';
import {shelfTitle} from './bookshelf';
import {followMobileViewport} from './reader-viewport';
import {canNavigateFrom,isRightEdge,touchTurn} from './reader-gestures';
import { themes,isTheme,type ThemeName } from './themes';
import { wordUI } from './word-ui';
import { readingMarks,type RangeResolver } from './annotations';
import { originalPdfFile,originalPdfKeys,saveOriginalPdf,allBooks,bookFile,saveBook,updateBook,removeBook,type Book,type Position } from './store';
import { labels,format,validate,mount,type View } from './reader';
const $=<T extends HTMLElement=HTMLElement>(id:string)=>document.getElementById(id) as T;
const app=$('app'), content=$('content'), surface=$('surface'), empty=$('empty'), controls=$('controls');
followMobileViewport(app);
const query=$<HTMLInputElement>('query'), seek=$<HTMLInputElement>('seek'), files=$<HTMLInputElement>('files');
const previous=$<HTMLButtonElement>('prev'), next=$<HTMLButtonElement>('next');
const library=$('books'), status=$('state'), toast=$('toast');
const pdfChoice=pdfReimportDialog($<HTMLDialogElement>('pdf-import-choice'));
const pdfSourceChooser=$<HTMLInputElement>('pdf-original-source-chooser');
type PdfReimportTarget={selected:Book; retained?:Book; expectedKey?:string};
let requestedPdfSource:PdfReimportTarget|undefined;
const missingPdfOriginals=new Set<string>();
const appearance=$<HTMLDetailsElement>('appearance'), original=$<HTMLInputElement>('pdf-original');
const themeKey='book-reader-theme', originalKey='book-reader-pdf-original';
const readingView=$<HTMLInputElement>('pdf-reading-view'),fontSize=$<HTMLInputElement>('pdf-text-size');
let readingViewOn=false, textSize=19;
try{
  readingViewOn=localStorage.getItem('book-reader-pdf-reading-view')==='true';
  const saved=Number(localStorage.getItem('book-reader-pdf-text-size'));
  if(Number.isInteger(saved)&&saved>=16&&saved<=30)textSize=saved;
}catch{}
readingView.checked=readingViewOn;
fontSize.value=String(textSize);
$('pdf-text-size-label').hidden=!readingViewOn;
content.style.setProperty('--pdf-reading-font',textSize+'px');
readingView.onchange=()=>{
  readingViewOn=readingView.checked;
  try{localStorage.setItem('book-reader-pdf-reading-view',String(readingViewOn));}catch{}
  $('pdf-text-size-label').hidden=!readingViewOn;
  dict.reset();
  view?.readLayout?.();
};
fontSize.oninput=()=>{
  textSize=Number(fontSize.value);
  try{localStorage.setItem('book-reader-pdf-text-size',String(textSize));}catch{}
  content.style.setProperty('--pdf-reading-font',textSize+'px');
  content.dispatchEvent(new Event('scroll'));
};
const fitField=$<HTMLSelectElement>('pdf-fit-mode'),zoomField=$<HTMLInputElement>('pdf-zoom');
const progress=$<HTMLDetailsElement>('progress');
const footerTrigger=$('position-summary');
const epubJump=bindEpubPageFlip($('epub-jump'),footerTrigger,()=>{epubMenuDismissedUntil=performance.now()+515;});
const pageNumber=$<HTMLInputElement>('page-number');
let fit:'page'|'width'='page',zoom=1;
try{
  if(localStorage.getItem('book-reader-pdf-fit-v1')==='width')fit='width';
  const v=Number(localStorage.getItem('book-reader-pdf-zoom-v1'));if(v>=.75&&v<=2.2)zoom=v;
}catch{}
fitField.value=fit;zoomField.value=String(zoom*100);$('pdf-zoom-value').textContent=Math.round(zoom*100)+'%';
fitField.onchange=()=>{
  fit=fitField.value==='width'?'width':'page';
  try{localStorage.setItem('book-reader-pdf-fit-v1',fit);}catch{}
  dict.reset();view?.reframe?.();
};
zoomField.oninput=()=>{$('pdf-zoom-value').textContent=zoomField.value+'%';};
zoomField.onchange=()=>{
  zoom=Number(zoomField.value)/100;
  try{localStorage.setItem('book-reader-pdf-zoom-v1',String(zoom));}catch{}
  dict.reset();view?.reframe?.();
};
let palette:ThemeName='light', originalPdf=false;
try{const stored=localStorage.getItem(themeKey);if(isTheme(stored))palette=stored;originalPdf=localStorage.getItem(originalKey)==='true';}catch{}
let books:Book[]=[];
let originals=new Set<string>();
const sessionKey=scoped('luma-last-book-v1');
function rememberReader(book?:Book){
  try{
    if(book)localStorage.setItem(sessionKey,book.id);
    else localStorage.removeItem(sessionKey);
  }catch{}
}
function flushPosition(){
  if(!storeTimer)return;
  clearTimeout(storeTimer);storeTimer=0;
  if(persisted&&current&&!visitingPassage){
    void updateBook(current).catch(()=>flash('Could not save your reading position in this browser.'));
  }
}
window.addEventListener('pagehide',flushPosition);
document.addEventListener('visibilitychange',()=>{if(document.hidden)flushPosition();});

let current:Book|undefined;
let position:Position = {};
let epubLabel:EpubLabel={},epubMenuDismissedUntil=0;
let view:View|undefined;
let opening=0;
let persisted=false, visitingPassage=false;
let toastTimer=0, storeTimer=0, dragging=0;
let fileBusy=false;
let pdfImport:PdfImportWork|undefined;
let temporaryEpub:{book:Book;file:File;source?:File;saving:boolean;downloadUrl?:string;downloadStarted?:number}|undefined;
const covers=coverGallery(library,()=>fileBusy||!!current&&controls.hidden);
const motion=matchMedia('(prefers-reduced-motion: reduce)');
const rustle=epubRustle($<HTMLInputElement>('epub-rustle'),motion);
type Direction='prev'|'next';
type Command={direction:Direction}|{fraction:number}|{sourcePage:number};
let navigation:Command[]=[], draining:View|undefined, turnElement:HTMLElement|undefined, turnOverlay:HTMLElement|undefined, animation:Animation[]=[];
let warmTimer=0,warmPage:{key:string;page:OutgoingPage}|undefined;
let committedEpub:{view:View;before:Position;direction:Direction;outgoing?:OutgoingPage;played:boolean}|undefined;
const didMove=(a:Position,b:Position)=>a.page!==b.page||a.cfi!==b.cfi||Math.abs((a.fraction??0)-(b.fraction??0))>1e-8;
function warmKey(){
  const r=surface.getBoundingClientRect();
  return [current?.id,position.cfi,position.page,position.fraction,palette,Math.round(r.width),Math.round(r.height)].join('|');
}
function clearWarm(){
  clearTimeout(warmTimer);warmTimer=0;
  warmPage?.page.dispose();warmPage=undefined;
}
function scheduleWarm(){
  if(current?.ext!=='epub'||motion.matches||controls.hidden||!view||document.hidden||activeEpubScale()){clearWarm();return;}
  const key=warmKey();
  if(warmPage?.key===key)return;
  clearWarm();
  warmTimer=window.setTimeout(()=>{
    warmTimer=0;
    if(key!==warmKey()||motion.matches||document.hidden||!view||activeEpubScale())return;
    const page=captureEpubOutgoing(surface);if(page)warmPage={key,page};
  },65);
}
function takeWarm(){
  const old=warmPage;
  warmPage=undefined;clearTimeout(warmTimer);warmTimer=0;
  if(!activeEpubScale()&&old?.key===warmKey()&&old.page.ready())return old.page;
  old?.page.dispose();
}

const marks=readingMarks({surface,viewport:content,position:()=>position});
const dict=wordUI({surface,viewport:content,marks,button:$('dictionary'),libraryButton:$('library-dictionary'),current:()=>current,position:()=>position,book:id=>books.find(b=>b.id===originalId(id)),openAt:jumpTo});
$('reading-notes').onclick=()=>dict.showMarks();
const shortBytes=(b:number)=>b>=1024*1024?(b/(1024*1024)).toFixed(1)+' MB':Math.max(1,Math.round(b/1024))+' KB';
const statusText=(text:string)=>{status.textContent=text;status.hidden=!text;};
function flash(text:string){
  clearTimeout(toastTimer); toast.textContent=text; toast.hidden=false;
  toastTimer=window.setTimeout(()=>toast.hidden=true,6500);
}
function readPosition(pos:Position){
  const early=committedEpub;
  position=pos;dict.refresh();marks.positionChanged();
  if(early&&!early.played&&early.view===view&&didMove(early.before,pos)){
    early.played=true;
    if(!navigation.length)turn(early.direction,early.view,early.outgoing);
    else early.outgoing?.dispose();
  }
  scheduleWarm();
  if(current&&!visitingPassage) current.pos=pos;
  if(document.activeElement!==seek) seek.value=String(Math.round((pos.fraction??0)*100));
  if(current?.ext==='epub'){
    const display=epubFooter(pos,view?.pages,epubLabel);
    $('location').textContent=display.label;
    $('epub-percent').textContent=display.percent;
    if(display.percent)$('epub-percent').setAttribute('aria-label',display.percent+(epubLabel.source?' through source pages':' read'));
    else $('epub-percent').removeAttribute('aria-label');
  }else $('location').textContent=(view?.pages||pos.page) ? 'Page '+(pos.page??1)+(view?.pages?' of '+view.pages:'') : Math.round((pos.fraction??0)*100)+'%';
  const location=$('location').textContent??'Reading position';
  const spoken=current?.ext==='epub'&&epubLabel.source?'Page '+epubLabel.source.page+' of '+epubLabel.source.total:location;
  footerTrigger.setAttribute('aria-label',current?.ext==='epub'&&location==='Go to position'?'Go to reading position':spoken+', go to position');
  $('page-jump').hidden=!view?.pages;
  pageNumber.max=String(view?.pages??1);
  if(document.activeElement!==pageNumber)pageNumber.value=String(pos.page??1);
  previous.disabled=(pos.page??0)===1 || (pos.page===undefined&&(pos.fraction??0)<.0001);
  next.disabled=view?.pages?pos.page===view.pages:pos.page===undefined&&(pos.fraction??0)>=.99998;
  if(persisted && current && !visitingPassage){
    clearTimeout(storeTimer);
    storeTimer=window.setTimeout(flushPosition,180);
  }
}
function mobile(next:'library'|'reader'){app.dataset.mobile=next;}
function applyTheme(){
  const t=themes[palette];
  document.body.dataset.theme=palette;
  document.body.style.setProperty('--page',t.page);
  document.body.style.setProperty('--ink',t.ink);
  document.body.style.colorScheme=t.scheme;
  for(const option of $('theme-options').querySelectorAll<HTMLInputElement>('input')){
    option.checked=option.value===palette;
  }
  original.checked=originalPdf;
  view?.recolor?.();
}
for(const [id,t] of Object.entries(themes)){
  const option=document.createElement('label');option.className='theme-option';
  const input=document.createElement('input');
  input.type='radio';input.name='reader-theme';input.value=id;
  const label=document.createElement('span');label.textContent=t.label;
  const sample=document.createElement('span');sample.textContent='Aa';sample.className='theme-sample';
  sample.setAttribute('aria-hidden','true');
  sample.style.setProperty('--sample-page',t.page);sample.style.setProperty('--sample-ink',t.ink);
  input.onchange=()=>{
    if(!input.checked||!isTheme(input.value))return;
    palette=input.value;
    try{localStorage.setItem(themeKey,palette);}catch{}
    applyTheme();scheduleWarm();
  };
  option.append(input,sample,label);$('theme-options').append(option);
}
original.onchange=()=>{
  originalPdf=original.checked;
  try{localStorage.setItem(originalKey,String(originalPdf));}catch{}
  view?.recolor?.();
};
document.addEventListener('pointerdown',e=>{
  dismissEpubMenuGesture();
  if(appearance.open&&!e.composedPath().includes(appearance))appearance.open=false;
  if(progress.open&&!e.composedPath().includes(progress))progress.open=false;
});
applyTheme();

function stopTurn(){
  rustle.stop();
  if(turnElement)delete turnElement.dataset.turn;
  turnElement=undefined;
  for(const effect of animation)effect.cancel();
  animation=[];
  turnOverlay?.remove();
  turnOverlay=undefined;
}
function turn(direction:Direction,active:View,outgoing?:OutgoingPage){
  if(motion.matches||!active.paginated){outgoing?.dispose();return;}
  const element=surface.querySelector<HTMLElement>('.pdf-reading-text:not([hidden]), .pdf-sheet, foliate-view');
  if(!element){outgoing?.dispose();return;}
  stopTurn();
  const forward=(direction==='next')!==!!active.rtl;
  if(current?.ext==='epub'){
    // The requested Next/Previous corners are physical (right and left),
    // independent of the publisher's reading direction.
    const corner=liftEpubCorner(surface,direction==='next',outgoing);
    if(corner){
      turnElement=element;turnOverlay=corner.root;animation=corner.effects;
      element.dataset.turn=corner.root.dataset.turn!;
      void Promise.allSettled(animation.map(effect=>effect.finished)).then(()=>{
        if(turnOverlay===corner.root)stopTurn();
      });
    }
    rustle.commit();return;
  }
  const overlay=document.createElement('div');
  overlay.className='paper-turn-overlay';
  overlay.setAttribute('aria-hidden','true');
  const wipe=document.createElement('i'),fold=document.createElement('i');
  wipe.className='paper-turn-wipe';fold.className='paper-turn-fold';
  overlay.append(wipe,fold);
  const layout=element.matches('.pdf-sheet')?element:surface;
  layout.append(overlay);
  turnElement=element;turnOverlay=overlay;
  element.dataset.turn=overlay.dataset.turn=forward?'forward':'back';
  const sign=forward?1:-1;
  const opts:KeyframeAnimationOptions={duration:265,easing:'cubic-bezier(.2,.65,.25,1)',fill:'both'};
  animation=[
    wipe.animate([
      {transform:'perspective(700px) rotateY('+sign*9+'deg) scaleX(.98)',opacity:.95},
      {opacity:.44,offset:.7},
      {transform:'perspective(700px) rotateY(0deg) scaleX(.05)',opacity:0}
    ],opts),
    fold.animate([
      {transform:'translateX('+sign*21+'%)',opacity:.78},
      {opacity:.66,offset:.65},
      {transform:'translateX('+(-sign*29)+'%)',opacity:0}
    ],opts)
  ];
  void Promise.allSettled(animation.map(effect=>effect.finished)).then(()=>{
    if(turnOverlay===overlay)stopTurn();
  });
}
motion.addEventListener('change',()=>{if(motion.matches){stopTurn();clearWarm();}else scheduleWarm();});
window.visualViewport?.addEventListener('resize',scheduleWarm,{passive:true});
function request(command:Command){
  const active=view;
  if(!active||controls.hidden)return;
  if(current?.ext==='epub'&&'direction' in command)rustle.prime();
  if(!('direction' in command))navigation=[command];
  else if(navigation.length<6)navigation.push(command);
  if(draining===active)return;
  draining=active;
  void (async()=>{
    try{
      while(view===active&&navigation.length){
        const job=navigation.shift()!;
        stopTurn();
        if('fraction' in job){await active.seek(job.fraction);continue;}
        if('sourcePage' in job){
          if(!await active.gotoSourcePage?.(job.sourcePage))flash('Could not open that page. Your place is unchanged.');
          continue;
        }
        const button=job.direction==='prev'?previous:next;
        if(button.disabled)continue;
        const before=position;
        const early=current?.ext==='epub'&&!motion.matches?{view:active,before,direction:job.direction,
          outgoing:takeWarm(),played:false}:undefined;
        if(!early&&current?.ext==='epub')clearWarm();
        committedEpub=early;
        dict.reset();
        try{await active[job.direction]();}
        catch(error){if(!early?.played)early?.outgoing?.dispose();throw error;}
        finally{if(committedEpub===early)committedEpub=undefined;}
        if(!early?.played){
          if(view===active&&navigation.length===0&&didMove(before,position))turn(job.direction,active,early?.outgoing);
          else early?.outgoing?.dispose();
        }
        if(view===active)scheduleWarm();
      }
    }catch(e){
      if(view===active){navigation=[];flash(shortError(e));}
    }finally{if(draining===active)draining=undefined;}
  })();
}

function keyTurn(e:KeyboardEvent){
  if(pdfChoice.isOpen())return;
  if(epubJump.isOpen())return;
  if(e.key==='Escape'&&appearance.open){appearance.open=false;$('theme').focus();return;}
  if(e.key==='Escape'&&progress.open){progress.open=false;$('position-summary').focus();return;}
  if(!view||e.defaultPrevented||e.ctrlKey||e.metaKey||e.altKey||e.shiftKey||e.isComposing||
    appearance.open||progress.open||!document.querySelector<HTMLElement>('.dictionary-panel')?.hidden)return;
  const target=e.target as Element|null;
  if(target?.nodeType===1&&target.closest('input,textarea,select,button,summary,a,[contenteditable]:not([contenteditable=false])'))return;
  const source=target?.ownerDocument??document;
  const selection=source.getSelection();
  if(selection&&!selection.isCollapsed&&selection.toString().trim())return;
  if(!['ArrowLeft','PageUp','ArrowRight','PageDown'].includes(e.key))return;
  e.preventDefault();
  const rtl=current?.ext!=='epub'&&view.rtl;
  const prev=e.key==='PageUp'||(e.key==='ArrowLeft'&&!rtl)||(e.key==='ArrowRight'&&rtl);
  request({direction:prev?'prev':'next'});
}
const sources=new WeakSet<Document>();
function bindSource(doc:Document,frame?:Element,getRangePlace?: (r:Range)=>Position,resolveMark?:RangeResolver){
  marks.bind(doc,resolveMark);dict.bind(doc,frame,getRangePlace);
  if(doc===document||sources.has(doc))return;
  if(current?.ext==='epub'){
    doc.addEventListener('pointerdown',()=>{
      if(epubJump.isOpen()){
        dismissEpubMenuGesture();epubJump.close(false);
      }
    },{capture:true,passive:true});
    observeEpubSwipe(doc,doc);
  }
  else bindGestures(doc,doc,frame,true);
  sources.add(doc);
  doc.addEventListener('keydown',keyTurn);
  doc.addEventListener('pointerdown',()=>{
    dismissEpubMenuGesture();stopTurn();
    appearance.open=false;
  });
}
content.addEventListener('pointerdown',stopTurn,{capture:true});

function bindGestures(scope:HTMLElement|Document,doc:Document,frame?:Element,nativeSwipe=false){
  let start:{x:number;y:number;at:number;id:number;target:EventTarget|null;scroll:number}|undefined;
  let tap:{x:number;y:number;at:number}|undefined, lastTouchTurn:typeof tap;
  let pdfPress:{start:NonNullable<typeof tap>;page:Position;reader:View;step:1|2|3|4;turn:boolean}|undefined;
  const point=(e:MouseEvent)=>{
    const f=frame?.getBoundingClientRect();
    const scaleX=f&&frame instanceof HTMLElement?f.width/Math.max(1,frame.clientWidth):1;
    const scaleY=f&&frame instanceof HTMLElement?f.height/Math.max(1,frame.clientHeight):1;
    return {x:(f?.left??0)+e.clientX*scaleX,y:(f?.top??0)+e.clientY*scaleY,at:performance.now()};
  };
  const horizontalPan=()=>surface.scrollWidth-surface.clientWidth>6||content.scrollWidth-content.clientWidth>6;
  const gestureOpen=()=>current?.ext!=='epub'&&!!view?.paginated&&!controls.hidden&&!appearance.open&&!progress.open&&
    (window.visualViewport?.scale??1)<=1.025&&!horizontalPan()&&
    ![...document.querySelectorAll<HTMLElement>('.dictionary-panel,.inline-lookup-panel')].some(panel=>!panel.hidden);
  const available=(target:EventTarget|null,overReadableText=false)=>
    gestureOpen()&&canNavigateFrom(target,doc,overReadableText);
  function inEdge(p:{x:number;y:number}){return isRightEdge(content.getBoundingClientRect(),p.x,p.y);}
  const touchMouse=(e:MouseEvent,p:ReturnType<typeof point>)=>{
    const capability=(e as MouseEvent&{sourceCapabilities?:{firesTouchEvents:boolean}|null}).sourceCapabilities;
    if((e as PointerEvent).pointerType==='touch'||capability?.firesTouchEvents)return true;
    // Webviews can omit touch provenance from the compatibility click.
    return !capability&&!!lastTouchTurn&&p.at-lastTouchTurn.at<550&&
      Math.hypot(p.x-lastTouchTurn.x,p.y-lastTouchTurn.y)<18;
  };
  const pdfGutter=(target:EventTarget|null,p:ReturnType<typeof point>)=>{
    if(!inEdge(p)||!surface.classList.contains('mode-pdf')||
      surface.querySelector('.pdf-reading-text:not([hidden])'))return false;
    const hit=target as Element|null;
    // Native caret hit-testing can snap to a nearby word. Only match the
    // bare surface or PDF backdrop; a text span always keeps native selection.
    return hit===content||hit===surface||
      (hit?.nodeType===1&&surface.contains(hit)&&hit.matches('.pdf-sheet,.pdf-sheet>canvas,.pdf-sheet>.textLayer'));
  };
  if(scope===content){
    const qualified=(e:MouseEvent,p:ReturnType<typeof point>)=>e.button===0&&
      !e.ctrlKey&&!e.metaKey&&!e.altKey&&!e.shiftKey&&!touchMouse(e,p)&&pdfGutter(e.target,p)&&gestureOpen();
    const samePress=(p:ReturnType<typeof point>)=>pdfPress&&pdfPress.reader===view&&pdfPress.page===position&&
      Math.hypot(p.x-pdfPress.start.x,p.y-pdfPress.start.y)<8;
    scope.addEventListener('mousedown',e=>{
      const p=point(e);
      if(!qualified(e,p)){pdfPress=undefined;return;}
      if(e.detail===1){
        pdfPress={start:p,page:position,reader:view!,step:1,turn:canNavigateFrom(e.target,doc)};
      }else if(e.detail===2&&pdfPress?.step===2&&samePress(p)){
        // The default action of the second press may select a nearby word
        // before dblclick. Keep the first press native and remember whether
        // its selection had already been active even if it clears normally.
        pdfPress.turn&&=canNavigateFrom(e.target,doc);
        pdfPress.step=3;
        e.preventDefault();
      }else pdfPress=undefined;
    },true);
    scope.addEventListener('mousemove',e=>{
      if((pdfPress?.step===1||pdfPress?.step===3)&&!samePress(point(e)))pdfPress=undefined;
    },true);
    scope.addEventListener('mouseup',e=>{
      if(!pdfPress)return;
      const p=point(e);
      if(!qualified(e,p)||!samePress(p)){pdfPress=undefined;return;}
      if(pdfPress.step===1)pdfPress.step=2;
      else if(pdfPress.step===3)pdfPress.step=4;
      else pdfPress=undefined;
    },true);
  }
  scope.addEventListener('pointerdown',((e:PointerEvent)=>{
    if(e.pointerType!=='touch')return;
    if(!e.isPrimary){start=undefined;tap=undefined;return;}
    if(!available(e.target,true)){start=undefined;tap=undefined;return;}
    start={...point(e),id:e.pointerId,target:e.target,scroll:content.scrollTop};
  }) as EventListener,{capture:true,passive:true});
  scope.addEventListener('pointercancel',()=>{start=undefined;tap=undefined;},{passive:true});
  scope.addEventListener('pointerup',((e:PointerEvent)=>{
    const from=start;start=undefined;
    if(!from||from.id!==e.pointerId||e.pointerType!=='touch'||!available(e.target,true)||!available(from.target,true))return;
    const to=point(e);
    if(Math.abs(content.scrollTop-from.scroll)>7){tap=undefined;return;}
    const move=nativeSwipe?undefined:touchTurn(from,to,view?.rtl);
    if(move){tap=undefined;request({direction:move});return;}
    if(!available(from.target)||!available(e.target)||to.at-from.at>240||Math.hypot(to.x-from.x,to.y-from.y)>15||!inEdge(to)){tap=undefined;return;}
    if(tap&&to.at-tap.at>=85&&to.at-tap.at<=350&&Math.hypot(to.x-tap.x,to.y-tap.y)<31){
      lastTouchTurn=to;tap=undefined;request({direction:'next'});return;
    }
    tap=to;
  }) as EventListener,{passive:true});
  scope.addEventListener('dblclick',((e:MouseEvent)=>{
    const p=point(e);
    const press=pdfPress;pdfPress=undefined;
    if(!available(e.target)||!inEdge(p)||touchMouse(e,p))return;
    if(scope===content&&pdfGutter(e.target,p)&&
      (!press?.turn||press.step!==4||press.reader!==view||press.page!==position||
        Math.hypot(p.x-press.start.x,p.y-press.start.y)>=8))return;
    e.preventDefault();request({direction:'next'});
  }) as EventListener);
}
bindGestures(content,document);
function dismissEpubMenuGesture(){
  if(current?.ext==='epub'&&(appearance.open||progress.open||epubJump.isOpen()))epubMenuDismissedUntil=performance.now()+515;
}
let sideTapTimer=0;
function discardSideTap(){clearTimeout(sideTapTimer);sideTapTimer=0;}
const epubFinger=createEpubSwipe(direction=>{discardSideTap();request({direction});});
let epubSources:Document[]=[];
function activeEpubScale(){
  const scale=window.visualViewport?.scale??1;
  return scale>1.025;
}
function syncEpubTouchPolicy(){
  const live=current?.ext==='epub'&&!activeEpubScale();
  // Chrome performs axis arbitration before movement. Reserve horizontal
  // touch for the app only at normal zoom; allow native pinch/vertical pans.
  // EPUB code scrollers have their own nearest scrolling ancestor.
  surface.style.touchAction=live?'pan-y pinch-zoom':'';
  epubSources=epubSources.filter(doc=>!!doc.defaultView?.frameElement?.isConnected);
  for(const doc of epubSources)doc.documentElement.style.touchAction=live?'pan-y pinch-zoom':'';
  if(!live)epubFinger.reset();
}
window.visualViewport?.addEventListener('resize',syncEpubTouchPolicy,{passive:true});
function observeEpubSwipe(scope:HTMLElement|Document,doc:Document){
  if(doc!==document){epubSources.push(doc);syncEpubTouchPolicy();}
  const viewport=()=>(surface.querySelector('foliate-view') as (HTMLElement&{renderer?:HTMLElement})|null)?.renderer;
  const can=()=>current?.ext==='epub'&&!!view?.paginated&&!controls.hidden&&!appearance.open&&!progress.open&&!epubJump.isOpen()&&
    performance.now()>=epubMenuDismissedUntil&&!activeEpubScale()&&(doc.defaultView?.visualViewport?.scale??1)<=1.025&&
    ![...document.querySelectorAll<HTMLElement>('.dictionary-panel,.inline-lookup-panel,.annotation-editor,.epub-page-zoom[open]')].some(panel=>!panel.hidden);
  // The paginator host's scrollWidth includes the virtual columns. Track
  // actual scroll displacement instead of disabling gestures on that width.
  epubFinger.bind(scope,doc,can,()=>({top:content.scrollTop,left:content.scrollLeft+(viewport()?.scrollLeft??0)}),()=>view,(origin,target,p)=>{
    if(!canOpenPageFlip(origin,target,p.x,p.y,origin===document?content.getBoundingClientRect():undefined)){discardSideTap();return;}
    if(sideTapTimer){discardSideTap();return;}
    const before=position,mounted=view;
    sideTapTimer=window.setTimeout(()=>{
      sideTapTimer=0;
      if(mounted===view&&before===position&&can()&&!origin.getSelection()?.toString().trim())openPageFlip();
    },215);
  },discardSideTap);
}
observeEpubSwipe(content,document);
function openPageFlip(){
  const mounted=view;
  if(current?.ext!=='epub'||!mounted||controls.hidden||epubJump.isOpen())return;
  discardSideTap();stopTurn();progress.open=false;appearance.open=false;dict.reset();
  const source=epubLabel.source&&mounted.gotoSourcePage?epubLabel.source:undefined;
  const total=source?.total??mounted.pages;
  epubJump.open({total,value:source?.page??position.page??Math.round((position.fraction??0)*100),
    title:epubLabel.chapter||$('booktitle').textContent||'Book position',preview:mounted.previewPageFlip,
    select:n=>{if(view===mounted)request(source?{sourcePage:n}:{fraction:total?(total>1?(n-1)/(total-1):0):n/100});}});
}
footerTrigger.onclick=event=>{
  if(current?.ext!=='epub')return;event.preventDefault();
  if(epubJump.isOpen()){epubJump.close();return;}
  openPageFlip();
};
function configureEpubFooter(active:boolean){
  controls.classList.toggle('reader-footer-epub',active);
  if(active){footerTrigger.setAttribute('aria-controls','epub-jump');footerTrigger.setAttribute('aria-expanded','false');}
  else{footerTrigger.removeAttribute('aria-haspopup');footerTrigger.removeAttribute('aria-controls');footerTrigger.removeAttribute('aria-expanded');}
  $('epub-percent').hidden=!active;
  $('epub-page-effects').hidden=!active;
  epubLabel={};epubMenuDismissedUntil=0;syncEpubTouchPolicy();
}

$('go-page').onclick=()=>{
  const n=Number(pageNumber.value), max=view?.pages??0;
  if(!Number.isInteger(n)||n<1||n>max){pageNumber.reportValidity();return;}
  progress.open=false;dict.reset();request({fraction:max>1?(n-1)/(max-1):0});
};
pageNumber.onkeydown=e=>{if(e.key==='Enter')$('go-page').click();};

let openShelfMenu:HTMLDetailsElement|undefined;
function list(){
  dismissShelfMenus();
  $('count').textContent=String(books.length);
  covers.reset();library.replaceChildren();
  const filter=query.value.trim().toLowerCase();
  const copyBadges=pdfCopyShelfBadges(books);
  const selected=books.filter(b=>!filter||(b.name+' '+labels[b.ext]).toLowerCase().includes(filter));
  if(!selected.length){
    const note=document.createElement('p');note.className='book-blank';
    note.textContent=filter?'No books match that search.':'Your imported files will appear here.';library.append(note);
  }
  for(const book of selected.sort((a,b)=>b.opened-a.opened)){
    const row=document.createElement('div');row.setAttribute('role','listitem');
    row.className='book-row'+(book.id===originalId(current?.id??'')?' active':'');
    const pick=document.createElement('button');pick.className='open-book';pick.type='button';pick.title=book.name;
    const icon=covers.icon(book,labels[book.ext]==='Markdown'?'MD':labels[book.ext]);
    const label=document.createElement('span');label.className='book-label';
    const title=document.createElement('strong');title.textContent=shelfTitle(book.name,book.ext);
    const meta=document.createElement('small');
    const editions=books.filter(b=>b.name===book.name&&b.ext===book.ext).sort((a,b)=>a.added-b.added||a.id.localeCompare(b.id));
    meta.textContent=labels[book.ext]+' · '+shortBytes(book.size)+(editions.length>1?' · Copy '+(editions.indexOf(book)+1):'');
    const editionBadge=copyBadges.get(book.id);
    pick.setAttribute('aria-label',(editionBadge?editionBadge+' · ':'')+book.name+' · '+meta.textContent);
    if(book.id===originalId(current?.id??''))pick.setAttribute('aria-current','true');
    label.append(title);
    if(editionBadge){
      const badge=document.createElement('span');badge.className='pdf-copy-badge';
      badge.dataset.edition=editionBadge==='Improved'?'improved':'saved';badge.textContent=editionBadge;
      label.append(badge);
    }
    label.append(meta);pick.append(icon,label);
    const actions=document.createElement('details');actions.className='shelf-actions';
    const menu=document.createElement('summary');menu.setAttribute('aria-label','Options for '+book.name);
    const dots=document.createElement('span');dots.textContent='⋯';dots.setAttribute('aria-hidden','true');menu.append(dots);
    const remove=document.createElement('button');remove.className='remove-book';remove.type='button';remove.textContent='Remove';
    remove.setAttribute('aria-label','Remove '+book.name+' from this library');
    remove.onclick=async()=>{
      if(fileBusy)return;
      if(!confirm('Remove “'+book.name+'” from this browser? Your original file won’t change.'))return;
      try{
        if(originalId(current?.id??'')===book.id) clearReader();
        await stopEdition(book.id);
        await removeBook(book.id);covers.remove(book.id); books=books.filter(b=>b.id!==book.id); list();
      }catch(e){flash('Could not remove the book: '+shortError(e));}
    };
    actions.addEventListener('toggle',()=>{
      if(actions.open&&actions.isConnected){dismissShelfMenus(actions);openShelfMenu=actions;}
      else if(openShelfMenu===actions)openShelfMenu=undefined;
    });
    actions.append(menu);
    const source=book.pdfSourceKey??book.id;
    const canImprove=book.ext==='pdf'||book.ext==='epub'&&isPdfCopyKey(book.id)&&book.pdfConversionRevision!==pdfConversionRevision;
    if(canImprove||originals.has(source)){
      const tools=document.createElement('div');tools.className='pdf-copy-actions';
      const copy=document.createElement('button');copy.className='remove-book';copy.type='button';
      copy.textContent='Separate copy…';
      copy.setAttribute('aria-label','Create a separate reading copy of '+book.name);
      copy.onclick=()=>{if(fileBusy)return;actions.open=false;menu.focus();void requestPdfImprovement(book);};
      if(originals.has(source)){
        const download=document.createElement('button');
        download.type='button';download.className='remove-book';download.textContent='Download PDF';
        download.onclick=async()=>{
          actions.open=false;
          try{
            const file=await originalPdfFile(source);
            if(!file)throw Error();
            const url=URL.createObjectURL(file),link=document.createElement('a');
            link.href=url;link.download=file.name||'original.pdf';link.click();
            setTimeout(()=>URL.revokeObjectURL(url),60000);
          }catch{flash('The original PDF is unavailable in this browser.');}
        };
        tools.append(download);
      }
      if(canImprove)tools.append(copy);
      tools.append(remove);actions.append(tools);
    }else actions.append(remove);
    pick.onclick=()=>{if(!fileBusy)void openPreferred(book);};
    row.append(pick,actions);library.append(row);
  }
}
function dismissShelfMenus(except?:HTMLElement){
  if(openShelfMenu&&openShelfMenu!==except){openShelfMenu.open=false;openShelfMenu=undefined;}
}
document.addEventListener('pointerdown',e=>{
  if(!(e.target instanceof Element))return;
  const active=e.target.closest<HTMLElement>('.shelf-actions');
  dismissShelfMenus(active??undefined);
},true);
library.addEventListener('keydown',e=>{
  if(e.key!=='Escape'||!(e.target instanceof Element))return;
  const open=e.target.closest<HTMLDetailsElement>('.shelf-actions[open]');
  if(open){e.preventDefault();open.open=false;open.querySelector('summary')?.focus();}
});
query.oninput=list;
for(const v of Object.values(labels)){const chip=document.createElement('span');chip.textContent=v;$('format-chips').append(chip);}
function close(){
  epubJump.close(false);discardSideTap();epubFinger.reset();epubSources=[];
  clearTemporaryEpub();
  clearWarm();
  if(committedEpub&&!committedEpub.played)committedEpub.outgoing?.dispose();
  committedEpub=undefined;
  stopTurn();navigation=[];appearance.open=false;$('pdf-appearance').hidden=true;
  dict.reset();marks.clear();$('reading-notes').hidden=true;
  flushPosition();
  visitingPassage=false;$('passage-status').hidden=true;
  view?.destroy();view=undefined; persisted=false; surface.replaceChildren();content.scrollTop=0;
}
const libraryToggle=$<HTMLButtonElement>('library-toggle');
function setLibraryExpanded(expanded:boolean){
  app.classList.toggle('library-closed',!expanded);
  libraryToggle.setAttribute('aria-expanded',String(expanded));
  libraryToggle.title=expanded?'Hide library':'Show library';
  libraryToggle.setAttribute('aria-label',libraryToggle.title);
}
libraryToggle.onclick=()=>setLibraryExpanded(app.classList.contains('library-closed'));
function resetLibrary(){
  libraryToggle.hidden=true;
  setLibraryExpanded(true);
}
function clearReader(){
  rememberReader();
  resetLibrary();
  ++opening;close();current=undefined;configureEpubFooter(false);controls.hidden=surface.hidden=true;empty.hidden=false;
  $('filetype').textContent='READING ROOM';$('booktitle').textContent='Your reading room';
  statusText('');mobile('library');refreshEditionTools();list();
}
function shortError(e:unknown){return e instanceof Error?e.message:'This file could not be read.';}
async function openStored(book:Book,place?:Position,job?:PdfImportWork){
  try{
    const file=await bookFile(book.id);
    if(job)assertConverting(job.controller.signal);
    if(!file)throw new Error('The file is no longer saved in this browser. Import it again.');
    return await open(book,new File([file],book.name,{type:file.type}),true,place,job);
  }catch(e){if(!job?.controller.signal.aborted)flash(shortError(e));return false;}
}
async function openPreferred(book:Book){
  try{
    const next=await chosenEdition(book);if(next.id===book.id)return openStored(book);
    if(await openStored(next))return true;
    await preferEdition(book.id,'pdf');flash('The EPUB could not be opened. Showing the original PDF.');
  }catch{}return openStored(book);
}
async function jumpTo(id:string,place:Position){
  const source=isEdition(id)?await editionBook(originalId(id)):books.find(b=>b.id===id);
  if(!source){flash('This book is no longer in this browser’s library.');return false;}
  return openStored(source,place);
}
$('resume-progress').onclick=()=>{if(current)void openStored(current);};
async function open(book:Book,file:File,isStored:boolean,place?:Position,job?:PdfImportWork):Promise<boolean>{
  if(job)assertConverting(job.controller.signal);
  const token=++opening;
  close();current=book;visitingPassage=!!place;position=place??book.pos??{};void marks.activate(book);
  configureEpubFooter(book.ext==='epub');
  libraryToggle.hidden=false;
  setLibraryExpanded(false);
  refreshEditionTools();mobile('reader'); surface.hidden=false; empty.hidden=true; controls.hidden=true;
  $('filetype').textContent=labels[book.ext];$('booktitle').textContent=book.name.replace(/\.[^.]*$/,'');
  statusText(job?'':'Opening '+labels[book.ext]+'…');list();
  try{
    const mounted=await mount(file,book.ext,position,{
      surface,viewport:content,position:pos=>{if(token===opening)readPosition(pos);},ebookLocation:label=>{if(token===opening)epubLabel=label;},alive:()=>token===opening,theme:()=>themes[palette],originalPdf:()=>originalPdf,readingView:()=>readingViewOn,fit:()=>({fit,zoom}),onSource:bindSource,
    });
    if(token!==opening||job?.controller.signal.aborted){mounted.destroy();return false;}
    view=mounted;
    $('pdf-appearance').hidden=book.ext!=='pdf';
    if(!visitingPassage)book.opened=Date.now();
    if(!isStored){
      try {
        if(job){job.saving=true;$('pdf-import-cancel').hidden=true;}
        await saveBook(book,file,!!job);backupImported(book,file);books.push(book);persisted=true;
      }catch(error){
        if(job&&databaseErrorNamed(error,'ConstraintError')){
          // A tab without Web Locks can lose the atomic add race. Reopen
          // the committed edition instead of replacing bytes or its position.
          const existing=await findBook(book.id);
          if(!existing||existing.ext!==book.ext||existing.pdfSourceKey!==book.pdfSourceKey)
            throw Error('This reading copy couldn’t be saved. The saved book was not changed.');
          job.openedExisting=true;rememberStoredBook(existing);
          return openStored(existing,undefined,job);
        }else if(job&&hasQuotaError(error)){
          // Keep the real mounted EPUB, but never create a phantom entry.
          temporaryEpub={book,file,saving:false};
        }else if(job){
          close();throw Error('Couldn’t save this book in this browser.');
        }else flash('This book is open but could not be saved.');
      }
    }else{
      persisted=true;
      if(!visitingPassage)void updateBook(book).catch(()=>{});
    }
    if(place){
      $('passage-status').hidden=false;
      $('passage-summary').textContent=place.page?(place.pdfRects?.length?'Saved passage on page '+place.page:'Saved page '+place.page):(place.cfi?'Saved passage':'Near the saved passage');
    }
    statusText('');controls.hidden=false;$('reading-notes').hidden=false;
    if(persisted&&!visitingPassage)rememberReader(book);
    readPosition(position);list();
    if(persisted&&book.ext==='pdf'&&!job?.preserveExistingEdition)void ensureEdition(book).catch(()=>{});
    refreshEditionTools();
    return true;
  }catch(e){
    if(token!==opening||job?.controller.signal.aborted)return false;
    statusText('');surface.hidden=true;empty.hidden=false;controls.hidden=true;
    resetLibrary();
    $('filetype').textContent='COULD NOT OPEN';if(job)throw e;flash(shortError(e));return false;
  }
}
async function sameBytes(a:Blob,b:Blob){
  if(a.size!==b.size)return false;
  const chunk=1024*1024;
  for(let i=0;i<a.size;i+=chunk){
    const [aa,bb]=await Promise.all([a.slice(i,i+chunk).arrayBuffer(),b.slice(i,i+chunk).arrayBuffer()]);
    const x=new Uint8Array(aa), y=new Uint8Array(bb);
    for(let j=0;j<x.length;j++)if(x[j]!==y[j])return false;
  }
  return true;
}
async function exactExisting(file:File,ext:string,candidates:Book[]=books){
  const possible=candidates.filter(b=>b.ext===ext&&b.size===file.size).sort((a,b)=>Number(b.name===file.name)-Number(a.name===file.name));
  for(const b of possible){
    const local=await bookFile(b.id).catch(()=>undefined);
    if(local && await sameBytes(local,file).catch(()=>false))return b;
  }
}
function databaseErrorNamed(error:unknown,name:string){
  return !!error&&typeof error==='object'&&'name' in error&&error.name===name;
}
function hasQuotaError(error:unknown){return databaseErrorNamed(error,'QuotaExceededError');}
function rememberStoredBook(book:Book){
  if(!books.some(item=>item.id===book.id))books.push(book);
}
const temporaryDownload=$<HTMLAnchorElement>('epub-save-temp-file');
const downloadStartGraceMs=60000;
function clearTemporaryEpub(){
  const item=temporaryEpub,url=item?.downloadUrl;
  temporaryEpub=undefined;$('epub-unsaved').hidden=true;$('epub-unsaved-note').textContent='';
  temporaryDownload.removeAttribute('href');temporaryDownload.download='';
  if(item&&url){
    // Keep a just-activated native link alive while the browser starts the download.
    const remaining=item.downloadStarted===undefined?0:downloadStartGraceMs-(performance.now()-item.downloadStarted);
    if(remaining>0)window.setTimeout(()=>URL.revokeObjectURL(url),remaining);
    else URL.revokeObjectURL(url);
  }
  content.removeAttribute('aria-describedby');
}
function showTemporaryEpub(){
  const item=temporaryEpub;if(!item)return;
  item.downloadUrl??=URL.createObjectURL(item.file);
  temporaryDownload.href=item.downloadUrl;temporaryDownload.download=item.file.name;
  const retry=$<HTMLButtonElement>('epub-retry-temp');
  retry.disabled=false;
  $('epub-unsaved-note').textContent='Open for now. This browser is out of room, so this book isn’t in your library.';
  $('epub-unsaved').hidden=false;content.setAttribute('aria-describedby','epub-unsaved-note');
}
temporaryDownload.addEventListener('click',()=>{
  if(temporaryEpub)temporaryEpub.downloadStarted=performance.now();
});
$('epub-retry-temp').onclick=async()=>{
  const item=temporaryEpub;if(!item||item.saving)return;
  const retry=$<HTMLButtonElement>('epub-retry-temp');
  item.saving=retry.disabled=true;
  $('epub-unsaved-note').textContent='Trying to save this book in your library…';
  try{
    const save=async()=>{
      const found=await findBook(item.book.id);if(found)return found;
      try{await saveBook(item.book,item.file,true);return item.book;}
      catch(error){
        if(databaseErrorNamed(error,'ConstraintError')){
          const winner=await findBook(item.book.id);
          if(winner?.pdfSourceKey===item.book.pdfSourceKey&&winner?.ext==='epub')return winner;
        }
        throw error;
      }
    };
    const stored=navigator.locks?await navigator.locks.request('luma-epub-import:'+item.book.id,save):await save();
    rememberStoredBook(stored);
    if(item.source)await keepOriginal(stored,item.source);
    if(temporaryEpub===item&&current===item.book){
      retry.blur();
      if(stored!==item.book){
        if(await openStored(stored))flash('Opened the copy already saved in your library.');
      }else{
        persisted=true;rememberReader(stored);clearTemporaryEpub();content.focus({preventScroll:true});
        flash('Saved to your library.');
      }
    }
    list();
  }catch(error){
    if(temporaryEpub===item)$('epub-unsaved-note').textContent=hasQuotaError(error)
      ?'Still out of room. This book stays open for now, but isn’t in your library.'
      :'Couldn’t save to your library. You can keep reading or save the EPUB file.';
  }finally{
    item.saving=false;if(temporaryEpub===item)retry.disabled=false;
  }
};
function setPdfLoading(file:File,job:PdfImportWork){
  // The original is retained only after the reading copy is saved.
  ++opening;close();current=undefined;refreshEditionTools();mobile('reader');
  surface.hidden=controls.hidden=empty.hidden=true;statusText('');clearTimeout(toastTimer);toast.hidden=true;
  pdfImport=job;app.dataset.pdfLoading='true';$('library').inert=true;
  $('pdf-import-cancel').hidden=false;$('pdf-import-loading').hidden=false;
  $('pdf-import-label').textContent='Loading '+(shelfTitle(file.name,'pdf')||'book');
  $('pdf-import-cancel').focus({preventScroll:true});
}
async function keepOriginal(book:Book,file:File){
  const key=book.pdfSourceKey??book.id;
  if(!isPdfCopyKey(book.id)||originals.has(key))return;
  try{
    await saveOriginalPdf(book.id,key,file);
    originals.add(key);list();
  }catch{flash('Reading copy saved. The original PDF could not be stored. Keep your own copy.');}
}
async function intakePdf(file:File,target?:PdfReimportTarget){
  const job:PdfImportWork={controller:new AbortController(),saving:false};
  const signal=job.controller.signal;
  let success=false,loading=false;
  // Source identity/choice is read-only. A slow digest remains cancellable
  // without closing the current book or grabbing a lock around the dialog.
  const checking=window.setTimeout(()=>{
    if(!signal.aborted)pdfChoice.checking(shelfTitle(file.name,'pdf')||'Book',()=>job.controller.abort());
  },220);
  try{
    await whileConverting(signal,()=>validate(file,'pdf'));
    const {importedPdfId,makeImportedBook}=await whileConverting(signal,()=>import('./pdf-book-import'));
    const id=await importedPdfId(file,signal);
    if(target?.expectedKey&&target.expectedKey!==id)throw Error('This isn’t the original PDF for that saved copy. No book was changed.');
    const options=await inspectPdfCopy(id,signal,findBook,async()=>target?.retained??exactExisting(file,'pdf',await allBooks()));
    if(target?.retained){options.saved=target.retained;options.legacySourceId=target.retained.id;}
    clearTimeout(checking);
    const plan=await decidePdfCopy(options,signal,choice=>pdfChoice.ask({
      name:shelfTitle(choice.saved.name,choice.saved.ext)||'Saved book',hasImproved:!!choice.improved,canCreate:choice.canCreate
    },signal));
    pdfChoice.hide();
    if(plan.kind==='cancel')return 'cancelled';
    if(plan.kind==='open'){
      const stored=await whileConverting(signal,()=>findBook(plan.id));
      if(!stored)throw Error('That copy is no longer saved in this browser. No book was changed.');
      rememberStoredBook(stored);
      await keepOriginal(stored,file);
      // The current view may be ahead of the saved debounce. Do not reload
      // stale disk progress when the reader is already on this very copy.
      if(current?.id===stored.id&&persisted&&view&&!visitingPassage)return 'opened-saved';
      job.preserveExistingEdition=true;
      if(!await openStored(stored,undefined,job))return 'open-error';
      return 'opened-saved';
    }
    setPdfLoading(file,job);loading=true;
    const work=async()=>{
      const known=await whileConverting(signal,()=>findBook(plan.id));
      if(known){
        rememberStoredBook(known);
        return {opened:await openStored(known,undefined,job),duplicate:true};
      }
      const stem=file.name.replace(/\.pdf$/i,'');
      const name=plan.improved?stem+' (Improved).epub':stem+'.epub';
      const converted=await makeImportedBook(file,plan.id,signal);
      const generated=plan.improved?new File([converted],name,{type:converted.type}):converted;
      await whileConverting(signal,()=>validate(generated,'epub'));
      const item:Book={id:plan.id,name:generated.name,ext:'epub',size:generated.size,added:Date.now(),opened:0,
        pdfSourceKey:id,pdfConversionRevision,pdfOriginalLibraryId:plan.legacySourceId};
      return {opened:await open(item,generated,false,undefined,job),duplicate:false};
    };
    const run=()=>whileConverting(signal,work);
    const result=navigator.locks?await navigator.locks.request('luma-epub-import:'+plan.id,{signal},run):await run();
    if(!result.opened)throw Error('This book couldn’t be opened.');
    success=true;
    if(temporaryEpub?.book.id===plan.id){temporaryEpub.source=file;return 'temporary';}
    if(current&&current.id===plan.id&&persisted)await keepOriginal(current,file);
    return result.duplicate||job.openedExisting?'duplicate':plan.improved?'improved':'added';
  }catch(error){
    if(signal.aborted)return 'cancelled';
    throw error;
  }finally{
    clearTimeout(checking);pdfChoice.hide();
    if(loading){
      pdfImport=undefined;delete app.dataset.pdfLoading;$('library').inert=false;$('pdf-import-loading').hidden=true;
      if(success){if(temporaryEpub)showTemporaryEpub();content.focus({preventScroll:true});}
      else{clearReader();$('import').focus({preventScroll:true});}
    }
  }
}
async function requestPdfImprovement(selected:Book){
  if(fileBusy)return;
  const sourceKey=selected.ext==='epub'?(selected.pdfSourceKey??selected.id):undefined;
  const stored=selected.ext==='pdf'?selected:books.find(b=>b.id===selected.pdfOriginalLibraryId&&b.ext==='pdf');
  if(stored&&!missingPdfOriginals.has(stored.id)){
    fileBusy=true;$('import').setAttribute('aria-busy','true');
    try{
      const raw=await bookFile(stored.id);
      if(!raw){
        missingPdfOriginals.add(stored.id);
        flash(sourceKey?'Choose the original PDF from the same book menu.':'The saved PDF file is missing. Use Import books to add the original file separately.');
        return;
      }
      const result=await intakePdf(new File([raw],stored.name,{type:'application/pdf'}),{selected,retained:stored,expectedKey:sourceKey});
      if(result==='improved')flash('Improved reading copy saved separately.');
    }catch(error){flash(shortError(error));}
    finally{fileBusy=false;$('import').removeAttribute('aria-busy');}
    return;
  }
  if(!sourceKey){flash('The saved original is unavailable. Use Import books for a separate reader copy.');return;}
  if(originals.has(sourceKey)){
    const cached=await originalPdfFile(sourceKey).catch(()=>undefined);
    if(cached){await intake([cached],{selected,expectedKey:sourceKey});return;}
    originals.delete(sourceKey);flash('Choose the PDF again from the book menu.');return;
  }
  requestedPdfSource={selected,expectedKey:sourceKey};
  pdfSourceChooser.value='';pdfSourceChooser.click();
}
pdfSourceChooser.addEventListener('cancel',()=>{requestedPdfSource=undefined;});
pdfSourceChooser.onchange=()=>{
  const file=pdfSourceChooser.files?.[0],target=requestedPdfSource;
  pdfSourceChooser.value='';requestedPdfSource=undefined;
  if(!file||!target||fileBusy)return;
  if(target.selected.ext==='pdf'&&!target.expectedKey){
    // No trusted local bytes or source fingerprint for this legacy row.
    flash('The saved original is unavailable. Use Import books to add a separate copy.');
    return;
  }
  void intake([file],target);
};
$('pdf-import-cancel').onclick=()=>{if(pdfImport&&!pdfImport.saving)pdfImport.controller.abort();};
$('pdf-import-loading').onkeydown=e=>{
  if(e.key==='Escape'&&pdfImport&&!pdfImport.saving){e.preventDefault();pdfImport.controller.abort();}
};
async function intake(incoming:File[],pdfTarget?:PdfReimportTarget){
  if(fileBusy||!incoming.length)return;
  fileBusy=true;
  let imported=0,duplicates=0;const errors:string[]=[];
  $('import').setAttribute('aria-busy','true');
  try{
    for(const file of incoming){
      const ext=format(file.name);
      try{
        if(ext==='pdf'){
          const added=await intakePdf(file,pdfTarget);
          if(added==='added'||added==='improved'){
            imported++;
            if(added==='improved'&&incoming.length===1)flash('Improved reading copy saved separately.');
          }
          else if(added==='duplicate')duplicates++;
          else if(added==='opened-saved'){if(incoming.length===1)return;duplicates++;}
          else if(added==='temporary'||added==='open-error')return;
          else{if(imported)flash(imported+' book'+(imported===1?'':'s')+' added before import stopped.');return;}
          continue;
        }
        await validate(file,ext);
        const existing=await exactExisting(file,ext);
        if(existing){duplicates++;await openPreferred(existing);continue;}
        const book:Book={id:crypto.randomUUID(),name:file.name,ext,size:file.size,added:Date.now(),opened:0};
        if(await open(book,file,false))imported++;
        else errors.push(file.name+' could not be opened.');
      }catch(e){errors.push(file.name+': '+shortError(e));}
    }
    if(errors.length)flash(errors.slice(0,4).join('\n')+(errors.length>4?'\nAnd '+(errors.length-4)+' more.':''));
    else if(duplicates&&incoming.length===1)flash('This exact file is already in your library.');
    else if(incoming.length>1) flash(imported+' books added.'+(duplicates?' '+duplicates+' identical copies reopened.':''));
  }finally{fileBusy=false;$('import').removeAttribute('aria-busy');}
}
function refreshEditionTools(){
  const wrap=$('edition-tools');
  const source=books.find(b=>b.id===originalId(current?.id??''));
  wrap.hidden=!source||source.ext!=='pdf';if(wrap.hidden)return;
  const id=source!.id,state=bookEditionStatus(id),ready=state?.kind==='ready',inEpub=!!current&&isEdition(current.id);
  if(current?.ext==='pdf'&&!controls.hidden)$('filetype').textContent=state?.kind==='ready'?'PDF · EPUB ready':state?.kind==='working'||state?.kind==='queued'?'PDF · Preparing EPUB':'PDF';
  $('edition-note').textContent=state?.message??'Preparing a local EPUB. The PDF stays in your library.';
  $('edition-switch').hidden=!ready;$('edition-switch').textContent=inEpub?'Read original PDF':'Read reflowable EPUB';
  $('edition-download').hidden=!ready;$('edition-stop').hidden=!state||!['working','queued'].includes(state.kind);
  $('edition-retry').hidden=state?.kind!=='error'&&state?.kind!=='stopped';
}
// Existing PDF and companion entries retain their usual behavior.
watchEdition((id,generated)=>{if(id!==originalId(current?.id??''))return;refreshEditionTools();
 if(generated&&current?.ext==='pdf'&&!appearance.open)flash('EPUB ready. Find both editions in Appearance.');
});
$('edition-stop').onclick=()=>{if(current)void stopEdition(originalId(current.id)).catch(()=>flash('Could not save conversion status.'));};
$('edition-retry').onclick=()=>{if(current?.ext==='pdf')void ensureEdition(current,true).catch(()=>flash('Could not restart the conversion.'));};
$('edition-switch').onclick=async()=>{
 if(!current)return;const id=originalId(current.id),original=books.find(b=>b.id===id),isPdf=!isEdition(current.id);
 const target=isPdf?await editionBook(id):original;if(!target||!original)return;
 appearance.open=false;
 if(await openStored(target)){await preferEdition(id,isPdf?'epub':'pdf');refreshEditionTools();}
};
$('edition-download').onclick=async()=>{
 if(!current)return;const id=originalId(current.id),[file,book]=await Promise.all([bookFile(editionId(id)),editionBook(id)]);
 if(!file||!book){flash('The EPUB is not saved on this device.');return;}
 const url=URL.createObjectURL(file),a=document.createElement('a');a.href=url;a.download=book.name;document.body.append(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),60000);
};
const pick=()=>{if(!fileBusy)files.click();};
$('import').onclick=pick;$('empty-import').onclick=pick;$('back').onclick=()=>{dict.reset();flushPosition();rememberReader();mobile('library');list();};
files.onchange=()=>{const selected=Array.from(files.files??[]);files.value='';void intake(selected);};
previous.onclick=()=>request({direction:'prev'});next.onclick=()=>request({direction:'next'});
seek.onchange=()=>{progress.open=false;dict.reset();request({fraction:Number(seek.value)/100});};
window.addEventListener('keydown',keyTurn);
document.addEventListener('dragenter',e=>{
  if(!e.dataTransfer?.types.includes('Files'))return;
  e.preventDefault();dragging++;content.classList.add('dropover');
});
document.addEventListener('dragover',e=>{if(e.dataTransfer?.types.includes('Files'))e.preventDefault();});
document.addEventListener('dragleave',()=>{if(--dragging<=0){dragging=0;content.classList.remove('dropover');}});
document.addEventListener('drop',e=>{
  if(!e.dataTransfer?.files.length)return;
  e.preventDefault();dragging=0;content.classList.remove('dropover');void intake(Array.from(e.dataTransfer.files));
});
mobile('library');
const storageInfo=$('local-info') as HTMLButtonElement;
storageInfo.onclick=async()=>{
  const manager=navigator.storage;
  if(!manager?.persist){flash('Books are saved in this browser. Clearing site data removes them.');return;}
  try{
    const protectedStorage=await manager.persist();
    if(protectedStorage)storageInfo.textContent='Persistent storage enabled';
    flash(protectedStorage?'Browser storage protected from automatic cleanup. Clearing site data still removes your library.':'Saved locally. Your browser did not grant protection from automatic cleanup.');
  }catch{flash('Storage protection is unavailable in this browser. Keep a backup of your files.');}
};
navigator.storage?.persisted?.().then(enabled=>{
  if(enabled)storageInfo.textContent='Persistent storage enabled';
}).catch(()=>{});
void Promise.all([allBooks(),originalPdfKeys().catch(()=>new Set<string>())]).then(async ([found,keys])=>{
  originals=keys;books=found;list();
  let id:string|null=null;
  try{id=localStorage.getItem(sessionKey);}catch{}
  if(!id||opening||fileBusy)return;
  const last=isEdition(id)?await editionBook(originalId(id)):books.find(b=>b.id===id);
  if(!last){rememberReader();return;}
  if(opening||fileBusy)return;
  const file=await bookFile(id).catch(()=>undefined);
  if(opening||fileBusy)return;
  if(!file||!await open(last,new File([file],last.name,{type:file.type}),true)){
    if(!file||current===last){clearReader();flash('Could not resume the last book. Choose a book from the library.');}
  }
}).catch(()=>flash('Library storage is unavailable in this browser. You can still open a file.')).finally(()=>keepDictionaryOnDevice(()=>!fileBusy&&!draining));
if(import.meta.env.PROD && import.meta.env.VITE_BOOK_QA!=='1' && 'serviceWorker' in navigator){
  navigator.serviceWorker.register('/reader-worker.js').catch(()=>{});
}

setupBackup(files=>intake(files));

