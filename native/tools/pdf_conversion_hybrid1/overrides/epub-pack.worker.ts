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
    }else if(m.type==='text'||m.type==='hybrid'){
      const result=readingLayout(m.items,{box:m.box,rotation:m.rotation,fonts:new Map(m.fonts),technical:true,confirmedCropBody:m.confirmedCropBody===true});
      const art=m.type==='hybrid'?m.artwork:undefined;
      const safeArt=m.type!=='hybrid'||art?.bytes instanceof Uint8Array&&art.bytes.length>=80&&art.bytes.length<=2*1024*1024&&[137,80,78,71,13,10,26,10].every((v,i)=>art.bytes[i]===v)&&['before','after'].includes(art.position)&&Number.isInteger(art.width)&&Number.isInteger(art.height)&&art.width>=16&&art.height>=16&&art.width<=2048&&art.height<=2048&&art.width*art.height<=2_000_000&&Number.isInteger(art.displayWidth)&&Number.isInteger(art.displayHeight)&&art.displayWidth>=16&&art.displayHeight>=16&&art.displayWidth<=1024&&art.displayHeight<=1024;
      const accepted=result.format==='prose'&&safeArt;
      if(accepted)parts.push({n:m.n,blocks:result.blocks,artwork:art,folio:typeof m.folio==='string'&&/^[1-9]\d{0,3}$/.test(m.folio)?m.folio:undefined});
      self.postMessage(accepted?'text':'fixed');
    }else if(m.type==='scan'){
      parts.push({n:m.n,blocks:m.blocks});self.postMessage('ok');
    }else if(m.type==='image'){
      parts.push({n:m.n,image:m.bytes});self.postMessage('ok');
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
