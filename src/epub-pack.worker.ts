import {readingLayout} from './pdf-reading-layout';
import {packEpub,emptyPages,restorePages,type Part} from './epub-pack';
const parts:Part[]=[];
let saved=emptyPages();
self.onmessage=e=>{
  try{
    const m=e.data;
    if(m.type==='restore'){
      const result=restorePages(m.bytes,m.ready,m.id);
      saved=result.state;self.postMessage(result.imageBytes);
    }else if(m.type==='text'){
      const result=readingLayout(m.items,{box:m.box,rotation:m.rotation,fonts:new Map(m.fonts),technical:true,confirmedCropBody:m.confirmedCropBody===true});
      if(result.format==='prose')parts.push({n:m.n,blocks:result.blocks,folio:typeof m.folio==='string'&&/^[1-9]\d{0,3}$/.test(m.folio)?m.folio:undefined});
      self.postMessage(result.format==='prose'?'text':'fixed');
    }else if(m.type==='scan'){
      parts.push({n:m.n,blocks:m.blocks});self.postMessage('ok');
    }else if(m.type==='image'){
      parts.push({n:m.n,image:m.bytes,chapterHint:typeof m.chapterHint==='string'&&m.chapterHint.length<=132?m.chapterHint:undefined});self.postMessage('ok');
    }else if(m.type==='snapshot'||m.type==='finish'){
      parts.sort((a,b)=>a.n-b.n);
      if(!parts.length||parts.some((p,i)=>p.n!==saved.ready+i+1)||
        (m.until!==undefined&&parts[parts.length-1].n!==m.until))throw Error('Incomplete reading section.');
      const bytes=packEpub(m.meta,parts,m.cover,saved);
      parts.length=0;
      self.postMessage(bytes,{transfer:[bytes.buffer]});
    }
  }catch(e){self.postMessage({error:String(e)});}
};
