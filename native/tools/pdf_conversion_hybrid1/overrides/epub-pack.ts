import {codeMarkup} from './epub-code-highlighter';
import {standaloneTechnicalStyle} from './epub-technical-style';
import {strToU8,strFromU8,unzipSync,zipSync,type Zippable} from 'fflate';
import type {ReadingBlock} from './pdf-reading-layout';
import type {GeneratedCover} from './pdf-cover-art';
export const hybridRevision='english-scan-v6-hybrid1';
export type Part={n:number;sectionEnd?:boolean;blocks?:ReadingBlock[];image?:Uint8Array;artwork?:{bytes:Uint8Array;position:'after'|'before';width:number;height:number;displayWidth:number;displayHeight:number};folio?:string};
export type Meta={id:string;title:string;creator?:string;language?:string};
const x=(s:string)=>s.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFE\uFFFF]/gu,'').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;').replace(/'/g,'&apos;');
type Paragraph=Extract<ReadingBlock,{kind:'paragraph'}>;
// Match before escaping or applying font runs, so emphasis inside speech
// cannot split a quoted passage. Keep punctuation in the source text.
const speech=/(?<![\p{L}\p{N}])(?:“[^“”\n]+”|«[^«»\n]+»|「[^「」\n]+」|"[^"\n]+"|‘(?:[^‘’\n]|’(?=\p{L}))+’|'(?:[^'\n]|'(?=\p{L}))+')(?![\p{L}\p{N}])/gu;
function proseMarkup(b:Paragraph,inQuote=false){
  const runs=b.ink??[{text:b.text,em:b.italic,strong:b.strong}];
  const text=runs.map(r=>r.text).join('');
  let pos=0,index=0,offset=0,html='';
  function emit(end:number){
    while(pos<end){
      const run=runs[index],until=Math.min(end,offset+run.text.length);
      let piece=x(run.text.slice(pos-offset,until-offset));
      if(run.strong)piece='<strong>'+piece+'</strong>';
      if(run.em)piece='<em>'+piece+'</em>';
      html+=piece;
      pos=until;
      if(pos===offset+run.text.length){offset=pos;index++;}
    }
  }
  let standalone=false;
  for(const m of text.matchAll(speech)){
    if(!/\p{L}/u.test(m[0]))continue;
    const end=m.index+m[0].length;
    standalone=m.index===0&&end===text.length&&text.length>=100;
    emit(m.index);
    html+='<span class="luma-speech">';
    emit(end);
    html+='</span>';
  }
  emit(text.length);
  if(standalone&&!inQuote)return '<blockquote class="luma-quote"><p>'+html+'</p></blockquote>';
  return '<p'+(b.indent?' class="indented"':'')+'>'+html+'</p>';
}
function markup(b:ReadingBlock){
  if(b.kind==='heading'){
    const tag=b.size==='kicker'?'p':b.size==='title'?'h1':'h2';
    return '<'+tag+' class="'+(b.centered?'center ':'')+(b.size==='kicker'?'kicker':'heading')+'">'+x(b.text)+'</'+tag+'>';
  }
  if(b.kind==='paragraph')return proseMarkup(b);
  if(b.kind==='code')return '<pre class="luma-code" tabindex="0"><code'+(b.language?' class="language-'+b.language+'"':'')+'>'+codeMarkup(b.text,b.language,x)+'</code></pre>';
  if(b.kind==='quote')return '<blockquote class="luma-quote">'+b.paragraphs.map(p=>proseMarkup(p,true)).join('')+'</blockquote>';
  const tag=b.ordered?'ol':'ul';
  return '<'+tag+' class="markers">'+b.entries.map(e=>'<li class="depth'+Math.min(3,e.depth)+'">'+x(e.marker)+' '+x(e.text)+'</li>').join('')+'</'+tag+'>';
}
export type PackedPages={ready:number;entries:Zippable;manifest:string;spine:string;toc:string;pages:string};
export function emptyPages():PackedPages{
  return {ready:0,entries:{},manifest:'',spine:'',toc:'',pages:''};
}

// Only resume our own locally generated EPUB, never a user-supplied archive.
export function restorePages(bytes:Uint8Array,ready:number,id:string){
  const state=emptyPages();
  const files=unzipSync(bytes);
  const opf=strFromU8(files['EPUB/book.opf']),nav=strFromU8(files['EPUB/nav.xhtml']);
  const extract=(text:string,pattern:RegExp)=>{
    const match=text.match(pattern);
    if(!match)throw Error('Incomplete saved EPUB.');
    return match[1];
  };
  if(!opf.includes('<meta name="luma-conversion-revision" content="'+hybridRevision+'"/>')||!opf.includes('<dc:identifier id="uid">urn:luma:pdf:'+x(id)+'</dc:identifier>'))throw Error('Wrong saved EPUB.');
  state.manifest=extract(opf,/<manifest>(.*?)<\/manifest>/s);
  state.spine=extract(opf,/<spine>(.*?)<\/spine>/s);
  state.toc=extract(nav,/<nav epub:type="toc">.*?<ol>(.*?)<\/ol>/s);
  state.pages=extract(nav,/<nav epub:type="page-list">.*?<ol>(.*?)<\/ol>/s);
  const anchors=Array.from(state.pages.matchAll(/#page-(\d+)"/g));
  if(anchors.length!==ready||anchors.some((m,i)=>Number(m[1])!==i+1))throw Error('Incomplete saved page list.');
  let imageBytes=0;
  for(const [path,body] of Object.entries(files)){
    if(/^EPUB\/p\d+\.xhtml$/.test(path))state.entries[path]=body;
    if(/^EPUB\/(?:(?:i\d+|jacket)\.(?:jpg|png)|a\d+\.png)$/.test(path)){
      state.entries[path]=[body,{level:0}];imageBytes+=body.length;
    }
  }
  state.ready=ready;
  return {state,imageBytes};
}

export function packEpub(meta:Meta,parts:Part[],cover?:GeneratedCover,prior?:PackedPages){
  if(!parts.length||parts.some(p=>!p.blocks?.length&&!p.image?.length))throw Error('No readable pages to convert.');
  const lang=/^[a-z]{2,3}(?:-[A-Za-z0-9]{2,8})*$/i.test(meta.language??'')?meta.language!:'und';
  const title=x(meta.title||'Imported book'), ns='xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"';
  const doc=(t:string,b:string)=>'<?xml version="1.0" encoding="utf-8"?><html '+ns+' xml:lang="'+lang+'" lang="'+lang+'"><head><title>'+t+'</title><link rel="stylesheet" type="text/css" href="book.css"/></head><body>'+b+'</body></html>';
  const z:Zippable={mimetype:[strToU8('application/epub+zip'),{level:0}]};
  const add=(p:string,s:string)=>z[p]=strToU8(s);
  add('META-INF/container.xml','<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="EPUB/book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>');
  const css='body{line-height:1.55;margin:0 5%}p{margin:.65em 0;widows:2;orphans:2;overflow-wrap:break-word}h1,h2,.kicker{break-after:avoid;text-wrap:balance}h1+p,h2+p,.indented:first-child{text-indent:0}.indented{text-indent:1.35em}.center{text-align:center}.kicker{font-size:.9em;font-variant:small-caps}h1,h2{line-height:1.18;margin:1.1em 0 .6em}img{max-width:100%;height:auto}figure{margin:0}figcaption{font-size:.8em;margin:.35em 0;text-align:center}.luma-inline-art{margin:.85em 0;text-align:center;break-inside:avoid}.luma-inline-art img{max-width:100%;height:auto}.luma-facsimile figcaption{user-select:none}.luma-facsimile-enlarge{display:inline-block;min-height:44px;padding:.25em .45em;border:0;background:transparent;color:inherit;text-decoration:underline;font:inherit;cursor:pointer}.markers{list-style:none;padding-inline-start:1em}.depth1{margin-inline-start:1em}.depth2{margin-inline-start:2em}.depth3{margin-inline-start:3em}';
  add('EPUB/book.css',css+standaloneTechnicalStyle);
  let manifest='<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/><item id="css" href="book.css" media-type="text/css"/>',spine='',toc='',pages='';
  if(prior?.ready){
    Object.assign(z,prior.entries);
    ({manifest,spine,toc,pages}=prior);
  }
  const coverImage=cover&&parts.find(p=>p.n===cover.page&&p.image?.length);
  const thumb=coverImage&&cover?.thumb&&cover.thumb.byteLength>0?cover.thumb:undefined;
  if(thumb){
    z['EPUB/jacket.png']=[thumb,{level:0}];
    manifest+='<item id="luma-jacket" href="jacket.png" media-type="image/png" properties="cover-image"/>';
  }
  // Source page markers are anchors, not forced screen-sized chapters. Group consecutive
  // prose until a chapter boundary, keeping fixed-layout facsimiles as standalone sections.
  const groups:Part[][]=[];let run:Part[]=[];
  for(const p of parts){
    const chapter=p.blocks?.slice(0,3).some(b=>b.kind==='heading'&&(b.chapter||b.size==='title'));
    if(run.length&&(p.image||chapter||run.length>=12)){groups.push(run);run=[];}
    if(p.image)groups.push([p]);else run.push(p);
    // Keep section IDs and offsets identical as new chapters arrive.
    if(p.sectionEnd&&run.length){groups.push(run);run=[];}
  }
  if(run.length)groups.push(run);
  for(const group of groups){
    const first=group[0].n,file='p'+first+'.xhtml',id='p'+first;
    let body='',label='Page '+first;
    for(const p of group){
      const h=p.blocks?.find((b):b is Extract<ReadingBlock,{kind:'heading'}>=>b.kind==='heading'&&b.size!=='kicker');
      if(h&&p.n===first)label=x(h.text);
      const link=file+'#page-'+p.n;
      const printLabel=p.folio?' data-luma-printed-folio="'+x(p.folio)+'"':'';
      body+='<span id="page-'+p.n+'" epub:type="pagebreak" role="doc-pagebreak" aria-label="Page '+p.n+'"'+printLabel+'></span>';
      if(p.image){
        const jpeg=p.image[0]===255&&p.image[1]===216;
        const asset='i'+p.n+(jpeg?'.jpg':'.png');
        body+='<figure class="luma-facsimile"><img alt="Original page '+p.n+'" src="'+asset+'"/><figcaption>Original page image. Text lookup isn’t available on this page.</figcaption></figure>';
        z['EPUB/'+asset]=[p.image,{level:0}];manifest+='<item id="i'+p.n+'" href="'+asset+'" media-type="image/'+(jpeg?'jpeg':'png')+'"'+(p===coverImage&&!thumb?' properties="cover-image"':'')+'/>';
      }else{
        const art=p.artwork;
        const figure=art?'<figure class="luma-inline-art" data-source-page="'+p.n+'"><img alt="Illustration from source page '+p.n+'" src="a'+p.n+'.png" width="'+art.displayWidth+'" height="'+art.displayHeight+'" data-pixel-width="'+art.width+'" data-pixel-height="'+art.height+'"/></figure>':'';
        if(art){
          z['EPUB/a'+p.n+'.png']=[art.bytes,{level:0}];
          manifest+='<item id="a'+p.n+'" href="a'+p.n+'.png" media-type="image/png"/>';
          if(art.position==='before')body+=figure;
        }
        let seq=0;
        for(const b of p.blocks??[]){
          if(b.kind==='heading'&&b.size!=='kicker'){
            const anchor='heading-'+p.n+'-'+(++seq);
            body+='<div id="'+anchor+'">'+markup(b)+'</div>';
            toc+='<li><a href="'+file+'#'+anchor+'">'+x(b.text)+'</a></li>';
          }else body+=markup(b);
        }
        if(art?.position==='after')body+=figure;
      }
      if(p.n===1&&!h)toc+='<li><a href="'+link+'">Start</a></li>';
      pages+='<li><a href="'+link+'">'+p.n+'</a></li>';
    }
    add('EPUB/'+file,doc(label,'<section>'+body+'</section>'));
    manifest+='<item id="'+id+'" href="'+file+'" media-type="application/xhtml+xml"/>';
    spine+='<itemref idref="'+id+'"/>';
  }
  // Keep completed chapters and images unchanged. Only the new batch needs
  // layout and markup. Navigation and the ZIP directory span the whole book.
  if(prior){
    prior.ready=parts[parts.length-1].n;
    prior.manifest=manifest;prior.spine=spine;prior.toc=toc;prior.pages=pages;
    for(const [path,body] of Object.entries(z)){
      if(/^EPUB\/(?:p\d+\.xhtml|i\d+\.(?:jpg|png)|a\d+\.png|jacket\.png)$/.test(path))prior.entries[path]=body;
    }
  }
  add('EPUB/nav.xhtml',doc('Contents','<nav epub:type="toc"><h1>Contents</h1><ol>'+toc+'</ol></nav><nav epub:type="page-list"><h2>Source pages</h2><ol>'+pages+'</ol></nav>'));
  add('EPUB/book.opf','<?xml version="1.0" encoding="utf-8"?><package version="3.0" xmlns="http://www.idpf.org/2007/opf" unique-identifier="uid" xml:lang="'+lang+'"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="uid">urn:luma:pdf:'+x(meta.id)+'</dc:identifier><dc:title>'+title+'</dc:title><dc:language>'+lang+'</dc:language>'+(meta.creator?'<dc:creator>'+x(meta.creator)+'</dc:creator>':'')+'<meta name="luma-conversion-revision" content="'+hybridRevision+'"/><meta property="dcterms:modified">'+new Date().toISOString().replace(/\.\d{3}Z$/,'Z')+'</meta></metadata><manifest>'+manifest+'</manifest><spine>'+spine+'</spine></package>');
  return zipSync(z,{level:4});
}
