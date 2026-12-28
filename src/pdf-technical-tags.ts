type Struct={role?:string;type?:string;id?:string;children?:Struct[]};
type Semantics={role?:string;paragraphTag?:string;emphasis?:boolean;strong?:boolean};
type Mark={type?:string;id?:string;str?:string}&Semantics;
export function taggedItems<T extends Mark>(items:T[],tree:Struct|null){
  const ids=new Map<string,Semantics>();
  if(tree){
    let count=0;
    const explore=(node:Struct,context:Semantics,depth:number)=>{
      if(++count>18000||depth>48)return;
      const role=node.role?.toLowerCase().replace(/[ _-]/g,'');
      const native=/^h[1-6]$/.test(role??'')?'heading'+role![1]:
        role==='blockquote'?'quote':role==='code'?'code':undefined;
      const value={...context};
      if(native)value.role=native;
      if(role==='p'&&(!value.role||value.role==='quote'))value.paragraphTag='p'+count;
      if(role==='em')value.emphasis=true;
      if(role==='strong')value.strong=true;
      if(node.id&&Object.keys(value).length)ids.set(node.id,value);
      for(const child of node.children??[])explore(child,value,depth+1);
    };
    explore(tree,{},0);
  }
  const tags:Array<Semantics|undefined>=[],out:T[]=[];
  for(const item of items){
    if(item.type==='beginMarkedContentProps'||item.type==='beginMarkedContent')tags.push((item.id?ids.get(item.id):undefined)??tags.at(-1));
    else if(item.type==='endMarkedContent')tags.pop();
    else if(typeof item.str==='string')out.push(tags.at(-1)?{...item,...tags.at(-1)}:item);
  }
  return out;
}
const rectangle=(path:ArrayLike<number>,start:number)=>{
  const op=Array.from({length:5},(_,k)=>path[start+Math.min(12,k*3)]);
  if(op[0]!==0||op[1]!==1||op[2]!==1||op[3]!==1||op[4]!==4)return;
  const pts=Array.from({length:4},(_,k)=>[path[start+3*k+1],path[start+3*k+2]]);
  const x=[...new Set(pts.map(p=>p[0]))],y=[...new Set(pts.map(p=>p[1]))];
  if(x.length!==2||y.length!==2||!x.concat(y).every(Number.isFinite)||new Set(pts.map(p=>p.join(','))).size!==4)return;
  return [Math.min(...x),Math.min(...y),Math.max(...x),Math.max(...y)];
};
export function isPaperDecoration(fill:string,path:ArrayLike<number>|undefined,box:ArrayLike<number>,page:ArrayLike<number>){
  if(!/^#([e-f][a-f0-9])\1\1$/i.test(fill))return false;
  if(!path)return false;
  const outer=rectangle(path,0);
  if(!outer)return false;
  // Whole-page neutral rectangles or uniformly very narrow framed paper.
  if(path.length===13&&Math.abs(outer[2]-outer[0])>=Math.abs(page[2]-page[0])*.98&&
    Math.abs(outer[3]-outer[1])>=Math.abs(page[3]-page[1])*.98)return true;
  if(path.length!==26&&path.length!==29)return false;
  const inner=rectangle(path,13);
  if(!inner)return false;
  const deltas=outer.map((v,i)=>Math.abs(v-inner[i]));
  return deltas.every(v=>v>.1&&v<2)&&Math.max(...deltas)-Math.min(...deltas)<.35&&
    Math.abs(box[2]-box[0])>20&&Math.abs(box[3]-box[1])>20;
}
