import type {Position} from './store';
import type {SourcePageLocation} from './epub-source-pages';
import {canNavigateFrom} from './reader-gestures';

export type EpubLabel={page?:string;chapter?:string;source?:SourcePageLocation};
const clean=(value?:string)=>value?.replace(/\s+/g,' ').trim();
export function epubFooter(position:Position,total?:number,publisher:EpubLabel={}){
  const page=position.page,publisherPage=clean(publisher.page);
  const source=publisher.source;
  const label=source?source.page+' / '+source.total
    :Number.isInteger(page)&&page!>0&&Number.isInteger(total)&&total!>0
    ?'Page '+page+' / '+total
    :publisherPage?(/^pages?\b/i.test(publisherPage)?publisherPage:'Page '+publisherPage)
    :clean(publisher.chapter)||'Go to position';
  const fraction=source?source.page/source.total:position.fraction;
  const percent=Number.isFinite(fraction)?Math.round(Math.min(1,Math.max(0,fraction!))*100)+'%':'';
  return {label,percent};
}
type Point={x:number;y:number;at:number};
export function epubSwipe(start:Point,end:Point):'next'|'prev'|undefined{
  const x=end.x-start.x,y=end.y-start.y,t=end.at-start.at;
  if(t<0||t>990||Math.abs(x)<37||Math.abs(x)<Math.abs(y)*1.45)return;
  return x<0?'next':'prev';
}
type HasScroll={top:number;left:number};
export function canPanHorizontally(target:EventTarget|null,doc:Document){
  // A wide code listing/table is local scrolling, not a page swipe. Ignore
  // the publication's root columns, which are paginated by Foliate itself.
  let element=target as Element|null;
  const win=doc.defaultView;
  if(element?.nodeType!==1||!win)return false;
  for(;element&&element!==doc.body&&element!==doc.documentElement;element=element.parentElement){
    if(element.scrollWidth-element.clientWidth<7)continue;
    if(/^(auto|scroll|overlay)$/.test(win.getComputedStyle(element).overflowX))return true;
  }
  return false;
}
export function createEpubSwipe(turn:(direction:'next'|'prev')=>void){
  type Active=Point&{id:number;scroll:HasScroll;scope:Document|HTMLElement;target:EventTarget|null;epoch:unknown;moving:boolean;maxShift:number};
  let start:Active|undefined;
  function bind(scope:HTMLElement|Document,doc:Document,allowed:()=>boolean,scroll:()=>HasScroll,epoch:()=>unknown,sideTap?:(doc:Document,target:EventTarget|null,point:Point)=>void,interruptTap?:()=>void){
    const available=(target:EventTarget|null)=>allowed()&&canNavigateFrom(target,doc,true)&&
      !canPanHorizontally(target,doc)&&!doc.getSelection()?.toString().trim();
    const point=(t:{clientX:number;clientY:number},at:number)=>({x:t.clientX,y:t.clientY,at});
    function begin(id:number,p:Point,target:EventTarget|null,multiple=false){
      start=undefined;
      if(multiple)interruptTap?.();
      if(!multiple&&epoch()&&available(target))start={...p,id,scroll:scroll(),scope,target,epoch:epoch(),moving:false,maxShift:0};
    }
    function move(id:number,p:Point){
      const from=start;
      if(!from||from.scope!==scope||from.id!==id)return false;
      if(from.epoch!==epoch()||!available(from.target)){start=undefined;return false;}
      const x=Math.abs(p.x-from.x),y=Math.abs(p.y-from.y);
      from.maxShift=Math.max(from.maxShift,Math.hypot(x,y));
      if(from.maxShift>8)interruptTap?.();
      const now=scroll();
      if(y>=19&&y>x*1.2||Math.abs(now.top-from.scroll.top)>7||Math.abs(now.left-from.scroll.left)>7){start=undefined;return false;}
      if(!from.moving&&x>=10&&x>y*1.42&&p.at-from.at<520)from.moving=true;
      return from.moving;
    }
    function end(id:number,p:Point,target:EventTarget|null){
      const from=start;
      if(!from||from.id!==id||from.scope!==scope)return;
      start=undefined;
      if(from.epoch!==epoch()||!available(from.target)||!available(target))return;
      const now=scroll();
      if(Math.abs(now.top-from.scroll.top)>7||Math.abs(now.left-from.scroll.left)>7)return;
      if(from.moving){
        const direction=epubSwipe(from,p);if(direction)turn(direction);return;
      }
      if(p.at-from.at>=0&&p.at-from.at<=237&&from.maxShift<=8&&Math.hypot(p.x-from.x,p.y-from.y)<=9)
        sideTap?.(doc,target,p);
    }
    const cap={capture:true,passive:true};
    if(typeof doc.defaultView?.PointerEvent==='function'){
      // Native pan-y/pinch-zoom on the EPUB surface arbitrate with this one
      // pointer stream. Do not also process touch events on such browsers.
      scope.addEventListener('pointerdown',((e:PointerEvent)=>{
        if(!e.isTrusted)return;
        if(e.pointerType==='touch')begin(e.pointerId,point(e,e.timeStamp),e.target,!e.isPrimary);
      }) as EventListener,cap);
      scope.addEventListener('pointermove',((e:PointerEvent)=>{
        if(!e.isTrusted)return;
        if(e.pointerType==='touch'&&e.isPrimary)move(e.pointerId,point(e,e.timeStamp));
      }) as EventListener,cap);
      scope.addEventListener('pointerup',((e:PointerEvent)=>{
        if(!e.isTrusted)return;
        if(e.pointerType==='touch'&&e.isPrimary)end(e.pointerId,point(e,e.timeStamp),e.target);
      }) as EventListener,cap);
      scope.addEventListener('pointercancel',()=>{start=undefined;interruptTap?.();},cap);
      scope.addEventListener('lostpointercapture',()=>{if(start?.scope===scope)start=undefined;},cap);
      return;
    }
    const read=(list:TouchList,id:number)=>Array.from(list).find(touch=>touch.identifier===id);
    scope.addEventListener('touchstart',((e:TouchEvent)=>{
        if(!e.isTrusted)return;
      const t=e.changedTouches[0];
      if(t)begin(t.identifier,point(t,e.timeStamp),e.target,e.touches.length!==1);
    }) as EventListener,cap);
    scope.addEventListener('touchmove',((e:TouchEvent)=>{
        if(!e.isTrusted)return;
      if(e.touches.length!==1){start=undefined;return;}
      const t=start&&read(e.touches,start.id);
      if(t&&move(t.identifier,point(t,e.timeStamp))&&e.cancelable)e.preventDefault();
    }) as EventListener,{capture:true,passive:false});
    scope.addEventListener('touchend',((e:TouchEvent)=>{
        if(!e.isTrusted)return;
      const t=start&&read(e.changedTouches,start.id);
      if(t&&e.touches.length===0)end(t.identifier,point(t,e.timeStamp),e.target);
    }) as EventListener,cap);
    scope.addEventListener('touchcancel',()=>{start=undefined;interruptTap?.();},cap);
  }
  return {bind,reset:()=>{start=undefined;}};
}
