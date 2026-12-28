import {assertConverting,conversionCancelled} from './epub-abort';
// PDF.js operator-list completion precedes async FontLoader.bind(). The
// common object becomes readable only after that loader settles. Wait once
// for real operator-declared font IDs, not a full page raster or arbitrary
// object IDs. Missing/corrupt metadata remains conservative, never guessed.
type Pool={has:(id:string)=>boolean;get:(id:string,callback?:(font:unknown)=>void)=>unknown};
type Style={fontFamily?:string};
type Face={name?:string;fallbackName?:string;bold?:boolean;black?:boolean;italic?:boolean;monospace?:boolean;
  cssFontInfo?:{fontWeight?:string|number;italicAngle?:string|number;fontFamily?:string};
  systemFontInfo?:{baseFontName?:string;style?:{style?:string;weight?:string|number}}};
export type RecoveredFont={bold:boolean;mono:boolean;italic:boolean};
export function fontHints(value:unknown,family=''):RecoveredFont{
  const f=value&&typeof value==='object'?value as Face:undefined;
  const names=[f?.name,f?.systemFontInfo?.baseFontName,f?.cssFontInfo?.fontFamily,family].filter(Boolean).join(' ');
  const cssWeight=f?.cssFontInfo?.fontWeight??f?.systemFontInfo?.style?.weight;
  const weight=Number(cssWeight),angle=Number(f?.cssFontInfo?.italicAngle);
  return {
    bold:!!(f?.bold||f?.black||/bold|demi|heavy/i.test(names)||/\bblack\b/i.test(names)||Number.isFinite(weight)&&weight>=600||typeof cssWeight==='string'&&/bold/i.test(cssWeight)),
    mono:!!(f?.monospace||/mono|courier/i.test(names)||f?.fallbackName==='monospace'||family==='monospace'),
    italic:!!(f?.italic||/italic|oblique|slant/i.test(names)||Number.isFinite(angle)&&angle!==0||/italic|oblique/i.test(f?.systemFontInfo?.style?.style??'')),
  };
}
export async function recoverPdfFontHints(pool:Pool,styles:Record<string,Style>,declared:ReadonlySet<string>,signal:AbortSignal,waitMs=750){
  assertConverting(signal);
  const ids=Object.keys(styles),pending=ids.filter(id=>declared.has(id)&&!pool.has(id)).slice(0,128);
  if(pending.length)await new Promise<void>((resolve,reject)=>{
    let remaining=pending.length,settled=false;
    const clean=()=>{clearTimeout(timer);signal.removeEventListener('abort',abort);};
    const end=()=>{if(settled)return;settled=true;clean();resolve();};
    const abort=()=>{if(settled)return;settled=true;clean();reject(conversionCancelled());};
    const timer=setTimeout(end,Math.min(1000,Math.max(0,waitMs)));
    signal.addEventListener('abort',abort,{once:true});
    if(signal.aborted){abort();return;}
    for(const id of pending){
      if(settled)break;
      let observed=false;
      const received=()=>{if(observed||settled)return;observed=true;if(--remaining===0)end();};
      try{if(pool.has(id))received();else pool.get(id,received);}catch{received();}
    }
  });
  assertConverting(signal);
  return ids.map(id=>{let value:unknown;try{if(pool.has(id))value=pool.get(id);}catch{}return [id,fontHints(value,styles[id]?.fontFamily)] as const;});
}
