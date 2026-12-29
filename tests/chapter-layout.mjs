import assert from 'node:assert/strict';
import {preview} from 'vite';
import {chromium} from 'playwright-core';
import {zipSync,strToU8} from 'fflate';
const title='My Promise to You', body='About a year ago, a man in one of my workshops asked, ';
const opening='CHAPTER ONE '+title+' '+body;
const data=zipSync({
  mimetype:strToU8('application/epub+zip'),
  'META-INF/container.xml':strToU8('<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'),
  'book.opf':strToU8('<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="uid">layout-test</dc:identifier><dc:title>Layout fixture</dc:title><dc:language>en</dc:language></metadata><manifest><item id="ch" href="chapter.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="ch"/></spine></package>'),
  'chapter.xhtml':strToU8('<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Chapter</title></head><body><p>'+opening+'<em>“Why am I here?”</em></p><p>Chapter two describes a different subject.</p><span id="page-2" role="doc-pagebreak"></span><p>CHAPTER TWO What Is a River? (and Where Does It Go?) A small stream began here.</p><p>CHAPTER TWENTY-ONE</p><p>A Fresh Start</p><p>A new paragraph.</p><h2 class="heading">A Subheading</h2></body></html>')
},{level:0});
const server=await preview({preview:{host:'127.0.0.1',port:5242,strictPort:true}});
let browser;
try {
  browser=await chromium.launch({executablePath:process.env.LUMA_CHROMIUM,args:['--no-sandbox']});
  for (const width of [390,1366]) {
    const page=await browser.newPage({viewport:{width,height:844},serviceWorkers:'block'});
    page.on('pageerror',e=>console.log(e.message.slice(0,150)));
    await page.route('**/api/**',r=>r.fulfill({json:{google:false,user:null}}));
    await page.goto('http://127.0.0.1:5242');
    await page.setInputFiles('#files',{name:'chapter.epub',mimeType:'application/epub+zip',buffer:Buffer.from(data)});
    await page.waitForFunction(()=>document.querySelector('foliate-view')?.renderer?.getContents()?.[0]?.doc?.querySelector('p[data-luma-opening]'),null,{timeout:8000});
    await page.waitForTimeout(400);
    const result=await page.evaluate(()=>{
      const v=document.querySelector('foliate-view'),{doc,index}=v.renderer.getContents()[0];
      const p=doc.querySelector('p'),[label,title]=p.children, text=title.nextSibling;
      const range=doc.createRange();
      range.setStart(text,0);range.setEnd(text,12);
      const cfi=v.getCFI(index,range);
      const old=doc.implementation.createHTMLDocument();
      old.body.innerHTML=doc.body.innerHTML;
      old.querySelector('p').replaceChildren(p.textContent);
      return [label.textContent.trim(),title.textContent.trim(),text.data.trim(),getComputedStyle(title).fontWeight,
        parseFloat(getComputedStyle(title).fontSize)/parseFloat(getComputedStyle(p).fontSize),
        getComputedStyle(p.querySelector('em')).fontStyle,doc.querySelectorAll('[data-luma-chapter]').length,
        v.resolveCFI(cfi).anchor(doc).toString(),v.resolveCFI(cfi).anchor(old).toString(),
        title.getBoundingClientRect().bottom<range.getBoundingClientRect().top];
    });
    const positions=await page.evaluate(()=>{
      const doc=document.querySelector('foliate-view').renderer.getContents()[0].doc;
      const labels=[...doc.querySelectorAll('[data-luma-chapter="label"]')];
      const rect=node=>node.getBoundingClientRect();
      const marker=doc.getElementById('page-2');
      return {
        title:labels[1].nextElementSibling.textContent.trim(),
        prose:labels[1].nextElementSibling.nextSibling.textContent.trim(),
        cols:labels.map(el=>rect(el).left),
        marker:Math.abs(rect(marker).left-rect(labels[1]).left),
        before:rect(marker.previousElementSibling).left,
        tops:labels.map(el=>rect(el).top)
      };
    });
    console.log(width,positions);
    assert.equal(positions.title,'What Is a River? (and Where Does It Go?)');
    assert.equal(positions.prose,'A small stream began here.');
    assert(positions.marker<2 && Math.abs(positions.before-positions.cols[0])<2);
    assert(positions.cols[1]>positions.cols[0]+200 && positions.cols[2]>positions.cols[1]+200);
    assert(positions.tops.every(y=>y<65));
    if(process.env.SNAP)await page.screenshot({path:process.env.SNAP+width+'.png'});
    assert.deepEqual(result.slice(0,4),['CHAPTER ONE',title,body.trim(),'700']);
    assert(result[4]>1.5);
    assert.deepEqual(result.slice(5),['italic',6,'About a year','About a year',true]);
    await page.close();
  }
} finally {await browser?.close();await server.close();}
