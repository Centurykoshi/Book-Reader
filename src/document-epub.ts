import DOMPurify from 'dompurify';
import {strToU8,zipSync,type Zippable} from 'fflate';
import {pageCompressor,imageTarget,shouldCompress,losslessPage} from './image-compression';

const escapeXml=(value:string)=>value.replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\ufffe\uffff]/gu,'').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;');
const cleanTags='div span article section aside p h1 h2 h3 h4 h5 h6 em strong b i s sub sup br hr pre code blockquote ul ol li dl dt dd table thead tbody tfoot th td tr figure figcaption img ruby rt rp abbr small u'.split(' ');
export async function documentEpub(file:File,ext:string){
  const modified=new Date(file.lastModified||0).toISOString().replace(/\.\d{3}Z$/,'Z');
  const title=file.name.replace(/\.[^.]+$/,'')||'Book';
  const z:Zippable={mimetype:[strToU8('application/epub+zip'),{level:0}]};
  function add(name:string,value:string){z[name]=strToU8(value);}
  const page=(body:string)=>'<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>'+escapeXml(title)+'</title><style>img{max-width:100%;height:auto}body{line-height:1.55;overflow-wrap:anywhere}pre{white-space:pre-wrap}</style></head><body>'+body+'</body></html>';
  let spine='',manifest='',toc='',images=0,bytes=0,sections=0,expected=1;
  const compactPage=pageCompressor();
  async function picture(url:string){
    if(!/^(blob:|data:image\/(?:jpeg|jpg|png|gif|webp|avif)[;,])/i.test(url))throw Error('Unsupported embedded artwork.');
    const blob=await (await fetch(url)).blob();
    const compress=shouldCompress(file);
    async function saveImage(data:Blob,extension:string,mime:string){
      bytes+=data.size;if(bytes>138*1024*1024)throw Error('Image storage exhausted.');
      const id='img'+(++images),name=id+'.'+extension;
      z[name]=[new Uint8Array(await data.arrayBuffer()),{level:0}];
      manifest+='<item id="'+id+'" href="'+name+'" media-type="'+mime+'"/>';
      return name;
    }
    if(!compress){
      // Comic archives can yield blobs without a MIME type.
      const head=new Uint8Array(await blob.slice(0,12).arrayBuffer());
      if(head[0]===255&&head[1]===216)return saveImage(blob,'jpg','image/jpeg');
      if(head[0]===137&&head[1]===80&&head[2]===78&&head[3]===71)return saveImage(blob,'png','image/png');
      if(String.fromCharCode(...head.slice(0,3))==='GIF')return saveImage(blob,'gif','image/gif');
      if(String.fromCharCode(...head.slice(8,12))==='WEBP')return saveImage(blob,'webp','image/webp');
    }
    const bitmap=await createImageBitmap(blob);
    const canvas=document.createElement('canvas');
    try{
      const scale=compress?Math.min(1,1600/Math.max(bitmap.width,bitmap.height)):1;
      canvas.width=Math.max(1,Math.round(bitmap.width*scale));canvas.height=Math.max(1,Math.round(bitmap.height*scale));
      const ctx=canvas.getContext('2d')!;
      if(!compress){
        ctx.drawImage(bitmap,0,0);
        return saveImage(await losslessPage(canvas),'png','image/png');
      }
      ctx.fillStyle='#fff';ctx.fillRect(0,0,canvas.width,canvas.height);ctx.drawImage(bitmap,0,0,canvas.width,canvas.height);
      const jpeg=await compactPage(canvas,Math.max(24000,(imageTarget-bytes)/Math.max(1,expected-images)));
      return saveImage(jpeg,'jpg','image/jpeg');
    }finally{bitmap.close();canvas.width=canvas.height=1;}
  }
  async function append(raw:string){
    const fragment=DOMPurify.sanitize(raw,{RETURN_DOM_FRAGMENT:true,ALLOWED_TAGS:cleanTags,ALLOWED_ATTR:['src','alt','rowspan','colspan','dir','lang'],ALLOW_DATA_ATTR:false,ALLOW_ARIA_ATTR:false});
    if(/<img\b/i.test(raw)&&!fragment.querySelector('img'))throw Error('Artwork unavailable.');
    const pics=Array.from(fragment.querySelectorAll('img'));
    if(!pics.length&&!fragment.textContent?.trim())return;
    expected=Math.max(expected,images+pics.length);
    for(const pic of pics)pic.setAttribute('src',await picture(pic.getAttribute('src')??''));
    const heading=fragment.querySelector('h1,h2,h3')?.textContent?.trim();
    const id='s'+(++sections);
    const body=new XMLSerializer().serializeToString(fragment);
    add(id+'.xhtml',page(body));
    manifest+='<item id="'+id+'" href="'+id+'.xhtml" media-type="application/xhtml+xml"/>';
    spine+='<itemref idref="'+id+'"/>';
    toc+='<li><a href="'+id+'.xhtml">'+escapeXml(heading||'Section '+sections)+'</a></li>';
  }
  if(ext==='txt'){
    const lines=(await file.text()).split(/\r?\n/);
    for(let i=0;i<lines.length;i+=500)await append('<pre>'+escapeXml(lines.slice(i,i+500).join('\n'))+'</pre>');
  }else if(ext==='md'){
    const {marked}=await import('marked');await append(await marked.parse(await file.text()));
  }else if(ext==='docx'){
    const mammoth=await import('mammoth');
    await append((await mammoth.convertToHtml({arrayBuffer:await file.arrayBuffer()},{externalFileAccess:false})).value);
  }else{
    const {makeBook}=await import('foliate-js/view.js');
    const book=await makeBook(file);
    try{
      expected=book.sections.length;
      for(const section of book.sections){
        try{
          const url=await section.load();
          if(typeof url!=='string'||!url.startsWith('blob:'))throw Error('Section unavailable.');
          const response=await fetch(url);
          if(!response.ok)throw Error('Missing section.');
          const raw=await response.text();
          if(/<svg\b/i.test(raw))throw Error('Keep original vector artwork.');
          await append(raw);
        }finally{section.unload?.();}
      }
    }finally{book.destroy?.();}
  }
  if(!sections)throw Error('No readable sections.');
  add('META-INF/container.xml','<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>');
  add('nav.xhtml',page('<nav epub:type="toc"><h1>Contents</h1><ol>'+toc+'</ol></nav>'));
  const {importedPdfId}=await import('./pdf-book-import');
  const uid=(await importedPdfId(file,new AbortController().signal)).split(':').pop();
  add('book.opf','<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="uid">urn:luma:'+uid+'</dc:identifier><dc:title>'+escapeXml(title)+'</dc:title><dc:language>und</dc:language><meta property="dcterms:modified">'+modified+'</meta></metadata><manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'+manifest+'</manifest><spine>'+spine+'</spine></package>');
  return new File([zipSync(z,{level:4,mtime:new Date(2000,0,1)})],title+'.epub',{type:'application/epub+zip'});
}
