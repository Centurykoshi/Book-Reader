import {captureEpubSnapshot,createEpubLeaf,disposeEpubSnapshotFrames,type OutgoingPage} from './epub-outgoing-slide';
import {startStPageFlip,stPaperTurnMs} from './st-page-flip';

// Explicit optional Windows desktop effect. The ordinary renderer stays the
// sole paginator. Reuse the same bounded, inert, CSP-restricted snapshots as
// Classic, but animate two soft hinged panels entirely with CSS transforms.
// No arbitrary DOM rasterization and no page-position changes here.
const maxPrepareMs=450;
type TurnDone=(completedAnimation?:boolean)=>void;

function framesReady(host:HTMLElement){
  const frames=host.querySelectorAll('iframe');
  return frames.length>0&&[...frames].every(frame=>{
    const doc=frame.contentDocument;
    return !!doc&&doc.readyState!=='loading'&&!!doc.querySelector('meta[name="luma-turn-snapshot"]');
  });
}

export function startSmoothPaperTurn(surface:HTMLElement,forward:boolean,old:OutgoingPage|undefined,onStart:()=>void,done:TurnDone){
  // One source frame per spread bounds the actual transient copies to five.
  // Portrait, unusual/multi-frame spreads and unsupported APIs stay Classic.
  if(!old||!old.snapshot.spread||old.snapshot.frames.length!==1||document.hidden||
    typeof HTMLElement.prototype.animate!=='function')
    return startStPageFlip(surface,forward,old,onStart,done);
  const outgoing=old.snapshot,width=Math.floor(outgoing.width/2),height=outgoing.height;
  if(width<155||height<130)
    return startStPageFlip(surface,forward,old,onStart,done);
  const root=old.root;
  root.className='epub-corner-turn st-page-turn';
  root.dataset.turn=forward?'forward':'back';
  root.dataset.sheet='real-faces';
  root.inert=true;
  if(old.ready())old.sheet.classList.add('epub-outgoing-visible');
  const stage=document.createElement('div');
  stage.className='st-page-turn-stage luma-lite-stage';
  stage.style.width=2*width+'px';
  stage.inert=true;
  stage.setAttribute('aria-hidden','true');
  root.append(stage);

  let frame=0,timer=0,disposed=false,completed=false,began=false;
  let fallback:ReturnType<typeof startStPageFlip>;
  let animations:Animation[]=[];
  const deadline=performance.now()+maxPrepareMs;
  function dispose(){
    if(disposed)return;
    disposed=true;cancelAnimationFrame(frame);clearTimeout(timer);
    for(const a of animations)a.cancel();
    animations=[];
    if(fallback){fallback.dispose();return;}
    disposeEpubSnapshotFrames(stage);stage.remove();old!.dispose();
  }
  function complete(animated=false){
    if(disposed||completed)return;
    completed=true;
    if(!began)onStart();
    done(animated);
  }
  function useClassic(){
    // Never start a second turn or sound. Fall back before Smooth begins.
    if(disposed||completed||began)return;
    cancelAnimationFrame(frame);clearTimeout(timer);
    for(const a of animations)a.cancel();
    animations=[];
    disposeEpubSnapshotFrames(stage);stage.remove();
    old!.sheet.style.clipPath='';
    fallback=startStPageFlip(surface,forward,old,onStart,done);
    if(!fallback)complete(false);
  }
  function prep(now:number){
    if(disposed)return;
    // Keep Classic's bounded no-effect behavior for a timed-out preparation;
    // do not add a second 450ms wait after this deadline.
    if(now>deadline){complete(false);return;}
    const incoming=captureEpubSnapshot(surface);
    if(!incoming){frame=requestAnimationFrame(prep);return;}
    if(!incoming.spread||incoming.frames.length!==1||
       incoming.width!==outgoing.width||incoming.height!==outgoing.height){
      useClassic();return;
    }
    const inner=Math.round(width*.68),outer=width-inner;
    const sheet=document.createElement('div');
    sheet.className='luma-lite-sheet';
    Object.assign(sheet.style,{left:(forward?width:0)+'px',width:width+'px',height:height+'px',
      transformOrigin:forward?'left center':'right center'});
    const panel=(kind:string,w:number,left:number,frontX:number,backX:number)=>{
      const element=document.createElement('div');
      element.className='luma-lite-panel luma-lite-'+kind;
      Object.assign(element.style,{left:left+'px',width:w+'px',height:height+'px',
        transformOrigin:forward?'left center':'right center'});
      const front=createEpubLeaf(outgoing,frontX,w),back=createEpubLeaf(incoming,backX,w);
      front.classList.add('luma-lite-face','luma-lite-front');
      back.classList.add('luma-lite-face','luma-lite-back');
      element.append(front,back);sheet.append(element);
      return element;
    };
    panel('inner',inner,forward?0:outer,forward?width:outer,forward?width-inner:width);
    const flap=panel('outer',outer,forward?inner:0,forward?width+inner:0,forward?0:width+inner);
    stage.append(sheet);
    function show(t:number){
      if(disposed)return;
      if(t>deadline){complete(false);return;}
      if(!old!.ready()||!framesReady(stage)){frame=requestAnimationFrame(show);return;}
      clearTimeout(timer);
      old!.sheet.style.clipPath=forward?'inset(0 50% 0 0)':'inset(0 0 0 50%)';
      old!.sheet.classList.add('epub-outgoing-visible');
      const direction=forward?-1:1;
      try{
        // Identical geometry and timings to the measured optional prototype.
        // The outer page panel follows its own bending curve. All four faces
        // are actual source crops and the underlying settled page is untouched.
        animations.push(sheet.animate(
          [{transform:'rotateY(0deg)'},{transform:'rotateY('+direction*180+'deg)'}],
          {duration:stPaperTurnMs,easing:'cubic-bezier(.36,.05,.22,1)',fill:'both'}));
        animations.push(flap.animate([
          {transform:'rotateY(0deg)',offset:0},
          {transform:'rotateY('+(-direction*31)+'deg)',offset:.22},
          {transform:'rotateY('+(-direction*23)+'deg)',offset:.5},
          {transform:'rotateY('+(direction*16)+'deg)',offset:.78},
          {transform:'rotateY(0deg)',offset:1},
        ],{duration:stPaperTurnMs,easing:'linear',fill:'both'}));
      }catch{useClassic();return;}
      root.dataset.engine='luma-lite-paper';
      stage.classList.add('st-page-turn-ready');
      began=true;onStart();
      animations[0].finished.then(()=>complete(true),()=>{});
      timer=window.setTimeout(()=>complete(false),stPaperTurnMs+160);
    }
    frame=requestAnimationFrame(show);
  }
  frame=requestAnimationFrame(prep);
  timer=window.setTimeout(()=>complete(false),maxPrepareMs);
  return {root,dispose};
}
