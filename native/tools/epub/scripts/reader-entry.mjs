import {chapterCSS,formatChapters,preserveChapterOffsets} from './chapter-layout.mjs';
import {createMarkRenderer} from './mark-renderer.mjs';
import DOMPurify from 'dompurify';
import { makeBook } from 'foliate-js/view.js';
import { captureEpubOutgoing } from './epub-outgoing-slide.ts';
import { preloadStPageFlip,startStPageFlip } from './st-page-flip.ts';
import {startSmoothPaperTurn} from './smooth-paper-turn.ts';
import {createPaperTurnProbe} from './paper-turn-probe.mjs';
import { createEpubSwipe } from './epub-reading.ts';
import { nativeRustle } from './native-rustle.mjs';
import { shouldTurn } from './turn-intent.mjs';
import { pagePreviewReader } from './page-preview.mjs';
import {inspectHostedHybridFixture} from './hosted-hybrid-fixture.mjs';
import {createSelectionBridge} from './selection-bridge.mjs';

const MiB = 1024 * 1024, MAX_FILE = 150 * MiB;
const sectionPolicy = "default-src 'none'; script-src 'none'; style-src 'unsafe-inline' blob:; img-src data: blob:; font-src data: blob:; connect-src 'none'; media-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none'; object-src 'none'";
const risky = ['script','frame','iframe','embed','object','form','input','button','base','meta','video','audio','source','foreignObject','animate','set'];
const cleanOpts = { FORBID_TAGS:risky, FORBID_ATTR:['srcset','ping','action','formaction','background','target','download'], ALLOW_UNKNOWN_PROTOCOLS:false, WHOLE_DOCUMENT:true, ADD_TAGS:['link'] };
DOMPurify.addHook('uponSanitizeAttribute', (_node,val) => {
  const attr=val.attrName.toLowerCase(), s=val.attrValue.trim();
  if(attr==='src'||attr==='poster'){
    if(!/^(?:blob:|data:image\/(?:png|jpe?g|gif|webp|avif|svg\+xml)[;,])/i.test(s)) val.keepAttr=false;
    else if(s.startsWith('blob:')) val.forceKeepAttr=true;
  }
  if(attr==='xlink:href'){
    if(s.startsWith('blob:')) val.forceKeepAttr=true; else if(!s.startsWith('#')) val.keepAttr=false;
  }
  if(attr==='href'){
    if(/^(?:[a-z][a-z0-9+.-]*:|\/\/|[\\/])/i.test(s) && !s.startsWith('blob:')) val.keepAttr=false;
    else if(s.startsWith('blob:')) val.forceKeepAttr=true;
  }
});
import { validateEpub } from './zip-preflight.mjs';
import { PositionIntent } from './position-intent.mjs';
let token=null, bytes=0, chunks=[], expected=0, position={}, view=null, book=null, ready=false, started=false, opening=false, config={};
let lastPosition=null, loadedSection=false, hostedFixtureProbe=false,hostedNavigationProbe=false,generatedSourcePages=null,lastSourceRange=null,sourcePageMap=null,sourcePageCommand=false,hostedV6Probe=false,lastV6Paint='',lastV6SpreadCfi=null,v6PaintTimer=0;
const positionIntent=new PositionIntent();
let tracePhase='not-started';
function trace(phase){if(!hostedFixtureProbe)return;tracePhase=phase;console.info('LUMA_EPUB_TRACE '+phase);}
function traceError(error){
 if(!hostedFixtureProbe)return;
 const name=typeof error?.name==='string'&&/^[A-Za-z]{1,40}$/.test(error.name)?error.name:'Error';
 console.info('LUMA_EPUB_TRACE failure-after '+tracePhase+' '+name);
}
function bindCspTrace(doc){
 // Only known synthetic hosted probes. Fixed directive and resource scheme,
 // never raw URLs, paths, user text or tokens.
 if(!hostedFixtureProbe)return;
 doc.addEventListener('securitypolicyviolation',e=>{
  const directive=String(e.effectiveDirective||'').replace(/[^a-z-]/g,'').slice(0,40);
  const scheme=String(e.blockedURI||'').split(':',1)[0];
  console.info('LUMA_EPUB_TRACE CSP '+directive+' '+(['blob','data','file','http','https','inline','eval','wasm-eval'].includes(scheme)?scheme:'other'));
 });
}
let hostedHybridProbe=false,hybridProbeTimer=0,lastHybridProbe='';
let rawRelocationReason=null, navPaintTimer=0, lastNavPaint='', lastNavSection=null;
const content=document.querySelector('#content'),motion=window.matchMedia('(prefers-reduced-motion: reduce)');
const selectionBridge=createSelectionBridge({getView:()=>view,isReady:()=>ready,content,emit:payload=>emit('selection',payload)});
let nav=[],draining=null,revealing=false,markTxn=null,warmTimer=0,warm=null,committed=null,turnEffect=null,visualKey='',themeAppliedView=null;
const reduced=()=>motion.matches||config.reduceMotion===true;
const zoomed=()=> (window.visualViewport?.scale??1)>1.025;
const usable=()=>ready&&!reduced()&&!document.hidden&&!zoomed();
const rustle=nativeRustle(()=>usable()&&config.pageTurnSound!==false);
const turnSources=new WeakSet();
let hostedPaperProbe=false;
const paperTurnProbe=createPaperTurnProbe(emit);
function stopTurn(sound=true){if(hostedPaperProbe)paperTurnProbe.cancel();if(sound)rustle.stop();const active=turnEffect;turnEffect=null;active?.dispose();}
function clearWarm(){clearTimeout(warmTimer);warmTimer=0;warm?.page.dispose();warm=null;}
function warmKey(){
 const r=content.getBoundingClientRect(),p=lastPosition??{};
 return [token,p.cfi,p.page,p.fraction,visualKey,Math.round(r.width),Math.round(r.height)].join('|');
}
function scheduleWarm(){
 if(turnEffect||committed||draining||!ready||reduced()||document.hidden||!view){clearWarm();return;}
 // Avoid forcing layout while appearance and pagination writes are pending.
 // Measure the actual settled viewport when we capture, then check at use.
 if(warm&&warm.key===warmKey())return;
 clearWarm();
 warmTimer=setTimeout(()=>{warmTimer=0;if(!usable()||!view||draining||committed||turnEffect)return;
   const key=warmKey();
   const page=captureEpubOutgoing(content);if(page)warm={key,page};},65);
}
function takeWarm(){const old=warm;warm=null;clearTimeout(warmTimer);warmTimer=0;
 if(usable()&&old?.key===warmKey())return old.page;
 old?.page.dispose();return usable()?captureEpubOutgoing(content):undefined;
}
function commitTurnSound(){
 const started=rustle.commit()===true;
 if(hostedNavigationProbe)emit('fixtureTurnSound',{enabled:config.pageTurnSound!==false,started});
}
function showTurn(direction,old){
 if(!usable()){old?.dispose();return;}
 stopTurn();
 const start=config.paperTurnStyle==='paper-smooth'?startSmoothPaperTurn:startStPageFlip;
 const effect=start(content,direction==='next',old,()=>{
   commitTurnSound();if(hostedPaperProbe)paperTurnProbe.start(effect?.root);
 },completed=>{
   if(turnEffect===effect){if(hostedPaperProbe)paperTurnProbe.end(effect.root,completed);stopTurn(false);scheduleWarm();}
 });
 if(effect)turnEffect=effect;else{old?.dispose();commitTurnSound();}
}
function syncSpread(){if(view)view.toggleAttribute('data-spread',!view.isFixedLayout&&view.renderer?.heads?.length===2);}
function touchPolicy(){
 const active=ready&&!zoomed();content.style.touchAction=active?'pan-y pinch-zoom':'';
 if(!active)swipe.reset();
 for(const {doc} of (view?.renderer?.getContents?.()??[])){
   if(doc?.documentElement)doc.documentElement.style.touchAction=active?'pan-y pinch-zoom':'';
 }
}
const swipe=createEpubSwipe(direction=>{requestTurn(direction,null,false);});
function bindTurnGestures(scope,doc){
 if(turnSources.has(scope))return;turnSources.add(scope);
 const allowed=()=>ready&&!!view&&!zoomed()&&(doc.defaultView?.visualViewport?.scale??1)<=1.025;
 swipe.bind(scope,doc,allowed,()=>({top:content.scrollTop,left:content.scrollLeft+(view?.renderer?.scrollLeft??0)}),()=>view);
 scope.addEventListener('pointerdown',e=>{if(e.isTrusted){stopTurn();rustle.prime(false);}}, {capture:true,passive:true});
 scope.addEventListener('touchstart',e=>{if(e.isTrusted)rustle.prime(false);},{capture:true,passive:true});
 scope.addEventListener('keydown',e=>{
  if(!e.isTrusted||!allowed()||e.defaultPrevented||e.ctrlKey||e.metaKey||e.altKey||e.shiftKey||e.isComposing)return;
  const el=e.target;if(el?.closest?.('input,textarea,select,button,summary,a,[contenteditable]:not([contenteditable=false])'))return;
  if(doc.getSelection()?.toString().trim())return;
  if(!['ArrowLeft','PageUp','ArrowRight','PageDown'].includes(e.key))return;
  e.preventDefault();e.stopPropagation();
  const prev=e.key==='ArrowLeft'||e.key==='PageUp';requestTurn(prev?'prev':'next',null,false);
 },true);
}
motion.addEventListener('change',()=>{if(reduced()){stopTurn();clearWarm();}else{preloadStPageFlip();scheduleWarm();}});
window.visualViewport?.addEventListener('resize',()=>{stopTurn();clearWarm();touchPolicy();scheduleWarm();},{passive:true});
document.addEventListener('visibilitychange',()=>{if(document.hidden){stopTurn();clearWarm();}else scheduleWarm();});
window.addEventListener('pagehide',()=>{stopTurn();clearWarm();committed?.dispose();committed=null;rustle.close();});
bindTurnGestures(content,document);
function navigationState(active=view){
 const renderer=active?.renderer;if(!renderer)return {canPrev:false,canNext:false};
 if(!active.isFixedLayout)return {canPrev:renderer.atStart!==true,canNext:renderer.atEnd!==true};
 const index=renderer.index,sections=book?.sections;
 if(!Number.isInteger(index)||!sections?.[index])return {canPrev:false,canNext:false};
 // The fixed-layout renderer has no atStart/atEnd getters. Its real
 // spread index and visible two-page mode determine the available turns.
 const current=renderer.getSpreadOf?.(sections[index])?.index,
  first=renderer.getSpreadOf?.(sections[0])?.index,last=renderer.getSpreadOf?.(sections.at(-1))?.index;
 const shown=(renderer.getContents?.()??[]).filter(({doc})=>{const f=doc?.defaultView?.frameElement;const r=f?.getBoundingClientRect();return r?.width>0&&r.height>0&&getComputedStyle(f).display!=='none';}).length;
 if([current,first,last].every(Number.isInteger)&&shown>=2)return {canPrev:current>first,canNext:current<last};
 return {canPrev:index>0,canNext:index<sections.length-1};
}
const requestNumber=id=>Number.isInteger(id)&&id>0&&id<=2147483647;
const commandResult=(job,ok)=>{if(requestNumber(job?.requestId))emit('commandResult',{requestId:job.requestId,ok:ok===true});};
function clearNavigation(){for(const job of nav)commandResult(job,false);nav=[];}
function locationChanged(a,b){return !!(a&&b&&(a.cfi&&b.cfi?a.cfi!==b.cfi:a.page!==b.page||Math.abs(a.fraction-b.fraction)>1e-7));}
function requestTurn(action,arg,trustedNative=true,requestId=null){
 if(!ready||revealing||!['prev','next','seek','cfi','sourcePage','fixedPage'].includes(action)||requestId!==null&&!requestNumber(requestId))return false;
 if(action==='seek'&&(typeof arg!=='number'||!Number.isFinite(arg)))return false;
 if(action==='cfi'&&(typeof arg!=='string'||!arg.startsWith('epubcfi(')||arg.length>4096))return false;
 if(action==='sourcePage'&&(!generatedSourcePages||!Number.isInteger(arg)||arg<1||arg>generatedSourcePages.ready))return false;
 if(action==='fixedPage'&&(!view?.isFixedLayout||generatedSourcePages||!Number.isInteger(arg)||arg<1||arg>book.sections.length))return false;
 const directional=action==='prev'||action==='next';
 if(directional){
   if(nav.length>=6)return false;
   if(!draining&&!nav.length){const state=navigationState();if(action==='prev'?!state.canPrev:!state.canNext){emit('navigationState',state);return false;}}
   rustle.prime(trustedNative);nav.push({action,arg,requestId});
 }else{clearNavigation();nav=[{action,arg,requestId}];}
 const active=view;if(draining===active)return true;draining=active;
 void (async()=>{
  try{while(ready&&view===active&&nav.length){
   const job=nav.shift();stopTurn();
   const turn=job.action==='prev'||job.action==='next',before=lastPosition;
   let outgoing=turn?takeWarm():undefined,ok=true;
   if(!turn)clearWarm();
   committed=outgoing;
   if(outgoing?.ready()){outgoing.root.classList.remove('epub-corner-staging');outgoing.sheet.classList.add('epub-outgoing-visible');}
   positionIntent.beginCommand();
   try{
    explicitMarker=null;
    if(job.action==='prev')await active.prev();else if(job.action==='next')await active.next();
    else if(job.action==='seek'){const f=bound(job.arg,0,.999999,0);if(active.isFixedLayout)await active.goTo(Math.round(f*(book.sections.length-1)));else await active.goToFraction(f);}
    else if(job.action==='cfi')ok=!!(await active.goTo(job.arg));
    else if(job.action==='fixedPage'){
      ok=!!(await active.goTo(job.arg-1))&&active.renderer.index===job.arg-1;
      if(ok&&lastPosition?.page!==job.arg){
        // Same-spread fixed-layout Go changes the real renderer's side
        // without a relocate event. Certify only its actual selected index.
        const index=active.renderer.index,cfi=active.getCFI(index);
        if(typeof cfi!=='string'||!cfi.startsWith('epubcfi('))ok=false;
        else{const actual={page:index+1,fraction:book.sections.length>1?index/(book.sections.length-1):1,cfi,chapter:null,publisherPage:null,...navigationState(active)};lastPosition=actual;positionIntent.relocate(actual,'page');emit('position',{...actual,userMoved:locationChanged(before,actual)});}
      }
    }
    else if(job.action==='sourcePage'){
      const href=sourcePageHref(job.arg);if(!href)throw Error('Source page unavailable');
      sourcePageCommand=true;
      try{
        await active.goTo(href);
        if(view!==active)throw Error('Source edition changed');
        if(!await alignReadableSourcePage(active,job.arg))throw Error('Source page content did not become visible');
        const actual=explicitSourcePosition(job.arg);
        if(!actual)throw Error('Source page did not become visible');
        if(before?.cfi&&before.cfi!==actual.cfi){explicitMarker=actual;lastPosition=actual;positionIntent.relocate(actual,'anchor');emit('position',{...actual,userMoved:true});scheduleV6FixturePaint(active);scheduleHybridFixturePaint(active);}
      }finally{sourcePageCommand=false;}
    }
    if(view!==active||!ready)ok=false;
    if(turn)ok=ok&&locationChanged(before,lastPosition);
   }catch(error){outgoing?.dispose();commandResult(job,false);throw error;}
   finally{positionIntent.endCommand();if(committed===outgoing)committed=null;}
   commandResult(job,ok);
   if(view===active&&ready)emit('navigationState',navigationState(active));
   if(view===active&&shouldTurn({ready,action:job.action,before,after:lastPosition,remaining:nav.length,disabled:!usable()}))showTurn(job.action,outgoing);
   else outgoing?.dispose();
  }}catch(_){if(ready&&view===active){clearNavigation();emit('navigationError');emit('navigationState',navigationState(active));}}
  finally{if(draining===active)draining=null;if(view===active)scheduleWarm();}
 })();
 return true;
}
let previewJob=null;
function cancelPreview(id=null){
 if(previewJob&&(id===null||previewJob.id===id)){previewJob.controller.abort();previewJob=null;}
 return true;
}
function beginPreview(value,id){
 if(!ready||!requestNumber(id)||!Number.isInteger(value)||!book)return false;
 if(generatedSourcePages?(value<1||value>generatedSourcePages.ready):view.isFixedLayout?(value<1||value>book.sections.length):(value<0||value>100))return false;
 cancelPreview();const controller=new AbortController(),active=view,publication=book,job={id,active,controller,image:null};previewJob=job;
 const render=pagePreviewReader(publication,active.isFixedLayout,generatedSourcePages?{...generatedSourcePages,href:sourcePageHref}:undefined);
 void (async()=>{try{const result=await render(value,controller.signal);if(previewJob!==job||view!==active||book!==publication||!ready||controller.signal.aborted)return;
  if(!result){emit('previewReady',{requestId:id,ok:false});return;}
  job.image=result.image??null;
  emit('previewReady',{requestId:id,ok:true,title:result.title,lead:result.lead??'',lines:result.lines??[],imageBytes:job.image?.length??0});
 }catch{if(previewJob===job&&view===active&&!controller.signal.aborted)emit('previewReady',{requestId:id,ok:false});}})();
 return true;
}
function readPreview(id,start,end){
 const job=previewJob,image=job?.image;
 if(!ready||!job||job.id!==id||job.active!==view||job.controller.signal.aborted||!image||!Number.isInteger(start)||!Number.isInteger(end)||start<0||end<=start||end>image.length||end-start>131072)return null;
 let data='';for(let i=start;i<end;i+=8192)data+=String.fromCharCode(...image.subarray(i,Math.min(end,i+8192)));return btoa(data);
}
function emit(type,payload={}){
  if(!token)return;
  const data={token,type,...payload};
  try { window.flutter_inappwebview?.callHandler('lumaEpubEvent',data)?.catch?.(()=>{}); } catch {}
}
const bound=(v,lo,hi,f)=>typeof v==='number'&&Number.isFinite(v)?Math.max(lo,Math.min(hi,v)):f;
const rgba=v=>typeof v==='number'&&Number.isInteger(v)&&v>=0&&v<=0xffffffff?`#${(v&0xFFFFFF).toString(16).padStart(6,'0')}`:null;
const markRenderer=createMarkRenderer(()=>view,()=>({paper:rgba(config.background),ink:rgba(config.foreground)}));
let lastMetrics=null;
function theme(raw){
  const beforeReduced=reduced(),beforeSound=config.pageTurnSound, beforePaper=config.paperTurnStyle==='paper-smooth';
  config=raw&&typeof raw==='object'?raw:{};
  const metrics=JSON.stringify(['fontFamily','derivedPdfDefault','autoWideRead','fontSize','lineHeight','measure','contentWidth','margin','letterSpacing','wordSpacing','paragraphSpacing','alignment'].map(k=>config[k]??null));
  const key=JSON.stringify([config.background,config.foreground,config.selection,metrics]);
  const paletteOnly=themeAppliedView===view&&view!==null&&lastMetrics===metrics;
  const changed=visualKey!==key||themeAppliedView!==view;
  if(config.pageTurnSound===false&&beforeSound!==false)rustle.stop();
  if(reduced()){stopTurn();clearWarm();}
  else if(beforeReduced||beforePaper!==(config.paperTurnStyle==='paper-smooth')){
    if(beforePaper!==(config.paperTurnStyle==='paper-smooth')){stopTurn();clearWarm();}
    preloadStPageFlip();scheduleWarm();
  }
  if(!changed)return true;
  visualKey=key;lastMetrics=metrics;themeAppliedView=view;positionIntent.clearGesture();stopTurn();clearWarm();
  const background=rgba(config.background)||'#fffef9', foreground=rgba(config.foreground)||'#202927', selection=rgba(config.selection)||'#e5c97f';
  const fonts={'Georgia':'Georgia,serif','Serif':'serif','Literata':'Georgia,serif','Merriweather':'Georgia,serif','sans-serif':'sans-serif','Sans Serif':'sans-serif','Arial':'Arial,sans-serif','System':'system-ui,sans-serif','Monospace':'monospace','OpenDyslexic':'sans-serif'};
  const selectedFont=typeof config.fontFamily==='string'?config.fontFamily.trim():'';
  // Safely quote a native/custom font name, never allow CSS declaration syntax.
  const named=selectedFont.length<=80&&/^[\p{L}\p{M}\p{N} ._-]+$/u.test(selectedFont)?JSON.stringify(selectedFont):null;
  const font=fonts[selectedFont]||(named?named+',serif':selectedFont===''&&config.derivedPdfDefault===true?'Georgia,"Times New Roman","Noto Serif",serif':null), align=['left','right','center','justify','start','end'].includes(config.alignment)?config.alignment:null;
  const size=bound(config.fontSize,10,48,18), line=bound(config.lineHeight,1,3,1.65);
  const spacing=typeof config.measure==='number'?'em':'px';
  const letter=typeof config.letterSpacing==='number'?bound(config.letterSpacing,-1,8,0):null;
  const word=typeof config.wordSpacing==='number'?bound(config.wordSpacing,0,16,0):null;
  const para=typeof config.paragraphSpacing==='number'?bound(config.paragraphSpacing,0,48,0):null;
  document.documentElement.style.backgroundColor=background;
  document.documentElement.style.color=foreground;
  content.style.setProperty('--page',background);content.style.setProperty('--ink',foreground);
  if(!view)return true;
  if(!view.isFixedLayout){
    // Foliate renders on max-inline-size writes even when the value is unchanged.
    const setLayout=(name,value)=>{
      const r=view.renderer;
      if(!r||r.getAttribute(name)===value)return;
      if(value===null)r.removeAttribute(name);else r.setAttribute(name,value);
    };
    setLayout('margin',typeof config.margin==='number'?String(bound(config.margin,0,100,26))+'px':null);
    const width=typeof config.measure==='number'?String(bound(config.measure,25,120,68))+'ch':String(bound(config.contentWidth,260,1600,760))+'px';
    // Native host opts in only for the default-width Windows derived
    // edition; preserve the web reader's Foliate default width.
    setLayout('max-inline-size',config.autoWideRead===true?null:width);
    const extras=[font?'font-family:'+font+'!important;':'',align?'text-align:'+align+'!important;':'',letter!==null?'letter-spacing:'+letter+spacing+'!important;':'',word!==null?'word-spacing:'+word+spacing+'!important;':''].join('');
    view.renderer?.setStyles?.(`html,body{background:var(--luma-native-paper,${background})!important;color:var(--luma-native-ink,${foreground})!important}
      body{font-size:${size}px!important;line-height:${line}!important;${extras}}
      ${para!==null?'body p{margin-block-end:'+para+spacing+'!important}':''} a{color:inherit} ::selection{background:var(--luma-native-selection,${selection})!important} img,svg{max-width:100%;height:auto}${chapterCSS}`,paletteOnly?{paper:background,ink:foreground,selection}:null);
  }
  markRenderer.restyle();scheduleWarm();return true;
}
function close(){
  clearTimeout(hybridProbeTimer);lastHybridProbe='';hostedHybridProbe=false;
  markTxn=null;revealing=false;markRenderer.close();
  ready=false;clearNavigation();cancelPreview();swipe.reset();stopTurn();hostedPaperProbe=false;clearWarm();committed?.dispose();committed=null;rustle.close();themeAppliedView=null;
  selectionBridge.close();
  try{view?.close();}catch{}
  try{book?.destroy?.();}catch{}
  for(const p of sanitizedURLs.values())p.then(URL.revokeObjectURL).catch(()=>{});
  sanitizedURLs.clear();view=null;book=null;chunks=[];
}
const sanitizedURLs=new Map();
function wrapSections(b){
  for(const section of b.sections){
    const original=section.load.bind(section), unload=section.unload?.bind(section);
    section.load=()=>{
      if(!sanitizedURLs.has(section)) sanitizedURLs.set(section,(async()=>{
        trace('section-loader-start');
        const url=await original();
        trace('section-loader-returned');
        if(typeof url!=='string'||!url.startsWith('blob:'))throw Error('Section not local.');
        trace('section-blob-fetch');
        const raw=await(await fetch(url)).text();
        trace('section-blob-read');
        const cleaned=DOMPurify.sanitize(raw,cleanOpts);
        const csp='<meta http-equiv="Content-Security-Policy" content="'+sectionPolicy+'"><meta name="luma-native-chapter" content="1">';
        const html=/<head\b[^>]*>/i.test(cleaned)?cleaned.replace(/<head\b[^>]*>/i,m=>m+csp):csp+cleaned;
        const cleanUrl=URL.createObjectURL(new Blob([html],{type:'text/html;charset=utf-8'}));
        trace('section-sanitized-blob-created');return cleanUrl;
      })());
      return sanitizedURLs.get(section);
    };
    section.unload=()=>{sanitizedURLs.get(section)?.then(URL.revokeObjectURL).catch(()=>{});sanitizedURLs.delete(section);unload?.();};
    delete section.mediaOverlay;
  }
}
function bindMovement(target){
  // These listeners run only in trusted renderer code; the book's own
  // scripts remain disabled. Record meaningful, genuinely trusted input.
  const mark=e=>{if(e.isTrusted)positionIntent.gesture();};
  let start=null;
  target.addEventListener('touchstart',e=>{
    if(e.isTrusted&&e.touches?.length===1)start={x:e.touches[0].clientX,y:e.touches[0].clientY};
  },{capture:true,passive:true});
  target.addEventListener('touchmove',e=>{
    if(e.isTrusted&&start&&e.touches?.length===1&&
       Math.hypot(e.touches[0].clientX-start.x,e.touches[0].clientY-start.y)>12)mark(e);
  },{capture:true,passive:true});
  target.addEventListener('touchend',()=>{start=null;},{capture:true,passive:true});
  target.addEventListener('touchcancel',()=>{start=null;},{capture:true,passive:true});
  target.addEventListener('wheel',e=>{if(Math.abs(e.deltaX)+Math.abs(e.deltaY)>0)mark(e);},{capture:true,passive:true});
  target.addEventListener('keydown',e=>{
    if(['PageUp','PageDown','ArrowLeft','ArrowRight','ArrowUp','ArrowDown','Home','End',' '].includes(e.key))mark(e);
  },true);
  target.addEventListener('click',e=>{if(e.target?.closest?.('a[href]'))mark(e);},true);
}
function bindSelection(doc,index){
  markRenderer.bind(doc,index);
  bindMovement(doc);bindTurnGestures(doc,doc);if(doc.documentElement)doc.documentElement.style.touchAction=ready&&!zoomed()?'pan-y pinch-zoom':'';touchPolicy();
  // No authored JS in the book runs. This listener belongs only to the trusted renderer.
  selectionBridge.bind(doc,index);
  doc.addEventListener('contextmenu',e=>{if(e.target?.closest?.('a'))e.preventDefault();});
  // Prevent auxiliary link gestures from triggering any navigation outside the book.
  doc.addEventListener('auxclick',e=>{if(e.target?.closest?.('a'))e.preventDefault();},true);
}
// The receipt validator seals contiguous source anchors in actual XHTML.
// Foliate's actual visible Range determines the PDF page associated with CFI.
function sourcePageHref(n){return sourcePageMap?.get(n)??null;}
function buildSourcePageMap(){
 if(!generatedSourcePages)return;
 if(!Array.isArray(book.pageList)||book.pageList.length!==generatedSourcePages.ready)throw Error('Incomplete source-page map');
 sourcePageMap=new Map();
 book.pageList.forEach((item,i)=>{
   const n=i+1,href=item?.href;
   if(String(item?.label)!==String(n)||typeof href!=='string'||! /^(?:EPUB\/)?p[0-9]+\.xhtml#page-[1-9][0-9]{0,3}$/.test(href)||!href.endsWith('#page-'+n))throw Error('Invalid source-page anchor');
   sourcePageMap.set(n,href);
 });
}
function sourceMarkers(doc){
 return [...(doc?.querySelectorAll('span[id^="page-"][role="doc-pagebreak"]')??[])].map(el=>{
   const match=/^page-([1-9][0-9]{0,3})$/.exec(el.id),n=match?Number(match[1]):0;
   return {el,n};
 }).filter(x=>x.n>0&&x.n<=generatedSourcePages.ready);
}
function sourceAnchor(d){
 if(!generatedSourcePages)return null;
 lastSourceRange=null;
 const range=d.range,index=d.section?.current;
 const doc=view?.renderer?.getContents?.().find(x=>x.index===index)?.doc;
 if(!doc)return null;
 const markers=sourceMarkers(doc);if(!markers.length)return null;
 if(!range||range.startContainer?.ownerDocument!==doc)return markers.length===1?markers[0].n:null;
 lastSourceRange=range;
 try{
   const start=range.cloneRange();start.collapse(true);
   let page=markers[0].n;
   for(const {el,n} of markers){
     const parent=el.parentNode,at=Array.prototype.indexOf.call(parent.childNodes,el);
     if(at<0)continue;
     if(start.comparePoint(parent,at)<=0)page=n;
     else break;
   }
   return page;
 }catch{return null;}
}
// A zero-height source marker at the end of the preceding spread is not
// readable target content. Locate actual text / artwork between this marker
// and the next, and intersect real Range/image geometry with the visible
// reader, chapter frame and viewport. Generated editions only.
function sourcePageContent(n){
 const outer=content.getBoundingClientRect();
 if(outer.width<=0||outer.height<=0)return null;
 for(const chapter of view?.renderer?.getContents?.()??[]){
   const doc=chapter.doc,marker=doc?.getElementById('page-'+n);
   if(!marker||marker.getAttribute('role')!=='doc-pagebreak'||!doc.body)continue;
   const frame=doc.defaultView?.frameElement,fr=frame?.getBoundingClientRect();
   if(!fr||fr.width<=0||fr.height<=0)continue;
   const visible=rects=>Array.from(rects).some(r=>{
     const x=Math.max(0,outer.left,fr.left,fr.left+r.left),
       y=Math.max(0,outer.top,fr.top,fr.top+r.top),
       right=Math.min(innerWidth,outer.right,fr.right,fr.left+r.right),
       bottom=Math.min(innerHeight,outer.bottom,fr.bottom,fr.top+r.bottom);
     return right-x>4&&bottom-y>4;
   });
   const walker=doc.createTreeWalker(doc.body,NodeFilter.SHOW_ELEMENT|NodeFilter.SHOW_TEXT);
   walker.currentNode=marker;
   let first=null;
   for(let i=0;i<20000;i++){
     const node=walker.nextNode();if(!node)break;
     if(node.nodeType===1&&node.getAttribute('role')==='doc-pagebreak')break;
     const el=node.nodeType===1?node:node.parentElement;
     if(!el||['SCRIPT','STYLE','NOSCRIPT'].includes(el.tagName)||el.closest('figure.luma-facsimile figcaption'))continue;
     const style=doc.defaultView.getComputedStyle(el);
     if(style.display==='none'||style.visibility!=='visible'||Number(style.opacity)===0)continue;
     let anchor,rects;
     if(node.nodeType===3){
       const start=node.data.search(/\S/);if(start<0)continue;
       const full=doc.createRange();full.selectNodeContents(node);rects=full.getClientRects();
       anchor=doc.createRange();anchor.setStart(node,start);
       anchor.setEnd(node,Math.min(node.length,start+24));
     }else if(el.localName==='img'&&el.complete&&el.naturalWidth>0){
       rects=el.getClientRects();anchor=doc.createRange();anchor.selectNode(el);
     }else continue;
     if(!first&&Array.from(anchor.getClientRects()).some(r=>r.width>0&&r.height>0))
       first=anchor;
     if(visible(rects))return {chapter,marker,first,visible:true};
   }
   return {chapter,marker,first,visible:false};
 }
 return null;
}
function sourcePageOnScreen(n){return sourcePageContent(n)?.visible===true;}
async function alignReadableSourcePage(active,n){
 if(view!==active)return false;
 let target=sourcePageContent(n);
 for(let i=0;i<12&&view===active&&!target?.first;i++){
   await new Promise(resolve=>requestAnimationFrame(resolve));
   target=sourcePageContent(n);
 }
 if(view!==active)return false;
 if(target?.visible===true)return true;
 if(!target?.first)return false;
 const cfi=active.getCFI(target.chapter.index,target.first);
 if(typeof cfi!=='string'||!cfi.startsWith('epubcfi(')||cfi.length>4096)return false;
 await active.goTo(cfi);
 // Layout/paint may settle one frame later. Bounded waiting, no arbitrary
 // forward page skipping and no manufactured position if content is absent.
 for(let i=0;i<12&&view===active;i++){
   if(sourcePageOnScreen(n))return true;
   await new Promise(resolve=>requestAnimationFrame(resolve));
 }
 return false;
}
// If a target marker shares the visible spread with earlier source pages,
// report its own real Foliate CFI, not the earlier page's range-start CFI.
let explicitMarker=null;
function explicitSourcePosition(n,restoreCfi=null){
 const target=sourcePageContent(n);
 if(!lastPosition?.cfi||target?.visible!==true)return null;
 const fallback=lastPosition.sourcePage===n?lastPosition:null;
 const chapter=target.chapter,marker=target.marker,doc=chapter?.doc;
 if(!marker||!chapter)return fallback;
 try{
   const anchor=doc.createRange();anchor.setStart(marker,0);anchor.collapse(true);
   let cfi=view.getCFI(chapter.index,anchor);
   if(typeof cfi!=='string'||!cfi.startsWith('epubcfi(')||cfi.length>4096)return null;
   if(restoreCfi&&restoreCfi!==cfi){
     // Earlier V6 source anchors used the marker's parent boundary, which
     // Foliate serializes as a parent CFI. Preserve an already saved exact
     // string only when this verified source marker regenerates that value.
     const old=doc.createRange();old.setStartBefore(marker);old.collapse(true);
     const legacy=view.getCFI(chapter.index,old);
     if(legacy!==restoreCfi)return fallback;
     cfi=legacy;
   }
   return {...lastPosition,cfi,sourcePage:n,fraction:(n-1)/generatedSourcePages.total};
 }catch{return null;}
}
function progress(e){
  syncSpread();selectionBridge.reconcile();const d=e.detail||{};
  const cfi=typeof d.cfi==='string'&&d.cfi.startsWith('epubcfi(')&&d.cfi.length<=4096?d.cfi:null;
  const chapter=typeof d.tocItem?.label==='string'?d.tocItem.label.slice(0,512):null;
  const publisherPage=typeof d.pageItem?.label==='string'?d.pageItem.label.slice(0,160):null;
  const sourcePage=sourceAnchor(d);
  if(generatedSourcePages&&!sourcePage)return;
  // Progress denominator is the original PDF page count, not partial EPUB.
  // The genuine CFI remains the precise reading location.
  const fraction=generatedSourcePages
    ? ((sourcePage===generatedSourcePages.total&&d.fraction===1)?1:(sourcePage-1)/generatedSourcePages.total)
    : bound(d.fraction,0,1,0);
  if(hostedNavigationProbe)lastNavSection=Number.isInteger(d.section?.current)?d.section.current:null;
  const current=view.isFixedLayout?(Number.isInteger(d.section?.current)?d.section.current+1:null):null;
  lastPosition={fraction,cfi,chapter,publisherPage,page:current,...navigationState(),...(generatedSourcePages?{sourcePage}: {})};
  if(hostedV6Probe)lastV6SpreadCfi=cfi;
  // Late layout relocations report a spread range. Retain the explicit
  // point only while its marker still intersects the real visible range.
  if(explicitMarker){
    const point=explicitSourcePosition(explicitMarker.sourcePage,explicitMarker.cfi);
    if(point?.cfi===explicitMarker.cfi)lastPosition=point;
    else explicitMarker=null;
  }
  if(ready){const moved=positionIntent.relocate(lastPosition,rawRelocationReason);emit('position',{...lastPosition,userMoved:!revealing&&!sourcePageCommand&&moved});scheduleWarm();scheduleNavigationPaint(view);scheduleV6FixturePaint(view);scheduleHybridFixturePaint(view);}
}
// Hosted synthetic test only. Verify a real painted text Range in a real
// sanitized Foliate chapter, never serialize any book text or raw CFI.
function fixtureTextVisible(phrase='The small luminous window faces the garden',section=null,sourcePage=null){
 const outer=content.getBoundingClientRect();
 if(outer.width<=0||outer.height<=0||document.hidden)return false;
 for(const {doc,index} of view?.renderer?.getContents?.()??[]){
  if(section!==null&&index!==section)continue;
  const frame=doc?.defaultView?.frameElement;
  if(!doc?.body||!frame)continue;
  const fr=frame.getBoundingClientRect();
  if(fr.width<=0||fr.height<=0)continue;
  const scoped=sourcePage===null?doc.body:doc.getElementById('page-'+sourcePage)?.nextElementSibling;
  if(!scoped||sourcePage!==null&&!scoped.textContent?.startsWith('Page '+sourcePage+': The small luminous window faces the garden'))continue;
  const tree=doc.createTreeWalker(scoped,NodeFilter.SHOW_TEXT);
  while(tree.nextNode()){
   const node=tree.currentNode,start=node.data.indexOf(phrase);
   if(start<0)continue;
   const style=doc.defaultView.getComputedStyle(node.parentElement);
   if(style.display==='none'||style.visibility!=='visible'||Number(style.opacity)===0)continue;
   const range=doc.createRange();range.setStart(node,start);range.setEnd(node,start+phrase.length);
   if(Array.from(range.getClientRects()).some(r=>{
      // Range coordinates are relative to the actual chapter viewport.
      // Intersect with iframe, outer book view and top viewport. No OCR or
      // merely inspecting the underlying ZIP to manufacture readiness.
      const x=Math.max(0,outer.left,fr.left,fr.left+r.left),
        y=Math.max(0,outer.top,fr.top,fr.top+r.top),
        right=Math.min(innerWidth,outer.right,fr.right,fr.left+r.right),
        bottom=Math.min(innerHeight,outer.bottom,fr.bottom,fr.top+r.bottom);
      return right-x>4&&bottom-y>4;
    }))return true;
  }
 }
 return false;
}
function scheduleNavigationPaint(active){
 if(!hostedNavigationProbe||!active)return;
 clearTimeout(navPaintTimer);
 const until=performance.now()+5000;
 const probe=()=>{
   if(!ready||view!==active||performance.now()>until)return;
   const cfi=lastPosition?.cfi;
   // Use the same real Foliate relocation's spine index, not whichever
   // adjacent preloaded/visible chapter happens to contain our phrase.
   const section=lastNavSection;
   if(hostedPaperProbe){
     // Exact authored multi-spread notebook fixture only. The native host
     // independently verifies its raw SHA/size before enabling this flag.
     const visible=section!==null&&[
       'The small luminous window faces the garden',
       'Across the path the old wooden fence',
       'Each observation becomes a new page',
       'changing color of the morning sky',
       'bright patches move across the grass',
     ].some(phrase=>fixtureTextVisible(phrase,section));
     if(visible&&cfi){
       const key='paper|'+section+'|'+cfi;
       if(key!==lastNavPaint){lastNavPaint=key;emit('fixturePaperPaint',{cfi});}
     }else navPaintTimer=setTimeout(()=>requestAnimationFrame(probe),100);
     return;
   }
   const phrase=section===0?'the windowsill was serene':section===1?'A luminous white lamp lit the table':null;
   const chapter=phrase&&fixtureTextVisible(phrase,section)?section+1:0;
   if(chapter&&cfi){
     const key=chapter+'|'+cfi;
     if(key!==lastNavPaint){lastNavPaint=key;emit('fixtureNavigationPaint',{chapter,cfi});}
   }else navPaintTimer=setTimeout(()=>requestAnimationFrame(probe),100);
 };
 requestAnimationFrame(()=>requestAnimationFrame(probe));
}
// Exact hosted synthetic long31 fixture only. Source-page text comes from
// actual sanitized chapter Range geometry, never from its ZIP/metadata.
function scheduleV6FixturePaint(active){
 if(!hostedV6Probe||!active)return;
 clearTimeout(v6PaintTimer);const until=performance.now()+10000;
 const probe=()=>{
   if(!ready||view!==active||performance.now()>until)return;
   if(sourcePageCommand){v6PaintTimer=setTimeout(()=>requestAnimationFrame(probe),100);return;}
   const sourcePage=lastPosition?.sourcePage,cfi=lastPosition?.cfi;
   if(!Number.isInteger(sourcePage)||sourcePage<1||sourcePage>generatedSourcePages.ready||!cfi)return;
   const phrases=['The small luminous window faces the garden','The quiet road curves','She opened her notebook','The reader paused','Their conversation continued','Each page held','At last the familiar path'];
   const spreadCfi=lastV6SpreadCfi;
   if(!spreadCfi)return;
   const historicalSource17Visible=phrases.some(phrase=>fixtureTextVisible(phrase,null,17));
   const key=sourcePage+'|'+cfi+'|'+spreadCfi+'|'+historicalSource17Visible;
   if(phrases.some(phrase=>fixtureTextVisible(phrase,null,sourcePage))){
     if(key!==lastV6Paint){lastV6Paint=key;emit('fixtureV6Paint',{sourcePage,cfi,spreadCfi,historicalSource17Visible});}
   }else v6PaintTimer=setTimeout(()=>requestAnimationFrame(probe),100);
 };
 requestAnimationFrame(()=>requestAnimationFrame(probe));
}
// Only the exact five-page authored hybrid fixture in disposable Windows CI.
function scheduleHybridFixturePaint(active){
 if(!hostedHybridProbe||!active)return;
 clearTimeout(hybridProbeTimer);const deadline=performance.now()+15000;
 const attempt=async()=>{
   if(!ready||view!==active||performance.now()>deadline)return;
   const pos=lastPosition;
   if(!pos||![2,3].includes(pos.sourcePage))return;
   if(!sourcePageCommand){
     try{
       const evidence=await inspectHostedHybridFixture(active,content,pos);
       if(evidence&&ready&&view===active&&lastPosition?.cfi===pos.cfi){
         const key=pos.sourcePage+'|'+pos.cfi;
         if(key!==lastHybridProbe){lastHybridProbe=key;emit('fixtureHybridPaint',evidence);}
         return;
       }
     }catch{}
   }
   hybridProbeTimer=setTimeout(()=>requestAnimationFrame(attempt),100);
 };
 requestAnimationFrame(()=>requestAnimationFrame(attempt));
}
function scheduleHostedFixturePaint(active){
 if(!hostedFixtureProbe)return;
 const until=performance.now()+15000;
 const probe=()=>{
   if(!ready||view!==active||performance.now()>until)return;
   // The synthetic native proof requires actual first relocation as well
   // as a positive visible DOM range, after a genuine rendering turn.
   if(lastPosition?.cfi&&fixtureTextVisible())emit('fixturePaint',{visible:true});
   else setTimeout(()=>requestAnimationFrame(probe),100);
 };
 requestAnimationFrame(()=>requestAnimationFrame(probe));
}
async function finish(){
  if(opening||ready||!started||bytes!==expected){emit('error',{message:'Incomplete book data.'});return;}
  opening=true;
  try{
    const file=new File(chunks,'book.epub',{type:'application/epub+zip'});
    chunks=[];
    trace('zip-preflight-start');await validateEpub(file,{generatedV6:!!generatedSourcePages});trace('zip-preflight-pass');
    trace('makeBook-start');book=await makeBook(file);trace('makeBook-pass');
    if(!book.sections?.length)throw Error('This EPUB has no readable sections.');
    buildSourcePageMap();
    wrapSections(book);
    const v=document.createElement('foliate-view');
    view=v;
    preserveChapterOffsets(v);
    document.querySelector('#content').replaceChildren(v);
    v.addEventListener('external-link',e=>e.preventDefault());
    v.addEventListener('load',e=>{
      const {doc,index}=e.detail;
      loadedSection=Boolean(doc?.body);
      if(loadedSection&&!v.isFixedLayout)formatChapters(doc);
      trace(loadedSection?'actual-chapter-document-loaded':'chapter-document-unavailable');
      if(doc)bindCspTrace(doc);
      bindSelection(doc,index);
      // A preloaded neighbouring fixed page is not a real reading
      // relocation. Only the renderer's actual spread location is reported.
    });
    v.addEventListener('relocate',progress);
    trace('view-open-start');await v.open(book);trace('view-open-pass');
    if(!v.isFixedLayout)v.renderer?.setAttribute('data-luma-epub-turn','');
    // Foliate view's public relocate omits raw reason. Capture the original
    // renderer event before its regular listener synchronously emits view
    // relocate, so resize/anchor and selection events stay non-user.
    v.renderer.addEventListener('relocate',e=>{rawRelocationReason=e.detail?.reason??null;},true);
    bindMovement(v.renderer);
    theme(config);trace('theme-applied');
    try{
      const cfi=typeof position.cfi==='string'&&position.cfi.startsWith('epubcfi(')?position.cfi:null;
      const page=v.isFixedLayout&&Number.isInteger(position.page)&&position.page>0?Math.min(position.page-1,book.sections.length-1):null;
      const sourcePage=generatedSourcePages&&Number.isInteger(position.page)?position.page:null;
      const sourceHref=sourcePage?sourcePageHref(sourcePage):null;
      if(sourcePage&&!sourceHref)throw Error('Saved source page unavailable');
      const loc=generatedSourcePages?(cfi??sourceHref):(cfi??page??(position.fraction>0?{fraction:bound(position.fraction,0,.999999,0)}:null));
      trace('initial-location-start');
      try{await v.init({lastLocation:loc,showTextStart:true});}
      catch(error){
        if(!generatedSourcePages||!sourceHref)throw error;
        await v.init({lastLocation:sourceHref,showTextStart:false});
      }
      if(generatedSourcePages&&sourcePage&&!sourcePageOnScreen(sourcePage)){
        await v.goTo(sourceHref);
        if(!await alignReadableSourcePage(v,sourcePage))throw Error('Saved source content cannot be restored');
      }
      if(generatedSourcePages&&!lastPosition?.sourcePage)throw Error('No actual source anchor');
      // Recompute the visible marker in this DOM. Never echo a requested CFI.
      if(generatedSourcePages&&sourcePage){
        const restored=explicitSourcePosition(sourcePage,cfi);
        if(cfi){
          if(restored?.cfi===cfi)explicitMarker=lastPosition=restored;
        }else{
          // A new Original/portable source-page seed has no CFI. Its marker
          // may share a spread with an earlier source page. Certify the real
          // visible marker CFI, not the earlier spread-start CFI.
          if(!restored)throw Error('Saved source marker cannot be restored');
          explicitMarker=lastPosition=restored;
        }
      }
      trace('initial-location-pass');
    }catch(error){
      traceError(error);
      if(generatedSourcePages)throw error;
      trace('initial-fallback-start');await v.init({showTextStart:true});trace('initial-fallback-pass');
    }
    if(!loadedSection)throw Error('No readable chapter loaded.');
    if(v.isFixedLayout){const index=v.renderer.index;if(!Number.isInteger(index)||index<0||index>=book.sections.length)throw Error('No actual fixed page');lastPosition={...lastPosition,page:index+1,fraction:book.sections.length>1?index/(book.sections.length-1):1,cfi:v.getCFI(index),...navigationState(v)};}
    ready=true;
    syncSpread();touchPolicy();
    if(!reduced()){preloadStPageFlip();rustle.preload();scheduleWarm();}
    positionIntent.start(lastPosition);
    trace('ready-emitting');emit('ready',{sections:book.sections.length,fixed:v.isFixedLayout,positionIntent:1,previewProtocol:1,commandResults:1,markPaint:markRenderer.supported(),...(generatedSourcePages?{sourceAnchors:1}:{})});
    if(lastPosition){trace('initial-position-emitting');emit('position',{...lastPosition,...navigationState(v),userMoved:false});}emit('navigationState',navigationState(v));
    scheduleHostedFixturePaint(v);
    scheduleNavigationPaint(v);
    scheduleV6FixturePaint(v);
    scheduleHybridFixturePaint(v);
  }catch(e){
    traceError(e);close();document.querySelector('#content').replaceChildren();
    emit('error',{message:'This EPUB could not be opened safely. Try a DRM-free, valid EPUB.'});
  }finally{opening=false;}
}
function revealReadingMark(cfi,id){
 if(!ready||revealing||draining||nav.length||!Number.isInteger(id)||id<1||id>2147483647||
     typeof cfi!=='string'||!cfi.startsWith('epubcfi(')||!cfi.endsWith(')')||cfi.length>4096)return false;
 const active=view,before=lastPosition;
 revealing=true;stopTurn();clearWarm();
 void (async()=>{
   let ok=false;
   try{
     const resolved=active.resolveCFI(cfi);
     if(!resolved||!Number.isInteger(resolved.index)||resolved.index<0||resolved.index>=book.sections.length)return;
     positionIntent.beginCommand();
     try{if(!await active.goTo(cfi)||view!==active)return;}
     finally{positionIntent.endCommand();}
     const until=performance.now()+1600;
     while(ready&&view===active&&performance.now()<until){
       if(markRenderer.visible(resolved)){ok=true;break;}
       await new Promise(r=>setTimeout(r,80));
     }
     if(ok&&before?.cfi&&lastPosition?.cfi&&before.cfi!==lastPosition.cfi){
       // Explicit native Go to passage action; genuine new Foliate location.
       emit('position',{...lastPosition,userMoved:true});
     }
   }catch{}
   finally{
     revealing=false;
     if(ready&&view===active){emit('markReveal',{requestId:id,ok});scheduleWarm();}
   }
 })();
 return true;
}
window.lumaEpub=Object.freeze({
  begin(t,count,p,appearance,smoke=false,navigationSmoke=false,sourcePages=null){
    if(started||typeof t!=='string'||!/^[a-f0-9]{32}$/.test(t)||!Number.isSafeInteger(count)||count<=0||count>MAX_FILE)return false;
    if(typeof window.flutter_inappwebview?.callHandler!=='function')return false;
    if(sourcePages!==null){
      if(!sourcePages||Object.keys(sourcePages).length!==2||!Number.isInteger(sourcePages.ready)||!Number.isInteger(sourcePages.total)||sourcePages.ready<1||sourcePages.ready>sourcePages.total||sourcePages.total>8000)return false;
      generatedSourcePages={ready:sourcePages.ready,total:sourcePages.total};
      hostedV6Probe=appearance?.hostedV6Fixture===true&&sourcePages.total===31&&[30,31].includes(sourcePages.ready);
      hostedHybridProbe=appearance?.hostedHybridFixture===true&&sourcePages.total===5&&sourcePages.ready===5;
    }
    started=true;token=t;expected=count;position=p&&typeof p==='object'?p:{};hostedFixtureProbe=smoke===true;hostedNavigationProbe=navigationSmoke===true;hostedPaperProbe=hostedNavigationProbe&&appearance?.hostedPaperFixture===true;bindCspTrace(document);trace('begin-accepted');theme(appearance);return true;
  },
  append(payload){
    if(!started||opening||ready||typeof payload!=='string'||payload.length>512*1024)return false;
    try{
      // Avoid an intermediate binary string and a JS loop over every byte
      // on recent WebView runtimes. Older platforms retain the original path.
      let b;
      if(typeof Uint8Array.fromBase64==='function'){
        b=Uint8Array.fromBase64(payload);
      }else{
        const encoded=atob(payload);
        b=new Uint8Array(encoded.length);
        for(let i=0;i<b.length;i++)b[i]=encoded.charCodeAt(i);
      }
      if(bytes+b.length>expected||!b.length)return false;
      chunks.push(b);bytes+=b.length;return true;
    }catch{return false;}
  },
  finish(){void finish();return true;},
  marksBegin(rev,count){
    if(!ready||!markRenderer.supported()||!Number.isInteger(rev)||rev<1||!Number.isInteger(count)||count<0||count>3000)return false;
    markTxn={rev,count,rows:[]};return true;
  },
  marksAppend(rev,offset,rows){
    if(!ready||!markTxn||rev!==markTxn.rev||offset!==markTxn.rows.length||!markRenderer.validRows(rows,32)||!rows.length||offset+rows.length>markTxn.count)return false;
    markTxn.rows.push(...rows);return true;
  },
  marksCommit(rev){
    if(!ready||!markTxn||rev!==markTxn.rev||markTxn.rows.length!==markTxn.count)return false;
    const rows=markTxn.rows;markTxn=null;
    return markRenderer.setRows(rows);
  },
  revealMark:revealReadingMark,
  clearSelection(){return selectionBridge.clear();},
  theme,
  command(action,arg,id=null){return requestTurn(action,arg,true,id);},
  previewStart:beginPreview,
  previewRead:readPreview,
  previewCancel:cancelPreview,
  close(){close();return true;}
});
