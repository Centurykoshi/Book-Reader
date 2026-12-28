import {readingLayout} from './pdf-reading-layout';
import {packEpub,type Part} from './epub-pack';
const parts:Part[]=[];
self.onmessage=e=>{
  try{
    const m=e.data;
    if(m.type==='text'){
      const result=readingLayout(m.items,{box:m.box,rotation:m.rotation,fonts:new Map(m.fonts),technical:true,confirmedCropBody:m.confirmedCropBody===true});
      if(result.format==='prose')parts.push({n:m.n,blocks:result.blocks,folio:typeof m.folio==='string'&&/^[1-9]\d{0,3}$/.test(m.folio)?m.folio:undefined});
      self.postMessage(result.format==='prose'?'text':'fixed');
    }else if(m.type==='scan'){
      parts.push({n:m.n,blocks:m.blocks});self.postMessage('ok');
    }else if(m.type==='image'){
      parts.push({n:m.n,image:m.bytes});self.postMessage('ok');
    }else if(m.type==='snapshot'||m.type==='finish'){
      if(m.type==='snapshot'){
        const tail=parts.find(p=>p.n===m.until);
        if(!tail||parts.length!==m.until)throw Error('Incomplete reading section.');
        tail.sectionEnd=true;
      }
      const bytes=packEpub(m.meta,parts.sort((a,b)=>a.n-b.n),m.cover);
      self.postMessage(bytes,{transfer:[bytes.buffer]});
    }
  }catch(e){self.postMessage({error:String(e)});}
};
