// Keep the original, unabridged filename in accessible labels and tooltips.
export function shelfTitle(filename:string,ext:string):string {
  const name=filename.trim();
  const dot=name.lastIndexOf('.');
  const suffix=name.slice(dot+1).toLowerCase();
  const alias=ext==='html'&&suffix==='htm';
  return dot>0&&(suffix===ext.toLowerCase()||alias)?name.slice(0,dot).trim()||name:name||'Untitled';
}
