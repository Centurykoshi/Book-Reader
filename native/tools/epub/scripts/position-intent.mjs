/** A relocation is a sync-worthy user movement only if its actual location
 * changes following an explicit native command or a trusted browser gesture.
 * Initial restore, appearance reflow, selection/anchor and resize never
 * manufacture a newer cloud progress event. */
const moved=(a,b)=>{
  if(!a||!b)return false;
  if(typeof a.cfi==='string'&&typeof b.cfi==='string')return a.cfi!==b.cfi;
  if(Number.isInteger(a.page)&&Number.isInteger(b.page))return a.page!==b.page;
  return Math.abs((a.fraction??0)-(b.fraction??0))>1e-7;
};
export class PositionIntent{
  previous=null;
  commands=0;
  gestureUntil=0;
  ready=false;
  start(position){this.previous=position;this.ready=true;}
  beginCommand(){if(this.ready)this.commands++;}
  endCommand(){this.commands=Math.max(0,this.commands-1);}
  gesture(now=performance.now()){if(this.ready)this.gestureUntil=now+5000;}
  clearGesture(){this.gestureUntil=0;}
  relocate(position,reason,now=performance.now()){
    const changed=moved(this.previous,position);
    this.previous=position;
    return this.ready&&changed&&reason!=='anchor'&&reason!=='selection'&&
      (this.commands>0||(this.gestureUntil>0&&now<=this.gestureUntil));
  }
}
