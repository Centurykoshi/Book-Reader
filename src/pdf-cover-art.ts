// This deliberately picks clear artwork, not a first-page screenshot by default.
export const frontCoverPages=5;
export const maxSharedCoverBytes=7*1024*1024;
export type GeneratedCover={page:number;thumb?:Uint8Array};

export function hasCoverArtwork(pixels:Uint8ClampedArray,w:number,h:number){
  if(!Number.isInteger(w)||!Number.isInteger(h)||w<16||h<16||w*h>18000||pixels.length!==w*h*4)return false;
  const colorBins=new Uint32Array(512),grayBins=new Uint32Array(16);
  const cells=Array.from({length:20},()=>({total:0,ink:0,color:0,shade:0,deep:0}));
  let ink=0,colored=0,dark=0,rough=0;
  const total=w*h;
  const luminance=(r:number,g:number,b:number)=>Math.round(.2126*r+.7152*g+.0722*b);
  for(let y=0;y<h;y++)for(let x=0;x<w;x++){
    const i=(y*w+x)*4,r=pixels[i],g=pixels[i+1],b=pixels[i+2],light=luminance(r,g,b);
    const chroma=Math.max(r,g,b)-Math.min(r,g,b),colorful=chroma>=35&&light<=226;
    const visible=light<208||colorful,shade=light<179,deep=light<111;
    const cell=cells[Math.floor(y*5/h)*4+Math.floor(x*4/w)];
    cell.total++;cell.ink+=Number(visible);cell.color+=Number(colorful);cell.shade+=Number(shade);cell.deep+=Number(deep);
    ink+=Number(visible);colored+=Number(colorful);dark+=Number(deep);
    colorBins[(r>>5)*64+(g>>5)*8+(b>>5)]++;
    grayBins[light>>4]++;
    if(x>0)rough+=Number(Math.abs(light-luminance(pixels[i-4],pixels[i-3],pixels[i-2]))>26);
  }
  if(ink/total<.235)return false;
  const spaces=(qualify:(c:typeof cells[number])=>boolean)=>{
    let area=0;const rows=new Set<number>(),cols=new Set<number>();
    cells.forEach((c,i)=>{if(qualify(c)){area++;rows.add(Math.floor(i/4));cols.add(i%4);}});
    return area>=7&&rows.size>=3&&cols.size>=2;
  };
  const largest=Math.max(...colorBins);
  const colorLayers=Array.from(colorBins).filter(n=>n>=total*.026).length;
  const richColor=colored/total>=.144&&colorLayers>=3&&largest/total<.84&&
    spaces(c=>c.ink/c.total>.32&&c.color/c.total>.12);
  // Monochrome engravings/photos can be jackets too. Require filled,
  // distributed, varied tones; sparse title letters, scanned prose or
  // a near-solid background with small type cannot qualify.
  const strongTones=Array.from(grayBins).filter(n=>n>=total*.035).length;
  const monochrome=dark/total>=.185&&ink/total>=.48&&strongTones>=4&&Math.max(...grayBins)/total<.81&&
    rough/total>=.018&&spaces(c=>c.shade/c.total>.46&&c.deep/c.total>.16);
  return richColor||monochrome;
}
function scaledCanvas(original:HTMLCanvasElement,longEdge:number){
  const canvas=document.createElement('canvas'),divisor=Math.max(1,Math.max(original.width,original.height)/longEdge);
  canvas.width=Math.max(1,Math.round(original.width/divisor));canvas.height=Math.max(1,Math.round(original.height/divisor));
  const context=canvas.getContext('2d',{alpha:false,willReadFrequently:longEdge<=128});
  if(!context)return;
  context.drawImage(original,0,0,canvas.width,canvas.height);
  return {canvas,context};
}
export function isCoverCanvas(original:HTMLCanvasElement){
  // Reuse the existing original-color facsimile render; never render a PDF
  // page again just to classify art. At most 128×128 probe pixels.
  const sample=scaledCanvas(original,128);
  if(!sample)return false;
  const {canvas,context}=sample;
  try{return hasCoverArtwork(context.getImageData(0,0,canvas.width,canvas.height).data,canvas.width,canvas.height);}
  finally{canvas.width=canvas.height=1;}
}
export async function coverThumb(original:HTMLCanvasElement){
  // Only used for a very large PNG which would exceed the shelf decoder’s
  // file-size limit. Bounded, PNG lossless encoding, unaltered aspect.
  const sample=scaledCanvas(original,600);
  if(!sample)return;
  const {canvas}=sample;
  try{
    const blob=await new Promise<Blob|null>(resolve=>canvas.toBlob(resolve,'image/png'));
    if(blob&&blob.size>0&&blob.size<=2*1024*1024)return new Uint8Array(await blob.arrayBuffer());
  }finally{canvas.width=canvas.height=1;}
}
