import type { Theme } from './themes';

type Operators=Record<string,number>;
export type PalettePlan={kind:'text'|'mixed'|'original';images:number};
const plain:PalettePlan={kind:'original',images:0};
type Rect=[number,number,number,number];

export function palettePlan(ops:Operators, codes:ArrayLike<number>, args:ArrayLike<any>,pageBox:ArrayLike<number>,outsideBitmapPaints?:ReadonlySet<number>):PalettePlan {
  const unsafe=new Set(Object.entries(ops).filter(([name])=>/image|shading|pattern|ColorN$/i.test(name)&&
    name!=='paintImageXObject'&&name!=='paintInlineImageXObject').map(([,value])=>value));
  const fills=new Set([ops.fill,ops.eoFill,ops.fillStroke,ops.eoFillStroke,ops.closeFillStroke,ops.closeEOFillStroke]);
  const strokes=new Set([ops.stroke,ops.closeStroke,ops.fillStroke,ops.eoFillStroke,ops.closeFillStroke,ops.closeEOFillStroke]);
  const color=(c:unknown)=>typeof c==='string'&&/^#[0-9a-f]{6}$/i.test(c)&&
    Math.max(...rgb(c))-Math.min(...rgb(c))>22;
  const states:[boolean,boolean][]=[];
  let ink=false, stroke=false, images=0, glyphs=0, artwork=0, textMode=0;
  const pageArea=Math.max(1,Math.abs((pageBox[2]-pageBox[0])*(pageBox[3]-pageBox[1])));
  for(let i=0;i<codes.length;i++){
    const op=codes[i], a=args[i];
    if(unsafe.has(op))return plain;
    if(op===ops.paintImageXObject||op===ops.paintInlineImageXObject){
      if(!outsideBitmapPaints?.has(i)&&++images>24)return plain;
    }
    if(op===ops.setTextRenderingMode)textMode=Number(a?.[0]??0);
    if(op===ops.showText||op===ops.showSpacedText){
      if(textMode!==3&&textMode!==7)glyphs+=Array.isArray(a?.[0])?a[0].length:1;
    }
    if(op===ops.save)states.push([ink,stroke]);
    if(op===ops.restore)[ink,stroke]=states.pop()??[ink,stroke];
    if(op===ops.setFillRGBColor)ink=color(a?.[0]);
    if(op===ops.setStrokeRGBColor)stroke=color(a?.[0]);
    if(op!==ops.constructPath)continue;
    const operation=a?.[0], box=a?.[2];
    if(!(ink&&fills.has(operation))&&!(stroke&&strokes.has(operation)))continue;
    if(!box||box.length!==4)return plain;
    // Colored text/link underlines often arrive as skinny filled paths. They
    // are part of the typography, not photographic/diagram content.
    const w=Math.abs(box[2]-box[0]),h=Math.abs(box[3]-box[1]);
    if(Math.min(w,h)>=4.5)artwork+=w*h;
  }
  if(!glyphs||artwork>pageArea*.022)return plain;
  return {kind:images?'mixed':'text',images};
}

function rgb(c:string):[number,number,number]{return [1,3,5].map(i=>parseInt(c.slice(i,i+2),16)) as [number,number,number];}
const clamp=(n:number,lo:number,hi:number)=>Math.min(hi,Math.max(lo,n));
export function safeImageRects(coords:ArrayLike<number>|null|undefined, expected:number,width:number,height:number):Rect[]|undefined{
  if(!coords||coords.length!==expected*6||!expected)return;
  const rects:Rect[]=[];
  let coverage=0;
  for(let k=0;k<coords.length;k+=6){
    const [x0,y0,x1,y1,x2,y2]=Array.from({length:6},(_,i)=>coords[k+i]);
    if(![x0,y0,x1,y1,x2,y2].every(Number.isFinite))return;
    const xs=[x0,x1,x2,x1+x2-x0],ys=[y0,y1,y2,y1+y2-y0];
    // Allow for Float16 coordinate quantization and antialiased edges.
    const r:Rect=[
      clamp(Math.floor(Math.min(...xs)*width)-4,0,width),clamp(Math.floor(Math.min(...ys)*height)-4,0,height),
      clamp(Math.ceil(Math.max(...xs)*width)+4,0,width),clamp(Math.ceil(Math.max(...ys)*height)+4,0,height)
    ];
    if(r[2]<=r[0]||r[3]<=r[1])return;
    coverage+=(r[2]-r[0])*(r[3]-r[1]);
    rects.push(r);
  }
  // Preserve a scan or a genuinely image-dominated design in its entirety.
  if(coverage>width*height*.92)return;
  return rects.sort((a,b)=>a[0]-b[0]);
}
export function recolorOutsideImages(canvas:HTMLCanvasElement,rects:Rect[],theme:Theme){
  const {width:w,height:h}=canvas,context=canvas.getContext('2d')!;
  const paper=rgb(theme.page),ink=rgb(theme.ink);
  const maps=[0,1,2].map(c=>Uint8Array.from({length:256},(_,i)=>{
    const x=(i/255)**1.32;
    return Math.round(ink[c]+(paper[c]-ink[c])*x);
  }));
  // Bounded to 128 canvas rows at a time; no second full-page ImageData,
  // and no pixel write in any tracked image footprint.
  for(let top=0;top<h;top+=128){
    const chunk=context.getImageData(0,top,w,Math.min(128,h-top));
    const {data}=chunk;
    const tint=(y:number,from:number,to:number)=>{
      for(let i=(y*w+from)*4,end=(y*w+to)*4;i<end;i+=4){
        const gray=Math.round(data[i]*.2126+data[i+1]*.7152+data[i+2]*.0722);
        data[i]=maps[0][gray];data[i+1]=maps[1][gray];data[i+2]=maps[2][gray];
      }
    };
    for(let y=0;y<chunk.height;y++){
      let x=0;
      for(const [l,a,r,b] of rects){
        if(y+top<a||y+top>=b)continue;
        if(l>x)tint(y,x,l);
        x=Math.max(x,r);
      }
      if(x<w)tint(y,x,w);
    }
    context.putImageData(chunk,0,top);
  }
}
