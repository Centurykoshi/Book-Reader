import type {OutgoingPage} from './epub-outgoing-slide';
export const cornerTurnMs=410;
type Kind='paper'|'shadow'|'front';
const front=[
  [0,0,100,0,100,91,90,100,0,100,0,100],
  [0,0,100,0,100,69,67,100,0,100,0,100],
  [0,0,100,0,100,35,33,100,0,100,0,100],
  [0,0,89,0,89,0,4,97,0,98,0,98],
  [0,0,42,0,42,0,0,52,0,52,0,52],
  [0,0,0,0,0,0,0,0,0,0,0,0]
];
const paper=[
  [100,87,100,91,96,94,92,98,89,100,84,100,91,93,96,90],
  [100,61,100,69,87,77,76,89,67,100,60,100,74,82,89,71],
  [100,24,100,35,80,50,52,76,33,100,23,100,45,69,76,41],
  [76,0,89,0,63,25,34,59,4,97,0,97,24,54,56,20],
  [32,0,42,0,29,16,12,34,0,52,0,42,9,22,22,7],
  [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]
];
const shadow=[
  [100,89,100,96,96,100,84,100,91,96,98,91],
  [100,61,100,77,78,97,70,100,61,100,74,86],
  [100,26,100,43,71,67,37,100,28,100,55,63],
  [75,0,97,0,54,49,10,94,0,100,0,84],
  [28,0,53,0,30,26,0,63,0,48,16,21],
  [0,0,0,0,0,0,0,0,0,0,0,0]
];
const times=[0,.19,.44,.68,.87,1],strength={front:[1,1,1,1,1,1],paper:[.68,.96,1,.94,.73,0],shadow:[.26,.52,.69,.57,.32,0]};
const poly=(coords:number[],forward:boolean)=>'polygon('+Array.from({length:coords.length/2},(_,i)=>
  (forward?coords[2*i]:100-coords[2*i])+'% '+coords[2*i+1]+'%').join(', ')+')';
export function cornerFrames(kind:Kind,forward:boolean):Keyframe[]{
  const geometry=kind==='front'?front:kind==='paper'?paper:shadow;
  return geometry.map((p,i)=>({clipPath:poly(p,forward),offset:times[i],opacity:strength[kind][i]}));
}
export function liftEpubCorner(surface:HTMLElement,forward:boolean,old?:OutgoingPage){
  const prepared=old?.ready()?old:undefined;
  if(!prepared)old?.dispose();
  const root=prepared?.root??document.createElement('div');
  root.className='epub-corner-turn';root.dataset.turn=forward?'forward':'back';root.setAttribute('aria-hidden','true');
  const cast=document.createElement('span'),paper=document.createElement('span');
  cast.className='epub-corner-cast';paper.className='epub-corner-paper';
  root.append(cast,paper);
  if(!prepared)surface.append(root);
  const effects:Animation[]=[];
  const timing={duration:cornerTurnMs,easing:'cubic-bezier(.27,.08,.25,1)',fill:'both'} as const;
  try{
    effects.push(cast.animate(cornerFrames('shadow',forward),timing));
    effects.push(paper.animate(cornerFrames('paper',forward),timing));
    if(prepared){
      prepared.sheet.classList.add('epub-outgoing-visible');
      effects.push(prepared.sheet.animate(cornerFrames('front',forward),timing));
      root.dataset.sheet='anchored';
    }else{
      // Never swap a duplicate in after the turn has already started.
      root.dataset.sheet='fold-only';
    }
  }catch{
    effects.forEach(effect=>effect.cancel());old?.dispose();root.remove();return;
  }
  return {root,effects};
}
