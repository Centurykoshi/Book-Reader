// Run with LUMA_BROWSER=/path/to/chromium node tests/epub-apostrophe-fallback.mjs
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {chromium} from 'playwright-core';

const moduleText=await readFile(new URL('../src/epub-apostrophe-fallback.mjs',import.meta.url),'utf8');
const browser=await chromium.launch({executablePath:process.env.LUMA_BROWSER,headless:true});
try{
  const page=await browser.newPage();
  await page.setContent('<body></body>');
  await page.addScriptTag({type:'module',content:moduleText+'\nwindow.apostropheTest={adjustWideApostrophes,apostropheFallbackCSS};'});
  await page.waitForFunction(()=>window.apostropheTest);
  const {before,after}=await page.evaluate(async()=>{
    const {adjustWideApostrophes,apostropheFallbackCSS}=window.apostropheTest;
    const iframe=document.createElement('iframe');iframe.sandbox='allow-same-origin';
    iframe.srcdoc=`<meta http-equiv="Content-Security-Policy"
      content="default-src 'none'; style-src 'unsafe-inline'; font-src data: blob:">
      <style>${apostropheFallbackCSS}
        body{font-family:'Noto Sans CJK SC',sans-serif;font-size:24px}
        .wide{font-feature-settings:'pwid' 0}
      </style>
      <p data-luma-latin-widths id="wide" class="wide"><em>He’s here.</em></p>
      <p data-luma-latin-widths id="split" class="wide"><em>He’</em><b>s here.</b></p>
      <p data-luma-latin-widths id="western" style="font-family:Liberation Sans"><em>He’s here.</em></p>
      <p id="cjk">文字He’s here.</p>`;
    await new Promise(resolve=>{iframe.onload=resolve;document.body.append(iframe);});
    const doc=iframe.contentDocument,win=doc.defaultView;
    function snapshot(){
      return Object.fromEntries([...doc.querySelectorAll('p')].map(el=>{
        const n=(el.firstElementChild||el).firstChild,i=n.data.indexOf('’');
        const r=doc.createRange();r.setStart(n,i);r.setEnd(n,i+1);
        const quote=r.getBoundingClientRect().width, selected=r.toString();
        r.setStart(n,i-1);r.setEnd(n,i);
        return [el.id,{quote,letter:r.getBoundingClientRect().width,text:el.textContent,selected,
          italic:win.getComputedStyle(n.parentElement).fontStyle, fallback:n.parentElement.hasAttribute('data-luma-narrow-apostrophe')}];
      }));
    }
    const before=snapshot();await adjustWideApostrophes(doc);return {before,after:snapshot()};
  });
  for(const id of Object.keys(before)){
    for(const key of ['letter','text','selected','italic'])assert.equal(after[id][key],before[id][key],id+' '+key);
  }
  for(const id of ['western','cjk'])assert.deepEqual(after[id],before[id]);
  // Noto Sans CJK SC is installed on the cloud test machine, but this fixture
  // remains callable on machines whose fallback fonts don't have this issue.
  for(const id of ['wide','split'])if(before[id].quote>=22){
    assert.ok(after[id].fallback,id);
    assert.ok(after[id].quote<8,id);
  }
  console.log({before,after});
}finally{await browser.close();}
