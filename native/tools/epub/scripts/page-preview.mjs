// Detached archive-only preview; modeled on the existing web EPUB page preview.
// No second foliate-view, navigation, script execution, authored iframe or HTML
// transport. All image bytes stay local and are explicitly capped.
const ART={png:'png',jpg:'jpeg',jpeg:'jpeg',webp:'webp',gif:'gif',avif:'avif'};
const MAX_TEXT=3_000_000,MAX_IMAGE=8_000_000;
const tidy=v=>typeof v==='string'?v.replace(/\s+/gu,' ').trim():'';
const clamp=(v,lo,hi)=>Math.max(lo,Math.min(hi,v));
const safeRef=p=>typeof p==='string'&&p.length>0&&p.length<=1024&&!/^(?:[a-z][a-z\d+.-]*:|[\\/])/i.test(p)&&!/\x5c|[\x00-\x1f]/u.test(p);
const safePath=p=>typeof p==='string'&&p.length>0&&p.length<=1024&&!/^(?:[a-z][a-z\d+.-]*:|[\\/])/i.test(p)&&!/\x5c|[\x00-\x1f]/u.test(p)&&p.split('/').every(s=>s!=='.'&&s!=='..'&&s.length>0);
function rasterMatches(bytes,type){
 const ascii=(at,n)=>String.fromCharCode(...bytes.subarray(at,at+n));
 if(type==='png')return bytes.length>=24&&bytes[0]===137&&ascii(1,3)==='PNG'&&bytes[4]===13&&bytes[5]===10&&bytes[6]===26&&bytes[7]===10;
 if(type==='jpeg')return bytes.length>3&&bytes[0]===255&&bytes[1]===216&&bytes[2]===255;
 if(type==='gif')return bytes.length>=13&&['GIF87a','GIF89a'].includes(ascii(0,6));
 if(type==='webp')return bytes.length>=16&&ascii(0,4)==='RIFF'&&ascii(8,4)==='WEBP';
 if(type==='avif')return bytes.length>=16&&ascii(4,4)==='ftyp'&&['avif','avis'].includes(ascii(8,4));
 return false;
}
export function pagePreviewReader(book,fixed,source){
 const sections=book?.sections??[];
 if(!Array.isArray(sections)||sections.length>8000)return async()=>null;
 const indexByPath=new Map(sections.map((s,i)=>[s.id,i]));
 const chapters=new Map();let visited=0;
 function collect(toc,depth=0){
  if(!Array.isArray(toc)||depth>18)return;
  for(const item of toc){if(++visited>5000)return;if(typeof item?.href==='string'){
   const i=indexByPath.get(item.href.split('#')[0]);
   if(i!==undefined&&!chapters.has(i)&&typeof item.label==='string')chapters.set(i,tidy(item.label).slice(0,160));
  }collect(item?.subitems,depth+1);}
 }
 collect(book.toc);
 const offsets=[0];
 for(const s of sections)offsets.push(offsets.at(-1)+(s.linear==='no'?0:Math.max(0,Number(s.size)||0)));
 return async(value,signal)=>{
  if(signal.aborted||!Number.isInteger(value))return null;
  let fraction=0,index=0,id;
  if(source){if(value<1||value>source.ready)return null;const uri=source.href(value);if(typeof uri!=='string')return null;const [pathname,fragment]=uri.split('#');index=indexByPath.get(pathname)??-1;id=fragment;}
  else if(fixed){if(value<1||value>sections.length)return null;index=value-1;}
  else{
   if(value<0||value>100)return null;
   const whole=offsets.at(-1);
   if(whole>0){const offset=clamp(value/100,0,.999999)*whole;let found=false;for(let lo=0,hi=sections.length-1;lo<=hi;){index=(lo+hi)>>1;if(offset<offsets[index])hi=index-1;else if(offset>=offsets[index+1])lo=index+1;else{found=true;break;}}if(!found)return null;fraction=clamp((offset-offsets[index])/Math.max(1,offsets[index+1]-offsets[index]),0,1);}
   else index=Math.round(value/100*(sections.length-1));
  }
  const section=sections[index];if(!safePath(section?.id)||typeof book.loadText!=='function')return null;
  const size=Number(book.getSize?.(section.id)??section.size);
  if(!Number.isFinite(size)||size<0||size>MAX_TEXT)return null;
  const raw=await book.loadText(section.id);
  if(signal.aborted||typeof raw!=='string'||raw.length>MAX_TEXT)return null;
  // Detached XML parsing never constructs an active chapter. Remove DTDs
  // and processing instructions before parsing, then discard executable and
  // hidden metadata nodes before copying only limited plain text.
  const markup=raw.replace(/<!DOCTYPE(?:[^>\[]|\[[\s\S]*?\])*>/gi,'').replace(/<\?(?!xml\s)[\s\S]*?\?>/gi,'');
  const doc=new DOMParser().parseFromString(markup,'application/xhtml+xml');
  if(!doc.documentElement||doc.querySelector('parsererror'))return null;
  for(const b of doc.querySelectorAll('script,style,iframe,frame,object,embed,form,base,link,meta,noscript,audio,video,svg foreignObject'))b.remove();
  const body=doc.querySelector('body')??doc.documentElement;let region=body;
  if(id){const marker=doc.getElementById(id);if(!marker||!marker.parentNode||marker.getAttribute('role')!=='doc-pagebreak')return null;const bounds=doc.createRange();bounds.setStartAfter(marker);let next=marker.nextElementSibling;while(next&&!/^page-\d+$/.test(next.id))next=next.nextElementSibling;if(next)bounds.setEndBefore(next);else bounds.setEnd(marker.parentNode,marker.parentNode.childNodes.length);region=bounds.cloneContents();}
  const heading=tidy(region.querySelector('h1,h2,h3,h4,[role="heading"]')?.textContent).slice(0,180);
  let label=chapters.get(index);
  if(!label&&id){let nearest=-1;for(const [i,name] of chapters)if(i<index&&i>nearest){nearest=i;label=name;}}
  const title=heading||label||tidy(doc.querySelector('title')?.textContent).slice(0,160)||(id||fixed?'Page '+value:'Book position');
  const art=region.querySelector('figure.luma-facsimile img, img, svg image');
  const ref=art?.getAttribute('src')??art?.getAttribute('href')??art?.getAttributeNS('http://www.w3.org/1999/xlink','href');
  const nodes=Array.from(region.querySelectorAll('p,li,blockquote,pre,dd,td'),el=>tidy(el.textContent)).filter(s=>s.length>=9).slice(0,300);
  if(ref&&ref.length<=1024&&safeRef(ref.split('#')[0])&&typeof book.loadBlob==='function'&&typeof section.resolveHref==='function'&&(!!art?.closest('.luma-facsimile')||fixed||nodes.length<3)){
   try{const path=section.resolveHref(ref),ext=typeof path==='string'?path.toLowerCase().match(/\.([a-z0-9]+)$/)?.[1]:null,type=ext&&ART[ext];
    const size=Number(book.getSize?.(path));
    if(safePath(path)&&type&&Number.isFinite(size)&&size>0&&size<=MAX_IMAGE){const blob=await book.loadBlob(path);if(!signal.aborted&&blob?.size>0&&blob.size<=MAX_IMAGE){const image=new Uint8Array(await blob.arrayBuffer());if(!signal.aborted&&rasterMatches(image,type))return {title,lead:heading,lines:[],image};}}
   }catch{}
  }
  let start=0;if(fraction&&nodes.length>2){const target=nodes.reduce((sum,line)=>sum+line.length,0)*Math.min(.99,fraction);let before=0;while(start<nodes.length-1&&before+nodes[start].length<=target){before+=nodes[start].length;start++;}}
  const lines=nodes.slice(start,start+5).map(line=>line.slice(0,920));if(!lines.length){const summary=tidy(region.textContent).slice(0,690);if(summary)lines.push(summary);}
  return signal.aborted?null:{title,lead:heading,lines};
 };
}
