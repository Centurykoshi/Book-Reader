import './epub-prism-bootstrap';
import Prism from 'prismjs';
import 'prismjs/components/prism-json';
import 'prismjs/components/prism-python';
import 'prismjs/components/prism-http';
import type {TechnicalLanguage} from './epub-technical-layout';

type PrismPart=string|{content:PrismPart|PrismPart[];type:string;alias?:string|string[]};
export function codeMarkup(raw:string,language:TechnicalLanguage|undefined,escape:(text:string)=>string){
  if(!language||raw.length>18000)return escape(raw);
  const grammar=Prism.languages[language];
  if(!grammar)return escape(raw);
  let count=0;
  const render=(part:PrismPart,depth=0):string=>{
    if(typeof part==='string')return escape(part);
    if(++count>10000||depth>=30)throw Error('Token budget exceeded');
    const names=[part.type,...(Array.isArray(part.alias)?part.alias:part.alias?[part.alias]:[])]
      .filter(name=>/^[a-z][a-z0-9_-]{0,35}$/i.test(name));
    const inside=Array.isArray(part.content)?part.content.map(v=>render(v,depth+1)).join(''):render(part.content,depth+1);
    return names.length?'<span class="token '+names.join(' ')+'">'+inside+'</span>':inside;
  };
  try{return (Prism.tokenize(raw,grammar) as PrismPart[]).map(v=>render(v)).join('');}
  catch{return escape(raw);}
}
