// Visual/sound effect is allowed only for a genuine, completed page turn,
// not startup, selection, seek, appearance reflow or no-op boundaries.
export function turnMoved(a,b){
 if(!a||!b)return false;
 if(Number.isInteger(a.page)&&Number.isInteger(b.page)&&a.page!==b.page)return true;
 if(typeof a.cfi==='string'&&typeof b.cfi==='string'&&a.cfi!==b.cfi)return true;
 return Math.abs((a.fraction??0)-(b.fraction??0))>1e-8;
}
export function shouldTurn({ready,action,before,after,remaining=0,disabled=false}){
 return !!ready&&!disabled&&remaining===0&&(action==='prev'||action==='next')&&turnMoved(before,after);
}
