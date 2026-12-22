import type {OutgoingPage} from './epub-outgoing-slide';
export const paperTurnMs=205;
// The leading edge bows slightly in the middle of the turn. The actual
// outgoing spread remains upright; the already-rendered next spread is
// revealed behind it rather than being hidden by a synthetic sheet.
const paths=[
  [100,100,100],[86,82,89],[61,54,64],[31,25,34],[8,5,11],[0,0,0]
] as const;
const times=[0,.16,.38,.63,.86,1];
const softness=[0,.68,.9,.69,.31,0];
const bound=(x:number)=>Math.max(0,Math.min(100,x));
type Point=[x:number,y:number];
const poly=(points:Point[],forward:boolean)=>'polygon('+points.map(([x,y])=>
  (forward?bound(x):100-bound(x))+'% '+y+'%').join(', ')+')';
export function paperTurnFrames(forward:boolean){
  return {
    sheet:paths.map(([top,mid,bottom],i)=>({
      offset:times[i],clipPath:poly([[0,0],[top,0],[mid,50],[bottom,100],[0,100]],forward)
    })),
    edge:paths.map(([top,mid,bottom],i)=>({
      offset:times[i],opacity:softness[i],
      clipPath:poly([[top-1,0],[top+1.8,0],[mid+1.8,50],[bottom+1.8,100],
        [bottom-1,100],[mid-1,50]],forward)
    }))
  };
}
export function animatePaperTurn(surface:HTMLElement,forward:boolean,old?:OutgoingPage){
  const prepared=old?.ready()?old:undefined;
  if(!prepared)old?.dispose();
  const root=prepared?.root??document.createElement('div');
  root.className='epub-corner-turn';root.dataset.turn=forward?'forward':'back';
  root.setAttribute('aria-hidden','true');root.inert=true;
  const edge=document.createElement('span');edge.className='paper-turn-edge';root.append(edge);
  if(!prepared)surface.append(root);
  const effects:Animation[]=[];
  const frames=paperTurnFrames(forward);
  const timing={duration:paperTurnMs,easing:'cubic-bezier(.22,.61,.36,1)',fill:'both'} as const;
  try{
    effects.push(edge.animate(frames.edge,timing));
    if(prepared){
      prepared.sheet.classList.add('epub-outgoing-visible');
      effects.push(prepared.sheet.animate(frames.sheet,timing));
      root.dataset.sheet='anchored';
    }else{
      // If the copy was not already ready, show only the soft edge. Avoid
      // presenting a blank sheet or replacing it in the middle of a turn.
      root.dataset.sheet='edge-only';
    }
  }catch{
    effects.forEach(effect=>effect.cancel());old?.dispose();root.remove();return;
  }
  return {root,effects};
}
