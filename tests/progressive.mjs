import 'fake-indexeddb/auto';
import assert from 'node:assert/strict';
import {buildSync,transformSync} from 'esbuild';
import {readFileSync} from 'node:fs';
import {unzipSync,strFromU8} from 'fflate';

function moduleFrom(file,imports){
  const js=transformSync(readFileSync(file,'utf8'),{loader:'ts',format:'cjs',target:'es2022'}).code;
  const mod={exports:{}};
  new Function('module','require',js)(mod,name=>imports[name]);
  return mod.exports;
}
const db=moduleFrom('src/store.ts',{'./shelf':{scoped:name=>name}});
const {progressiveImports,cancelBuild,isBuilding}=moduleFrom('src/progressive-import.ts',{
  './store':db,'./reader':{validate:async file=>assert(unzipSync(new Uint8Array(await file.arrayBuffer()))['EPUB/book.opf'])}
});
const js=buildSync({entryPoints:['src/epub-pack.worker.ts'],bundle:true,write:false,platform:'browser',format:'iife'});
let result;
const port={postMessage(value){result=value;}};
new Function('self',js.outputFiles[0].text)(port);
function send(data){port.onmessage({data});assert(!result.error,result.error);return result;}
const id='pdf-epub-v1:'+'a'.repeat(64),meta={id,title:'Progressive test'};
const sections=progressiveImports(()=>{}),controller=new AbortController();
const source=new File(['source PDF'],'sample.pdf');
let previous={},book;
for(let n=1;n<=307;n++){
  send({type:'scan',n,blocks:[{kind:'paragraph',text:'Page '+n,indent:0}]});
  if(n!==10&&n%30!==0&&n!==307)continue;
  const bytes=send({type:n===307?'finish':'snapshot',until:n,meta});
  if(n===10||n===60){
    new Function('self',js.outputFiles[0].text)(port);
    assert.equal(send({type:'restore',id,ready:n,bytes}),0);
  }
  const files=unzipSync(bytes);
  for(const [key,content] of Object.entries(previous))assert.deepEqual(files[key],content);
  previous=Object.fromEntries(Object.entries(files).filter(([key])=>/^EPUB\/p\d+\.xhtml$/.test(key)));
  assert.deepEqual([...Object.values(previous).map(v=>strFromU8(v)).join('').matchAll(/id="page-(\d+)"/g)].map(m=>+m[1]),Array.from({length:n},(_,i)=>i+1));
  const file=new Blob([bytes],{type:'application/epub+zip'});
  if(n===10){
    book={id,name:'Book.epub',size:file.size,added:1,opened:1,ext:'epub',pdfSourceKey:id,build:{token:'one',ready:10,total:307}};
    await db.saveBook(book,file,true,{source});
    assert.equal(await (await db.originalPdfFile(id)).text(),'source PDF');
    await db.updateBook({...book,pos:{cfi:'saved location'}});
  }else{
    const stale={...book};
    await sections.advance(book,file,controller.signal,n===307?undefined:n);
    const saved=await db.findBook(id);
    assert.equal(saved.pos.cfi,'saved location');
    await db.updateBook({...stale,pos:saved.pos});
  }
  assert.equal((await db.allBooks()).length,1);
  const row=await db.findBook(id);
  assert.equal(row.build?.ready,n===307?undefined:n);
  assert.equal(row.size,file.size);
  assert.equal((await db.bookFile(id)).size,file.size);
}
const partial={...book,build:{ready:30,total:307,token:'two'}};
const finish=sections.track(partial,controller);
assert(isBuilding(id));
await db.updateBook({...book,pos:{sourcePage:45,fraction:0.68,cfi:'not retained'}});
await db.removeBook(id,id);
assert.deepEqual(await db.lastPlace(id),{page:45,fraction:0.68,at:1});
assert.equal(await db.originalPdfFile(id),undefined);
cancelBuild(id);finish();
assert(controller.signal.aborted&&!isBuilding(id));
await assert.rejects(db.saveBook(partial,new Blob(['late']),false,{advance:'two'}));
assert.equal(await db.findBook(id),undefined);
assert.equal(await db.bookFile(id),undefined);
console.log('Progressive EPUB: first 10 pages, then 30-page boundaries and a final seven pages, restart at page 61, stable chapters, reading position, cancellation and removal verified');
