export type TechnicalLanguage='javascript'|'python'|'json'|'http';
export type CodeRun={raw:string;x:number;right:number;size:number;font:string};
export type CodeLine={y:number;parts:CodeRun[]};
export function technicalLanguage(raw:string):TechnicalLanguage|undefined{
  if(raw.length>18000)return;
  const s=raw.trim();
  if(/^(?:\{|\[)/.test(s)){
    try{const parsed=JSON.parse(s);if(parsed&&typeof parsed==='object')return 'json';}catch{}
  }
  if(/^(?:HTTP\/\d(?:\.\d)?\s+\d{3}\b|(?:GET|HEAD|POST|PUT|DELETE|PATCH|OPTIONS)\s+[^\r\n]+\s+HTTP\/\d(?:\.\d)?\b|Link:\s*<)/i.test(s))return 'http';
  if(/^[\t ]*(?:async )?def\s+[\w]+\([^\r\n]*\)\s*(?:->[^:\r\n]+)?\s*:/m.test(s))return 'python';
  if(/^[\t ]*(?:(?:export\s+)?(?:async\s+)?function\s+[\w$]+\([^\r\n]*\)\s*\{|(?:const|let|var)\s+[\w$]+\s*=)/m.test(s))return 'javascript';
}
const med=(xs:number[])=>xs.sort((a,b)=>a-b)[Math.floor(xs.length/2)];
const length=(s:string)=>Array.from(s).length;
export function recoverCode(lines:CodeLine[]):string|undefined{
  if(!lines.length||lines.length>180)return;
  const runs=lines.flatMap(line=>line.parts);
  const reliable=runs.filter(p=>length(p.raw)>=2&&!/[\t\p{Mark}]/u.test(p.raw)).map(p=>(p.right-p.x)/length(p.raw)).filter(n=>n>1&&Number.isFinite(n));
  const em=med(runs.map(r=>r.size)),cell=reliable.length?med(reliable):em*.6;
  const left=Math.min(...runs.map(r=>r.x));
  if(!Number.isFinite(cell)||!Number.isFinite(left)||cell<em*.32||cell>em*.84)return;
  const jumps=lines.slice(1).map((l,i)=>lines[i].y-l.y);
  const pitch=med(jumps.filter(v=>v>em*.76&&v<em*1.8))??em*1.25;
  const rows:string[]=[];let count=0;
  for(const [i,line] of lines.entries()){
    if(i){
      const hop=jumps[i-1],steps=Math.round(hop/pitch);
      if(steps<1||steps>4||Math.abs(hop/pitch-steps)>.24)return;
      for(let j=1;j<steps;j++)rows.push('');
    }
    let text='',cursor=0;
    for(const run of line.parts){
      const x=(run.x-left)/cell,col=Math.round(x);
      // Preserve actual tabs; visual distance alone evidences only spaces.
      if(col<cursor||Math.abs(x-col)>.33||col-cursor>96||
        /[\u0000-\u0008\u000B\u000C\u000E-\u001F\r\n\uFFFD\uFFFE\uFFFF]/u.test(run.raw))return;
      let cells=col;
      for(const c of run.raw)cells=c==='\t'?(Math.floor(cells/4)+1)*4:cells+1;
      if(Math.abs((run.right-run.x)/cell-(cells-col))>.42)return;
      text+=' '.repeat(col-cursor)+run.raw;cursor=cells;
      if(cursor>320)return;
    }
    count+=text.length;
    if(count>18000)return;
    rows.push(text);
  }
  return rows.join('\n');
}
