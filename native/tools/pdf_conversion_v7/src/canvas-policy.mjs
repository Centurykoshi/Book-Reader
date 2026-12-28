// Isolated local OCR quality candidate. Never change input canvas.
import {scanProse,fromTsv} from 'luma-v7-scan-prose';
const MAX_PIXELS=2560000,MAX_SIDE=1600;
// Yield bounded work to the browser event loop while preserving exact
// row/point arithmetic; allow UI input/cancel between stripes.
function checkpoint(signal) {
 let due=performance.now()+12;const deadline=performance.now()+8000;
 return ()=>{
  signal?.throwIfAborted();
  const now=performance.now();if(now>deadline)throw Error('Local scan preparation timed out');
  if(now<due)return null;
  // MessageChannel posts an event-loop task even on older WebViews, rather
  // than relying on hidden-page timer throttling. No network involved.
  return new Promise(resolve=>{const c=new MessageChannel();c.port1.onmessage=()=>{c.port1.close();c.port2.close();resolve();};c.port2.postMessage(0);}).then(()=>{
   signal?.throwIfAborted();if(performance.now()>deadline)throw Error('Local scan preparation timed out');due=performance.now()+12;
  });
 };
}
export function gutter(tsv,W){
 const lines=new Map();
 for(const row of tsv.split('\n')){const f=row.split('\t');if(f[0]!=='5'||!f[11]?.trim())continue;const key=f.slice(1,5).join('/'),a=lines.get(key)||[];a.push({x:+f[6],w:+f[8],h:+f[9]});lines.set(key,a);}
 const hs=[...lines.values()].flat().map(x=>x.h).sort((a,b)=>a-b),h=hs[Math.floor(hs.length/2)]||1;
 const probes=new Uint16Array(201),minGap=Math.max(W*.055,h*3.2);let usable=0;
 for(const a of lines.values()){
  a.sort((l,r)=>l.x-r.x);if(a.length<5||a.at(-1).x+a.at(-1).w-a[0].x<W*.45)continue;usable++;
  for(let i=2;i<a.length-1;i++){
   const left=a[i-1].x+a[i-1].w,right=a[i].x;if(right-left<minGap)continue;
   for(let b=Math.max(40,Math.ceil((left+minGap*.15)/W*200));b<=Math.min(160,Math.floor((right-minGap*.15)/W*200));b++)probes[b]++;
  }
 }
 const repeated=Math.max(...probes);return {veto:repeated>=3&&repeated>=usable*.55,repeated,usable,minGap};
}
async function histogram(a,turn){const h=new Uint32Array(256);for(let i=0;i<a.length;i++){h[a[i]]++;if((i&65535)===0){const y=turn();if(y)await y;}}return h;}
function percentile(h,n,p){let sum=0;for(let i=0;i<256;i++){sum+=h[i];if(sum>=n*p)return i;}return 255;}
async function luminance(data,turn){const l=new Uint8Array(data.length/4);for(let p=0,i=0;p<l.length;p++,i+=4){l[p]=Math.round(.299*data[i]+.587*data[i+1]+.114*data[i+2]);if((p&65535)===0){const y=turn();if(y)await y;}}return l;}
async function roughness(gray,w,h,turn){let noisy=0,n=0;for(let y=1;y<h;y+=4){for(let x=1;x<w-1;x+=4){noisy+=Math.abs(gray[y*w+x]-gray[y*w+x+1])>30?1:0;n++;}if((y&63)===1){const q=turn();if(q)await q;}}return noisy/Math.max(n,1);}
async function grayCanvas(gray,w,h,create,turn){const c=create(w,h);try{const ctx=c.getContext('2d'),p=ctx.createImageData(w,h);for(let i=0,j=0;i<gray.length;i++,j+=4){p.data[j]=p.data[j+1]=p.data[j+2]=gray[i];p.data[j+3]=255;if((i&65535)===0){const q=turn();if(q)await q;}}ctx.putImageData(p,0,0);return c;}catch(e){c.width=c.height=1;throw e;}}
async function downsample(gray,w,h,turn){const dw=Math.ceil(w/2),dh=Math.ceil(h/2),d=new Uint8Array(dw*dh);for(let y=0;y<dh;y++){for(let x=0;x<dw;x++){const a=y*2*w+x*2,b=Math.min(y*2+1,h-1)*w+x*2,xx=x*2+1<w?1:0;d[y*dw+x]=Math.round((gray[a]+gray[a+xx]+gray[b]+gray[b+xx])/4);}if((y&31)===0){const q=turn();if(q)await q;}}return [d,dw,dh];}
async function deskew(gray,w,h,turn){
 const [small,sw,sh]=await downsample(gray,w,h,turn),threshold=Math.max(40,Math.min(190,percentile(await histogram(small,turn),small.length,.92)-45));
 const points=new Int16Array(small.length*2);let n=0;for(let y=0;y<sh;y++){for(let x=0;x<sw;x++)if(small[y*sw+x]<threshold){points[n++]=x;points[n++]=y;}if((y&31)===0){const q=turn();if(q)await q;}}
 if(n<100||n/2>small.length*.28)return {angle:0,gain:1};
 async function score(angle){const rad=angle*Math.PI/180,c=Math.cos(rad),s=Math.sin(rad),proj=new Uint32Array(sh);
  for(let i=0;i<n;i+=2){const yy=Math.round(-s*(points[i]-(sw-1)/2)+c*(points[i+1]-(sh-1)/2)+(sh-1)/2);if(yy>=0&&yy<sh)proj[yy]++;if((i&65535)===0){const q=turn();if(q)await q;}}
  let result=0;for(let i=1;i<sh;i++)result+=(proj[i]-proj[i-1])**2;return result;}
 const base=await score(0);let best=0,high=base;
 for(let i=-12;i<=12;i++){const q=turn();if(q)await q;const angle=i*.5,v=await score(angle);if(v>high){best=angle;high=v;}}
 const gain=high/Math.max(1,base);return {angle:Math.abs(best)>=.75&&gain>=1.18?best:0,gain};
}
// Three separable box passes approximate a Gaussian sigma 40 with O(pixels)
// bounded memory. The original is never modified or cropped.
async function blurPlane(a,w,h,r,horizontal,out,turn){
 const stride=horizontal?1:w,n=horizontal?w:h,outer=horizontal?h:w,step=horizontal?w:1,div=2*r+1;
 for(let i=0;i<outer;i++){
  const start=i*step;let sum=0;
  for(let k=-r;k<=r;k++)sum+=a[start+Math.min(n-1,Math.max(0,k))*stride];
  for(let j=0;j<n;j++){
   out[start+j*stride]=Math.round(sum/div);
   sum+=a[start+Math.min(n-1,j+r+1)*stride]-a[start+Math.max(0,j-r)*stride];
  }
  if((i&15)===0){const q=turn();if(q)await q;}
 }
}
async function background(gray,w,h,turn){
 const b=new Uint8Array(gray.length),c=new Uint8Array(gray.length);
 let src=gray;for(const r of [39,39,40]){const q=turn();if(q)await q;await blurPlane(src,w,h,r,true,b,turn);await blurPlane(b,w,h,r,false,c,turn);src=c;}return c;
}
async function prepare(canvas,gray,create,signal,turn){
 const {width:w,height:h}=canvas,{angle,gain}=await deskew(gray,w,h,turn);
 let guard=null,processed=null;
 try{
  if(angle){
   guard=create(w,h);const ctx=guard.getContext('2d'),white=percentile(await histogram(gray,turn),gray.length,.90);
   ctx.fillStyle='rgb('+white+','+white+','+white+')';ctx.fillRect(0,0,w,h);ctx.translate(w/2,h/2);ctx.rotate(-angle*Math.PI/180);ctx.imageSmoothingEnabled=true;ctx.imageSmoothingQuality='high';ctx.drawImage(canvas,-w/2,-h/2);gray=await luminance(ctx.getImageData(0,0,w,h).data,turn);
  }
  signal?.throwIfAborted();
  // Reuse the background plane after its corresponding pixel is consumed.
  // This is scratch only; canvas and original bytes remain unchanged.
  const bg=await background(gray,w,h,turn),norm=bg;
  for(let i=0;i<norm.length;i++){norm[i]=Math.max(0,Math.min(255,Math.floor(gray[i]*238/Math.max(bg[i],35))));if((i&65535)===0){const q=turn();if(q)await q;}}
  const hist=await histogram(norm,turn),lo=percentile(hist,norm.length,.004),hi=percentile(hist,norm.length,.995);
  if(hi>lo)for(let i=0;i<norm.length;i++){norm[i]=Math.max(0,Math.min(255,Math.floor((norm[i]-lo)*255/(hi-lo))));if((i&65535)===0){const q=turn();if(q)await q;}}
  // The grayscale scratch is no longer read by normalization. Reuse it
  // for output; all sharpening taps read the separate normalized plane.
  const sharp=gray;
  for(let y=0;y<h;y++){
   if((y&15)===0){const q=turn();if(q)await q;}const y0=Math.max(0,y-1)*w,y1=y*w,y2=Math.min(h-1,y+1)*w;
   for(let x=0;x<w;x++){
    const p=Math.max(0,x-1),q=Math.min(w-1,x+1),i=y1+x;
    const blur=Math.round((norm[y0+p]+2*norm[y0+x]+norm[y0+q]+2*norm[y1+p]+4*norm[i]+2*norm[y1+q]+norm[y2+p]+2*norm[y2+x]+norm[y2+q])/16);
    const delta=norm[i]-blur;sharp[i]=Math.abs(delta)>3?Math.max(0,Math.min(255,Math.round(norm[i]+1.1*delta))):norm[i];
   }
  }
  processed=await grayCanvas(sharp,w,h,create,turn);
  return {processed,guard:guard||canvas,angle,gain,dispose(){processed.width=processed.height=1;if(guard)guard.width=guard.height=1;}};
 }catch(e){if(processed)processed.width=processed.height=1;if(guard)guard.width=guard.height=1;throw e;}
}
// Caller provides bounded OCR retry with worker termination/recovery on timeout.
export async function recognizeWithPolicy(canvas,raw,recognizeRetry,signal,create=(w,h)=>{let c=document.createElement('canvas');c.width=w;c.height=h;return c;}){
 signal?.throwIfAborted();const parsed=fromTsv(raw),base=scanProse(parsed,canvas),layout=gutter(raw.tsv??'',canvas.width);
 if(layout.veto)return {blocks:null,baseline:base,choice:'fallback',reason:'columns',layout};
 if(base)return {blocks:base,baseline:base,choice:'raw',layout};
 const {width:w,height:h}=canvas,words=parsed.blocks.flatMap(b=>b.paragraphs??[]).flatMap(p=>p.lines??[]).flatMap(l=>l.words??[]);
 if(w>MAX_SIDE||h>MAX_SIDE||w*h>MAX_PIXELS||w<10||h<10||words.length<24)return {blocks:null,baseline:null,choice:'fallback',reason:'size-or-no-prose',layout};
 const turn=checkpoint(signal),gray=await luminance(canvas.getContext('2d').getImageData(0,0,w,h).data,turn),grain=await roughness(gray,w,h,turn);
 if(grain>=.18)return {blocks:null,baseline:null,choice:'fallback',reason:'grain',grain,layout};
 const start=performance.now();let p;
 try{
  p=await prepare(canvas,gray,create,signal,turn);const preprocessMs=performance.now()-start;signal?.throwIfAborted();
  const clean=await recognizeRetry(p.processed,signal);signal?.throwIfAborted();
  if(!clean)return {blocks:null,baseline:null,choice:'fallback',reason:'retry-timeout',grain,layout,preprocessMs};
  const c=fromTsv(clean),g=gutter(clean.tsv??'',w),a=scanProse(c,p.processed),b=scanProse(c,p.guard),blocks=a&&b&&!g.veto?a:null;
  return {blocks,baseline:null,choice:blocks?'retry':'fallback',reason:blocks?'recovered':'unsafe',grain,layout,details:{angle:p.angle,gain:p.gain,confidence:clean.confidence,preprocessMs,ocrMs:performance.now()-start-preprocessMs,accepted:!!a,guardAccepted:!!b,gutter:g}};
 }finally{p?.dispose();}
}
