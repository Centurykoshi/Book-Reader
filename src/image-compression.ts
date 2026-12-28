// Use the entire original file size, never the size of an individual page.
export const shouldCompress=(source:Blob)=>source.size>=10_000_000;

export function losslessPage(canvas:HTMLCanvasElement){
  return new Promise<Blob>((resolve,reject)=>canvas.toBlob(
    blob=>blob?resolve(blob):reject(Error('Could not preserve the page as PNG.')),'image/png'));
}

// Reserve room for markup and the ZIP directory. Reuse spare bytes from simpler pages.
export const imageTarget=108*1024*1024;
// Keep settings local to one import. Never retain a previous page's pixels.
type Profile={width:number;height:number;longest:number;quality:number;budget:number;size:number};
export function pageCompressor(){
  let last:Profile|undefined;
  return async function compactPage(source:HTMLCanvasElement,budget:number,signal?:AbortSignal){
    budget=Math.min(budget,210*1024);
    const {width,height}=source;
    const full=Math.max(width,height);
    let scratch:HTMLCanvasElement|undefined;
    async function encode(longest:number,quality:number){
      signal?.throwIfAborted();
      let canvas=source;
      if(longest<full){
        canvas=scratch??=document.createElement('canvas');
        canvas.width=Math.max(1,Math.round(longest*width/full));
        canvas.height=Math.max(1,Math.round(longest*height/full));
        const ctx=canvas.getContext('2d')!;
        ctx.imageSmoothingQuality='high';
        ctx.drawImage(source,0,0,canvas.width,canvas.height);
      }
      const image=await new Promise<Blob|null>(resolve=>canvas.toBlob(resolve,'image/jpeg',quality));
      signal?.throwIfAborted();
      if(!image||image.type!=='image/jpeg')throw Error('JPEG encoding failed.');
      return image;
    }
    try{
      const hint=last;
      if(hint&&hint.width===width&&hint.height===height&&hint.budget===budget&&hint.quality<.82){
        const image=await encode(hint.longest,hint.quality);
        // A sparse page after a dense one deserves a fresh full-quality attempt.
        if(image.size<=budget&&image.size>=hint.size*.78)return image;
      }
      let longest=full;
      for(let step=0;;step++){
        const quality=step===0 ? .82 : step===1 ? .68 : .56;
        const image=await encode(longest,quality);
        if(image.size<=budget||step===4||longest<=760&&step>=2){
          last=image.size<=budget?{width,height,longest,quality,budget,size:image.size}:undefined;
          return image;
        }
        if(step===0)continue;
        longest=Math.min(longest,Math.max(760,Math.round(longest*Math.min(.86,Math.sqrt(budget/image.size)))));
      }
    }finally{if(scratch)scratch.width=scratch.height=1;}
  };
}
