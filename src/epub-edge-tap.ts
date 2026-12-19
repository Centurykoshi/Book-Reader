/** A tap on a blank active EPUB side band only, never on a glyph or link. */
export function canOpenPageFlip(doc:Document,target:EventTarget|null,x:number,y:number,area?:DOMRect){
  const node=target as Element|null;
  if(node?.nodeType!==1||node.closest('img,svg,video,canvas,object,embed,a,button,input,select,option,summary,label,[contenteditable],[role="button"],.inline-lookup-panel,.annotation-editor,.epub-page-zoom'))return false;
  const win=doc.defaultView;
  if(!win)return false;
  const w=area?.width??(doc.documentElement.clientWidth||win.innerWidth);
  const relX=x-(area?.left??0),relY=y-(area?.top??0);
  const edge=Math.min(49,Math.max(24,w*.11));
  if(w<=0||relX<0||relX>w||!(relX<=edge||relX>=w-edge)||relY<0||relY>(area?.height??(doc.documentElement.clientHeight||win.innerHeight)))return false;
  const nearest=doc.caretPositionFromPoint?.(x,y);
  const alternate=nearest?null:doc.caretRangeFromPoint?.(x,y);
  const text=nearest?.offsetNode??alternate?.startContainer;
  const offset=nearest?.offset??alternate?.startOffset??0;
  if(text?.nodeType===3){
    const size=text.textContent?.length??0;
    const range=doc.createRange();
    for(const from of [offset-1,offset]){
      if(from<0||from>=size||!text.textContent?.charAt(from).trim())continue;
      range.setStart(text,from);range.setEnd(text,from+1);
      for(const rect of range.getClientRects()){
        if(x>=rect.left-4&&x<=rect.right+4&&y>=rect.top-3&&y<=rect.bottom+3)return false;
      }
    }
  }else if(!nearest&&!alternate&&node.closest('p,li,h1,h2,h3,h4,blockquote,pre,td'))return false;
  return true;
}
