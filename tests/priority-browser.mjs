// Run after npm run build with LUMA_CHROMIUM set to a Chromium executable.
// Fixture page 45 is a raster scan. The account endpoint is simulated locally.
import assert from 'node:assert/strict';
import {preview} from 'vite';
import {chromium} from 'playwright-core';
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';

const file='tests/fixtures/priority-65.pdf';
const data=readFileSync(file);
const hash=bytes=>createHash('sha256').update(bytes).digest();
const size=Buffer.alloc(8);
size.writeBigUInt64BE(BigInt(data.length));
const key='pdf:'+hash(Buffer.concat([size,hash(data)])).toString('hex');
const book={key,name:'reader.pdf',ext:'pdf',size:data.length,
  progress:{at:Date.now(),variant:'pdf-source-page-v1',page:45,fraction:44/64}};
const server=await preview({preview:{host:'127.0.0.1',port:5241,strictPort:true}});
let browser;
try{
  browser=await chromium.launch({executablePath:process.env.LUMA_CHROMIUM});
  for(const viewport of [{width:390,height:844},{width:1366,height:768}]){
    const page=await browser.newPage({viewport,serviceWorkers:'block'});
    await page.route('**/api/**',r=>r.fulfill({json:r.request().url().endsWith('/auth/shelf')
      ?{google:true,user:{id:'test',email:'test@example.com'}}:{book,books:[book],next:null}}));
    await page.addInitScript(()=>{
      window.badViews=[];
      window.commits=[];
      const put=IDBObjectStore.prototype.put,add=IDBObjectStore.prototype.add;
      for(const [name,original] of [['put',put],['add',add]]){
        IDBObjectStore.prototype[name]=function(...args){
          if(this.name==='library'&&args[0].build)window.commits.push(args[0].build.ready);
          return original.apply(this,args);
        };
      }
      new MutationObserver(records=>{
        for(const r of records)for(const n of r.addedNodes){
          if(n.nodeType===1&&n.matches('.priority-preview,.pdf-sheet,#pdf-import-loading canvas,#surface canvas'))
            window.badViews.push(n.nodeName);
        }
      }).observe(document,{childList:true,subtree:true});
    });
    await page.goto('http://127.0.0.1:5241');
    await page.waitForSelector('.shelf-remote',{state:'attached'});
    await page.setInputFiles('#files',file);
    await page.waitForSelector('#pdf-import-loading:visible');
    if(viewport.width>900){
      await page.waitForFunction(()=>document.querySelector('#pdf-import-cancel').textContent.startsWith('Pause'));
      await page.locator('#pdf-import-cancel').click();
      await page.waitForSelector('#pdf-import-loading[hidden]',{state:'attached'});
      await page.locator('.open-book').click();
      await page.waitForSelector('#pdf-import-loading:visible');
    }
    await page.waitForSelector('#controls:visible',{timeout:45000});
    assert.equal(await page.locator('#location').innerText(),'45 / 65');
    assert.deepEqual(await page.evaluate(()=>window.badViews),[]);
    const commits=await page.evaluate(()=>[...new Set(window.commits)]);
    assert.deepEqual(commits.slice(0,2),[10,45]);
    assert.match(await page.locator('#filetype').innerText(),/EPUB|ready/);
    if(viewport.width>900){
      await page.locator('#library-toggle').click();
      await page.locator('.shelf-actions summary').click();
      page.once('dialog',d=>d.accept());
      await page.locator('.remove-book').filter({hasText:/^Remove$/}).click();
      await page.waitForFunction(()=>document.querySelector('#count').textContent==='0');
      await page.reload();
      await page.waitForSelector('.book-blank',{state:'attached'});
      assert.equal(await page.locator('#count').innerText(),'0');
      await page.setInputFiles('#files',file);
      await page.waitForSelector('#controls:visible',{timeout:45000});
      assert.equal(await page.locator('#location').innerText(),'45 / 65');
      assert.deepEqual(await page.evaluate(()=>window.badViews),[]);
    }
    assert.equal(await page.locator('#surface foliate-view').count(),1);
    await page.close();
    console.log('PASS',viewport.width,'page 45');
  }
  // A guest's old shelf might contain only a raw PDF, with no EPUB.
  const legacy=await browser.newPage({serviceWorkers:'block'});
  await legacy.route('**/api/**',r=>r.fulfill({json:{google:false,user:null}}));
  await legacy.goto('http://127.0.0.1:5241');
  await legacy.waitForSelector('.book-blank',{state:'attached'});
  await legacy.evaluate(async bytes=>{
    const db=await new Promise(resolve=>{
      const request=indexedDB.open('book-reader-v1');
      request.onsuccess=()=>resolve(request.result);
    });
    const tx=db.transaction(['library','files'],'readwrite');
    tx.objectStore('library').put({id:'legacy',name:'Legacy.pdf',ext:'pdf',added:1,opened:1,size:bytes.length,pos:{page:45}});
    tx.objectStore('files').put(new Blob([new Uint8Array(bytes)],{type:'application/pdf'}),'legacy');
    await new Promise((resolve,reject)=>{tx.oncomplete=resolve;tx.onabort=reject;});
    localStorage.setItem('luma-last-book-v1','legacy');
  },Array.from(data));
  await legacy.reload();
  await legacy.waitForSelector('#controls:visible',{timeout:45000});
  assert.equal(await legacy.locator('#filetype').innerText(),'EPUB');
  assert.equal(await legacy.locator('#location').innerText(),'45 / 65');
  assert.equal(await legacy.locator('#edition-switch').isVisible(),false);
  console.log('PASS legacy PDF automatically converted to EPUB');
  await legacy.close();
}finally{
  await browser?.close();
  server.httpServer.close();
}
