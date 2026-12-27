// Color preference and mark identity are independent. Existing marks retain
// their original legacy paint; new marks remember the chosen safe hex value.
export const DEFAULT_HIGHLIGHT='#e5b744';
export const HIGHLIGHT_SWATCHES=Object.freeze([
 {name:'Pink',color:'#f5b8ce'},{name:'Purple',color:'#cbb9ee'},{name:'Blue',color:'#add7f3'},
 {name:'Aqua',color:'#a7e4e0'},{name:'Green',color:'#bce5ac'},{name:'Yellow',color:DEFAULT_HIGHLIGHT},
 {name:'Orange',color:'#f6c29b'},{name:'Brown',color:'#d8bb9c'},{name:'White',color:'#ffffff'}
]);
export const validHighlightColor=value=>typeof value==='string'&&/^#[a-f0-9]{6}$/i.test(value)?value.toLowerCase():undefined;
export function markHighlightColor(old,change,selected){
 if(change!==true||old?.highlight)return validHighlightColor(old?.highlightColor);
 return validHighlightColor(selected)??DEFAULT_HIGHLIGHT;
}
export const highlightKey=color=>'luma-reader-highlight-'+(validHighlightColor(color)??DEFAULT_HIGHLIGHT).slice(1);
const channels=c=>[1,3,5].map(i=>parseInt(c.slice(i,i+2),16));
const lum=c=>c.map(v=>v/255).map(v=>v<=.04045?v/12.92:((v+.055)/1.055)**2.4).reduce((a,x,i)=>a+x*[.2126,.7152,.0722][i],0);
const ratio=(a,b)=>{const x=lum(a),y=lum(b);return (Math.max(x,y)+.05)/(Math.min(x,y)+.05)};
export function highlightPaint(color,paper,ink){
 const safe=validHighlightColor(color)??DEFAULT_HIGHLIGHT,p=validHighlightColor(paper),t=validHighlightColor(ink);
 // Same ordinary opacity on light paper. On readable dark paper, reduce
 // saturation of the overlay rather than making the chosen text unreadable.
 if(!p||!t)return {background:safe+'70'};
 const bg=channels(p),fg=channels(t),hl=channels(safe),original=ratio(bg,fg);
 const mixed=alpha=>bg.map((x,i)=>x+(hl[i]-x)*alpha/255);
 const edgeFor=result=>ratio(result,bg)<1.10?(lum(bg)>.18?'#666666':'#b5b5b5'):undefined;
 if(original>=4.5){
  for(let alpha=112;alpha>=64;alpha--){
   const result=mixed(alpha);
   if(ratio(result,fg)>=4.5)return {background:safe+alpha.toString(16).padStart(2,'0'),edge:edgeFor(result)};
  }
 }
 // Preserve a visibly colored mark even near the text contrast threshold.
 // CSS Highlight supports color; only adjust ink on this marked passage.
 const result=mixed(112),black=[0,0,0],white=[255,255,255];
 return {background:safe+'70',color:ratio(result,black)>=ratio(result,white)?'#000000':'#ffffff',edge:edgeFor(result)};
}

// Fixed-layout PDF canvases contain arbitrary source image/text colors. Keep
// the chosen translucent overlay plus a narrow light/dark edge on NEW marks;
// one of the edge tones stays visible without changing source PDF pixels.
export function pdfHighlightPaint(color){
 const safe=validHighlightColor(color);
 return safe?{background:safe+'4f',edgeLight:'#ffffff88',edgeDark:'#00000066'}:undefined;
}
