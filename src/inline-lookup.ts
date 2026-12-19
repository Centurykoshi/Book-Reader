type Box = Pick<DOMRectReadOnly,'left'|'right'|'top'|'bottom'|'width'|'height'>;
export type SelectionAnchor={document:Document;frame?:Element;range:Range};
export const STABLE_SELECTION_MS=1000;
export function sameRange(a:SelectionAnchor|undefined,b:SelectionAnchor|undefined){
  return !!a&&!!b&&a.document===b.document&&a.frame===b.frame&&
    a.range.startContainer===b.range.startContainer&&a.range.endContainer===b.range.endContainer&&
    a.range.startOffset===b.range.startOffset&&a.range.endOffset===b.range.endOffset;
}
export function visualWindow():Box {
  const visual=window.visualViewport;
  const left=visual?.offsetLeft??0, top=visual?.offsetTop??0;
  const width=visual?.width??innerWidth, height=visual?.height??innerHeight;
  return {left,top,right:left+width,bottom:top+height,width,height};
}
export function lookupRoom(screen:Box,reader:Box):Box{
  const left=Math.max(screen.left,reader.left),top=Math.max(screen.top,reader.top);
  const right=Math.min(screen.right,reader.right),bottom=Math.min(screen.bottom,reader.bottom);
  return {left,top,right,bottom,width:Math.max(0,right-left),height:Math.max(0,bottom-top)};
}
function intersects(a:Box,b:Box){return a.right>b.left&&a.left<b.right&&a.bottom>b.top&&a.top<b.bottom;}
export function anchorBoxes(source:SelectionAnchor,viewport:HTMLElement):Box[]{
  const {range,frame}=source;
  if(!range.startContainer.isConnected||!range.endContainer.isConnected||frame&&!frame.isConnected)return [];
  let toOuter=(r:Box):Box=>r;
  const limits:Box[]=[visualWindow(),viewport.getBoundingClientRect()];
  if(frame){
    const fr=frame.getBoundingClientRect();
    const inner=frame.ownerDocument===document?frame as HTMLElement:undefined;
    if(!inner || !fr.width || !fr.height)return [];
    const sx=fr.width/Math.max(1,inner.offsetWidth||inner.clientWidth);
    const sy=fr.height/Math.max(1,inner.offsetHeight||inner.clientHeight);
    const fx=fr.left+inner.clientLeft*sx, fy=fr.top+inner.clientTop*sy;
    limits.push(fr);
    toOuter=r=>({left:fx+r.left*sx,right:fx+r.right*sx,top:fy+r.top*sy,bottom:fy+r.bottom*sy,width:r.width*sx,height:r.height*sy});
  }
  return Array.from(range.getClientRects()).slice(0,100).filter(r=>r.width>0&&r.height>0)
    .map(toOuter).filter(r=>limits.every(l=>intersects(r,l)));
}
export function fitPopup(boxes:Box[],view:Box,naturalHeight:number,measuredWidth:number,expanded=false,fixedHeight=0){
  if(!boxes.length)return undefined;
  const first=boxes.reduce((a,b)=>b.top<a.top-2?b:a);
  const topEdge=Math.min(...boxes.map(r=>r.top)), bottomEdge=Math.max(...boxes.map(r=>r.bottom));
  const pad=8,gap=8;
  const above=topEdge-view.top-pad-gap,below=view.bottom-bottomEdge-pad-gap;
  const limit=Math.max(0,Math.min(view.height-pad*2,expanded?Math.min(430,Math.max(view.height*.58,fixedHeight+38)):Math.min(225,view.height/3)));
  const desired=Math.min(naturalHeight,limit);
  if(desired<28)return undefined;
  // Prefer all of the compact card above. For expanded scrollable details, a
  // readable slice remains above rather than jumping below unnecessarily.
  const needed=expanded?Math.min(desired,Math.max(152,fixedHeight+32)):desired;
  const useAbove=above>=needed||(below<needed&&above>=below);
  const available=useAbove?above:below;
  // In the exceptional case where selection fills most of the viewport and
  // neither side has room for the controls, keep a small usable card.
  const minimum=expanded?Math.min(desired,Math.max(58,fixedHeight)):58;
  const maxHeight=Math.min(limit,available>=minimum?available:Math.max(minimum,desired));
  const height=Math.min(desired,maxHeight);
  const clamp=(val:number,min:number,lim:number)=>Math.max(min,Math.min(val,lim));
  return {
    left:clamp(first.left,view.left+pad,view.right-measuredWidth-pad),
    top:clamp(useAbove?topEdge-gap-height:bottomEdge+gap,view.top+pad,view.bottom-pad-height),
    maxHeight,side:useAbove?'above':'below',
    anchorX:clamp((first.left+first.right)/2,view.left+pad,view.right-pad),
    selectionEdge:useAbove?topEdge:bottomEdge,
  } as const;
}
export function makeSettler<T extends SelectionAnchor>(callbacks:{begin:(source:T)=>void;cancel:()=>void}){
  let current:T|undefined,pending=0,started=false,revision=0;
  const stop=()=>{clearTimeout(pending);pending=0;};
  const reset=()=>{stop();current=undefined;started=false;++revision;callbacks.cancel();};
  function observe(next:T|undefined,doc:Document,refresh:()=>T|undefined,force=false){
    if(!next){if(current?.document===doc)reset();return;}
    if(!force&&sameRange(current,next))return;
    reset();current=next;
    const rev=revision;
    const run=()=>{
      pending=0;
      const fresh=refresh();
      if(rev!==revision)return;
      if(!fresh||!sameRange(current,fresh)){observe(fresh,doc,refresh);return;}
      current=fresh;started=true;callbacks.begin(fresh);
    };
    if(force)run();else pending=window.setTimeout(run,STABLE_SELECTION_MS);
  }
  return {observe,reset,pending:()=>!!pending,started:()=>started,current:()=>current};
}

