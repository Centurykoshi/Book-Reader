type PageItem={label?:unknown;href?:unknown;subitems?:unknown};
export type SourcePageLocation={page:number;total:number};
export type SourcePages={
  total:number;
  href:(page:number)=>string|undefined;
  locate:(item:PageItem|undefined,index:number|undefined)=>SourcePageLocation|undefined;
};
// These are the original PDF's explicit 1…N page markers, emitted by our
// converter even when chapters combine multiple source pages. File count,
// chapter count and screen-sized columns are never used for this denominator.
export function sourcePageMap(book:{metadata?:{identifier?:unknown};pageList?:unknown;sections?:{id?:unknown}[]}):SourcePages|undefined{
  if(typeof book.metadata?.identifier!=='string'||!book.metadata.identifier.startsWith('urn:luma:pdf:'))return;
  const list=book.pageList,sections=book.sections;
  if(!Array.isArray(list)||!list.length||!Array.isArray(sections)||!sections.length||list.length>50000)return;
  const spine=new Map<unknown,number>(sections.map((section,index)=>[section.id,index]));
  const hrefs:string[]=[],byHref=new Map<string,number>(),bounds=new Map<number,{first:number;last:number}>();
  let before=-1;
  for(const [i,item] of (list as PageItem[]).entries()){
    const page=i+1,uri=item?.href;
    if(typeof uri!=='string'||typeof item?.label!=='string'||item.label.trim()!==String(page)||
      (Array.isArray(item.subitems)&&item.subitems.length)||byHref.has(uri))return;
    const hash=uri.lastIndexOf('#'),path=uri.slice(0,hash);
    if(hash<1||uri.slice(hash+1)!=='page-'+page||!/(?:^|\/)p[0-9]+\.xhtml$/u.test(path))return;
    const index=spine.get(path);
    if(index===undefined||index<before)return;
    const boundsAt=bounds.get(index);
    if(boundsAt)boundsAt.last=page;else bounds.set(index,{first:page,last:page});
    before=index;hrefs.push(uri);byHref.set(uri,page);
  }
  if(bounds.size!==sections.length)return;
  const total=hrefs.length;
  return {total,href:page=>Number.isInteger(page)?hrefs[page-1]:undefined,locate:(item,index)=>{
    const found=typeof item?.href==='string'?byHref.get(item.href):undefined;
    const section=index===undefined?undefined:bounds.get(index);
    // Foliate may briefly report the previous section's last page if the
    // visible range starts just before the new section's first empty marker.
    if(section)return {page:Math.max(section.first,Math.min(section.last,found??section.first)),total};
    return found?{page:found,total}:undefined;
  }};
}
