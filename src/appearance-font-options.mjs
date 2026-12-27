// Shared filtering for Luma's in-app font list. No system font enumeration,
// remote font requests or native popup. Keep the existing safe custom names.
const safe=/^[\p{L}\p{M}\p{N} ._-]{1,80}$/u;
export function fontChoices(families,query){
  const name=query.trim(),q=name.toLocaleLowerCase();
  const prefix=[],matches=[];
  for(const value of families){
    const lower=value.toLocaleLowerCase();
    if(!q||lower.startsWith(q))prefix.push({value,custom:false});
    else if(lower.includes(q))matches.push({value,custom:false});
  }
  const rows=[...prefix,...matches];
  if(name&&safe.test(name)&&!rows.some(row=>row.value.toLocaleLowerCase()===q))rows.push({value:name,custom:true});
  return rows;
}
export function nextFontIndex(current,key,length){
  if(length===0)return -1;
  switch(key){
    case 'ArrowDown':return current<0?0:(current+1)%length;
    case 'ArrowUp':return current<0?length-1:(current+length-1)%length;
    case 'Home':return 0;
    case 'End':return length-1;
    default:return current;
  }
}
