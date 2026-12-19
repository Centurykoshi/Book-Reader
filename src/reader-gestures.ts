type Point={x:number;y:number;at:number};
export function touchTurn(start:Point,end:Point,rtl=false):'prev'|'next'|undefined{
  const dx=end.x-start.x,dy=end.y-start.y;
  if(end.at-start.at>435||Math.abs(dx)<65||Math.abs(dx)<Math.abs(dy)*1.58)return;
  return (dx<0)!==rtl?'next':'prev';
}
export function isRightEdge(rect:Pick<DOMRect,'left'|'right'|'top'|'bottom'|'width'>,x:number,y:number){
  return y>=rect.top&&y<=rect.bottom&&x<=rect.right&&x>=rect.right-Math.min(70,Math.max(29,rect.width*.105));
}
export function canNavigateFrom(target:EventTarget|null,doc:Document,overReadableText=false){
  const el=target as Element|null;
  if(!el||el.nodeType!==1)return false;
  const visibleSelection=doc.getSelection();
  if(visibleSelection&&!visibleSelection.isCollapsed&&visibleSelection.toString().trim())return false;
  if(el.closest('a,button,input,label,select,summary,textarea,[role=button],[contenteditable],.definition-chip,.dictionary-panel,.inline-lookup,.appearance-panel'))return false;
  return overReadableText||!el.closest('.textLayer span,.pdf-reading-text p,.paper p,body>p,article p,li,pre,blockquote,h1,h2,h3,h4,figcaption');
}
