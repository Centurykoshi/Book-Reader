import {captureEpubSnapshot,createEpubLeaf,type OutgoingPage} from './epub-outgoing-slide';

type FlipEngine={
  loadFromHTML:(pages:HTMLElement[])=>void;
  flipNext:()=>void;
  flipPrev:()=>void;
  getBoundsRect:()=>{pageWidth:number};
  getOrientation:()=>string;
  getState:()=>string;
  on:(event:'flip',handler:()=>void)=>void;
  destroy:()=>void;
};
type FlipCtor=new(root:HTMLElement,settings:Record<string,unknown>)=>FlipEngine;
let Engine:FlipCtor|undefined,pending:Promise<void>|undefined;
// Match Nodlik's HTML demo: default 1,000 ms native animation and top corner,
// soft interior leaves, with 50% native shadows. The stage's geometry follows
// our already-paginated reader rather than resizing the book to the demo ratio.
export const stPaperTurnMs=1000;
const maxPrepareMs=180;

export function preloadStPageFlip(){
  if(Engine||pending)return;
  pending=import('page-flip/dist/js/page-flip.module.js').then(({PageFlip})=>{
    Engine=PageFlip as FlipCtor;
  }).catch(()=>undefined).finally(()=>{pending=undefined;});
}

function framesReady(host:HTMLElement){
  const frames=host.querySelectorAll('iframe');
  // about:blank is also "complete"; the marker only exists once srcdoc
  // is parsed. Includes the engine's native temporary portrait copy.
  return frames.length>0&&[...frames].every(frame=>{
    const doc=frame.contentDocument;
    return doc?.readyState==='complete'&&!!doc.querySelector('meta[name="luma-turn-snapshot"]');
  });
}

/** Animate the real front/back page faces using the same HTML page collection
 * as the upstream demo. The reader remains the single live paginator. */
export function startStPageFlip(surface:HTMLElement,forward:boolean,old:OutgoingPage|undefined,onStart:()=>void,done:()=>void){
  if(!Engine||!old||document.hidden)return;
  const incoming=captureEpubSnapshot(surface),outgoing=old.snapshot;
  if(!incoming||incoming.spread!==outgoing.spread||
    incoming.width!==outgoing.width||incoming.height!==outgoing.height)return;
  const count=incoming.spread?2:1,width=Math.floor(incoming.width/count),height=incoming.height;
  if(width<155||height<130)return;
  const root=old.root;
  root.className='epub-corner-turn st-page-turn';
  root.dataset.turn=forward?'forward':'back';
  root.dataset.sheet='real-faces';
  root.inert=true;
  if(old.ready())old.sheet.classList.add('epub-outgoing-visible');
  const stage=document.createElement('div');
  stage.className='st-page-turn-stage';
  stage.style.width=width*count+'px';
  stage.setAttribute('aria-hidden','true');
  stage.inert=true;
  const pages=(forward?[outgoing,incoming]:[incoming,outgoing])
    .flatMap(snapshot=>Array.from({length:count},(_,index)=>createEpubLeaf(snapshot,index*width,width)));
  stage.append(...pages);
  root.append(stage);

  let engine:FlipEngine|undefined,frame=0,watchdog=0,finished=false;
  let began=false,completed=false;
  const deadline=performance.now()+maxPrepareMs;
  const destroy=()=>{try{engine?.destroy();}catch{}stage.remove();};
  const dispose=()=>{
    if(finished)return;
    finished=true;
    cancelAnimationFrame(frame);
    clearTimeout(watchdog);
    destroy();old.dispose();
  };
  const complete=()=>{
    if(finished||completed)return;
    completed=true;
    if(!began)onStart();
    done();
  };
  function startWhenReady(now:number){
    if(finished||!engine)return;
    if(now>deadline){complete();return;}
    if(!framesReady(stage)){frame=requestAnimationFrame(startWhenReady);return;}
    try{
      // Pass no corner override, just like the official HTML demo buttons.
      if(forward)engine.flipNext();else engine.flipPrev();
    }catch{complete();return;}
    if(engine.getState()!=='flipping'){complete();return;}
    showWhenReady(now);
  }
  function showWhenReady(now:number){
    if(finished)return;
    if(now>deadline){complete();return;}
    if(!framesReady(stage)){frame=requestAnimationFrame(showWhenReady);return;}
    root.dataset.engine='stpageflip';
    stage.classList.add('st-page-turn-ready');
    // The library now displays both actual spreads. Drop the stationary
    // outgoing iframe tree immediately instead of keeping a third copy.
    old.sheet.remove();
    began=true;onStart();
  }
  try{
    engine=new Engine(stage,{
      width,height,size:'fixed',usePortrait:count===1,autoSize:false,
      // These are interior pages, not the demo's separate hard book cover.
      showCover:false,startPage:forward?0:count,
      flippingTime:stPaperTurnMs,maxShadowOpacity:.5,drawShadow:true,
      showPageCorners:false,useMouseEvents:false,mobileScrollSupport:false
    });
    engine.loadFromHTML(pages);
    if(engine.getBoundsRect().pageWidth!==width||
      engine.getOrientation()!==(count===2?'landscape':'portrait'))throw Error('Unexpected StPageFlip layout');
    engine.on('flip',()=>queueMicrotask(complete));
    // The upstream animation timestamp is set by its first frame.
    frame=requestAnimationFrame(startWhenReady);
    watchdog=window.setTimeout(complete,maxPrepareMs+stPaperTurnMs+160);
    return {root,dispose};
  }catch{
    cancelAnimationFrame(frame);
    clearTimeout(watchdog);
    destroy();
    old.sheet.classList.remove('epub-outgoing-visible');
    root.className='epub-corner-turn epub-corner-staging';
  }
}
