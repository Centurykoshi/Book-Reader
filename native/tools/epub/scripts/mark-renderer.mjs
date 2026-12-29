import {highlightPaint, highlightKey, validHighlightColor} from './mark-colors.mjs';

// No note body, excerpt, filename or book bytes cross this bridge. CFIs are
// resolved against the active, sanitized reading edition only. CSS Highlights
// paint actual DOM ranges without wrapping elements or invalidating CFIs.
export function createMarkRenderer(viewRef, themeRef) {
  let rows=[],bySection=null;
  // Cache only row membership, never parsed anchors or detached documents.
  // Build the section index during the first paint of each mark revision.
  const validCfi=cfi=>typeof cfi==='string'&&cfi.length<=4096&&cfi.startsWith('epubcfi(')&&cfi.endsWith(')')&&!/[\x00-\x1f]/.test(cfi);
  const exact=(v,keys)=>v&&typeof v==='object'&&Object.keys(v).length===keys.length&&keys.every(k=>Object.hasOwn(v,k));
  const validRows=(values,max=3000)=>Array.isArray(values)&&values.length<=max&&values.every(m=>
    exact(m,['anchor','highlight','highlightColor','hasNote'])&&exact(m.anchor,['kind','cfi'])&&m.anchor.kind==='epub'&&validCfi(m.anchor.cfi)&&
    typeof m.highlight==='boolean'&&typeof m.hasNote==='boolean'&&(m.highlightColor===null||!!validHighlightColor(m.highlightColor)));
  const supportedDoc=doc=>!!doc.defaultView?.Highlight&&!!doc.defaultView?.CSS?.highlights;
  const docs = new Map();
  const clear = (doc,info) => {for(const key of info.keys)doc.defaultView?.CSS?.highlights?.delete(key);info.keys.clear();};
  function paint(doc,info) {
    clear(doc,info);
    const w=doc.defaultView,view=viewRef();
    if(!supportedDoc(doc)||!view)return;
    const groups=new Map(),building=!bySection;
    if(building)bySection=new Map();
    function add(k,r){if(!groups.has(k))groups.set(k,[]);groups.get(k).push(r);}
    for(const row of (building?rows:bySection.get(info.index)??[])){
      try {
        const {index,anchor}=view.resolveCFI(row.anchor.cfi);
        if(building&&Number.isInteger(index)&&index>=0){
          if(!bySection.has(index))bySection.set(index,[]);
          bySection.get(index).push(row);
        }
        if(index!==info.index||typeof anchor!=='function')continue;
        const r=anchor(doc);
        if(!r || r.collapsed || !r.startContainer?.isConnected || r.startContainer.ownerDocument!==doc)continue;
        if(row.hasNote)add('luma-reader-note',r);
        if(!row.highlight)continue;
        const c=validHighlightColor(row.highlightColor);
        add(c?highlightKey(c):'luma-reader-highlight',r);
      }catch{} // Stale CFI is not guessed at another position.
    }
    for(const [key,ranges] of groups) {
      // Bounded call size even if an entire book fits in one chapter.
      const h=new w.Highlight();for(const r of ranges)h.add(r);
      w.CSS.highlights.set(key,h);info.keys.add(key);
      if(key==='luma-reader-note')h.priority=1;
    }
    styleMarks(doc,info);
  }
  function styleMarks(doc,info){
    if(!info.keys.size){info.style?.remove();info.style=null;return;}
    const rules=[],{paper,ink}=themeRef();
    for(const key of info.keys){
      if(key==='luma-reader-note'){rules.push('::highlight('+key+'){text-decoration:underline #597fe1 solid 2px}');}
      else if(key==='luma-reader-highlight'){rules.push('::highlight('+key+'){background-color:#e5b74470}');}
      else {
        const p=highlightPaint('#'+key.slice(-6),paper,ink);
        rules.push('::highlight('+key+'){background-color:'+p.background+(p.color?';color:'+p.color:'')+(p.edge?';text-decoration:underline '+p.edge+' solid 1px':'')+'}');
      }
    }
    if(!info.style?.isConnected){
      info.style=doc.createElement('style');
      doc.head?.append(info.style);
      info.css=null;
    }
    const css=rules.join('');
    if(info.css===css)return;
    // Highlights belong to this document's registry, never to inert page
    // snapshots. Update their private rules without detaching text nodes.
    const sheet=info.style.sheet;
    try{
      if(!sheet)throw Error('No stylesheet');
      while(sheet.cssRules.length)sheet.deleteRule(sheet.cssRules.length-1);
      for(const rule of rules)sheet.insertRule(rule,sheet.cssRules.length);
    }catch{
      info.style.textContent=css;
    }
    info.css=css;
  }
  function refresh(stylesOnly=false){
    for(const [doc,info] of docs){if(!doc.defaultView?.frameElement?.isConnected){clear(doc,info);docs.delete(doc);continue;}if(stylesOnly)styleMarks(doc,info);else paint(doc,info);}
  }
  return {
    bind(doc,index){const old=docs.get(doc);if(old){clear(doc,old);old.style?.remove();}
      const info={index,keys:new Set(),style:null};docs.set(doc,info);paint(doc,info);requestAnimationFrame(()=>refresh());},
    supported(){return [...docs.keys()].some(doc=>doc.defaultView?.frameElement?.isConnected&&supportedDoc(doc));},
    validRows,
    setRows(values){if(!validRows(values)||!this.supported())return false;rows=values;bySection=null;refresh();return true;},
    visible(resolved){
      for(const [doc,info] of docs){
        const frame=doc.defaultView?.frameElement;
        if(info.index!==resolved.index||!frame?.isConnected||!viewRef()?.renderer?.getContents?.().some(c=>c.doc===doc&&c.index===resolved.index))continue;
        try{
          const r=resolved.anchor(doc),fr=frame.getBoundingClientRect();
          if(!r?.startContainer?.isConnected||r.collapsed||r.startContainer.ownerDocument!==doc||fr.width<=0||fr.height<=0)continue;
          if([...r.getClientRects()].some(box=>
            Math.min(innerWidth,fr.right,fr.left+box.right)-Math.max(0,fr.left,fr.left+box.left)>2&&
            Math.min(innerHeight,fr.bottom,fr.top+box.bottom)-Math.max(0,fr.top,fr.top+box.top)>2))return true;
        }catch{}
      }return false;
    },
    refresh,
    // Highlight ranges track text through style/layout changes. Only a new
    // chapter document or mark revision requires resolving anchors again.
    restyle(){refresh(true);},
    close(){rows=[];bySection=null;for(const [doc,info] of docs){clear(doc,info);info.style?.remove();}docs.clear();},
  };
}
