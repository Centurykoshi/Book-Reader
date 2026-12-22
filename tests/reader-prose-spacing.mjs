// Run: LUMA_BROWSER=/path/to/chromium node tests/reader-prose-spacing.mjs
import assert from 'node:assert/strict';
import { chromium } from 'playwright-core';
import {readFile} from 'node:fs/promises';
import {proseWidthCSS} from '../src/epub-prose-spacing.mjs';

const browser = await chromium.launch({executablePath:process.env.LUMA_BROWSER,headless:true});
try {
  const page = await browser.newPage();
  await page.setContent(`<html lang="en"><body>
    <p id="prose">“It isn’t broken,” <em style="font-variant:normal">“He’s right,”</em> <em>she’d said.</em> <a href="#verse">Read on.</a></p>
    <p id="verse" style="white-space:pre-wrap">Line one<br>  Line two</p>
    <p id="code"><code>user’s_identifier</code></p>
    <p id="japanese" lang="ja">Writer’s note 日本語</p>
    <p id="mixed">They’d written 文字 below.</p>
  </body></html>`);
  await page.addStyleTag({content:proseWidthCSS});
  const moduleText=await readFile(new URL('../src/epub-prose-spacing.mjs',import.meta.url),'utf8');
  await page.addScriptTag({type:'module',content:moduleText+'\nwindow.applyProse=()=>markLatinProse(document);'});
  await page.waitForFunction(()=>typeof window.applyProse==='function');
  for (const family of ['Noto Sans CJK SC','Liberation Sans','DejaVu Serif']) {
    const before = await page.evaluate(family=>{
      const p=document.querySelector('#prose');
      p.removeAttribute('data-luma-latin-widths');
      for(const el of [p,...p.querySelectorAll('[data-luma-latin-quote-run]')])el.removeAttribute('data-luma-latin-quote-run');
      p.style.fontFamily='"'+family+'",serif';p.style.fontSize='100px';
      const node=p.querySelector('em').firstChild,i=node.data.indexOf('’'),range=document.createRange();
      range.setStart(node,i);range.setEnd(node,i+1);
      window.savedRange=range;
      return {width:range.getBoundingClientRect().width,text:p.textContent,font:getComputedStyle(p).fontFamily};
    },family);
    await page.evaluate(()=>window.applyProse());
    const after=await page.evaluate(()=>{
      const p=document.querySelector('#prose');
      return {width:window.savedRange.getBoundingClientRect().width,text:p.textContent,font:getComputedStyle(p).fontFamily,
        selected:window.savedRange.toString(),style:getComputedStyle(p.querySelector('em')).fontVariantEastAsian,
        excluded:[...document.querySelectorAll('#code,#japanese,#mixed')].every(el=>!el.hasAttribute('data-luma-latin-widths')),
        verse:document.querySelector('#verse').innerHTML,italics:getComputedStyle(p.querySelector('em')).fontStyle};
    });
    assert.equal(after.text,before.text);assert.equal(after.font,before.font);assert.equal(after.selected,'’');
    assert.equal(after.style,'proportional-width');assert.equal(after.italics,'italic');
    assert.equal(after.verse,'Line one<br>  Line two');assert.ok(after.excluded);
    // When this CJK face is installed and supplies a full-em apostrophe,
    // insist on the proportional alternate, not just a computed CSS flag.
    if(family==='Noto Sans CJK SC' && before.width>=90) assert.ok(after.width<55);
    console.log(family,before.width,'=>',after.width);
  }
} finally {await browser.close();}
