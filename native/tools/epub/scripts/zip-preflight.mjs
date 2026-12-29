const MiB=1024*1024, MAX_FILE=150*MiB;
// Central-directory guard retains the web reader's same limits; reject duplicates and alternate path forms.
// No paths are extracted onto disk; section assets are only in-memory blobs.
export async function validateEpub(file,{generatedV6=false}={}){
  if(!file.size||file.size>MAX_FILE) throw Error('Unsupported EPUB file size.');
  const tailStart=Math.max(0,file.size-65557), tail=new DataView(await file.slice(tailStart).arrayBuffer());
  let end=-1;
  for(let i=tail.byteLength-22;i>=0;--i) if(tail.getUint32(i,true)===0x06054b50&&i+22+tail.getUint16(i+20,true)===tail.byteLength){end=i;break;}
  if(end<0||tail.getUint16(end+4,true)||tail.getUint16(end+6,true)) throw Error('Damaged or split EPUB archive.');
  const total=tail.getUint16(end+10,true), length=tail.getUint32(end+12,true), start=tail.getUint32(end+16,true);
  if(!total||total!==tail.getUint16(end+8,true)||total>(generatedV6?20000:4096)||length>4*MiB||start+length!==tailStart+end) throw Error('Archive directory outside supported limits.');
  const cv=new DataView(await file.slice(start,start+length).arrayBuffer()), names=new Set();
  const decoder=new TextDecoder("utf-8",{fatal:true});
  let at=0, expanded=0;
  for(let i=0;i<total;i++){
    if(at+46>cv.byteLength||cv.getUint32(at,true)!==0x02014b50) throw Error('Invalid archive directory.');
    const flags=cv.getUint16(at+8,true), method=cv.getUint16(at+10,true);
    if(flags&1||![0,8].includes(method)) throw Error('Encrypted or unsupported archive compression.');
    const size=cv.getUint32(at+24,true), packed=cv.getUint32(at+20,true);
    expanded+=size;
    if(size>80*MiB||expanded>320*MiB||packed>file.size) throw Error('Book exceeds safe expansion limit.');
    const nl=cv.getUint16(at+28,true), xl=cv.getUint16(at+30,true), cl=cv.getUint16(at+32,true);
    if(!nl||at+46+nl+xl+cl>cv.byteLength||cv.getUint16(at+34,true)!==0) throw Error('Invalid archive entry.');
    const original=decoder.decode(new Uint8Array(cv.buffer,at+46,nl));
    if(original.includes('\\')||original.includes('\0')||original.startsWith('/')||/^[A-Za-z]:/.test(original)||original.split('/').some(s=>s==='..'||s==='.')||names.has(original)) throw Error('Unsupported or duplicate archive paths.');
    names.add(original);at+=46+nl+xl+cl;
  }
  if(at!==cv.byteLength||!names.has('META-INF/container.xml')) throw Error('Not a supported EPUB.');
}
