// Host-only synthetic authored five-page fixture. This module is invoked only
// when native has independently verified an exact guest CI source SHA/size.
const expectedImage='0bb2f00ea8b154db9b84fd0e8e7ccfb31c425e020a417b286b9cbecffaa6dc49';
const expectations={
  2:{heading:'Chapter One: A quiet garden',phrase:'The gardener opens the small notebook'},
  3:{heading:'Contents',phrase:'Chapter Two: A different morning'},
};
const rectVisible=(r,frame,outer)=>{
 const x=Math.max(0,outer.left,frame.left,frame.left+r.left),
  y=Math.max(0,outer.top,frame.top,frame.top+r.top),
  right=Math.min(innerWidth,outer.right,frame.right,frame.left+r.right),
  bottom=Math.min(innerHeight,outer.bottom,frame.bottom,frame.top+r.bottom);
 return right-x>4&&bottom-y>4;
};
const textRange=(doc,elements,phrase,frame,outer)=>{
 for(const element of elements){
  const walker=doc.createTreeWalker(element,NodeFilter.SHOW_TEXT);
  while(walker.nextNode()){
   const node=walker.currentNode,at=node.data.indexOf(phrase);
   if(at<0)continue;
   const style=doc.defaultView.getComputedStyle(node.parentElement);
   if(style.display==='none'||style.visibility!=='visible'||Number(style.opacity)===0)continue;
   const range=doc.createRange();range.setStart(node,at);range.setEnd(node,at+phrase.length);
   if([...range.getClientRects()].some(r=>rectVisible(r,frame,outer)))return range;
  }
 }
 return null;
};
export async function inspectHostedHybridFixture(view,content,position){
 const sourcePage=position?.sourcePage,expected=expectations[sourcePage];
 if(!expected||!position?.cfi||document.hidden)return null;
 const outer=content.getBoundingClientRect();
 for(const {doc,index} of view?.renderer?.getContents?.()??[]){
  const frame=doc?.defaultView?.frameElement?.getBoundingClientRect();
  const marker=doc?.getElementById('page-'+sourcePage);
  if(!frame||!marker||marker.getAttribute('role')!=='doc-pagebreak')continue;
  const siblings=[];
  for(let el=marker.nextElementSibling;el&&!el.matches('[role="doc-pagebreak"]');el=el.nextElementSibling)siblings.push(el);
  const headings=siblings.flatMap(el=>el.matches('h1')?[el]:[...el.querySelectorAll('h1')]);
  if(!headings.some(el=>el.textContent?.trim()===expected.heading))continue;
  const paragraphs=siblings.filter(el=>el.matches('p'));
  if(!textRange(doc,paragraphs,expected.phrase,frame,outer))continue;
  const figure=siblings.find(el=>el.matches('figure.luma-inline-art[data-source-page="'+sourcePage+'"]'));
  const img=figure?.querySelector('img');
  if(!img?.complete||img.naturalWidth!==180||img.naturalHeight!==180)continue;
  const style=doc.defaultView.getComputedStyle(img);
  const imageVisible=style.display!=='none'&&style.visibility==='visible'&&Number(style.opacity)!==0&&rectVisible(img.getBoundingClientRect(),frame,outer);
  if(sourcePage===3&&!imageVisible)continue;
  const canvas=doc.createElement('canvas');canvas.width=180;canvas.height=180;
  const ctx=canvas.getContext('2d',{willReadFrequently:true});if(!ctx)continue;
  ctx.drawImage(img,0,0);const pixels=ctx.getImageData(0,0,180,180).data;
  const digest=[...new Uint8Array(await crypto.subtle.digest('SHA-256',pixels))].map(n=>n.toString(16).padStart(2,'0')).join('');
  if(digest!==expectedImage)continue;
  let selectionCfi=null;
  if(sourcePage===3){
   const range=textRange(doc,paragraphs,'morning',frame,outer);
   if(!range)continue;
   const selection=doc.getSelection();if(!selection)continue;
   selection.removeAllRanges();selection.addRange(range);
   if(selection.toString()!=='morning')continue;
   selectionCfi=view.getCFI(index,selection.getRangeAt(0));
   if(typeof selectionCfi!=='string'||!selectionCfi.startsWith('epubcfi(')||selectionCfi.length>4096)continue;
  }
  return {sourcePage,cfi:position.cfi,imageSha256:digest,imageVisible,textVisible:true,semanticHeading:true,selectionCfi};
 }
 return null;
}
