// Original single-glyph faces built by scripts/build-apostrophe-font.py.
// The unicode range prevents either face from replacing any selected lettering.
const name='Luma Narrow Apostrophe';
const fontCSS="@font-face{font-family:'Luma Narrow Apostrophe';font-style:normal;src:url(data:font/woff;base64,d09GRgABAAAAAALAAAoAAAAAA5gAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAABPUy8yAAABZAAAAC8AAABgZSrjx2NtYXAAAAGcAAAAKgAAADQADCBsZ2x5ZgAAAdAAAAA2AAAANvGvv4poZWFkAAAA9AAAADYAAAA2LsdfwGhoZWEAAAEsAAAAIAAAACQEzABEaG10eAAAAZQAAAAIAAAACAEKADtsb2NhAAAByAAAAAYAAAAGABsAAG1heHAAAAFMAAAAFgAAACAABAAPbmFtZQAAAggAAACmAAABa38g67Jwb3N0AAACsAAAAA8AAAAmALsAAAABAAAAAQAAjpp68l8PPPUAAQPoAAAAAOdQjPgAAAAA51CM+AA6Af4A2ALyAAAAAwACAAAAAAAAeJxjYGRgYN72n42BgZGLwZrBkOEmA1AEBTABAE/VAxN4nGNgZGBgYGLgZQDRIBYaAAAB8wAUAAB4nGNgZuRinMDAysDCQAA0oPHtgYDBQUFSQZJZ4b8FAwPzC4ZfaEoUGBgA2jYGNgAAAAAAAQoAO3icY2BgYGJgYGAGYhEgyQimWRgUgDQLEAL5CpL//0PI+y/A8gwAUg8GlQAAAAAAAAAbAAAAAQA6Af4A2ALyAAwAABM2NwYnJicmNzYXFgdZQQcSDkIDAj9KDAlvAhcfOAoBAT5ABwdPXkcAAHiclYsxDoJAEEUfSFAbSys1ewDpTbShJxQ01lsgFJLdLBAO4Ak8mHdygU3EBAtns5M38+YDK2549OWxHXpfPks7jRxwYO84ZMeZBV6wtpsjV8c+Gx6OAy48HYeceCVtJUUqjVGdiLWqG6N0mWd50d6lmZdiYkf5cZFzJLRUSASp7cY+RWenGG2pphk2mpKczP7C3t+Hy3+S4kd2mpzLRd+5NzEGSBAAAHicY2BiwA9A8tsBATEAvAA=) format('woff');unicode-range:U+2019}@font-face{font-family:'Luma Narrow Apostrophe';font-style:italic;src:url(data:font/woff;base64,d09GRgABAAAAAALEAAoAAAAAA5AAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAABPUy8yAAABZAAAAC8AAABgZSrjiGNtYXAAAAGcAAAAKgAAADQADCBsZ2x5ZgAAAdAAAAA2AAAANvi0yLxoZWFkAAAA9AAAADYAAAA2LuxfwGhoZWEAAAEsAAAAIAAAACQEywBFaG10eAAAAZQAAAAIAAAACAEKADtsb2NhAAAByAAAAAYAAAAGABsAAG1heHAAAAFMAAAAFgAAACAABAAPbmFtZQAAAggAAACiAAABYoFr0oZwb3N0AAACrAAAABUAAAAmALAAAAABAAAAAQAAe8ibc18PPPUAAQPoAAAAAOdQjPgAAAAA51CM+ABNAf4A6gLyAAAAAwACAAAAAAAAeJxjYGRgYN72n42BgZGLwZrBiOEGA1AEBTABAE/XAxN4nGNgZGBgYGLgZQDRIBYaAAAB8wAUAAB4nGNgZuRinMDAysDCQAA0oPHtgYCBUUFSQZJZ4b8FAwPzC4ZfaEoUGBgA0hcF9wAAAAAAAQoAO3icY2BgYGJgYGAGYhEgyQimWRgUgDQLEAL5CpL//0PI+y/A8gwAUg8GlQAAAAAAAAAbAAAAAQBNAf4A6gLyAAwAABM2NwYnJjc2NzYHBgdZRxEUDkIICkBLAgh7AhcfOAoBAT5ABwdPXkcAAHiclYvBCoJAFEWPJlLQuk0F8wG5DWrnUhBX/cAQhoIyw6i47QP6rr6rUQd04ab34HHuuxxgywuPYTwO4x3GJ7Rp4oAzJ8chR25s8IKd/Vx4OPbZ83YccOfjOOTKN+1qKTJpjOpFrFXTGqWLPGllVT7XOzGXUzdX0VSR0lEjEWT2GruK3qYYbamhHT+agpzEJklFyX+eWDWX3poVLa0f5gNFCgAAeJxjYGJg+P+VATcAyjNsBwBCpAKwAAAA) format('woff');unicode-range:U+2019}";
export const apostropheFallbackCSS=fontCSS+
  "[data-luma-narrow-apostrophe]{font-family:'Luma Narrow Apostrophe',var(--luma-original-font)!important}";

const contraction=/\p{Script=Latin}\p{M}*’(?=(?:[sdmt]|ll|re|ve)(?![\p{L}\p{M}]))/giu;

export async function adjustWideApostrophes(doc){
  const win=doc.defaultView;if(!win) return;
  // Font metrics and paginated text boxes must belong to the settled iframe.
  await new Promise(resolve=>win.requestAnimationFrame(()=>win.requestAnimationFrame(resolve)));
  await doc.fonts.ready;
  if(!doc.body?.isConnected)return;
  const ctx=doc.createElement('canvas').getContext('2d');
  if(!ctx)return;
  const range=doc.createRange(),pending=new Map();
  let measured=0;
  for(const block of doc.querySelectorAll('[data-luma-latin-widths]')){
    const apostrophes=[...(block.textContent||'').matchAll(contraction)].map(m=>m.index+m[0].length-1);
    if(!apostrophes.length)continue;
    const nodes=doc.createTreeWalker(block,4);
    let offset=0,index=0;
    for(let node=nodes.nextNode();node&&index<apostrophes.length;node=nodes.nextNode()){
      const end=offset+node.length;
      while(index<apostrophes.length&&apostrophes[index]<end){
        const start=apostrophes[index++]-offset,el=node.parentElement;
        if(!el||pending.has(el)||el.hasAttribute('data-luma-narrow-apostrophe'))continue;
        if(++measured>500)break;
        const css=win.getComputedStyle(el),size=parseFloat(css.fontSize);
        range.setStart(node,start);range.setEnd(node,start+1);
        const width=range.getBoundingClientRect().width;
        if(!size||width<size*.55)continue;
        ctx.font=css.fontStyle+' '+css.fontWeight+' '+size+'px '+css.fontFamily;
        // A monospaced or deliberately wide face gives the straight and curly
        // forms similar widths; don't override that choice.
        if(width<ctx.measureText("'").width*1.45)continue;
        pending.set(el,{node,start,width,family:css.fontFamily,style:css.fontStyle==='normal'?'normal':'italic'});
      }
      offset=end;
      if(measured>500)break;
    }
    if(measured>500)break;
  }
  if(!pending.size)return;
  const loaded=new Set();
  await Promise.all([...new Set([...pending.values()].map(x=>x.style))].map(async style=>{
    try{if((await doc.fonts.load(style+' 16px "'+name+'"','’')).length)loaded.add(style);}catch{}
  }));
  for(const [el,sample] of pending){
    if(!loaded.has(sample.style)||!sample.node.isConnected)continue;
    el.style.setProperty('--luma-original-font',sample.family);
    el.setAttribute('data-luma-narrow-apostrophe','');
  }
  // Roll back when the font can’t participate in a platform’s glyph fallback.
  for(const [el,sample] of pending){
    if(!el.hasAttribute('data-luma-narrow-apostrophe')||!sample.node.isConnected)continue;
    range.setStart(sample.node,sample.start);range.setEnd(sample.node,sample.start+1);
    if(range.getBoundingClientRect().width>=sample.width*.85){
      el.removeAttribute('data-luma-narrow-apostrophe');
      el.style.removeProperty('--luma-original-font');
    }
  }
}
