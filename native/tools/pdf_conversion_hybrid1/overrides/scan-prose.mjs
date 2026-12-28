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
  const dark=new Uint8Array(cols*rows);
  for(let y=0;y<height;y+=stride)for(let x=0;x<width;x+=stride){
    const i=4*(y*width+x);
    if(pixels[i]+pixels[i+1]+pixels[i+2]<480){
      ink++;dark[y/stride*cols+x/stride]=1;
      if(!recognized[y/stride*cols+x/stride])unread++;
    }
  }
  if(!ink||unread>ink*.08||ink>cols*rows*.23)return null;
  // Independent dense graphic detector (including OCR-claimed QR glyphs).
  const heights=lines.map(l=>l.bbox.y1-l.bbox.y0).sort((a,b)=>a-b);
  const win=Math.max(10,Math.min(42,Math.round(heights[Math.floor(heights.length/2)]*3/stride)));
  const step=Math.max(3,Math.floor(win/3));
  for(let top=0;top+win<=rows;top+=step)for(let left=0;left+win<=cols;left+=step){
    let n=0;const rowInk=new Uint16Array(win),colInk=new Uint16Array(win);
    for(let y=0;y<win;y++)for(let x=0;x<win;x++)if(dark[(top+y)*cols+left+x]){n++;rowInk[y]++;colInk[x]++;}
    if(n>=win*win*.32&&rowInk.filter(v=>v>=win*.16).length>=win*.64&&colInk.filter(v=>v>=win*.16).length>=win*.64)return null;
  }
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

// TSV retains line geometry and word confidence without serializing every
// glyph, alternative character and font attribute across the worker boundary.
export function fromTsv(data){
  const paragraphs=[];
  let paragraph,line,lastPara='',lastLine='';
  for(const row of (data.tsv??'').split('\n')){
    const fields=row.split('\t');
    if(fields[0]!=='5'||fields.length<12)continue;
    const text=fields[11].trim();
    if(!text)continue;
    const para=fields.slice(1,4).join('/'),key=para+'/'+fields[4];
    if(para!==lastPara){
      paragraph={lines:[]};paragraphs.push(paragraph);lastPara=para;
    }
    const x=+fields[6],y=+fields[7],right=x+Number(fields[8]),bottom=y+Number(fields[9]);
    if(key!==lastLine){
      line={words:[],text:'',bbox:{x0:x,y0:y,x1:right,y1:bottom}};
      paragraph.lines.push(line);lastLine=key;
    }
    const b=line.bbox;
    b.x0=Math.min(x,b.x0);b.y0=Math.min(y,b.y0);
    b.x1=Math.max(right,b.x1);b.y1=Math.max(bottom,b.y1);
    line.text+=(line.text?' ':'')+text;
    line.words.push({text,confidence:Number(fields[10])});
  }
  return {confidence:data.confidence,blocks:[{paragraphs}]};
}
