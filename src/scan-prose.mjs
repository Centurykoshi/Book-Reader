// Only replace a page when the recognized lines explain the printed content.
export function scanProse(data,canvas){
  if(!(data.confidence>=80)||!data.blocks?.length)return null;
  const paragraphs=data.blocks.flatMap(block=>block.paragraphs??[]);
  const lines=paragraphs.flatMap(p=>p.lines??[]).filter(l=>l.text?.trim());
  const words=lines.flatMap(l=>l.words??[]).filter(w=>w.text?.trim());
  if(lines.length<3||words.length<24||words.length>1800)return null;
  if(words.filter(w=>w.confidence<55).length>words.length*.12)return null;
  if(words.filter(w=>/[a-z]{2}/i.test(w.text)).length<words.length*.55)return null;
  const {width,height}=canvas;
  const stride=4,cols=Math.ceil(width/stride),rows=Math.ceil(height/stride);
  const recognized=new Uint8Array(cols*rows);
  let previous=0;
  for(const {bbox:b} of lines){
    if(!b||b.y1<=b.y0||b.x1<=b.x0||b.y0<previous-(b.y1-b.y0)*.5)return null;
    previous=b.y1;
    const left=Math.max(0,Math.floor(b.x0/stride)-1),right=Math.min(cols,Math.ceil(b.x1/stride)+1);
    for(let y=Math.max(0,Math.floor(b.y0/stride)-1);y<Math.min(rows,Math.ceil(b.y1/stride)+1);y++)
      recognized.fill(1,y*cols+left,y*cols+right);
  }
  const pixels=canvas.getContext('2d').getImageData(0,0,width,height).data;
  let ink=0,unread=0;
  for(let y=0;y<height;y+=stride)for(let x=0;x<width;x+=stride){
    const i=4*(y*width+x);
    if(pixels[i]+pixels[i+1]+pixels[i+2]<480){
      ink++;
      if(!recognized[y/stride*cols+x/stride])unread++;
    }
  }
  if(!ink||unread>ink*.08||ink>cols*rows*.23)return null;
  const blocks=[];
  for(const paragraph of paragraphs){
    let text='';
    for(const line of paragraph.lines??[]){
      const next=line.text?.trim().replace(/\s+/g,' ');
      if(!next)continue;
      if(/\p{L}-$/u.test(text)&&/^\p{Ll}/u.test(next))text=text.slice(0,-1)+next;
      else text+=(text?' ':'')+next;
    }
    if(text)blocks.push({kind:'paragraph',text,indent:blocks.length?1:0});
  }
  return blocks.length?blocks:null;
}
