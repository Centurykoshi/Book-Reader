// Use the entire original file size, never the size of an individual page.
export const shouldCompress=(source:Blob)=>source.size>=10_000_000;

export function losslessPage(canvas:HTMLCanvasElement){
  return new Promise<Blob>((resolve,reject)=>canvas.toBlob(
    blob=>blob?resolve(blob):reject(Error('Could not preserve the page as PNG.')),'image/png'));
}

// Reserve room for markup and the ZIP directory. Reuse spare bytes from simpler pages.
export const imageTarget=108*1024*1024;
export async function compactPage(source:HTMLCanvasElement,budget:number,signal?:AbortSignal){
  budget=Math.min(budget,210*1024);
  let canvas=source;
  try{
    for(let step=0;;step++){
      signal?.throwIfAborted();
      const quality=step===0 ? .82 : step===1 ? .68 : .56;
      const image=await new Promise<Blob|null>(resolve=>canvas.toBlob(resolve,'image/jpeg',quality));
      signal?.throwIfAborted();
      if(!image||image.type!=='image/jpeg')throw Error('JPEG encoding failed.');
      if(image.size<=budget||step===4||Math.max(canvas.width,canvas.height)<=760&&step>=2)return image;
      if(step===0)continue;
      const longest=Math.max(canvas.width,canvas.height);
      const scale=Math.min(1,Math.max(760/longest,Math.min(.86,Math.sqrt(budget/image.size))));
      if(canvas===source)canvas=document.createElement('canvas');
      canvas.width=Math.max(1,Math.round(longest*scale*source.width/Math.max(source.width,source.height)));
      canvas.height=Math.max(1,Math.round(longest*scale*source.height/Math.max(source.width,source.height)));
      const ctx=canvas.getContext('2d')!;
      ctx.imageSmoothingQuality='high';
      ctx.drawImage(source,0,0,canvas.width,canvas.height);
    }
  }finally{if(canvas!==source)canvas.width=canvas.height=1;}
}
