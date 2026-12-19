// At ordinary zoom use the WebView's current visible size, not a stale
// initial layout. Don't resize the reader during native pinch enlargement.
export function viewportSize(layout:{width:number;height:number},visible?:{width:number;height:number;scale:number}|null){
  if(visible && visible.scale>1.025)return;
  const usable=visible&&visible.width>0&&visible.height>0&&Number.isFinite(visible.width)&&Number.isFinite(visible.height);
  const width=usable?visible.width:layout.width, height=usable?visible.height:layout.height;
  if(!Number.isFinite(width)||!Number.isFinite(height)||width<1||height<1)return;
  // Floor so a fractional Android visual viewport never creates a clipped
  // right edge. browser chrome and keyboard changes can arrive in bursts.
  return {width:Math.floor(width),height:Math.floor(height)};
}
export function followMobileViewport(root:HTMLElement){
  const mobile=window.matchMedia('(max-width: 760px)');
  let pending=0,last='';
  const update=()=>{
    pending=0;
    if(!mobile.matches){
      if(last){last='';root.style.removeProperty('--reader-view-width');root.style.removeProperty('--reader-view-height');}
      return;
    }
    const size=viewportSize({width:window.innerWidth,height:window.innerHeight},window.visualViewport);
    if(!size)return;
    const key=size.width+'x'+size.height;if(last===key)return;last=key;
    root.style.setProperty('--reader-view-width',size.width+'px');
    root.style.setProperty('--reader-view-height',size.height+'px');
  };
  const schedule=()=>{if(!pending)pending=requestAnimationFrame(update);};
  update();
  mobile.addEventListener('change',schedule);
  window.addEventListener('resize',schedule,{passive:true});
  window.addEventListener('orientationchange',schedule,{passive:true});
  window.addEventListener('pageshow',schedule,{passive:true});
  window.visualViewport?.addEventListener('resize',schedule,{passive:true});
  document.addEventListener('visibilitychange',()=>{if(!document.hidden)schedule();});
}
export function availablePageWidth(surfaceWidth:number,viewWidth:number,horizontalPadding:number){
  const w=Math.min(surfaceWidth,viewWidth);
  // No lower floor: small in-app panes must fit their measured content, too.
  return Math.max(1,Math.floor(w-horizontalPadding)-1);
}
