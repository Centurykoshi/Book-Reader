import type {OutgoingPage} from './epub-outgoing-slide';

type Point={x:number;y:number};
type FlipEngine={
  loadFromHTML:(pages:HTMLElement[])=>void;
  flipNext:(corner:'bottom')=>void;
  getBoundsRect:()=>{left:number;top:number;width:number;pageWidth:number;height:number};
  getFlipController:()=>{getCalculation:()=>{getBottomClipArea:()=>Array<Point|null>}|null};
  on:(event:'flip',handler:()=>void)=>void;
  destroy:()=>void;
};
type FlipCtor=new(root:HTMLElement,settings:Record<string,unknown>)=>FlipEngine;
let Engine:FlipCtor|undefined,pending:Promise<void>|undefined;
export const stPaperTurnMs=380;

export function preloadStPageFlip(){
  if(Engine||pending)return;
  pending=import('page-flip/dist/js/page-flip.module.js').then(({PageFlip})=>{
    Engine=PageFlip as FlipCtor;
  }).catch(()=>undefined).finally(()=>{pending=undefined;});
}

/** Draw only the paper back and its shadow in the engine. Keep original EPUB
 * pixels separate: the new live reader is underneath and the prepared old
 * viewport is clipped using the engine's actual moving reveal polygon. */
export function startStPageFlip(surface:HTMLElement,forward:boolean,old:OutgoingPage|undefined,done:()=>void){
  if(!Engine)return;
  const width=surface.clientWidth,height=surface.clientHeight;
  if(width<160||height<130||document.hidden)return;

  const prepared=old?.ready()?old:undefined;
  const root=prepared?.root??document.createElement('div');
  root.className='epub-corner-turn st-page-turn';
  root.dataset.turn=forward?'forward':'back';
  root.dataset.engine='stpageflip';
  root.dataset.sheet=prepared?'anchored':'edge-only';
  root.setAttribute('aria-hidden','true');
  root.inert=true;
  const stage=document.createElement('div');
  stage.className='st-page-turn-stage';
  const front=document.createElement('div'),under=document.createElement('div');
  front.dataset.density=under.dataset.density='soft';
  front.className='st-page-turn-leaf';
  under.className='st-page-turn-under';
  stage.append(front,under);
  root.append(stage);
  if(!prepared)surface.append(root);

  let engine:FlipEngine|undefined,startFrame=0,frame=0,deadline=0,finished=false;
  const removeEngine=()=>{try{engine?.destroy();}catch{}stage.remove();};
  const dispose=()=>{
    if(finished)return;
    finished=true;
    cancelAnimationFrame(startFrame);cancelAnimationFrame(frame);
    clearTimeout(deadline);
    removeEngine();
    if(prepared)prepared.dispose();else root.remove();
  };
  const complete=()=>{if(!finished)done();};
  function syncFront(){
    if(finished||!prepared||!engine)return;
    const area=engine.getFlipController().getCalculation()?.getBottomClipArea();
    if(area){
      const rect=engine.getBoundsRect(),left=rect.left+rect.width/2;
      const coords=area.filter((point):point is Point=>point!==null).map(({x,y})=>{
        const screen=x+left;
        return (forward?screen:width-screen).toFixed(2)+'px '+(y+rect.top).toFixed(2)+'px';
      });
      if(coords.length>=3){
        const edge=`0px 0px,${width}px 0px,${width}px ${height}px,0px ${height}px,0px 0px`;
        prepared.sheet.style.clipPath='polygon(evenodd,'+edge+','+coords.join(',')+','+coords[0]+',0px 0px)';
      }
    }
    frame=requestAnimationFrame(syncFront);
  }
  try{
    engine=new Engine(stage,{
      width,height,size:'fixed',usePortrait:true,autoSize:false,showCover:false,
      flippingTime:stPaperTurnMs,maxShadowOpacity:.23,drawShadow:true,
      showPageCorners:false,useMouseEvents:false,mobileScrollSupport:false
    });
    engine.loadFromHTML([front,under]);
    // Portrait geometry animates one full rendered viewport at a time.
    // Reflect only this decorative stage on Previous, never the book text.
    if(engine.getBoundsRect().pageWidth!==width)throw Error('Unexpected page size');
    engine.on('flip',()=>queueMicrotask(complete));
    prepared?.sheet.classList.add('epub-outgoing-visible');
    // Upstream timestamps its animation from the last render. Let the first
    // render run before starting, or late-in-session turns can finish at once.
    startFrame=requestAnimationFrame(()=>{
      if(finished||!engine)return;
      try{engine.flipNext('bottom');syncFront();}catch{complete();}
    });
    if(!prepared)old?.dispose();
    deadline=window.setTimeout(complete,stPaperTurnMs+140);
    return {root,dispose};
  }catch{
    removeEngine();
    if(prepared){
      prepared.sheet.classList.remove('epub-outgoing-visible');
      prepared.sheet.style.removeProperty('clip-path');
      root.className='epub-corner-turn epub-corner-staging';
      delete root.dataset.engine;
    }else root.remove();
  }
}
