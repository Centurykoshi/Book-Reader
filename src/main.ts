import {lastPlace} from './store';
import {progressiveImports,isBuilding,cancelBuild,buildLock} from './progressive-import';
import {setupBackup} from './backup';
import {createShelfSync,epubShelfSource,pdfShelfSource,adoptShelfLocation,shelfLocation} from './shelf-sync';
import type {ShelfRecord,ShelfSource} from './shelf-model';
import {scoped} from './shelf';
import {keepDictionaryOnDevice} from './dictionary-cache';
import {pdfReimportDialog} from './pdf-reimport-dialog';
import {decidePdfCopy,inspectPdfCopy,isPdfCopyKey,pdfConversionRevision,pdfCopyShelfBadges} from './pdf-reimport';
import {bindEpubPageFlip} from './epub-page-flip';
import {canOpenPageFlip} from './epub-edge-tap';
import {createEpubSwipe,epubFooter,type EpubLabel} from './epub-reading';
import {animatePaperTurn} from './epub-page-curl';
import {preloadStPageFlip,startStPageFlip} from './st-page-flip';
import {captureEpubOutgoing,type OutgoingPage} from './epub-outgoing-slide';
import {epubRustle} from './epub-rustle';
import {originalId,stopEdition} from './auto-epub';
import {isEdition,editionBook,editionId,findBook,writeEdition} from './store';
import {assertConverting,whileConverting} from './epub-abort';
import type { ImportedPdf as PdfImportWork } from './pdf-book-import-types';
import {coverGallery} from './covers';
import {shelfTitle} from './bookshelf';
import {followMobileViewport} from './reader-viewport';
import {canNavigateFrom,isRightEdge,touchTurn} from './reader-gestures';
import {themes,type Theme} from './themes';
import {appearanceFamily} from './appearance-model';
import {setupAppearance} from './appearance';
import {setupHighlightPicker} from './highlight-picker';
import {DEFAULT_HIGHLIGHT,validHighlightColor} from './highlight-colors.mjs';
import {applyChrome,customChrome} from './appearance-palette.mjs';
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
const originalKey='book-reader-pdf-original';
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
let appearanceIdentity='light', originalPdf=false;
try{originalPdf=localStorage.getItem(originalKey)==='true';}catch{}
let books:Book[]=[];
let mountedPart:Book['build'];
let portableOpening=false;
function pendingPage(book:Book,n:number){
  const part=book.build;
  if(!part||n<=part.ready)return '';
  const done=sections.processed(book);
  if(!isBuilding(book.id))return 'Conversion paused. Reopen this book to continue. Pages 1–'+part.ready+' are ready.';
  return 'Page '+n+' is being prepared. '+done+' of '+part.total+' processed · Pages 1–'+part.ready+' ready.';
}
function sectionStatus(book:Book){
  const part=book.build;
  if(!part)return 'EPUB · '+shortBytes(book.size);
  return isBuilding(book.id)?sections.processed(book)+' / '+part.total+' processed · '+part.ready+' ready':'Paused · '+part.ready+' of '+part.total+' ready';
}
const sections=progressiveImports(book=>{
  const saved=books.find(b=>b.id===book.id);
  if(saved&&saved.added===book.added){
    saved.size=book.size;saved.build=book.build;
    if(current?.id===book.id&&current.added===book.added){
      current.size=book.size;current.build=book.build;
      $('filetype').textContent=book.build?sectionStatus(book):'EPUB';
      epubJump.refreshAvailability();
      const target=current.pendingPdfPage?.page,active=view;
      if(target&&active&&mountedPart&&target>mountedPart.ready&&
        (!book.build||target<=book.build.ready)&&!portableOpening&&!controls.hidden&&!visitingPassage){
        portableOpening=true;
        void continueReading(active,target).catch(e=>flash(shortError(e))).finally(()=>{portableOpening=false;});
      }
    }
    const meta=library.querySelector<HTMLElement>('[data-section-id="'+CSS.escape(book.id)+'"]');
    if(meta){
      meta.textContent=sectionStatus(book);
      meta.closest('button')?.setAttribute('aria-label',book.name+' · '+meta.textContent);
    }
  }
});
const shelfPicker=$<HTMLInputElement>('shelf-file');
let requestedShelf:ShelfRecord|undefined;
const metadataShelf=createShelfSync(()=>{list();void reconcileSavedShelf();},failed=>{$('shelf-sync-note').hidden=!failed;});
if(metadataShelf.enabled)$('reader-storage-copy').textContent='Files are stored on this device. EPUB and PDF titles and reading progress sync to your account.';
const shelfPositionKey=(book:Book)=>JSON.stringify(shelfLocation(book));
let shelfPositionAtOpen='';
let originals=new Set<string>();
const hiddenKey=scoped('luma-hidden-shelf-v1');
const hiddenShelf=new Set<string>();
try{for(const key of JSON.parse(localStorage.getItem(hiddenKey)??'[]'))if(typeof key==='string')hiddenShelf.add(key);}catch{}
function hideShelf(key:string,hidden:boolean){
  if(hidden)hiddenShelf.add(key);else hiddenShelf.delete(key);
  try{localStorage.setItem(hiddenKey,JSON.stringify([...hiddenShelf]));}catch{}
}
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
  if(persisted&&current&&!visitingPassage&&!current.pendingPdfPage){
    const book=current;
    if(book.shelfSource){
      const place=shelfPositionKey(book);
      if(place!=='null'&&place!==shelfPositionAtOpen){
        shelfPositionAtOpen=place;
        book.shelfProgressAt=Math.max(Date.now(),(book.shelfProgressAt??0)+1);
        metadataShelf.queue(book.shelfSource,book);
      }
    }
    void updateBook(book).catch(()=>flash('Could not save your reading position in this browser.'));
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
let disposeStTurn:(()=>void)|undefined;
let warmTimer=0,warmPage:{key:string;page:OutgoingPage}|undefined;
let committedEpub:OutgoingPage|undefined;
const didMove=(a:Position,b:Position)=>a.page!==b.page||a.cfi!==b.cfi||Math.abs((a.fraction??0)-(b.fraction??0))>1e-8;
function warmKey(){
  const r=surface.getBoundingClientRect();
  return [current?.id,position.cfi,position.page,position.fraction,appearanceIdentity,Math.round(r.width),Math.round(r.height)].join('|');
}
function clearWarm(){
  clearTimeout(warmTimer);warmTimer=0;
  warmPage?.page.dispose();warmPage=undefined;
}
function scheduleWarm(){
  if(disposeStTurn||committedEpub){clearWarm();return;}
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
  if(!activeEpubScale()&&old?.key===warmKey())return old.page;
  old?.page.dispose();
  if(!activeEpubScale())return captureEpubOutgoing(surface);
}

let selectedHighlight=DEFAULT_HIGHLIGHT;
const marks=readingMarks({surface,viewport:content,position:()=>position,highlightColor:()=>selectedHighlight});
const dict=wordUI({surface,viewport:content,marks,button:$('dictionary'),libraryButton:$('library-dictionary'),current:()=>current,position:()=>position,book:id=>books.find(b=>b.id===originalId(id)),openAt:jumpTo});
$('reading-notes').onclick=()=>dict.showMarks();
const shortBytes=(b:number)=>b>=1024*1024?(b/(1024*1024)).toFixed(1)+' MB':Math.max(1,Math.round(b/1024))+' KB';
const statusText=(text:string)=>{status.textContent=text;status.hidden=!text;};
function flash(text:string){
  clearTimeout(toastTimer); toast.textContent=text; toast.hidden=false;
  toastTimer=window.setTimeout(()=>toast.hidden=true,6500);
}
function readPosition(pos:Position){
  if(pos.sourcePage&&mountedPart)pos={...pos,sourceTotal:mountedPart.total};
  // A reflowed spread may contain several markers. Use the verified
  // visible anchor, even when the renderer reports the last page on screen.
  if(pos.sourcePage&&pos.sourceTotal&&pos.sourcePage<=pos.sourceTotal)
    epubLabel={...epubLabel,source:{page:pos.sourcePage,total:pos.sourceTotal}};
  position=pos;dict.refresh();marks.positionChanged();
  scheduleWarm();
  if(current&&!visitingPassage&&!current.pendingPdfPage) current.pos=pos;
  if(document.activeElement!==seek) seek.value=String(Math.round((pos.fraction??0)*100));
  if(current?.ext==='epub'){
    const label=mountedPart&&epubLabel.source
      ?{...epubLabel,source:{...epubLabel.source,total:mountedPart.total}}:epubLabel;
    const display=epubFooter(pos,view?.pages,label);
    $('location').textContent=display.label;
    $('epub-percent').textContent=display.percent;
    if(display.percent)$('epub-percent').setAttribute('aria-label',display.percent+(epubLabel.source?' through source pages':' read'));
    else $('epub-percent').removeAttribute('aria-label');
  }else $('location').textContent=(view?.pages||pos.page) ? 'Page '+(pos.page??1)+(view?.pages?' of '+view.pages:'') : Math.round((pos.fraction??0)*100)+'%';
  const location=$('location').textContent??'Reading position';
  const spoken=current?.ext==='epub'&&epubLabel.source?'Page '+epubLabel.source.page+' of '+(mountedPart?.total??epubLabel.source.total):location;
  footerTrigger.setAttribute('aria-label',current?.ext==='epub'&&location==='Go to position'?'Go to reading position':spoken+', go to position');
  $('page-jump').hidden=!view?.pages;
  pageNumber.max=String(view?.pages??1);
  if(document.activeElement!==pageNumber)pageNumber.value=String(pos.page??1);
  previous.disabled=(pos.page??0)===1 || (pos.page===undefined&&(pos.fraction??0)<.0001);
  next.disabled=mountedPart?false:view?.pages?pos.page===view.pages:pos.page===undefined&&(pos.fraction??0)>=.99998;
  if(persisted && current && !visitingPassage && !current.pendingPdfPage){
    clearTimeout(storeTimer);
    storeTimer=window.setTimeout(flushPosition,180);
  }
}
function mobile(next:'library'|'reader'){app.dataset.mobile=next;}
let activeReaderTheme:Theme=themes.light;
const highlightUI=setupHighlightPicker((value,custom)=>appearanceSettings.setHighlight(value,custom),dismissEpubMenuGesture);
const appearanceSettings=setupAppearance((theme,base,custom)=>{
  activeReaderTheme=theme;
  document.body.dataset.theme=base;
  appearanceIdentity=JSON.stringify([base,theme.page,theme.ink,theme.layout]);
  document.body.toggleAttribute('data-custom-appearance',custom);
  applyChrome(document.body,custom?customChrome(theme.page,theme.ink):null);
  if(!custom){
    document.body.style.setProperty('--page',themes[base].page);
    document.body.style.setProperty('--ink',themes[base].ink);
    document.body.style.colorScheme=themes[base].scheme;
  }
  surface.style.setProperty('--link',theme.link);
  surface.style.setProperty('--page',theme.page);
  surface.style.setProperty('--ink',theme.ink);
  surface.toggleAttribute('data-custom-layout',custom);
  if(theme.layout){
    const layout=theme.layout;
    const family=appearanceFamily(layout);
    if(family)surface.style.setProperty('--appearance-family',family);
    else surface.style.removeProperty('--appearance-family');
    surface.style.setProperty('--appearance-size',layout.size+'px');
    surface.style.setProperty('--appearance-spacing',String(layout.spacing));
    surface.style.setProperty('--appearance-measure',layout.measure+'ch');
    surface.toggleAttribute('data-custom-margin',layout.margin!==undefined);
    surface.toggleAttribute('data-custom-paragraph',layout.paragraphSpacing!==undefined);
    surface.toggleAttribute('data-custom-alignment',layout.alignment!==undefined);
    for(const [k,v] of Object.entries({margin:layout.margin===undefined?undefined:layout.margin+'px',letter:layout.letterSpacing===undefined?undefined:layout.letterSpacing+'em',word:layout.wordSpacing===undefined?undefined:layout.wordSpacing+'em',paragraph:layout.paragraphSpacing===undefined?undefined:layout.paragraphSpacing+'em',alignment:layout.alignment})){
      if(v===undefined)surface.style.removeProperty('--appearance-'+k);else surface.style.setProperty('--appearance-'+k,v);
    }
  }else {surface.removeAttribute('data-custom-margin');surface.removeAttribute('data-custom-paragraph');surface.removeAttribute('data-custom-alignment');for(const key of ['family','size','spacing','measure','margin','letter','word','paragraph','alignment'])surface.style.removeProperty('--appearance-'+key);}
  original.checked=originalPdf;
  view?.recolor?.();
  marks.refresh();clearWarm();scheduleWarm();
},(color,custom)=>{selectedHighlight=validHighlightColor(color)??DEFAULT_HIGHLIGHT;highlightUI.apply(selectedHighlight,custom);});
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

function stopTurn(stopSound=true){
  if(stopSound)rustle.stop();
  if(turnElement)delete turnElement.dataset.turn;
  turnElement=undefined;
  for(const effect of animation)effect.cancel();
  animation=[];
  disposeStTurn?.();disposeStTurn=undefined;
  turnOverlay?.remove();
  turnOverlay=undefined;
}
function turn(direction:Direction,active:View,outgoing?:OutgoingPage){
  if(motion.matches||!active.paginated){outgoing?.dispose();return;}
  const element=surface.querySelector<HTMLElement>('.pdf-reading-text:not([hidden]), .pdf-sheet, foliate-view');
  if(!element){outgoing?.dispose();return;}
  stopTurn();
  const forward=(direction==='next')!==(current?.ext!=='epub'&&!!active.rtl);
  const layout=element.matches('.pdf-sheet')?element:surface;
  const epub=current?.ext==='epub';
  if(epub){
    const st=startStPageFlip(layout,forward,outgoing,()=>rustle.commit(),()=>{
      if(turnOverlay===st?.root){stopTurn(false);scheduleWarm();}
    });
    if(st){
      turnElement=element;turnOverlay=st.root;disposeStTurn=st.dispose;
      element.dataset.turn=st.root.dataset.turn!;
    }else{outgoing?.dispose();rustle.commit();}
    return;
  }
  const effect=animatePaperTurn(layout,forward,outgoing);
  if(!effect)return;
  turnElement=element;turnOverlay=effect.root;animation=effect.effects;
  element.dataset.turn=effect.root.dataset.turn!;
  void Promise.allSettled(animation.map(motion=>motion.finished)).then(()=>{
    if(turnOverlay===effect.root)stopTurn(false);
  });
}
motion.addEventListener('change',()=>{if(motion.matches){stopTurn();clearWarm();}else {if(current?.ext==='epub')preloadStPageFlip();scheduleWarm();}});
window.visualViewport?.addEventListener('resize',()=>{if(disposeStTurn)stopTurn();scheduleWarm();},{passive:true});
async function continueReading(active:View,target?:number){
  const book=current,part=mountedPart;
  if(!book||!part||view!==active)return;
  const latest=await findBook(book.id);
  if(!latest||view!==active||current!==book)return;
  book.build=latest.build;book.size=latest.size;
  const destination=target??part.ready+1;
  if(latest.build&&destination>latest.build.ready){
    if(!isBuilding(book.id))sections.resume(book);
    flash(pendingPage(book,destination));
    return;
  }
  const bytes=await bookFile(book.id);
  if(!bytes||view!==active||current!==book)return;
  const outgoing=target===undefined&&!motion.matches?takeWarm():undefined;
  if(outgoing?.ready()){
    outgoing.root.dataset.sectionBridge='true';
    outgoing.root.classList.remove('epub-corner-staging');
    outgoing.sheet.classList.add('epub-outgoing-visible');
  }
  let used=false;
  try{
    if(await open(book,new File([bytes],book.name,{type:bytes.type}),true)){
      const incoming=view;
      if(await incoming?.gotoSourcePage?.(destination)&&incoming===view&&target===undefined){
        turn('next',incoming,outgoing);used=true;
      }
    }
  }finally{if(!used)outgoing?.dispose();}
}
function finishPendingNavigation(book:Book|undefined,before:Position){
  const pending=book?.pendingPdfPage;
  if(!book||!pending||current!==book||visitingPassage||!didMove(before,position))return;
  const actual=book.ext==='pdf'?position.page:position.sourcePage;
  if(!actual)return;
  delete book.pendingPdfPage;
  book.pos=position;
  book.shelfProgressAt=Math.max(book.shelfProgressAt??0,pending.at);
  if(actual===pending.page){
    // Reaching the waiting page adopts the existing remote timestamp, not
    // a new local movement that could overwrite another device's progress.
    shelfPositionAtOpen=shelfPositionKey(book);
  }
  readPosition(position);
}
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
        const job=navigation.shift()!,bookBefore=current,before=position;
        stopTurn();
        if('fraction' in job){await active.seek(job.fraction);finishPendingNavigation(bookBefore,before);continue;}
        if('sourcePage' in job){
          if(mountedPart&&job.sourcePage>mountedPart.ready){await continueReading(active,job.sourcePage);finishPendingNavigation(bookBefore,before);break;}
          if(!await active.gotoSourcePage?.(job.sourcePage))flash('Could not open that page. Your place is unchanged.');
          else finishPendingNavigation(bookBefore,before);
          continue;
        }
        const button=job.direction==='prev'?previous:next;
        if(button.disabled)continue;
        if(job.direction==='next'&&mountedPart&&active.atEnd?.()){
          await continueReading(active);finishPendingNavigation(bookBefore,before);break;
        }
        const outgoing=current?.ext==='epub'&&!motion.matches?takeWarm():undefined;
        if(!outgoing&&current?.ext==='epub')clearWarm();
        committedEpub=outgoing;
        // Foliate can issue an intermediate relocate for the page-sized
        // gap at a chapter boundary. Hold the real old spread and let its
        // navigation promise finish before capturing the actual destination.
        if(outgoing?.ready()){
          outgoing.root.classList.remove('epub-corner-staging');
          outgoing.sheet.classList.add('epub-outgoing-visible');
        }
        dict.reset();
        try{await active[job.direction]();}
        catch(error){outgoing?.dispose();throw error;}
        finally{if(committedEpub===outgoing)committedEpub=undefined;}
        if(view===active)finishPendingNavigation(bookBefore,before);
        if(view===active&&navigation.length===0&&didMove(before,position))turn(job.direction,active,outgoing);
        else outgoing?.dispose();
        if(view===active&&job.direction==='next'&&mountedPart&&!didMove(before,position)&&epubLabel.source?.page===mountedPart.ready){
          await continueReading(active);finishPendingNavigation(bookBefore,before);break;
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
  if(e.key==='Escape'&&highlightUI.isOpen()){e.preventDefault();highlightUI.close(true);return;}
  if(e.key==='Escape'&&appearance.open){appearance.open=false;$('theme').focus();return;}
  if(e.key==='Escape'&&progress.open){progress.open=false;$('position-summary').focus();return;}
  if(!view||e.defaultPrevented||e.ctrlKey||e.metaKey||e.altKey||e.shiftKey||e.isComposing||
    appearance.open||progress.open||highlightUI.isOpen()||!document.querySelector<HTMLElement>('.dictionary-panel')?.hidden)return;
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
      if(highlightUI.isOpen()){dismissEpubMenuGesture();highlightUI.close();}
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
    appearance.open=false;highlightUI.close();
  });
}
content.addEventListener('pointerdown',()=>stopTurn(),{capture:true});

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
  const gestureOpen=()=>current?.ext!=='epub'&&!!view?.paginated&&!controls.hidden&&!appearance.open&&!progress.open&&!highlightUI.isOpen()&&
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
  if(current?.ext==='epub'&&(appearance.open||progress.open||highlightUI.isOpen()||epubJump.isOpen()))epubMenuDismissedUntil=performance.now()+515;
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
  const can=()=>current?.ext==='epub'&&!!view?.paginated&&!controls.hidden&&!appearance.open&&!progress.open&&!highlightUI.isOpen()&&!epubJump.isOpen()&&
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
  discardSideTap();stopTurn();progress.open=false;appearance.open=false;highlightUI.close();dict.reset();
  const source=epubLabel.source&&mounted.gotoSourcePage?epubLabel.source:undefined;
  const book=current,part=mountedPart;
  const total=part?.total??source?.total??mounted.pages;
  epubJump.open({total,value:position.sourcePage??source?.page??position.page??Math.round((position.fraction??0)*100),
    availability:part?(n:number)=>pendingPage(book,n):undefined,
    loaded:part?.ready,
    title:epubLabel.chapter||$('booktitle').textContent||'Book position',preview:mounted.previewPageFlip,
    select:n=>{if(view===mounted)request(source||part?{sourcePage:n}:{fraction:total?(total>1?(n-1)/(total-1):0):n/100});}});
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
  const found=new Set(books.flatMap(b=>b.shelfSource?[b.shelfSource.key]:[]));
  const remote=metadataShelf.all().filter(b=>!found.has(b.key)&&!hiddenShelf.has(b.key));
  $('count').textContent=String(books.length+remote.length);
  covers.reset();library.replaceChildren();
  const filter=query.value.trim().toLowerCase();
  const copyBadges=pdfCopyShelfBadges(books);
  const selected=books.filter(b=>!filter||(b.name+' '+labels[b.ext]).toLowerCase().includes(filter));
  const elsewhere=remote.filter(b=>!filter||(b.name+' '+b.ext).toLowerCase().includes(filter));
  if(!selected.length&&!elsewhere.length){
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
    if(book.build){meta.dataset.sectionId=book.id;meta.textContent=sectionStatus(book);}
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
      if(!confirm('Remove “'+book.name+'” from this browser? Your original file won’t change. This browser will remember your reading position.'+(book.shelfSource?' This hides it here only.':'')))return;
      try{
        if(originalId(current?.id??'')===book.id) clearReader();
        cancelBuild(book.id);
        await stopEdition(book.id);
        let key=isPdfCopyKey(book.id)?book.id:book.shelfSource?.key;
        if(!key&&book.ext==='epub'){
          const data=await bookFile(book.id);
          if(data)key=await localEpubKey(data).catch(()=>undefined);
        }
        await removeBook(book.id,key);
        if(book.shelfSource)hideShelf(book.shelfSource.key,true);
        covers.remove(book.id); books=books.filter(b=>b.id!==book.id); list();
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
  for(const book of elsewhere.sort((a,b)=>(b.progress?.at??0)-(a.progress?.at??0)||a.name.localeCompare(b.name))){
    const row=document.createElement('div');row.className='book-row shelf-remote';row.setAttribute('role','listitem');
    const info=document.createElement('div');info.className='shelf-remote-info';
    const title=document.createElement('strong');title.textContent=shelfTitle(book.name,book.ext);
    const detail=document.createElement('small');
    const position=book.progress?.fraction!==undefined?' · '+Math.round(book.progress.fraction*100)+'% read':'';
    detail.textContent=labels[book.ext]+' · Not on this device'+position;
    const choose=document.createElement('button');choose.type='button';choose.className='shelf-attach';
    choose.textContent='Add file on this device';choose.setAttribute('aria-label',choose.textContent+' for '+title.textContent);
    choose.onclick=()=>{if(!fileBusy){requestedShelf=book;shelfPicker.accept='.'+book.ext;shelfPicker.click();}};
    info.append(title,detail);row.append(info,choose);library.append(row);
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
  committedEpub?.dispose();
  committedEpub=undefined;
  stopTurn();navigation=[];appearance.open=false;highlightUI.close();$('pdf-appearance').hidden=true;
  dict.reset();marks.clear();$('reading-notes').hidden=true;
  flushPosition();
  visitingPassage=false;$('passage-status').hidden=true;
  view?.destroy();view=undefined; persisted=false;
  for(const child of Array.from(surface.children))if(!child.hasAttribute('data-section-bridge'))child.remove();
  content.scrollTop=0;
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
    if(!place&&book.shelfSource&&!job?.saving)adoptShelfLocation(book,metadataShelf.get(book.shelfSource.key));
    return await open(book,new File([file],book.name,{type:file.type}),true,place,job);
  }catch(e){if(!job?.controller.signal.aborted)flash(shortError(e));return false;}
}
async function openPreferred(book:Book){
  return openStored(book);
}

// A legacy shelf may contain only PDF bytes or a preference for the old
// PDF renderer. Keep the original for export, but mount only an EPUB.
async function openLegacy(book:Book,file:File,place?:Position,job?:PdfImportWork){
  const work=job??{controller:new AbortController(),saving:false};
  const signal=work.controller.signal,priorBusy=fileBusy;
  fileBusy=true;
  setPdfLoading(file,work);
  try{
    let copy=await editionBook(book.id);
    let bytes=copy?.ext==='epub'?await bookFile(copy.id):undefined;
    if(!copy||!bytes){
      const {makeImportedBook}=await import('./pdf-book-import');
      const id=editionId(book.id);
      bytes=await makeImportedBook(file,id,signal,(n,total,phase)=>{
        if(!signal.aborted&&phase==='Converted')showPreparation(n,total);
      });
      await validate(new File([bytes],'reading.epub'),'epub');
      assertConverting(signal);
      copy={id,name:book.name.replace(/\.pdf$/i,'.epub'),ext:'epub',added:book.added,
        opened:0,size:bytes.size,pos:{fraction:book.pos?.fraction}};
      work.saving=true;$('pdf-import-cancel').hidden=true;
      await writeEdition(book.id,{kind:'ready',preferred:'epub',message:'EPUB ready.'},copy,bytes);
    }
    assertConverting(signal);
    const desired=place?.page??book.pendingPdfPage?.page??(!copy.opened?book.pos?.page:undefined);
    if(desired)copy.pendingPdfPage={page:desired,at:book.pendingPdfPage?.at??book.opened};
    const opened=await open(copy,new File([bytes],copy.name,{type:'application/epub+zip'}),true,undefined,work);
    if(!opened)clearReader();
    return opened;
  }catch(error){
    clearReader();
    if(!signal.aborted)flash('Could not open an EPUB. '+shortError(error));
    return false;
  }finally{
    fileBusy=priorBusy;
    if(pdfImport===work){
      pdfImport=undefined;delete app.dataset.pdfLoading;$('library').inert=false;
      $('pdf-import-loading').hidden=true;
    }
  }
}

function showPreparation(n:number,goal:number){
  const label=$('pdf-import-label');
  const text=n>=goal?'Opening EPUB…':'Preparing EPUB · '+n+' of '+goal+' pages ready';
  if(label.textContent!==text)label.textContent=text;
}
async function jumpTo(id:string,place:Position){
  const source=isEdition(id)?await editionBook(originalId(id)):books.find(b=>b.id===id);
  if(!source){flash('This book is no longer in this browser’s library.');return false;}
  return openStored(source,place);
}
$('resume-progress').onclick=()=>{if(current)void openStored(current);};
// A partial reading copy can be behind the saved physical page. Resume
// the existing job from disk without showing an earlier section.
async function resumeToPage(book:Book,job?:PdfImportWork){
  const work=job??{controller:new AbortController(),saving:false};
  const signal=work.controller.signal;
  const priorBusy=fileBusy;
  fileBusy=true;
  setPdfLoading(new File([],book.name),work);
  $('pdf-import-label').textContent='Continuing text conversion…';
  const token=opening;
  $('pdf-import-cancel').textContent='Pause and return to library';
  let release!:()=>void;
  const readable=new Promise<void>(resolve=>release=resolve);
  const ready=()=>{if(!book.build||book.build.ready>=(book.pendingPdfPage?.page??1))release();};
  const goal=book.pendingPdfPage!.page;
  const progress=(n:number)=>{if(pdfImport===work)showPreparation(n,goal);};
  progress(book.build!.ready);
  const abort=()=>{cancelBuild(book.id);release();};
  signal.addEventListener('abort',abort,{once:true});
  try{
    const task=sections.resume(book,{ready,progress});
    await Promise.race([task,readable]);
    if(token!==opening)return false;
    if(signal.aborted){clearReader();return false;}
    if(book.build&&book.build.ready<(book.pendingPdfPage?.page??1)){
      clearReader();flash('Could not resume conversion. Your saved place is safe.');return false;
    }
    work.saving=true;
    $('pdf-import-cancel').hidden=true;
    return await openStored(book,undefined,work);
  }finally{
    signal.removeEventListener('abort',abort);
    fileBusy=priorBusy;
    if(pdfImport===work){
      pdfImport=undefined;delete app.dataset.pdfLoading;$('library').inert=false;
      $('pdf-import-loading').hidden=true;$('pdf-import-cancel').textContent='Cancel';
    }
  }
}
async function open(book:Book,file:File,isStored:boolean,place?:Position,job?:PdfImportWork):Promise<boolean>{
  if(job)assertConverting(job.controller.signal);
  if(book.ext==='pdf')return openLegacy(book,file,place,job);
  if(!place&&isStored&&book.build&&book.pdfSourceKey&&!isBuilding(book.id)&&
     (book.pendingPdfPage?.page??0)>book.build.ready)return resumeToPage(book,job);
  const token=++opening;
  close();mountedPart=book.build;current=book;visitingPassage=!!place;position=place??book.pos??{};void marks.activate(book);
  const pending=!place?book.pendingPdfPage:undefined;
  const requested=pending&&(!book.build||pending.page<=book.build.ready)?pending:undefined;
  let initialSourceAccepted=false;
  configureEpubFooter(book.ext==='epub');

  libraryToggle.hidden=false;
  setLibraryExpanded(false);
  refreshEditionTools();mobile('reader'); surface.hidden=false; empty.hidden=true; controls.hidden=true;
  $('filetype').textContent=book.build?sectionStatus(book):labels[book.ext];$('booktitle').textContent=book.name.replace(/\.[^.]*$/,'');
  statusText(job?'':'Opening '+labels[book.ext]+'…');
  try{
    const mounted=await mount(file,book.ext,position,{
      surface,viewport:content,position:pos=>{if(token===opening)readPosition(pos);},ebookLocation:label=>{if(token===opening)epubLabel=label;},alive:()=>token===opening,theme:()=>activeReaderTheme,originalPdf:()=>originalPdf,readingView:()=>readingViewOn,fit:()=>({fit,zoom}),onSource:bindSource,
      initialPdfPage:requested?{page:requested.page,editionId:book.id}:undefined,
      initialPdfPageResult:accepted=>{if(token===opening)initialSourceAccepted=accepted;},
    });
    if(token!==opening||job?.controller.signal.aborted){mounted.destroy();return false;}
    view=mounted;
    if(requested&&book.pendingPdfPage===requested){
      const actual=book.ext==='pdf'?position.page:position.sourcePage;
      if(initialSourceAccepted&&actual===requested.page){
        delete book.pendingPdfPage;book.pos=position;book.shelfProgressAt=requested.at;
      }else if(!initialSourceAccepted){
        // Invalid physical page or wrong marker identity: don't paint it as
        // successfully restored and don't overwrite the local exact position.
        flash('The synced page is unavailable in this reading copy. Your previous place is kept.');
      }else flash('The synced page has not opened yet. Your previous place is kept.');
    }else if(pending&&book.build&&pending.page>book.build.ready){
      flash(pendingPage(book,pending.page));
    }
    $('pdf-appearance').hidden=book.ext!=='pdf';
    if(!visitingPassage)book.opened=Date.now();
    if(!isStored){
      try {
        if(job){job.saving=true;$('pdf-import-cancel').hidden=true;}
        await saveBook(book,file,!!job||!!book.shelfSource);rememberStoredBook(book);persisted=true;
      }catch(error){
        if((job||book.shelfSource)&&databaseErrorNamed(error,'ConstraintError')){
          // A tab without Web Locks can lose the atomic add race. Reopen
          // the committed edition instead of replacing bytes or its position.
          const existing=await findBook(book.id);
          if(!existing||existing.ext!==book.ext||existing.pdfSourceKey!==book.pdfSourceKey)
            throw Error('This reading copy couldn’t be saved. The saved book was not changed.');
          if(job)job.openedExisting=true;rememberStoredBook(existing);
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
    shelfPositionAtOpen=shelfPositionKey(book);
    if(persisted&&!visitingPassage){
      rememberReader(book);
      if(book.shelfSource){
        if(hiddenShelf.has(book.shelfSource.key))hideShelf(book.shelfSource.key,false);
        // Opening alone must not publish a different representation or
        // rewrite a remote exact CFI. New progress is queued on actual movement.
        const remote=metadataShelf.get(book.shelfSource.key);
        metadataShelf.queue(book.shelfSource,remote?.progress||book.pendingPdfPage?undefined:book);
      }
    }
    readPosition(position);list();
    if(book.ext==='epub'){
      // Leave the first paint free of page-turn assets.
      requestAnimationFrame(()=>requestAnimationFrame(()=>{
        if(token!==opening||view!==mounted)return;
        rustle.preload();
        if(!motion.matches)preloadStPageFlip();
      }));
    }
    refreshEditionTools();
    if(persisted&&book.build&&!isBuilding(book.id))sections.resume(book);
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
  temporaryDownload.textContent=item.book.ext==='pdf'?'Save PDF file':'Save EPUB file';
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
          if(winner?.pdfSourceKey===item.book.pdfSourceKey&&winner?.ext===item.book.ext)return winner;
        }
        throw error;
      }
    };
    const stored=navigator.locks?await navigator.locks.request('luma-epub-import:'+item.book.id,save):await save();
    rememberStoredBook(stored);
    if(item.source)await keepOriginal(stored,item.source);
    if(stored.shelfSource)metadataShelf.queue(stored.shelfSource,stored);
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
  // Load the EPUB engine in parallel with conversion and validation.
  void import('foliate-js/view.js').catch(()=>{});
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
  if(book.ext==='pdf'||!isPdfCopyKey(book.id)||originals.has(key))return;
  try{
    await saveOriginalPdf(book.id,key,file);
    originals.add(key);list();
  }catch{flash('Reading copy saved. The original PDF could not be stored. Keep your own copy.');}
}
async function intakePdf(file:File,target?:PdfReimportTarget,attach?:ShelfRecord){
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
    const source=metadataShelf.enabled?pdfShelfSource(file,id):undefined;
    if(attach&&source?.key!==attach.key)throw Error('This is a different PDF. Choose the same original file; its name can be different.');
    const remote=source?metadataShelf.get(source.key)??attach:undefined;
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
      if(source&&(!stored.pdfSourceKey||stored.id===source.key.replace('pdf:','pdf-epub-v1:'))){
        registerShelf(stored,source,remote);void updateBook(stored).catch(()=>{});
      }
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
    type OpenResult={opened:boolean;duplicate:boolean};
    let release!:(result:OpenResult)=>void;
    const readable=new Promise<OpenResult>(resolve=>{release=resolve;});
    let handedOff=false;
    let draft:Book|undefined,untrack:(()=>void)|undefined;
    const work=async()=>{
      const [known,memory]=await whileConverting(signal,()=>Promise.all([
        findBook(plan.id),lastPlace(plan.id).catch(()=>undefined)
      ]));
      if(known){
        rememberStoredBook(known);
        return {opened:await openStored(known,undefined,job),duplicate:true};
      }
      const stem=(remote?.name??file.name).replace(/\.pdf$/i,'');
      const name=plan.improved?stem+' (Improved).epub':stem+'.epub';
      let skipSections=false,completed=0;
      assertConverting(signal);
      const seed:Book={id:plan.id,name,ext:'epub',size:0,added:0,opened:0,pdfSourceKey:id,pdfConversionRevision};
      if(memory?.page)seed.pendingPdfPage={page:memory.page,at:memory.at};
      else if(memory?.fraction){seed.pos={fraction:memory.fraction};seed.shelfProgressAt=memory.at;}
      if(source&&!plan.improved){seed.shelfSource=source;adoptShelfLocation(seed,remote,true);}
      const applyPlace=(book:Book)=>{
        book.pendingPdfPage=seed.pendingPdfPage;book.pos=seed.pos;book.shelfProgressAt=seed.shelfProgressAt;
      };
      const showSection=async(book:Book,data:Blob)=>{
        if(handedOff||book.build&&(seed.pendingPdfPage?.page??1)>book.build.ready)return;
        applyPlace(book);
        job.saving=true;$('pdf-import-cancel').hidden=true;
        const part=new File([data],name,{type:'application/epub+zip'});
        const opened=await open(book,part,true,undefined,job);
        if(!opened)throw Error('Could not open the first reading section.');
        handedOff=true;
        release({opened:true,duplicate:false});
      };
      const publish=async(data:Blob,ready:number,total:number)=>{
        assertConverting(signal);
        if(skipSections||ready<Math.min(10,total))return;
        if(draft){await sections.advance(draft,data,signal,ready);await showSection(draft,data);return;}
        const part=new File([data],name,{type:'application/epub+zip'});
        await validate(part,'epub');
        const book:Book={id:plan.id,name,ext:'epub',size:part.size,added:Date.now(),opened:0,
          pdfSourceKey:id,pdfConversionRevision,pdfOriginalLibraryId:plan.legacySourceId,
          build:{token:crypto.randomUUID(),ready,total}};
        if(source&&!plan.improved)book.shelfSource=source;
        applyPlace(book);
        assertConverting(signal);job.saving=true;$('pdf-import-cancel').hidden=true;
        try{
          await saveBook(book,part,true,{source:file});
        }catch(error){
          job.saving=false;$('pdf-import-cancel').hidden=false;
          if(databaseErrorNamed(error,'ConstraintError'))throw error;
          // Quota or unsupported source storage: retain the normal complete-file path.
          skipSections=true;return;
        }
        draft=book;
        job.saving=false;$('pdf-import-cancel').hidden=false;
        $('pdf-import-cancel').textContent='Pause and return to library';
        originals.add(id);rememberStoredBook(book);
        untrack=sections.track(book,job.controller);
        await showSection(book,part);
      };
      const converted=await makeImportedBook(file,plan.id,signal,(page,total,phase)=>{
        if(signal.aborted)return;
        if(phase==='Converted'){
          completed=page;
          if(draft)sections.progress(draft,page);
        }
        if(handedOff)return;
        const requested=seed.pendingPdfPage?.page??1;
        if(requested>total)delete seed.pendingPdfPage;
        if(phase==='Converted')showPreparation(completed,skipSections?total:Math.min(total,Math.max(10,seed.pendingPdfPage?.page??1)));
      },publish,undefined,seed.pendingPdfPage?.page);
      if(draft){
        await sections.advance(draft,converted,signal);
        await showSection(draft,converted);
        return {opened:true,duplicate:false};
      }
      // Short books and quota fallbacks wait for a validated final EPUB.
      const readingFile=plan.improved||remote?new File([converted],name,{type:converted.type}):converted;
      await whileConverting(signal,()=>validate(readingFile,'epub'));
      const item:Book={id:plan.id,name:readingFile.name,ext:'epub',size:readingFile.size,
        added:Date.now(),opened:0,pdfSourceKey:id,pdfConversionRevision,
        pdfOriginalLibraryId:plan.legacySourceId};
      if(source&&!plan.improved)item.shelfSource=source;
      applyPlace(item);
      const opened=await open(item,readingFile,false,undefined,job);
      return {opened,duplicate:false};
    };
    const run=()=>whileConverting(signal,work);
    // The lock protects this book until completion. Only foreground controls
    // are released when the first durable section is ready.
    const task=(navigator.locks?navigator.locks.request(buildLock(plan.id),{signal},run):run())
      .finally(()=>untrack?.());
    const result=await Promise.race([readable,task]);
    if(!result.opened)throw Error('This book couldn’t be opened.');
    success=true;
    if(temporaryEpub?.book.id===plan.id){if(temporaryEpub.book.ext==='epub')temporaryEpub.source=file;return 'temporary';}
    if(!draft&&current&&current.id===plan.id&&persisted)await keepOriginal(current,file);
    return result.duplicate||job.openedExisting?'duplicate':plan.improved?'improved':'added';
  }catch(error){
    if(signal.aborted)return 'cancelled';
    throw error;
  }finally{
    clearTimeout(checking);pdfChoice.hide();
    if(loading){
      $('pdf-import-cancel').textContent='Cancel';
      pdfImport=undefined;delete app.dataset.pdfLoading;$('library').inert=false;$('pdf-import-loading').hidden=true;
      if(success){
        if(temporaryEpub)showTemporaryEpub();
        content.focus({preventScroll:true});
      }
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
const legacyShelfKeys=new Map<string,Promise<string|undefined>>();
function savedShelfKey(book:Book){
  let pending=legacyShelfKeys.get(book.id);
  if(!pending){
    pending=(async()=>{
      const bytes=await bookFile(book.id);
      if(!bytes)return;
      if(book.ext==='epub')return (await epubShelfSource(new File([bytes],book.name))).key;
      if(book.ext==='pdf'){
        const {importedPdfId}=await import('./pdf-book-import');
        return pdfShelfSource(new File([bytes],book.name),await importedPdfId(bytes,new AbortController().signal)).key;
      }
    })().catch(()=>undefined);
    legacyShelfKeys.set(book.id,pending);
  }
  return pending;
}
let matchingShelf=false;
async function reconcileSavedShelf(){
  if(matchingShelf||!metadataShelf.enabled)return;
  const remote=metadataShelf.all(), sources=new Map(remote.map(r=>[r.key,r]));
  if(!sources.size)return;
  matchingShelf=true;let changed=false;
  try{
    for(const book of books){
      if(book.shelfSource)continue;
      // Reconcile old local rows only against already-synced exact bytes.
      // Intentional additional PDF reading copies retain their own local ID.
      let key:string|undefined;
      if(isPdfCopyKey(book.id)){
        if(book.pdfSourceKey&&book.pdfSourceKey!==book.id)continue;
        key='pdf:'+book.id.split(':').pop();
      }else if(remote.some(r=>r.ext===book.ext&&r.size===book.size)){
        key=await savedShelfKey(book);
      }
      const match=key?sources.get(key):undefined;
      if(!match||!books.includes(book)||book.shelfSource)continue;
      book.shelfSource={key:match.key,name:match.name,ext:match.ext,size:match.size};
      if(book.pos&&book.opened)book.shelfProgressAt=book.opened;
      await updateBook(book).catch(()=>{});changed=true;
    }
  }finally{matchingShelf=false;if(changed)list();}
}
function registerShelf(book:Book,source:ShelfSource,remote?:ShelfRecord){
  if(!book.shelfSource){
    book.shelfSource=source;
    if(book.pos&&book.opened)book.shelfProgressAt=book.opened;
    adoptShelfLocation(book,remote);
  }
  metadataShelf.queue(source,book);
}
// Reuse bounded chunk hashing for guest EPUBs without changing cloud IDs.
async function localEpubKey(file:Blob){
  const {importedPdfId}=await import('./pdf-book-import');
  return 'epub:'+ (await importedPdfId(file,new AbortController().signal)).split(':')[1];
}
async function intake(incoming:File[],pdfTarget?:PdfReimportTarget,attach?:ShelfRecord){
  if(fileBusy||!incoming.length)return;
  fileBusy=true;
  let imported=0,duplicates=0;const errors:string[]=[];
  $('import').setAttribute('aria-busy','true');
  try{
    if(metadataShelf.enabled)await metadataShelf.refresh();
    for(let file of incoming){
      let ext=format(file.name);
      try{
        if(attach&&ext!==attach.ext)throw Error('Choose the same '+attach.ext.toUpperCase()+' file. No book was changed.');
        if(ext==='pdf'){
          const added=await intakePdf(file,pdfTarget,attach);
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
        if(['txt','md','docx','cbz','fb2','mobi','azw3'].includes(ext)){
          statusText('Converting '+file.name+' to EPUB…');
          try{
            const {documentEpub}=await import('./document-epub');
            const converted=await documentEpub(file,ext);
            await validate(converted,'epub');
            file=converted;ext='epub';
          }catch(error){
            flash('Using the original format. '+shortError(error).slice(0,150));
          }finally{statusText('');}
        }
        const source=metadataShelf.enabled&&ext==='epub'?await epubShelfSource(file).catch(()=>undefined):undefined;
        if(attach&&source?.key!==attach.key)throw Error('This is a different EPUB. Choose the same original file; its name can be different.');
        const remote=source?metadataShelf.get(source.key)??attach:undefined;
        const existing=(source?books.find(b=>b.shelfSource?.key===source.key):undefined)??await exactExisting(file,ext,await allBooks());
        if(existing){
          if(source){registerShelf(existing,source,remote);await updateBook(existing);}
          rememberStoredBook(existing);duplicates++;
          if(current?.id!==existing.id||!persisted||!view||visitingPassage)await openPreferred(existing);
          else list();
          continue;
        }
        const book:Book={id:source?'shelf-'+source.key:crypto.randomUUID(),name:remote?.name??file.name,ext,size:file.size,added:Date.now(),opened:0,shelfSource:source};
        const key=source?.key??(ext==='epub'?await localEpubKey(file).catch(()=>undefined):undefined);
        const remembered=key?await lastPlace(key).catch(()=>undefined):undefined;
        if(remembered){book.pos={fraction:remembered.fraction,page:remembered.page};book.shelfProgressAt=remembered.at;}
        adoptShelfLocation(book,remote,true);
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
  wrap.hidden=!source||source.ext!=='pdf'||!!source.pdfSourceKey;if(wrap.hidden)return;
  $('edition-note').textContent='EPUB ready.';
  $('edition-switch').hidden=true;
  $('edition-download').hidden=false;
  $('edition-stop').hidden=true;
  $('edition-retry').hidden=true;
}
$('edition-download').onclick=async()=>{
 if(!current)return;const id=originalId(current.id),[file,book]=await Promise.all([bookFile(editionId(id)),editionBook(id)]);
 if(!file||!book){flash('The EPUB is not saved on this device.');return;}
 const url=URL.createObjectURL(file),a=document.createElement('a');a.href=url;a.download=book.name;document.body.append(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),60000);
};
const pick=()=>{if(!fileBusy)files.click();};
$('import').onclick=pick;$('empty-import').onclick=pick;$('back').onclick=()=>{dict.reset();flushPosition();rememberReader();mobile('library');list();};
shelfPicker.addEventListener('cancel',()=>{requestedShelf=undefined;});
shelfPicker.onchange=()=>{
  const file=shelfPicker.files?.[0],target=requestedShelf;shelfPicker.value='';requestedShelf=undefined;
  if(file&&target){clearTimeout(toastTimer);toast.hidden=true;void intake([file],undefined,target);}
};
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
  void reconcileSavedShelf();
  const refreshShelf=metadataShelf.refresh();
  let id:string|null=null;
  try{id=localStorage.getItem(sessionKey);}catch{}
  if(!id||opening||fileBusy)return;
  const last=isEdition(id)?await editionBook(originalId(id)):books.find(b=>b.id===id);
  if(!last){rememberReader();return;}
  if(opening||fileBusy)return;
  const file=await bookFile(id).catch(()=>undefined);
  if(opening||fileBusy)return;
  if(last.shelfSource){
    await Promise.race([refreshShelf,new Promise(resolve=>setTimeout(resolve,700))]);
    if(opening||fileBusy)return;
    adoptShelfLocation(last,metadataShelf.get(last.shelfSource.key));
  }
  if(!file||!await open(last,new File([file],last.name,{type:file.type}),true)){
    if(!file||current===last){clearReader();flash('Could not resume the last book. Choose a book from the library.');}
  }
}).catch(()=>flash('Library storage is unavailable in this browser. You can still open a file.')).finally(()=>keepDictionaryOnDevice(()=>!fileBusy&&!draining));
if(import.meta.env.PROD && import.meta.env.VITE_BOOK_QA!=='1' && 'serviceWorker' in navigator){
  navigator.serviceWorker.register('/reader-worker.js').catch(()=>{});
}

setupBackup(files=>intake(files));
