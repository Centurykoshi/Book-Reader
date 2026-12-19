import type {SourcePages} from './epub-source-pages';
export type PagePreview={title:string;lead?:string;lines?:string[];image?:Blob};
type ReaderSection={id?:string;size?:number;linear?:string;resolveHref?:(uri:string)=>string};
type TocItem={href?:string;label?:string;subitems?:TocItem[]};
type Publication={sections:ReaderSection[];loadText?:(path:string)=>string|null|Promise<string|null>;loadBlob?:(path:string)=>Blob|Promise<Blob>;getSize?:(path:string)=>number;toc?:TocItem[]};
const tidy=(value:string|null|undefined)=>value?.replace(/\s+/gu,' ').trim()??'';
const limit=(v:number,lo:number,hi:number)=>Math.max(lo,Math.min(hi,v));
const artTypes:Record<string,string>={png:'image/png',jpg:'image/jpeg',jpeg:'image/jpeg',webp:'image/webp',gif:'image/gif',avif:'image/avif'};
export function pagePreviewReader(book:Publication,fixed:boolean,source?:SourcePages){
  const sections=book.sections;
  const indexByPath=new Map(sections.map((s,i)=>[s.id,i]));
  const chapters=new Map<number,string>();
  function collect(toc:TocItem[]|undefined,depth=0){
    if(!Array.isArray(toc)||depth>18)return;
    for(const item of toc.slice(0,5000)){
      if(typeof item?.href!=='string')continue;
      const i=indexByPath.get(item.href.split('#')[0]);
      if(i!==undefined&&!chapters.has(i)&&typeof item.label==='string')chapters.set(i,tidy(item.label).slice(0,160));
      collect(item.subitems,depth+1);
    }
  }
  collect(book.toc);
  const offsets=[0];
  for(const section of sections)offsets.push(offsets[offsets.length-1]+(section.linear==='no'?0:Math.max(0,Number(section.size)||0)));
  async function render(value:number,signal:AbortSignal):Promise<PagePreview|undefined>{
    let fraction=0,index=0,id:string|undefined;
    if(source){
      const uri=source.href(value);if(!uri)return;
      const [pathname,fragment]=uri.split('#');
      index=indexByPath.get(pathname)??-1;id=fragment;
    }else if(fixed)index=value-1;
    else{
      const whole=offsets[offsets.length-1];
      if(whole>0){
        const offset=limit(value/100,0,.999999)*whole;
        for(let lo=0,hi=sections.length-1;lo<=hi;){
          index=(lo+hi)>>1;
          if(offset<offsets[index])hi=index-1;
          else if(offset>=offsets[index+1])lo=index+1;
          else break;
        }
        fraction=limit((offset-offsets[index])/Math.max(1,offsets[index+1]-offsets[index]),0,1);
      }else index=Math.round(limit(value/100,0,1)*(sections.length-1));
    }
    const section=sections[index];if(!section?.id||!book.loadText||signal.aborted||Number(section.size)>3_000_000)return;
    const raw=await book.loadText(section.id);
    if(signal.aborted||typeof raw!=='string'||raw.length>3_000_000)return;
    // Always parse detached XHTML, never allow a package-declared text/html
    // mode to trigger resource loads. Drop DTDs before the XML parse.
    const markup=raw.replace(/<!DOCTYPE(?:[^>\[]|\[[\s\S]*?\])*>/gi,'');
    const doc=new DOMParser().parseFromString(markup,'application/xhtml+xml');
    if(!doc.documentElement||doc.querySelector('parsererror'))return;
    const body=doc.querySelector('body')??doc.documentElement;
    let region:ParentNode=body;
    if(id){
      const marker=doc.getElementById(id);
      if(!marker||!marker.parentNode)return;
      const bounds=doc.createRange();bounds.setStartAfter(marker);
      let next=marker.nextElementSibling;
      while(next&&!/^page-\d+$/.test(next.id))next=next.nextElementSibling;
      if(next)bounds.setEndBefore(next);else bounds.setEnd(marker.parentNode,marker.parentNode.childNodes.length);
      region=bounds.cloneContents();
    }
    const heading=tidy(region.querySelector('h1,h2,h3,h4,[role="heading"]')?.textContent).slice(0,180);
    let label=chapters.get(index);
    if(!label&&id){let nearest=-1;for(const [i,name] of chapters){if(i<index&&i>nearest){nearest=i;label=name;}}}
    const title=heading||label||tidy(doc.querySelector('title')?.textContent).slice(0,160)||(id||fixed?'Page '+value:'Book position');
    const art=region.querySelector('figure.luma-facsimile img, img, svg image');
    const ref=art?.getAttribute('src')??art?.getAttribute('href')??art?.getAttributeNS('http://www.w3.org/1999/xlink','href');
    // Copy only plain text and whitelisted archive raster assets, never an
    // imported iframe, style, script, file URL or remote image.
    const nodes=Array.from(region.querySelectorAll('p,li,blockquote,pre,dd,td'),el=>tidy(el.textContent)).filter(s=>s.length>=9).slice(0,300);
    if(ref&&book.loadBlob&&section.resolveHref&&(!!art?.closest('.luma-facsimile')||fixed||nodes.length<3)){
      const path=section.resolveHref(ref);
      const ext=path?.toLowerCase().match(/\.([a-z0-9]+)$/)?.[1]??'';
      if(path&&!/^(?:[a-z][a-z\d+.-]*:|\/)/i.test(path)&&artTypes[ext]&&(book.getSize?.(path)??0)<=8_000_000){
        try{
          const blob=await book.loadBlob(path);
          if(!signal.aborted&&blob?.size>0&&blob.size<=8_000_000)return {title,image:blob.slice(0,blob.size,artTypes[ext])};
        }catch{}
      }
    }
    let start=0;
    if(fraction&&nodes.length>2){
      const target=nodes.reduce((sum,line)=>sum+line.length,0)*Math.min(.99,fraction);
      let before=0;
      while(start<nodes.length-1&&before+nodes[start].length<=target){before+=nodes[start].length;start++;}
    }
    const lines=nodes.slice(start,start+5).map(line=>line.slice(0,920));
    if(!lines.length){
      const summary=tidy(region===body?body.textContent:region.textContent).slice(0,690);
      if(summary)lines.push(summary);
    }
    return signal.aborted?undefined:{title,lead:heading,lines};
  }
  return render;
}
