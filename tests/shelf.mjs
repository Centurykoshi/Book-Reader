import assert from 'node:assert/strict';
import {chromium} from 'playwright-core';
import {zipSync,strToU8} from 'fflate';
import {mkdir} from 'node:fs/promises';

const url=process.env.BETTER_AUTH_URL;
const output=process.env.LUMA_SHELF_SCREENSHOTS;
if(output)await mkdir(output,{recursive:true});
const text=['The morning train followed the river, past rows of narrow gardens. There was enough time to read one more page.','She wrote the station names in a little notebook and watched the hills drift by.','At the last stop the light was still soft, and she left with the notebook tucked under her coat.'];
function epub(different=false){
 const parts={
  mimetype:[strToU8('application/epub+zip'),{level:0}],
  'META-INF/container.xml':strToU8('<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="EPUB/package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'),
  'EPUB/package.opf':strToU8('<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="id" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Across the Morning</dc:title><dc:language>en</dc:language><dc:identifier id="id">luma-shelf-original</dc:identifier><meta property="dcterms:modified">2026-12-22T00:00:00Z</meta></metadata><manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'+text.map((_,i)=>'<item id="c'+i+'" href="c'+i+'.xhtml" media-type="application/xhtml+xml"/>').join('')+'</manifest><spine>'+text.map((_,i)=>'<itemref idref="c'+i+'"/>').join('')+'</spine></package>'),
  'EPUB/nav.xhtml':strToU8('<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body><nav epub:type="toc"><ol>'+text.map((_,i)=>'<li><a href="c'+i+'.xhtml">Chapter '+(i+1)+'</a></li>').join('')+'</ol></nav></body></html>'),
 };
 text.forEach((p,i)=>{parts['EPUB/c'+i+'.xhtml']=strToU8('<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Chapter '+(i+1)+'</title></head><body><h1>Chapter '+(i+1)+'</h1>'+('<p>'+p+'</p>').repeat(12)+(different&&i===2?'<p>A different edition.</p>':'')+'</body></html>');});
 return Buffer.from(zipSync(parts));
}
function pdf(){
 const objs=['<< /Type /Catalog /Pages 2 0 R >>','<< /Type /Pages /Kids [4 0 R 6 0 R 8 0 R] /Count 3 >>','<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>'];
 for(let i=0;i<text.length;i++){
  const idx=4+i*2,stream=Array.from({length:22},(_,j)=>'BT /F1 12 Tf 54 '+(734-23*j)+' Td ('+(text[i].slice(0,85))+' A quiet moment.) Tj ET\n').join('');
  objs.push('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 3 0 R >> >> /Contents '+(idx+1)+' 0 R >>',
   '<< /Length '+stream.length+' >>\nstream\n'+stream+'endstream');
 }
 let source='%PDF-1.4\n',offsets=[];
 objs.forEach((o,i)=>{offsets.push(source.length);source+=(i+1)+' 0 obj\n'+o+'\nendobj\n';});
 const table=source.length;
 source+='xref\n0 '+(objs.length+1)+'\n0000000000 65535 f \n'+offsets.map(o=>String(o).padStart(10,'0')+' 00000 n \n').join('')+
  'trailer\n<< /Size '+(objs.length+1)+' /Root 1 0 R >>\nstartxref\n'+table+'\n%%EOF\n';
 return Buffer.from(source,'ascii');
}
const exact=epub(), other=epub(true), pdfBytes=pdf();
const b=await chromium.launch({executablePath:process.env.LUMA_BROWSER,env:{...process.env,FONTCONFIG_PATH:process.env.FONTCONFIG_PATH??'/etc/fonts'}});
const signed='luma-shelf@example.invalid', otherUser='other-shelf@example.invalid';
const pass='test-only-password-for-shelf';
async function context(viewport={width:1280,height:850}){return b.newContext({viewport,serviceWorkers:'block',reducedMotion:'reduce'});}
async function auth(c,email,create=false){
 const res=await c.request.post(url+'/api/auth/'+(create?'sign-up':'sign-in')+'/email',{
  headers:{Origin:url},data:{email,password:pass,...(create?{name:'Shelf test'}:{})}});
 assert.equal(res.status(),200);
 return (await res.json()).user.id;
}
async function get(c,user){
 const res=await c.request.get(url+'/api/shelf',{headers:{'x-luma-user':user}});
 assert.equal(res.status(),200);
 return (await res.json()).books;
}
async function until(run){
 let end=Date.now()+12000;
 while(Date.now()<end){const value=await run();if(value)return value;await new Promise(r=>setTimeout(r,100));}
 throw Error('Condition not reached');
}
const testFile=(name,buffer)=>({name,buffer,mimeType:name.endsWith('.pdf')?'application/pdf':'application/epub+zip'});
async function openFile(page,name,buffer){await page.locator('#theme-options input').first().waitFor({state:'attached'});await page.locator('#files').setInputFiles(testFile(name,buffer));}
async function opened(page){
 await page.locator('foliate-view').waitFor({timeout:45000});
 await page.locator('#controls').waitFor({state:'visible',timeout:45000});
 await until(()=>page.evaluate(()=>document.querySelector('foliate-view')?.renderer?.getContents?.().some(e=>e.doc?.querySelector('p'))));
}
async function screenshot(p,name){
 if(!output)return;
 await p.evaluate(()=>document.fonts.ready);
 await p.screenshot({path:output+'/'+name+'.png'});
}
async function attach(p,button,name,buffer){
 const awaiting=p.waitForEvent('filechooser');
 await button.click();
 await (await awaiting).setFiles(testFile(name,buffer));
}
try{
 const baseline=await context();
 const owner=await auth(baseline,signed,true);
 if(process.env.LUMA_BASELINE_DIST){
  const p=await baseline.newPage();await p.goto('http://127.0.0.1:4192/');
  await p.getByText('My cloud library',{exact:true}).waitFor();
  await p.getByText('Your imported files will appear here.').waitFor();
  await screenshot(p,'01-before-fresh-device');
 }
 await baseline.close();
 const a=await context();await auth(a,signed);
 const page=await a.newPage();await page.goto(url);
 const blobs=[];page.on('request',r=>{if(r.url().match(/\/api\/(put|read)(\?|$)/))blobs.push(r.url());});
 await openFile(page,'Across the Morning.epub',exact);await opened(page);
 await until(async()=> (await get(a,owner)).length===1);
 await page.keyboard.press('ArrowRight');
 const stored=await until(async()=>{const [r]=await get(a,owner);return r?.progress?.fraction>0.001?r:undefined;});
 assert.equal(stored.name,'Across the Morning.epub');
 assert.equal(blobs.length,0,'normal signed-in import never uploads bytes');
 const rival=await context();const otherId=await auth(rival,otherUser,true);
 assert.deepEqual(await get(rival,otherId),[]);
 assert.equal((await rival.request.get(url+'/api/shelf',{headers:{'x-luma-user':owner}})).status(),401);
 const foreign=await a.request.post(url+'/api/shelf',{headers:{Origin:'https://example.invalid','x-luma-user':owner},data:stored});
 assert.equal(foreign.status(),403);
 const stale=await a.request.post(url+'/api/shelf',{headers:{Origin:url,'x-luma-user':owner},data:{...stored,progress:{variant:'epub',at:stored.progress.at-1,fraction:0}}});
 assert.equal(stale.status(),200);
 assert.equal((await stale.json()).book.progress.fraction,stored.progress.fraction);
 const device=await context();await auth(device,signed);
 const fresh=await device.newPage();await fresh.goto(url);
 const add=fresh.getByRole('button',{name:'Add file on this device for Across the Morning'});
 await add.waitFor();
 await screenshot(fresh,'02-after-account-title');
 await attach(fresh,add,'Across the Morning (1).epub',other);
 await fresh.getByText(/This is a different EPUB/).waitFor();
 assert.equal(await fresh.locator('.shelf-remote').count(),1);
 await attach(fresh,add,'Across the Morning (1).epub',exact);
 await opened(fresh);
 await until(async()=> (await fresh.locator('#seek').inputValue())===String(Math.round(stored.progress.fraction*100)));
 await fresh.getByRole('button',{name:'Show library'}).click();
 assert.equal(await fresh.locator('#books .book-row').count(),1);
 assert.equal(await fresh.locator('.shelf-attach').count(),0);
 await screenshot(fresh,'03-after-file-attached');
 await openFile(fresh,'Across the Morning (2).epub',exact);
 await fresh.getByText('This exact file is already in your library.').waitFor();
 assert.equal(await fresh.locator('#books .book-row').count(),1);
 const phone=await context({width:390,height:844});await auth(phone,signed);
 const mobile=await phone.newPage();await mobile.goto(url);
 await mobile.getByRole('button',{name:'Add file on this device for Across the Morning'}).first().waitFor();
 assert.equal(await mobile.evaluate(()=>document.documentElement.scrollWidth),390);
 await screenshot(mobile,'04-phone-account-title');
 await openFile(fresh,'Across the Morning.epub',other);
 await until(async()=> (await get(device,owner)).length===2);
 assert.equal(await fresh.locator('#books .book-row').count(),2,'different bytes stay separate');
 console.log('EPUB: opposite device sees account metadata, rejects mismatched bytes, attaches renamed exact bytes, resumes reading and deduplicates. Accounts isolated, stale progress rejected and no automatic bytes.');
 await openFile(page,'Riverside Notes.pdf',pdfBytes);
 try{await page.locator('#booktitle',{hasText:'Riverside Notes'}).waitFor({timeout:30000});await opened(page);}
 catch(error){console.error('PDF import state:',await page.locator('#toast').textContent(),await page.locator('#booktitle').textContent());throw error;}
 await until(async()=> (await get(a,owner)).some(item=>item.ext==='pdf'));
 await page.keyboard.press('ArrowRight');
 const pdfProgress=await until(async()=>{const pdf=(await get(a,owner)).find(item=>item.ext==='pdf');return pdf?.progress?.fraction>0.001?pdf.progress.fraction:undefined;});
 const pdfDevice=await context();await auth(pdfDevice,signed);
 const pdfPage=await pdfDevice.newPage();await pdfPage.goto(url);
 const pdfAdd=pdfPage.getByRole('button',{name:'Add file on this device for Riverside Notes'});
 await pdfAdd.waitFor();
 await attach(pdfPage,pdfAdd,'Riverside Notes (1).pdf',pdfBytes);
 await pdfPage.locator('#booktitle',{hasText:'Riverside Notes'}).waitFor();await opened(pdfPage);
 await until(async()=> (await pdfPage.locator('#seek').inputValue())===String(Math.round(pdfProgress*100)));
 assert.equal(await pdfPage.locator('.shelf-remote').filter({hasText:'Riverside Notes'}).count(),0);
 assert.equal((await get(pdfDevice,owner)).filter(item=>item.ext==='pdf').length,1);
 assert.equal(blobs.length,0,'PDF import did not upload');
 console.log('PDF: exact original source bytes relink a renamed PDF to one metadata row and still open its generated local EPUB.');
 await page.getByRole('button',{name:'Show library'}).click();
 await page.locator('#cloud').click();
 await page.getByRole('button',{name:'Back up local files (up to 10 MB each)'}).waitFor();
 const accept=dialog=>dialog.accept();
 page.once('dialog',accept);
 await page.getByRole('button',{name:'Back up local files (up to 10 MB each)'}).click();
 await until(()=>Promise.resolve(blobs.some(u=>u.includes('/api/put'))));
 const restore=await context();await auth(restore,signed);
 const restored=await restore.newPage();await restored.goto(url);await restored.locator('#cloud').click();
 await restored.getByRole('button',{name:'Restore',exact:true}).first().click();
 await opened(restored);
 console.log('Explicit file backup and restore still work.');
 const queued=await rival.newPage();await queued.goto(url);
 await queued.route('**/api/shelf*',route=>route.abort());
 await openFile(queued,'Offline Notes.epub',exact);await opened(queued);
 assert.deepEqual(await get(rival,otherId),[],'offline write is queued, not mistaken for successful sync');
 await queued.unroute('**/api/shelf*');
 await queued.evaluate(()=>window.dispatchEvent(new Event('online')));
 await until(async()=> (await get(rival,otherId)).some(r=>r.name==='Offline Notes.epub'));
 console.log('Shelf changes queued offline and synced on reconnect.');
 const remoteBefore=(await get(a,owner)).length;
 const legacy=await context();await auth(legacy,signed);
 const old=await legacy.newPage();await old.goto(url);
 await old.locator('.shelf-attach').first().waitFor();
 await old.evaluate(async ({owner,bytes})=>{
   const db=await new Promise((ok,no)=>{const r=indexedDB.open('book-reader-v1:'+owner,1);r.onsuccess=()=>ok(r.result);r.onerror=()=>no(r.error);});
   return new Promise((ok,no)=>{
     const t=db.transaction(['library','files'],'readwrite');t.oncomplete=()=>ok();t.onerror=()=>no(t.error);
     t.objectStore('library').put({id:'legacy-same-file',name:'Old local filename.epub',ext:'epub',size:bytes.length,added:5,opened:8,pos:{fraction:.19}});
     t.objectStore('files').put(new Blob([Uint8Array.from(bytes)],{type:'application/epub+zip'}),'legacy-same-file');
   });
 },{owner,bytes:[...exact]});
 await old.reload();
 await old.getByRole('button',{name:/Old local filename/}).waitFor();
 await until(async()=> (await old.locator('.shelf-attach').filter({hasText:'Add file'}).count())===remoteBefore-1);
 console.log('Offline metadata uploads after reconnect; pre-feature local copies match by exact digest without deleting the original.');
 const guest=await context();
 const g=await guest.newPage();const guestTraffic=[];g.on('request',r=>{if(r.url().includes('/api/shelf'))guestTraffic.push(r.url());});
 await g.goto(url);await openFile(g,'Guest.epub',exact);await opened(g);
 assert.equal(guestTraffic.length,0);assert.equal(await g.locator('#books .book-row').count(),1);
 console.log('Guest: local book persists in device storage; no shelf request.');
}finally{await b.close();}
