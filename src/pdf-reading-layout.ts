import {recoverCode,technicalLanguage,type TechnicalLanguage} from './epub-technical-layout';
/** Conservative one-page reflow for horizontal, selectable PDF prose.
 * PDF item order is a paint order, not a reading order. Use visual geometry,
 * but leave page layouts we can't safely linearize in the original viewer. */
type Item={str?:string;transform?:number[];width?:number;height?:number;dir?:string;fontName?:string;role?:string;paragraphTag?:string;emphasis?:boolean;strong?:boolean};
type Font={bold?:boolean;mono?:boolean;italic?:boolean};
type Geometry={box?:readonly number[];rotation?:number;technical?:boolean;confirmedCropBody?:boolean;fonts?:ReadonlyMap<string,Font>};
type Segment={text:string;raw:string;role?:string;paragraphTag?:string;emphasis?:boolean;strong?:boolean;x:number;y:number;right:number;size:number;font:string;lead:boolean;trail:boolean};
type Row={y:number;size:number;segments:Segment[]};
type InkRun={text:string;em?:boolean;strong?:boolean};
type Line={text:string;ink:InkRun[];role?:string;paragraphTag?:string;x:number;y:number;right:number;size:number;bold:boolean;mono:boolean;italic:boolean;unclear:boolean;gaps:number[];parts:Segment[]};
type Entry={marker:string;text:string;depth:number;ordered:boolean;ink?:InkRun[]};
type Prose={kind:'paragraph';text:string;indent:number;italic?:boolean;strong?:boolean;ink?:InkRun[]};
export type ReadingBlock=
  |Prose
  |{kind:'code';text:string;language?:TechnicalLanguage}
  |{kind:'quote';paragraphs:Prose[]}
  |{kind:'heading';text:string;size:'title'|'section'|'kicker';centered:boolean;chapter?:boolean;ink?:InkRun[]}
  |{kind:'list';ordered:boolean;entries:Entry[]};
export type ReadingLayout={
  blocks:ReadingBlock[];format:'prose'|'uncertain'|'image';sampledLines:number;
};
export const noReflow=(format:'uncertain'|'image',sampledLines=0):ReadingLayout=>({format,blocks:[],sampledLines});
const mid=(values:number[],fallback:number)=>{
  if(!values.length)return fallback;
  values.sort((a,b)=>a-b);
  return values[Math.floor(values.length/2)];
};
const limit=(n:number,lo:number,hi:number)=>Math.max(lo,Math.min(hi,n));
const medal=/^(?:([•‣◦▪●*–—-])|((?:\d{1,3}|[a-z]|[ivx]{1,6})[.)]|\((?:\d{1,3}|[a-z]|[ivx]{1,6})\)))\s+(\S.*)$/iu;
const hierarchy=/^(?:chapter|part|section|article|appendix)\s+(?:\d+|[IVXLCDM]+\b|[A-Z]\b)/iu;
const chapterNumber=String.raw`(?:\d{1,4}|[ivxlcdm]{1,10}|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty)`;
const chapterKicker=new RegExp(String.raw`^chapter\s+${chapterNumber}\.?$`,'iu');
const chapterTitle=new RegExp(String.raw`^(?:chapter|part|appendix)\s+${chapterNumber}(?:[.:]|\s*[:–—-]\s+\S.{0,108})?$`,'iu');

// Navigation hint only for a fixed-layout page: an actual selectable,
// unambiguous top-of-page chapter marker. It never reorders text or changes
// the original page image and is intentionally unavailable for OCR guesses.
export function fixedChapterHint(items:Item[],box:readonly number[],rotation=0){
  if(items.length>10000||Math.abs(rotation)%360||box.length!==4||!box.every(Number.isFinite))return;
  const [left,bottom,right,top]=box,span=right-left,height=top-bottom;
  if(span<=0||height<=0)return;
  const runs:Segment[]=[];
  for(const item of items){
    if(typeof item.str!=='string')continue;
    const text=item.str.trim().normalize('NFKC'),t=item.transform,size=Math.abs(item.height||t?.[3]||0);
    if(!text||!t||t.length<6||!t.every(Number.isFinite)||t[0]<=0||t[3]<=0||
      Math.abs(t[1])>Math.abs(t[0])*.13||!Number.isFinite(item.width)||size<5||
      item.dir==='rtl'||item.dir==='ttb')continue;
    const [x,y]=t.slice(4),end=x+Math.max(0,item.width!);
    if(y<top-height*.28||y>top||x<left||end>right||end-x<1)continue;
    runs.push({text,raw:item.str,x,y,right:end,size,font:item.fontName??'',lead:/^\s/u.test(item.str),trail:/\s$/u.test(item.str)});
    if(runs.length>512)return;
  }
  runs.sort((a,b)=>b.y-a.y||a.x-b.x);
  const rows:Row[]=[];
  for(const run of runs){const last=rows.at(-1);if(last&&last.y-run.y<=limit(Math.min(last.size,run.size)*.23,.8,4.5))last.segments.push(run);else rows.push({y:run.y,size:run.size,segments:[run]});}
  const eligible=rows.map(row=>lineFrom(row)).filter(line=>!line.unclear&&!line.gaps.length&&line.text.length<=132&&chapterTitle.test(line.text));
  return eligible.length===1?eligible[0].text:undefined;
}

function textBetween(a:Segment,b:Segment){
  const gap=b.x-a.right,em=Math.min(a.size,b.size);
  if(/^[,.;:!?%)\]}‐‑-]/u.test(b.text)&&gap<em*.19&&!b.lead)return '';
  if(/[(\[{‐‑-]$/u.test(a.text)&&gap<em*.12&&!a.trail&&!b.lead)return '';
  return a.trail||b.lead||gap>em*.105?' ':'';
}
function lineFrom(row:Row,fonts?:Geometry['fonts']):Line{
  const parts:Segment[]=[],gaps:number[]=[];
  let text='',right=-Infinity,total=0,bold=0,mono=0,italic=0,unclear=false;
  const sizes:number[]=[],ink:InkRun[]=[];
  const pushInk=(part:InkRun)=>{
    const prior=ink.at(-1);
    if(prior&&prior.em===part.em&&prior.strong===part.strong)prior.text+=part.text;else ink.push(part);
  };
  const roles=new Map<string,number>(),paragraphTags=new Map<string,number>();
  for(const segment of row.segments.sort((a,b)=>a.x-b.x||b.right-a.right)){
    const last=parts.at(-1);
    if(last&&last.text===segment.text&&Math.abs(last.x-segment.x)<segment.size*.07&&
      Math.abs(last.right-segment.right)<segment.size*.10)continue; // overlapping faux-bold duplicate
    if(last){
      const gap=segment.x-right;
      const em=Math.min(last.size,segment.size);
      if(gap>em*2.5)gaps.push(segment.x);
      if(Math.abs(last.y-segment.y)<em*.18&&last.right-segment.x>em*1.5&&
        last.right-segment.x>Math.min(last.right-last.x,segment.right-segment.x)*.56&&
        last.text.length>=8&&segment.text.length>=8)unclear=true;
      const space=textBetween(last,segment);text+=space;if(space)pushInk({text:space});
    }
    const weight=segment.text.length;
    total+=weight;if(segment.role)roles.set(segment.role,(roles.get(segment.role)??0)+weight);
    if(segment.paragraphTag)paragraphTags.set(segment.paragraphTag,(paragraphTags.get(segment.paragraphTag)??0)+weight);
    const face=fonts?.get(segment.font),strong=!!(segment.strong||face?.bold),emphasis=!!(segment.emphasis||face?.italic);
    if(strong)bold+=weight;
    if(face?.mono)mono+=weight;
    if(emphasis)italic+=weight;
    sizes.push(...Array.from({length:limit(weight,1,20)},()=>segment.size));
    text+=segment.text;pushInk({text:segment.text,em:emphasis,strong:strong});
    parts.push(segment);right=Math.max(right,segment.right);
  }
  // Large gaps before a one-word sidebar/number are still useful to detect a
  // stable table column, but an isolated running header never triggers it.
  return {text,ink,x:parts[0].x,y:row.y,right,size:mid(sizes,row.size),bold:bold>=total*.68,
    mono:mono>=total*.75,italic:italic>=total*.96,role:[...roles].find(([,weight])=>weight>=total*.88)?.[0],
    paragraphTag:[...paragraphTags].find(([,weight])=>weight>=total*.88)?.[0],unclear,gaps,parts};
}

function separateColumns(lines:Line[],em:number,span:number){
  const splits=lines.filter(l=>l.gaps.length);
  if(splits.filter(l=>l.gaps.length>=2&&l.text.length>=28).length>=3)return true;
  const columns=new Map<number,number>();
  for(const l of splits)for(const x of new Set(l.gaps.map(x=>Math.round(x/(em*2))))){
    const count=(columns.get(x)??0)+1;columns.set(x,count);
    if(count>=4)return true;
  }
  if(splits.filter(l=>l.text.length>=28).length>=Math.max(4,lines.length*.25))return true;
  // Staggered columns may have no matching baselines at all. Reject two
  // persistent lanes with disjoint x ranges and overlapping vertical extents.
  const staggered=(body:Line[],margin:number,minRight:number)=>{
    for(const lane of body){
      const divider=lane.x;
      const left=body.filter(l=>l.right<divider-margin&&divider-l.x>Math.max(em*8,span*.19));
      if(left.length<3)continue;
      const right=body.filter(l=>l.x>=divider-em*.55&&Math.abs(l.x-divider)<em*1.3&&l.right-l.x>minRight);
      if(right.length<3)continue;
      const overlap=Math.min(left[0].y,right[0].y)-Math.max(left.at(-1)!.y,right.at(-1)!.y);
      if(overlap>em*2.8)return true;
    }
    return false;
  };
  if(staggered(lines.filter(l=>l.text.length>=25&&l.size<=em*1.12),em*1.1,em*5))return true;
  // A layout made of short sentences is just as unsafe to alternate.
  // Require persistent disjoint lanes and actual overlapping vertical ranges.
  if(staggered(lines.filter(l=>l.text.length>=9&&/\p{L}{3}/u.test(l.text)&&l.size>=em*.8&&l.size<=em*1.12&&l.right-l.x>em*3&&!l.role?.startsWith('heading')),Math.max(em*1.8,span*.035),em*3))return true;
  return false;
}
function joined(a:string,b:string){
  if(!a)return b;
  if(/\u00ad$/u.test(a))return a.slice(0,-1)+b;
  // Retain real printed hyphens; don't silently turn e.g. long-term into longterm.
  if(/\p{L}[-‐‑]$/u.test(a)&&/^\p{Ll}/u.test(b))return a+b;
  return a+' '+b;
}
function lineInk(line:Line){
  return line.ink.some(run=>run.em||run.strong)?line.ink.map(run=>({...run})):undefined;
}
function sliceInk(runs:InkRun[],start:number){
  const out:InkRun[]=[];let offset=0;
  for(const run of runs){const end=offset+run.text.length;if(end>start)out.push({...run,text:run.text.slice(Math.max(0,start-offset))});offset=end;}
  return out.some(run=>run.em||run.strong)?out:undefined;
}
function appendInline(block:{text:string;ink?:InkRun[]},line:Line){
  const previous=block.text,next=joined(previous,line.text),ink=lineInk(line);
  if(block.ink||ink){
    const prior=block.ink??[{text:previous}];
    if(previous.endsWith('\u00ad')){const last=prior.at(-1);if(last)last.text=last.text.slice(0,-1);}
    else if(next===previous+' '+line.text)prior.push({text:' '});
    prior.push(...(ink??[{text:line.text}]));block.ink=prior;
  }
  block.text=next;
}
function extendProse(paragraph:Prose,line:Line,technical:boolean){
  const previous=paragraph.text,next=joined(previous,line.text);
  if(technical){
    const ink=lineInk(line);
    if(paragraph.ink||ink){
      const prior=paragraph.ink??[{text:previous,em:paragraph.italic,strong:paragraph.strong}];
      if(previous.endsWith('\u00ad')){const last=prior.at(-1);if(last)last.text=last.text.slice(0,-1);}
      else if(next===previous+' '+line.text)prior.push({text:' '});
      prior.push(...(ink??[{text:line.text}]));paragraph.ink=prior;
    }
    paragraph.italic&&=line.italic;paragraph.strong&&=line.bold;
  }
  paragraph.text=next;
}
// The converter sets this only after proving the relevant image is outside
// the actual CropBox, the remaining ink is visible text, and no artwork
// remains within the page. Short labels/headings and ambiguous fragments
// still keep the visual page instead of being turned into prose.
function isConfirmedShortProse(lines:Line[],geometry:Geometry){
  if(!geometry.confirmedCropBody||lines.length<1||lines.length>2||!geometry.box||geometry.box.length!==4)return false;
  const [left,bottom,right,top]=geometry.box;
  const width=right-left,height=top-bottom,center=(left+right)*.5;
  const [first,second]=lines,em=first.size;
  if(!Number.isFinite(width)||width<=0||!Number.isFinite(height)||height<=0||
     em>Math.min(32,height*.042)||em<5)return false;
  if(lines.some(l=>l.mono||l.bold||l.italic||l.role||l.gaps.length||medal.test(l.text)||hierarchy.test(l.text)||
    /^(?:fig(?:ure)?|table|exhibit|chapter|appendix)\.?\s+(?:\d+|[ivx]+)[.: ]/iu.test(l.text)||
    l.x-left<width*.025||l.x-left>width*.34||l.right>=right||
    ((l.right-l.x)<width*.80&&Math.abs((l.right+l.x)*.5-center)<em*1.5)))return false;
  if(second&&(Math.abs(first.x-second.x)>em*.72||Math.abs(first.size-second.size)>em*.14||
      first.y-second.y<em*.87||first.y-second.y>em*1.95))return false;
  const text=lines.map(l=>l.text).join(' ');
  return !/[{}<>=\t]/u.test(text)&&/[.!?…][”’"')\]]?$/u.test(text)&&
    (text.match(/\p{L}[\p{L}\p{M}’'-]*/gu)??[]).length>=8;
}
export function readingLayout(items:Item[],geometry:Geometry={}):ReadingLayout{
  if(items.length>10000||Math.abs(geometry.rotation??0)%360)return noReflow('uncertain');
  const runs:Segment[]=[];
  let chars=0,unsupported=0,damaged=0;
  for(const item of items){
    if(typeof item.str!=='string')continue;
    const text=item.str.trim();
    if(!text)continue;
    chars+=text.length;
    if(chars>120000)return noReflow('uncertain');
    damaged+=(text.match(/[\ufffd\u0000]/g)??[]).length;
    const t=item.transform, size=Math.abs(item.height||t?.[3]||t?.[0]||0);
    if(!t||t.length<6||!t.every(Number.isFinite)||size<1||!Number.isFinite(item.width)||
      item.dir==='rtl'||item.dir==='ttb'||t[0]<=0||t[3]<=0||Math.abs(t[1])>Math.abs(t[0])*.13){
      unsupported+=text.length;continue;
    }
    const [x,y]=t.slice(4);
    runs.push({text,raw:item.str,role:item.role,paragraphTag:item.paragraphTag,emphasis:item.emphasis,strong:item.strong,x,y,right:x+Math.max(0,item.width!),size,font:item.fontName??'',
      lead:/^\s/.test(item.str),trail:/\s$/.test(item.str)});
  }
  if(chars<45)return noReflow('image');
  if(unsupported||damaged>Math.max(1,chars*.012))return noReflow('uncertain');
  if(!runs.length)return noReflow('uncertain');
  runs.sort((a,b)=>b.y-a.y||a.x-b.x);
  const rows:Row[]=[];
  for(const run of runs){
    const last=rows.at(-1);
    if(last&&last.y-run.y<=limit(Math.min(last.size,run.size)*.23,.8,4.5)){
      last.segments.push(run);
    }else rows.push({y:run.y,size:run.size,segments:[run]});
  }
  const lines=rows.map(row=>lineFrom(row,geometry.fonts));
  const count=lines.length;
  const minLines=geometry.technical&&lines.some(l=>l.mono)||isConfirmedShortProse(lines,geometry)?1:3;
  if(count<minLines||count>650||lines.some(l=>l.unclear))return noReflow('uncertain',count);
  // Faint headers, large titles and short markers should not set body scale.
  const regular=geometry.technical?lines.filter(l=>!l.mono):lines;
  const typical=regular.filter(l=>l.text.length>=38);
  const em=mid((typical.length>=3?typical:lines).map(l=>l.size),12);
  const body=regular.filter(l=>l.text.length>=32&&l.size>=em*.85&&l.size<=em*1.13);
  const pageSpan=Math.abs((geometry.box?.[2]??0)-(geometry.box?.[0]??0));
  const span=pageSpan||Math.max(...lines.map(l=>l.right))-Math.min(...lines.map(l=>l.x));
  if(!span||separateColumns(regular,em,span))return noReflow('uncertain',count);
  if(!geometry.technical&&lines.filter(l=>l.mono&&l.text.length>=14).length>=3)return noReflow('uncertain',count);
  const codes=new Map<number,{end:number;text:string;language?:TechnicalLanguage}>();
  if(geometry.technical){
    for(let start=0;start<count;start++){
      const first=lines[start];if(!first.mono||!first.parts.every(p=>geometry.fonts?.get(p.font)?.mono||p.role==='code'))continue;
      let end=start+1;
      while(end<count&&lines[end].mono&&lines[end].parts.every(p=>geometry.fonts?.get(p.font)?.mono||p.role==='code')&&lines[end-1].y-lines[end].y<first.size*4.4&&
        Math.abs(lines[end].size-first.size)<first.size*.12)end++;
      const group=lines.slice(start,end);
      const code=recoverCode(group);
      if(!code&&(group.length>1||technicalLanguage(first.text)||first.role==='code'))return noReflow('uncertain',count);
      if(code&&(group.length>1||technicalLanguage(code)||first.role==='code'||/[(){}=<>]/u.test(code)))
        codes.set(start,{end,text:code,language:technicalLanguage(code)});
      start=end-1;
    }
  }
  const codeRows=new Set<number>();
  for(const [start,code] of codes)for(let i=start;i<code.end;i++)codeRows.add(i);
  const possibleToc=regular.filter(l=>/^\d+(?:\.\d+)+\.?(?:\s|$)/u.test(l.text)&&l.text.length<100);
  if(possibleToc.length>=4&&possibleToc.length>=count*.42)return noReflow('uncertain',count);
  // Disconnected word fragments on overlapping baselines suggest equations,
  // positioned labels or an unsafe source text layer rather than clean prose.
  const nearSwaps=lines.slice(1).filter((l,i)=>{
    const a=lines[i];
    return a.y-l.y<em*.52&&a.right>l.x+em*.2&&l.right>a.x+em*.2;
  }).length;
  if(nearSwaps>=Math.max(2,count*.10))return noReflow('uncertain',count);
  const pitches=lines.slice(1).map((l,i)=>{
    const a=lines[i],gap=a.y-l.y;
    return Math.abs(a.size-l.size)<=em*.15&&gap>em*.79&&gap<em*1.75?gap:0;
  }).filter(Boolean);
  const pitch=mid(pitches,em*1.3);
  const main=body.length?body:regular.length?regular:lines;
  const xs=main.map(l=>l.x).sort((a,b)=>a-b);
  const left=xs[Math.floor(xs.length*.22)];
  const endXs=main.map(l=>l.right).sort((a,b)=>a-b);
  const end=endXs[Math.floor(endXs.length*.8)];
  const center=geometry.box&&pageSpan?(geometry.box[0]+geometry.box[2])*.5:(left+end)*.5;
  const headings:({centered:boolean;size:'title'|'section'|'kicker';chapter?:boolean}|undefined)[]=lines.map((l,i)=>{
    if(codeRows.has(i)||l.role==='quote')return;
    if(geometry.technical&&/^heading[1-6]$/.test(l.role??'')&&l.text.length<165)return {centered:Math.abs((l.x+l.right)*.5-center)<Math.max(em*1.15,span*.024),size:l.role==='heading1'?'title' as const:'section' as const};
    const ratio=l.size/em,short=l.text.length>=3&&l.text.length<=126&&/\p{L}/u.test(l.text);
    if(!short)return;
    const before=i?lines[i-1].y-l.y:pitch*1.5;
    const after=i+1<count?l.y-lines[i+1].y:0;
    const separated=before>pitch*1.25||after>pitch*1.3;
    const centered=l.x-left>em*.65&&Math.abs((l.x+l.right)*.5-center)<Math.max(em*1.15,span*.024)&&l.right-l.x<span*.88;
    // Tagged body paragraphs are intentional body, not accidental headings.
    if(l.paragraphTag)return;
    if(chapterTitle.test(l.text)&&(i<=3||before>pitch*1.22||after>pitch*1.24)&&
      (centered||l.x-left<em*3.6||ratio>=1.2))return {centered,size:'title' as const,chapter:true};
    const plainHeading=!/[!?](?:["”])?$/u.test(l.text)&&
      (centered||l.x-left<em*3.6||ratio>=1.30);
    // Bold is resolved from the actual loaded font when available. It is a
    // signal, not a license to turn emphasized prose or every list into a heading.
    const sentenceEnd=/[.!?…][”’»"')\]]?$/u.test(l.text);
    if(!plainHeading||!(ratio>=1.20&&separated||ratio>=1.33||
      !sentenceEnd&&(l.bold||hierarchy.test(l.text))&&ratio>=.94&&separated&&l.text.length<=82||
      !sentenceEnd&&centered&&ratio>=1.02&&before>pitch*1.45&&after>pitch*1.33))return;
    return {centered,size:ratio>=1.45?'title' as const:'section' as const};
  });
  for(let i=0;i<count-1;i++){
    const a=lines[i],b=lines[i+1],title=headings[i+1];
    const centered=a.x-left>em*.65&&Math.abs((a.x+a.right)*.5-center)<Math.max(em*1.15,span*.024);
    if(!a.paragraphTag&&centered&&title?.centered&&title.size==='title'&&chapterKicker.test(a.text)&&b.size>a.size*1.17&&
      a.y-b.y>em*1.15&&a.y-b.y<em*6){
      headings[i]={centered:true,size:'kicker'};
      title.chapter=true;
    }
  }
  const markers=lines.map((l,i)=>headings[i]?undefined:l.text.match(medal)??undefined);
  const quotes=new Map<number,{end:number;paragraphs:Prose[]}>();
  if(geometry.technical&&body.length>=2){
    const quoteish=(line:Line,i:number)=>!codeRows.has(i)&&!line.mono&&!markers[i]&&
      !line.role?.startsWith('heading')&&line.x-left>=em*1.6&&line.size>=em*.78&&line.size<=em*1.12;
    for(let start=0;start<count;start++){
      const first=lines[start],tagged=first.role==='quote'&&!codeRows.has(start);
      if(!tagged&&!quoteish(first,start))continue;
      if(!tagged&&start>0&&quoteish(lines[start-1],start-1))continue;
      let endI=start+1;
      while(endI<count&&!codeRows.has(endI)&&(tagged?lines[endI].role==='quote':
        quoteish(lines[endI],endI)&&Math.abs(lines[endI].x-first.x)<em*.96&&(endI===start+1||Math.abs(lines[endI].x-lines[endI-1].x)<em*.5)&&lines[endI-1].y-lines[endI].y<pitch*1.85))endI++;
      const group=lines.slice(start,endI);
      const prev=lines[start-1],after=lines[endI];
      const bothMargins=end-Math.max(...group.map(l=>l.right))>=em;
      const proseShape=group.filter(l=>l.text.length>=31&&/\p{L}{3}/u.test(l.text)).length>=2;
      const clearlyBounded=!!prev&&!!after&&!codeRows.has(start-1)&&!codeRows.has(endI)&&
        Math.abs(prev.x-left)<em*.8&&Math.abs(after.x-left)<em*.8&&
        prev.y-first.y>pitch*1.18&&group.at(-1)!.y-after.y>pitch*1.18;
      const quoteSignal=/^[“«‘] *\p{L}/u.test(first.text)&&/[”»’][.!?]?\s*$/u.test(group.at(-1)!.text)||
        group.every(l=>l.italic);
      if(tagged||group.length>=2&&group.length<=8&&bothMargins&&proseShape&&clearlyBounded&&quoteSignal){
        const paragraphs:Prose[]=[];let priorTag:string|undefined;
        for(const [j,l] of group.entries()){
          const last=paragraphs.at(-1), gap=j?group[j-1].y-l.y:Infinity;
          const changedTag=!!(l.paragraphTag&&l.paragraphTag!==priorTag),sameTag=!!(l.paragraphTag&&l.paragraphTag===priorTag);
          if(!last||changedTag||!sameTag&&gap>pitch*1.48)paragraphs.push({kind:'paragraph',text:l.text,indent:0,italic:l.italic,strong:l.bold,ink:lineInk(l)});
          else extendProse(last,l,true);
          priorTag=l.paragraphTag;
        }
        quotes.set(start,{end:endI,paragraphs});start=endI-1;
      }
    }
  }
  const blocks:ReadingBlock[]=[];
  let paragraph:Extract<ReadingBlock,{kind:'paragraph'}>|undefined;
  let list:Extract<ReadingBlock,{kind:'list'}>|undefined;
  let itemLeft=0,listLeft=0,lastBodyLeft=left,openingItalic=false,paragraphTag:string|undefined;
  for(let i=0;i<count;i++){
    const a=lines[i-1],b=lines[i],heading=headings[i],gap=a?a.y-b.y:Infinity;
    const code=codes.get(i),quote=quotes.get(i);
    if(code){blocks.push({kind:'code',text:code.text,language:code.language});i=code.end-1;paragraph=undefined;list=undefined;openingItalic=false;continue;}
    if(quote){blocks.push({kind:'quote',paragraphs:quote.paragraphs});i=quote.end-1;paragraph=undefined;list=undefined;openingItalic=false;continue;}
    if(heading){
      const previous=blocks.at(-1);
      if(headings[i-1]&&previous?.kind==='heading'&&previous.centered===heading.centered&&
        heading.size===previous.size&&Math.abs(a.size-b.size)<em*.12&&gap<Math.max(pitch*1.45,b.size*1.37)&&
        !hierarchy.test(b.text)&&!heading.chapter&&!/^\d+\./u.test(b.text)&&heading.size!=='kicker'){
        appendInline(previous,b);
      }else blocks.push({kind:'heading',...heading,text:b.text,ink:lineInk(b)});
      paragraph=undefined;list=undefined;continue;
    }
    const marker=markers[i];
    const intro=!marker&&(headings[i-1]?.chapter||openingItalic&&gap<pitch*1.26)&&
      b.italic&&b.text.length<180&&Math.abs(b.x-left)<em*.75;
    if(intro){
      if(openingItalic&&paragraph?.italic)extendProse(paragraph,b,!!geometry.technical);
      else {
        paragraph={kind:'paragraph',text:b.text,indent:0,italic:true};
        blocks.push(paragraph);
      }
      openingItalic=true;continue;
    }
    if(openingItalic){openingItalic=false;paragraph=undefined;}
    if(marker){
      paragraph=undefined;
      const ordered=!!marker[2];
      if(!list||gap>pitch*3.2||b.x<=listLeft+em*.55&&list.ordered!==ordered){
        list={kind:'list',ordered,entries:[]};blocks.push(list);listLeft=b.x;
      }
      const label=marker[1]??marker[2];
      const first=b.parts[0];
      itemLeft=first.text===label&&b.parts[1]?b.parts[1].x:b.x+Math.max(em*.6,(label.length+.5)*em*.46);
      const depth=limit(Math.round((b.x-listLeft)/(em*1.05)),0,(list.entries.at(-1)?.depth??-1)+1);
      list.entries.push({marker:label,text:marker[3],depth,ordered,ink:sliceInk(b.ink,b.text.length-marker[3].length)});
      continue;
    }
    if(list&&gap<pitch*1.42&&b.x>=itemLeft-em*.38&&b.x-itemLeft<em*1.45){
      const entry=list.entries.at(-1)!;
      appendInline(entry,b);continue;
    }
    list=undefined;
    const returnsToMargin=paragraph&&a&&paragraph.indent>0&&Math.abs(b.x-left)<em*.6&&gap<pitch*1.24;
    const indentChange=Math.abs(b.x-lastBodyLeft)>em*.74&&!returnsToMargin;
    const shortEnd=a&&end-a.right>Math.max(em*8,(end-left)*.31)&&/[.!?][”"')\]]?$/u.test(a.text);
    // Short lines of dialogue often use regular leading and no indent.
    const newSpeech=geometry.technical&&a&&end-a.right>em*1.25&&
      /[.!?…][”’»」"']?$/u.test(a.text)&&/^[“‘«「"']\s*\p{L}/u.test(b.text);
    const emphasisBreak=a?.bold&&!b.bold&&gap>pitch*1.10;
    const taggedNew=!!(b.paragraphTag&&b.paragraphTag!==paragraphTag);
    const taggedSame=!!(b.paragraphTag&&b.paragraphTag===paragraphTag);
    // A modest first-line indent after a completed sentence is an ordinary
    // paragraph boundary even when the typesetter uses unchanged line pitch.
    const inset=b.x-left;
    const smallIndentStart=!!(a&&inset>=em*.43&&inset<=em*3.6&&Math.abs(a.x-left)<em*.35&&
      /[.!?…][”’»\x22')\]]?$/u.test(a.text)&&gap>=pitch*.9&&inset-(a.x-left)>em*.4);
    if(!paragraph||taggedNew||(!taggedSame&&(gap>pitch*1.39||indentChange||smallIndentStart||newSpeech||emphasisBreak||shortEnd&&(gap>pitch*1.10||geometry.technical&&/^\p{Lu}/u.test(b.text)&&a.text.length>25)))){
      paragraph={kind:'paragraph',text:b.text,indent:limit(Math.max(smallIndentStart?1:0,Math.round(inset/em)),0,4),
        ...(geometry.technical?{italic:b.italic,strong:b.bold,ink:lineInk(b)}:{})};
      blocks.push(paragraph);
    }else extendProse(paragraph,b,!!geometry.technical);
    paragraphTag=b.paragraphTag;
    lastBodyLeft=b.x;
  }
  return {format:'prose',sampledLines:count,blocks};
}
