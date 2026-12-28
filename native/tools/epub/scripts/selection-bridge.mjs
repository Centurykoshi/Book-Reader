// Trusted renderer only. Keep each loaded chapter's selection events separate;
// never let an unrelated empty/preloaded chapter erase the active selection.
const finiteRect=r=>[r.left,r.top,r.right,r.bottom].every(Number.isFinite);
const intersect=(a,b)=>({left:Math.max(a.left,b.left),top:Math.max(a.top,b.top),right:Math.min(a.right,b.right),bottom:Math.min(a.bottom,b.bottom)});
const positive=r=>finiteRect(r)&&r.right-r.left>0.5&&r.bottom-r.top>0.5;
const parentOf=el=>el.parentElement??el.getRootNode()?.host??null;
function selectionGeometry(doc,range,content){
 const win=doc.defaultView,frame=win?.frameElement,top=content.ownerDocument.defaultView;
 if(!frame?.isConnected||!top||!range.startContainer.isConnected||!range.endContainer.isConnected)return null;
 const outer=content.getBoundingClientRect(),fr=frame.getBoundingClientRect();
 if(!positive(outer)||!positive(fr)||!frame.offsetWidth||!frame.offsetHeight)return null;
 let clip=intersect(intersect(outer,fr),{left:0,top:0,right:top.innerWidth,bottom:top.innerHeight});
 // Account for actual Foliate scroll/pagination clips, including shadow hosts.
 for(let el=frame;el;el=parentOf(el)){
  const style=top.getComputedStyle(el);
  if(style.display==='none'||style.visibility!=='visible'||Number(style.opacity)===0)return null;
  const r=el.getBoundingClientRect();
  if(/^(hidden|clip|scroll|auto)$/.test(style.overflowX))clip={...clip,left:Math.max(clip.left,r.left),right:Math.min(clip.right,r.right)};
  if(/^(hidden|clip|scroll|auto)$/.test(style.overflowY))clip={...clip,top:Math.max(clip.top,r.top),bottom:Math.min(clip.bottom,r.bottom)};
  if(el===content)break;
 }
 if(!positive(clip))return null;
 const common=range.commonAncestorContainer.nodeType===1?range.commonAncestorContainer:range.commonAncestorContainer.parentElement;
 if(!common||win.getComputedStyle(common).visibility!=='visible'||Number(win.getComputedStyle(common).opacity)===0)return null;
 // An iframe may be CSS-scaled in a fixed-layout book. Keep geometry in
 // actual content CSS pixels, not chapter-local or raw device pixels.
 const sx=fr.width/frame.offsetWidth,sy=fr.height/frame.offsetHeight;
 if(!Number.isFinite(sx)||!Number.isFinite(sy)||sx<=0||sy<=0)return null;
 const x=fr.left+frame.clientLeft*sx,y=fr.top+frame.clientTop*sy;
 let visible=null;
 for(const r of Array.from(range.getClientRects()).slice(0,512)){
  const local=intersect(r,{left:0,top:0,right:win.innerWidth,bottom:win.innerHeight});
  if(!positive(local))continue;
  const hit=intersect({left:x+local.left*sx,top:y+local.top*sy,right:x+local.right*sx,bottom:y+local.bottom*sy},clip);
  if(!positive(hit))continue;
  visible=visible?{left:Math.min(visible.left,hit.left),top:Math.min(visible.top,hit.top),right:Math.max(visible.right,hit.right),bottom:Math.max(visible.bottom,hit.bottom)}:hit;
 }
 if(!visible)return null;
 // A zoomed visual viewport requires a different Flutter coordinate map.
 // Keep the legitimate text and CFI, but permit centered fallback placement.
 if((top.visualViewport?.scale??1)>1.025||(win.visualViewport?.scale??1)>1.025||outer.width>16384||outer.height>16384)return {visible:true};
 const round=n=>Math.round(n*4)/4;
 return {visible:true,rect:{left:round(visible.left-outer.left),top:round(visible.top-outer.top),width:round(visible.right-visible.left),height:round(visible.bottom-visible.top),viewportWidth:round(outer.width),viewportHeight:round(outer.height)}};
}
export function createSelectionBridge({getView,isReady,content,emit}){
 let states=new WeakMap(),owner=null,last=null,latest=null,seq=0;
 function publish(next){
  const payload=next??{text:'',cfi:null};
  const key=JSON.stringify(payload);
  if(key===last)return;
  // Don't emit a meaningless startup clear before any selection existed.
  if(last===null&&!next)return;
  last=key;emit(payload);
 }
 const current=state=>Boolean(isReady()&&getView()?.renderer?.getContents?.().some(x=>x.doc===state.doc&&x.index===state.index));
 function read(state){
  if(!current(state))return null;
  try{
   const selection=state.doc.getSelection(),text=(selection?.toString()??'').trim();
   if(!text||text.length>4096||!selection.rangeCount||selection.isCollapsed)return null;
   const range=selection.getRangeAt(0),geo=selectionGeometry(state.doc,range,content);
   if(!geo?.visible)return null;
   let cfi=null;
   try{const candidate=getView().getCFI(state.index,range);if(typeof candidate==='string'&&candidate.startsWith('epubcfi(')&&candidate.endsWith(')')&&candidate.length<=4096)cfi=candidate;}catch{}
   // The offline Dictionary can still use real visible text when a CFI can't
   // be constructed. Native marks continue to require the validated CFI.
   return {text,cfi,...(geo.rect?{rect:geo.rect}:{})};
  }catch{return null;}
 }
 function settle(state){
  if(state.down||states.get(state.doc)!==state||!isReady())return;
  const next=read(state),explicit=latest===state&&state.interaction>state.settled;
  state.settled=state.interaction;
  if(next){
   if(state.blocked&&!explicit)return;
   // Only active/visible selections may compete, and a different chapter
   // must be the deliberate latest gesture (or the prior owner gone).
   if(owner&&owner!==state&&!explicit&&read(owner))return;
   if(owner&&owner!==state)owner.blocked=true;
   owner=state;state.blocked=false;publish(next);
  }else if(owner===state||explicit&&owner&&owner!==state){if(owner!==state)owner.blocked=true;owner=null;publish(null);}
 }
 function schedule(state,delay=140){clearTimeout(state.timer);state.timer=setTimeout(()=>settle(state),delay);}
 function mark(state){state.blocked=false;state.interaction=++seq;latest=state;}
 function releaseLatest(){if(latest?.down){latest.down=false;schedule(latest,70);}}
 const top=content.ownerDocument.defaultView;
 // If a drag ends outside the chapter frame, settle that latest gesture.
 content.ownerDocument.addEventListener('pointerup',e=>{if(e.isTrusted&&e.isPrimary)releaseLatest();},true);
 content.ownerDocument.addEventListener('pointercancel',e=>{if(e.isTrusted&&e.isPrimary)releaseLatest();},true);
 top?.addEventListener('blur',()=>{if(!top.document.hasFocus())releaseLatest();});
 return {
  bind(doc,index){
   if(!doc||states.has(doc))return;
   const state={doc,index,timer:0,down:false,interaction:0,settled:0,blocked:false};states.set(doc,state);
   doc.addEventListener('selectionchange',()=>schedule(state));
   doc.addEventListener('pointerdown',e=>{if(!e.isTrusted||!e.isPrimary||e.button!==0)return;mark(state);state.down=true;clearTimeout(state.timer);},true);
   const release=e=>{if(!e.isTrusted||!e.isPrimary)return;state.down=false;schedule(state,70);};
   doc.addEventListener('pointerup',release,true);doc.addEventListener('pointercancel',release,true);
   doc.addEventListener('pointermove',e=>{if(e.isTrusted&&e.isPrimary&&e.pointerType==='mouse'&&e.buttons===0&&state.down)release(e);},true);
   doc.addEventListener('keyup',e=>{if(!e.isTrusted)return;if(e.key==='Shift'||e.shiftKey||e.key.startsWith('Arrow')||e.key.toLowerCase()==='a'&&(e.ctrlKey||e.metaKey)){mark(state);schedule(state,70);}},true);
   // Touch selection handles and older hosts may not deliver the pointerup.
   doc.defaultView?.addEventListener('blur',()=>{state.down=false;schedule(state);});
   doc.addEventListener('touchend',e=>{if(e.isTrusted){state.down=false;schedule(state);}},true);
  },
  clear(){
   const state=owner;if(!state||!read(state))return false;
   try{state.doc.getSelection().removeAllRanges();}catch{return false;}
   clearTimeout(state.timer);state.down=false;state.blocked=true;state.settled=state.interaction;owner=null;publish(null);return true;
  },
  reconcile(){if(!owner)return;if(!current(owner)){clearTimeout(owner.timer);owner.blocked=true;owner=null;publish(null);}else if(!owner.down)schedule(owner,70);},
  close(){states=new WeakMap();if(owner)clearTimeout(owner.timer);owner=null;latest=null;last=null;seq=0;},
 };
}
