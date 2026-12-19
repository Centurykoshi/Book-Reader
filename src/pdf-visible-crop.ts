type Operators=Record<string,number>;
type Matrix=[number,number,number,number,number,number];
type Box=[number,number,number,number];
type TextItem={str:string;transform:ArrayLike<number>;fontName:string;width:number;height:number;dir?:string};
type FontStyles=Record<string,{ascent?:number;descent?:number;vertical?:boolean}>;
const identity:Matrix=[1,0,0,1,0,0];
const matrix=(v:unknown):Matrix|undefined=>{
  if(!v||typeof v!=='object'||!('length' in v)||v.length!==6)return;
  const m=Array.from(v as ArrayLike<number>);
  return m.every(Number.isFinite)&&m.every(x=>Math.abs(x)<1e8)?m as Matrix:undefined;
};
const box=(v:ArrayLike<number>):Box|undefined=>{
  if(v.length!==4)return;
  const [l,b,r,t]=Array.from(v);
  return [l,b,r,t].every(Number.isFinite)&&r>l&&t>b?[l,b,r,t]:undefined;
};
const combine=(m:Matrix,n:Matrix):Matrix|undefined=>matrix([
  m[0]*n[0]+m[2]*n[1],m[1]*n[0]+m[3]*n[1],
  m[0]*n[2]+m[2]*n[3],m[1]*n[2]+m[3]*n[3],
  m[0]*n[4]+m[2]*n[5]+m[4],m[1]*n[4]+m[3]*n[5]+m[5],
]);
const outside=(bounds:Box,crop:Box,margin=1)=>
  bounds[2]<crop[0]-margin||bounds[0]>crop[2]+margin||
  bounds[3]<crop[1]-margin||bounds[1]>crop[3]+margin;
const rasterBox=(m:Matrix):Box=>{
  const xs=[m[4],m[4]+m[0],m[4]+m[2],m[4]+m[0]+m[2]];
  const ys=[m[5],m[5]+m[1],m[5]+m[3],m[5]+m[1]+m[3]];
  return [Math.min(...xs),Math.min(...ys),Math.max(...xs),Math.max(...ys)];
};
// Skip only direct bitmap paints whose entire known PDF-space bounds are
// outside the CropBox, with a margin. Clip paths can only shrink that bound.
// Unknown forms/groups or malformed graphics state keep every image.
export function outsideCropBitmapPaints(ops:Operators,codes:ArrayLike<number>,args:ArrayLike<unknown>,view:ArrayLike<number>){
  const crop=box(view),none=new Set<number>();
  if(!crop||codes.length!==args.length||codes.length>180000)return none;
  const image=(op:number)=>op===ops.paintImageXObject||op===ops.paintInlineImageXObject;
  let hasImage=false;
  for(let i=0;i<codes.length;i++)if(image(codes[i])){hasImage=true;break;}
  if(!hasImage)return none;
  let ctm=identity;
  const states:{type:'save'|'form';ctm:Matrix}[]=[];
  const hidden=new Set<number>();
  for(let i=0;i<codes.length;i++){
    const op=codes[i],arg=args[i];
    if(op===ops.beginGroup||op===ops.endGroup||
       op===ops.beginAnnotation||op===ops.endAnnotation||
       op===ops.paintXObject||op===ops.beginCompat||op===ops.endCompat)return none;
    if(op===ops.save){states.push({type:'save',ctm});}
    else if(op===ops.paintFormXObjectBegin){
      states.push({type:'form',ctm});
      if(!Array.isArray(arg))return none;
      if(arg[0]!=null){
        const m=matrix(arg[0]),next=m&&combine(ctm,m);if(!next)return none;
        ctm=next;
      }
    }else if(op===ops.restore||op===ops.paintFormXObjectEnd){
      const top=states.pop();
      if(!top||top.type!==(op===ops.restore?'save':'form'))return none;
      ctm=top.ctm;
    }else if(op===ops.transform){
      const m=matrix(arg),next=m&&combine(ctm,m);if(!next)return none;
      ctm=next;
    }else if(image(op)&&outside(rasterBox(ctm),crop)){hidden.add(i);}
    if(states.length>96)return none;
  }
  return states.length?none:hidden;
}
// Reflow must not resurrect invisible CropBox text. Absolutely outside runs
// can be ignored; partially clipped or unsupported runs keep the facsimile.
export function visibleCropText<T extends TextItem>(items:readonly T[],styles:FontStyles,view:ArrayLike<number>):T[]|undefined{
  const crop=box(view);if(!crop)return;
  const out:T[]=[];
  for(const item of items){
    if(!item.str.trim())continue;
    const m=matrix(item.transform),style=styles[item.fontName];
    if(!m||!style||style.vertical||item.dir==='rtl'||item.dir==='ttb'||
       m[0]<=0||m[3]<=0||Math.abs(m[1])>.001||Math.abs(m[2])>.001||
       !Number.isFinite(item.width)||item.width<0||!Number.isFinite(item.height)||item.height<=0)return;
    const ascent=style.ascent??1,descent=style.descent??-.3;
    if(!Number.isFinite(ascent)||!Number.isFinite(descent)||ascent<0||ascent>2||descent>0||descent< -1)return;
    const size=Math.max(m[3],item.height);
    const bounds:Box=[m[4]-.3,m[5]+size*descent-.3,m[4]+item.width+.3,m[5]+size*ascent+.3];
    if(outside(bounds,crop,.7))continue;
    if(bounds[0]<crop[0]||bounds[1]<crop[1]||bounds[2]>crop[2]||bounds[3]>crop[3])return;
    out.push(item);
  }
  return out;
}

// This is deliberately not a rule to strip numbers. Only recognize one
// isolated printed folio below the body, at an extreme horizontal margin,
// on a page we already proved safe to recover from off-crop artwork.
export function separateVisibleFolio<T extends TextItem>(items:readonly T[],view:ArrayLike<number>):{text:readonly T[];folio?:string}{
  const crop=box(view),same={text:items};
  if(!crop)return same;
  const body=items.filter(i=>i.str.trim().length>=24&&/\p{L}.*\p{L}/u.test(i.str));
  if(body.length<3)return same;
  const sizes=body.map(x=>x.height).sort((a,b)=>a-b),em=sizes[Math.floor(sizes.length/2)];
  const textLeft=Math.min(...body.map(v=>v.transform[4]));
  const textRight=Math.max(...body.map(v=>v.transform[4]+v.width));
  const lowestBody=Math.min(...body.map(v=>v.transform[5]));
  const edge=(crop[2]-crop[0])*.095;
  const candidates=items.filter(i=>{
    if(!/^[1-9]\d{0,3}$/u.test(i.str.trim())||i.height<em*.55||i.height>em*1.22||i.width>em*2.6||
       i.transform[5]>lowestBody-em*1.65)return false;
    const left=i.transform[4],right=left+i.width;
    const isolatedAtRight=left>=textRight+em*1.35&&crop[2]-right<=edge;
    const isolatedAtLeft=right<=textLeft-em*1.35&&left-crop[0]<=edge;
    if(!isolatedAtRight&&!isolatedAtLeft)return false;
    return !items.some(other=>other!==i&&other.str.trim()&&
      Math.abs(other.transform[5]-i.transform[5])<em*1.12&&
      other.transform[4]<right+em*2.3&&other.transform[4]+other.width>left-em*2.3);
  });
  if(candidates.length!==1)return same;
  const folio=candidates[0];
  return {text:items.filter(i=>i!==folio),folio:folio.str.trim()};
}
