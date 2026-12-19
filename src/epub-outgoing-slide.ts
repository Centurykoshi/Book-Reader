type SourceEntry={doc?:Document};
type FoliateNode=HTMLElement&{renderer?:{getContents?:()=>SourceEntry[]}};
export type OutgoingPage={root:HTMLDivElement;sheet:HTMLDivElement;ready:()=>boolean;dispose:()=>void};
type Box={left:number;top:number;right:number;bottom:number};
export function intersectClip(a:Box,b:Box,x=true,y=true):Box{
  return {left:x?Math.max(a.left,b.left):a.left,right:x?Math.min(a.right,b.right):a.right,
    top:y?Math.max(a.top,b.top):a.top,bottom:y?Math.min(a.bottom,b.bottom):a.bottom};
}
const clips=(value:string)=>value==='hidden'||value==='clip'||value==='auto'||value==='scroll'||value==='overlay';
function composedParent(element:Element):Element|undefined{
  return element.parentElement??(element.getRootNode() as ShadowRoot).host??undefined;
}
function visibleFrame(frame:HTMLIFrameElement,surface:HTMLElement,area:Box){
  let crop=intersectClip(frame.getBoundingClientRect(),area);
  const browser=frame.ownerDocument.defaultView;
  if(!browser)return crop;
  // Foliate's canvas-like iframe is much wider than the current spread.
  // Respect the true shadow-tree clipping ancestors, not the shell width.
  for(let parent=composedParent(frame);parent&&parent!==surface;parent=composedParent(parent)){
    const computed=browser.getComputedStyle(parent),x=clips(computed.overflowX),y=clips(computed.overflowY);
    if(!x&&!y)continue;
    const box=parent.getBoundingClientRect(),p=parent as HTMLElement;
    const sx=p.offsetWidth?box.width/p.offsetWidth:1,sy=p.offsetHeight?box.height/p.offsetHeight:1;
    const left=box.left+parent.clientLeft*sx,top=box.top+parent.clientTop*sy;
    crop=intersectClip(crop,{left,top,right:left+parent.clientWidth*sx,bottom:top+parent.clientHeight*sy},x,y);
  }
  return crop;
}
const localOnly="default-src 'none'; script-src 'none'; style-src 'unsafe-inline' blob:; img-src data: blob:; font-src data: blob:; connect-src 'none'; media-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none'; object-src 'none'";
/** Prepare an inert, local copy of the outgoing viewport before committing a
 * single EPUB turn. Never keep more than a bounded amount of book markup. */
export function captureEpubOutgoing(surface:HTMLElement):OutgoingPage|undefined{
  const source=(surface.querySelector('foliate-view') as FoliateNode|null)?.renderer?.getContents?.();
  if(!source?.length)return;
  const area=surface.getBoundingClientRect();
  if(area.width<100||area.height<150)return;
  const snapshots:Array<{html:string;w:number;h:number;x:number;y:number;scaleX:number;scaleY:number;left:number;top:number;width:number;height:number}>=[];
  let bytes=0;
  for(const {doc} of source.slice(0,2)){
    const frame=doc?.defaultView?.frameElement as HTMLIFrameElement|null|undefined;
    if(!doc?.body||!frame||frame.localName!=='iframe')continue;
    const b=frame.getBoundingClientRect(),width=frame.offsetWidth,height=frame.offsetHeight;
    const live=visibleFrame(frame,surface,area),{left,top}=live;
    const visibleWidth=live.right-left,visibleHeight=live.bottom-top;
    if(visibleWidth<2||visibleHeight<2)continue;
    if(!width||!height||width*height>area.width*area.height*23)return;
    // The live section has already passed the reader sanitizer and is
    // examined only on-device. Reject oversized or actively loaded frames.
    const original=doc.documentElement;
    if(original.getElementsByTagName('*').length>1450)return;
    const html=original.outerHTML;
    if((bytes+=html.length)>170000||!/<head(?:\s[^>]*)?>/i.test(html))return;
    snapshots.push({html:html.replace(/<head(?:\s[^>]*)?>/i,head=>head+'<meta http-equiv="Content-Security-Policy" content="'+localOnly+'">'),
      w:width,h:height,x:b.left-left,y:b.top-top,scaleX:b.width/width,scaleY:b.height/height,
      left:left-area.left,top:top-area.top,width:visibleWidth,height:visibleHeight});
  }
  if(!snapshots.length)return;
  // Keep the iframe inside this exact overlay ancestor for its whole life.
  // Reparenting even its ancestor on commit can reload the iframe's document.
  const root=document.createElement('div'),sheet=document.createElement('div');
  root.className='epub-corner-turn epub-corner-staging';root.setAttribute('aria-hidden','true');root.inert=true;
  sheet.className='epub-outgoing-sheet';root.append(sheet);
  let done=false;
  const loaded=new Map<HTMLIFrameElement,Document>();
  for(const snap of snapshots){
    const crop=document.createElement('div');crop.className='epub-outgoing-crop';
    Object.assign(crop.style,{left:snap.left+'px',top:snap.top+'px',width:snap.width+'px',height:snap.height+'px'});
    const iframe=document.createElement('iframe');
    iframe.title='';iframe.tabIndex=-1;iframe.setAttribute('sandbox','allow-same-origin');iframe.setAttribute('referrerpolicy','no-referrer');
    Object.assign(iframe.style,{left:snap.x+'px',top:snap.y+'px',width:snap.w+'px',height:snap.h+'px',
      transform:'scale('+snap.scaleX+','+snap.scaleY+')'});
    iframe.addEventListener('load',()=>{
      const body=iframe.contentDocument?.body;
      if(done||!body||(!body.textContent?.trim()&&!body.querySelector('img,svg')) )return;
      loaded.set(iframe,body.ownerDocument);
    },{once:true});
    iframe.srcdoc='<!doctype html>'+snap.html;crop.append(iframe);sheet.append(crop);
  }
  surface.append(root);
  return {root,sheet,ready:()=>!done&&loaded.size===snapshots.length&&
    [...loaded].every(([frame,source])=>frame.isConnected&&frame.contentDocument===source),
    dispose:()=>{done=true;loaded.clear();root.remove();}};
}
