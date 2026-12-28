// Hybrid1: accept a single independent, small, direct opaque raster at a
// verified reading boundary. Never infer text from art or extract an active
// PDF object. Real rendered geometry independently checks decoded image.
type Box=[number,number,number,number];
type Art={bytes:Uint8Array;position:'after'|'before';width:number;height:number;displayWidth:number;displayHeight:number};
const overlap=(a:Box,b:Box,m=0)=>a[0]<b[2]+m&&a[2]>b[0]-m&&a[1]<b[3]+m&&a[3]>b[1]-m;
const bounds=(a:ArrayLike<number>):Box=>[Math.min(a[0],a[2]),Math.min(a[1],a[3]),Math.max(a[0],a[2]),Math.max(a[1],a[3])];
function decodeRaster(image:any):HTMLCanvasElement|undefined{
 const {width:w,height:h}=image??{};
 if(!Number.isInteger(w)||!Number.isInteger(h)||w<16||h<16||w>2048||h>2048||w*h>2_000_000)return;
 const out=document.createElement('canvas');out.width=w;out.height=h;const ctx=out.getContext('2d',{willReadFrequently:true})!;
 try{
  if(image.bitmap){ctx.drawImage(image.bitmap,0,0,w,h);}
  else if(image instanceof ImageBitmap){ctx.drawImage(image,0,0,w,h);}
  else if(image.data instanceof Uint8Array||image.data instanceof Uint8ClampedArray){
   const pixels=new Uint8ClampedArray(w*h*4),raw=image.data;
   if(image.kind===2&&raw.length===w*h*3)for(let i=0,j=0;i<raw.length;i+=3,j+=4){pixels[j]=raw[i];pixels[j+1]=raw[i+1];pixels[j+2]=raw[i+2];pixels[j+3]=255;}
   else if(image.kind===3&&raw.length===w*h*4)pixels.set(raw);
   else if(image.kind===1&&raw.length===Math.ceil(w/8)*h){const stride=Math.ceil(w/8);for(let y=0;y<h;y++)for(let x=0;x<w;x++){const c=(raw[y*stride+(x>>3)]&(128>>(x&7)))?255:0,j=(y*w+x)*4;pixels[j]=pixels[j+1]=pixels[j+2]=c;pixels[j+3]=255;}}
   else return;
   ctx.putImageData(new ImageData(pixels,w,h),0,0);
  }else return;
  const rgba=ctx.getImageData(0,0,w,h).data;
  for(let i=3;i<rgba.length;i+=4)if(rgba[i]!==255)return;
  return out;
 }finally{if(!out.width||!out.height)out.width=out.height=1;}
}
function closeEnough(source:HTMLCanvasElement, page:HTMLCanvasElement, r:Box){
 // Compare downsampled actual painted image to decoded pixels. Axis-aligned
 // full geometry + high agreement excludes masks, transfer maps and transforms.
 const sample=document.createElement('canvas');sample.width=sample.height=32;
 const ctx=sample.getContext('2d',{willReadFrequently:true})!;
 ctx.drawImage(source,0,0,32,32);const a=ctx.getImageData(0,0,32,32).data;
 ctx.clearRect(0,0,32,32);ctx.drawImage(page,r[0],r[1],r[2]-r[0],r[3]-r[1],0,0,32,32);const b=ctx.getImageData(0,0,32,32).data;
 let error=0,bad=0;
 for(let i=0;i<a.length;i+=4){const delta=(Math.abs(a[i]-b[i])+Math.abs(a[i+1]-b[i+1])+Math.abs(a[i+2]-b[i+2]))/3;error+=delta;if(delta>45)bad++;}
 sample.width=sample.height=1;
 return error/1024<=15&&bad<=123;
}
export async function independentRaster(page:any,ops:Record<string,number>,codes:number[],args:any[],items:readonly any[],styles:Record<string,any>,signal:AbortSignal):Promise<Art|undefined>{
 if(page.rotate!==0||codes.length!==args.length||codes.length>180000||items.length<3||items.length>10000)return;
 const imageOps=codes.map((code,i)=>({code,i})).filter(({code})=>code===ops.paintImageXObject||code===ops.paintInlineImageXObject);
 if(imageOps.length!==1)return;
 const {i,code}=imageOps[0],arg=args[i];
 // Only normal actual visible glyph paints and no unknown image grouping.
 if(codes.some((op,j)=>[ops.beginGroup,ops.endGroup,ops.beginAnnotation,ops.endAnnotation,ops.paintFormXObjectBegin,ops.paintFormXObjectEnd,ops.paintXObject,ops.beginCompat,ops.endCompat].includes(op)||op===ops.setTextRenderingMode&&Number(args[j]?.[0]??0)>2))return;
 const base=page.getViewport({scale:1}),scale=Math.min(3,2200/Math.max(base.width,base.height)),viewport=page.getViewport({scale});
 const canvas=document.createElement('canvas');canvas.width=Math.ceil(viewport.width);canvas.height=Math.ceil(viewport.height);
 if(canvas.width*canvas.height>5_000_000)return;
 const paint=page.render({canvas,viewport,background:'white',recordImages:true}),abort=()=>{try{paint.cancel();}catch{}};
 signal.addEventListener('abort',abort,{once:true});
 let decoded:HTMLCanvasElement|undefined;
 try{
  await paint.promise;signal.throwIfAborted();
  const c=page.imageCoordinates;
  if(!c||c.length!==6||!Array.from(c as ArrayLike<number>).every(Number.isFinite))return;
  const [x0,y0,x1,y1,x2,y2]=Array.from(c as ArrayLike<number>);
  const dx=1/canvas.width,dy=1/canvas.height;
  // Normal (not rotated/skewed/flipped) source axes.
  if(Math.abs(x0-x1)>2*dx||Math.abs(y0-y2)>2*dy||x2<=x0||y1<=y0)return;
  const r:Box=[x0*canvas.width,y0*canvas.height,x2*canvas.width,y1*canvas.height],w=r[2]-r[0],h=r[3]-r[1];
  if(r[0]<3||r[1]<3||r[2]>canvas.width-3||r[3]>canvas.height-3||w<20||h<20||w*h>canvas.width*canvas.height*.12)return;
  const rows:Box[]=[];
  for(const t of items){
   if(!t.str?.trim())continue;
   const m=t.transform,f=styles[t.fontName];if(!m||m.length!==6||!Array.from(m as ArrayLike<number>).every(Number.isFinite)||!f||f.vertical||t.dir==='rtl'||t.dir==='ttb'||m[0]<=0||m[3]<=0||Math.abs(m[1])>.001||Math.abs(m[2])>.001||!Number.isFinite(t.width)||t.width<0||!Number.isFinite(t.height)||t.height<=0)return;
   const ascent=f.ascent??1,descent=f.descent??-.3;if(!Number.isFinite(ascent)||!Number.isFinite(descent)||ascent<0||ascent>2||descent>0||descent< -1)return;
   const size=Math.max(t.height,m[3]),row=bounds(viewport.convertToViewportRectangle([m[4],m[5]+size*descent,m[4]+t.width,m[5]+size*ascent]));
   if(overlap(r,row,3))return;
   rows.push(row);
  }
  if(rows.length<3)return;
  // Footer/header only at this revision. A short separated caption to the
  // left of a footer stays before the image in normal reading order.
  let position:Art['position'];
  if(r[1]>=canvas.height*.70&&rows.every(row=>row[3]<=r[1]-2||(row[2]<r[0]-6&&row[1]>=r[1]-2&&row[3]<=r[3]+2)))position='after';
  else if(r[3]<=canvas.height*.26&&rows.every(row=>row[1]>=r[3]+2))position='before';
  else return;
  // PDF.js promotes repeated raster objects into its document-global
  // decoded-image cache ('g_' IDs). Use its actual same lookup rule.
  const key=arg?.[0],cache=typeof key==='string'&&key.startsWith('g_')?page.commonObjs:page.objs;
  const image=code===ops.paintInlineImageXObject?key:typeof key==='string'&&cache?.has(key)?cache.get(key):null;
  decoded=decodeRaster(image);
  if(!decoded||Math.abs((decoded.width/decoded.height)/(w/h)-1)>.07||!closeEnough(decoded,canvas,r))return;
  const width=decoded.width,height=decoded.height,displayWidth=Math.max(16,Math.round(w/scale*96/72)),displayHeight=Math.max(16,Math.round(h/scale*96/72)),blob=await new Promise<Blob|null>(resolve=>decoded!.toBlob(resolve,'image/png'));
  signal.throwIfAborted();
  if(!blob||blob.size<80||blob.size>2*1024*1024)return;
  return {bytes:new Uint8Array(await blob.arrayBuffer()),position,width,height,displayWidth,displayHeight};
 }catch(e){signal.throwIfAborted();return;}
 finally{signal.removeEventListener('abort',abort);canvas.width=canvas.height=1;if(decoded)decoded.width=decoded.height=1;}
}
