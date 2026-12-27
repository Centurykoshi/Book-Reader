import assert from 'node:assert/strict';
import {chromium} from 'playwright-core';
import {zipSync,strToU8} from 'fflate';

const url=process.env.BETTER_AUTH_URL;
const book=Buffer.from(zipSync({
  mimetype:[strToU8('application/epub+zip'),{level:0}],
  'META-INF/container.xml':strToU8('<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="EPUB/package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'),
  'EPUB/package.opf':strToU8('<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="id" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>A Quieter Morning</dc:title><dc:language>en</dc:language><dc:identifier id="id">appearance-preview-epub</dc:identifier><meta property="dcterms:modified">2026-12-22T00:00:00Z</meta></metadata><manifest><item id="chapter" href="chapter.xhtml" media-type="application/xhtml+xml"/><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/></manifest><spine><itemref idref="chapter"/></spine></package>'),
  'EPUB/nav.xhtml':strToU8('<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body><nav epub:type="toc"><ol><li><a href="chapter.xhtml">A quieter morning</a></li></ol></nav></body></html>'),
  'EPUB/chapter.xhtml':strToU8('<html xmlns="http://www.w3.org/1999/xhtml"><head><title>A quieter morning</title></head><body><h1>A quieter morning</h1><p>Even the city sounded softer from here.</p></body></html>'),
}));
const browser=await chromium.launch({executablePath:process.env.LUMA_BROWSER,headless:true,env:{...process.env,FONTCONFIG_PATH:'/etc/fonts'}});
async function openBook(page){
  await page.locator('#files').setInputFiles({name:'quiet-morning.epub',mimeType:'application/epub+zip',buffer:book});
  await page.locator('foliate-view').waitFor({state:'visible'});
  for(let tries=0;tries<50;tries++){
    if(await page.evaluate(()=>document.querySelector('foliate-view')?.renderer?.getContents?.().some(entry=>entry.doc?.querySelector('p'))))return;
    await new Promise(ok=>setTimeout(ok,100));
  }
  assert.fail('The test EPUB did not render its text.');

}
async function themeDialog(page){
  if(!await page.locator('#appearance').evaluate(el=>el.open)) await page.locator('#theme').click();
  const custom=page.locator('#appearance-open');
  assert.equal(await custom.locator('.theme-sample').textContent(),'Cu');
  const geometry=await custom.evaluate(el=>[el,el.parentElement.querySelector('label.theme-option')].map(tile=>{const r=tile.getBoundingClientRect();return [r.width,r.height]}));
  assert(Math.abs(geometry[0][0]-geometry[1][0])<1&&Math.abs(geometry[0][1]-geometry[1][1])<1,'Cu and Aa share tile geometry');
  await custom.click();
  await page.getByRole('dialog',{name:'Custom appearance'}).waitFor({state:'visible'});
}
async function active(page,expected){
  if(!await page.locator('#appearance').evaluate(el=>el.open))await page.locator('#theme').click();
  await page.locator('#appearance-active').filter({hasText:expected}).waitFor();
  assert.equal(await page.locator('#appearance-open').getAttribute('data-active'),'true');
}
async function setText(page,id,value){
  await page.locator(id).evaluate((el,text)=>{el.value=text;el.dispatchEvent(new Event('input',{bubbles:true}));},value)
}
async function setRange(page,id,value){
  await page.locator(id).evaluate((el,n)=>{el.value=String(n);el.dispatchEvent(new Event('input',{bubbles:true}));},value)
}
function profile(response){return response.json().then(data=>data.profile);}
try{
  if(process.env.APPEARANCE_TEST_MODE!=='account'){
  const g=await browser.newContext({viewport:{width:1366,height:900},serviceWorkers:'block'});
  const page=await g.newPage();
  page.setDefaultTimeout(6500);
  await page.goto(url);await openBook(page);
  assert.equal((await g.request.get(url+'/api/appearance')).status(),401);
  await themeDialog(page);
  assert.match(await page.locator('#appearance-custom').evaluate(d=>getComputedStyle(d,'::backdrop').backdropFilter),/blur\(5px\)/);
  assert.equal(await page.locator('#appearance-fonts input').count(),4);
  await page.locator('#appearance-base').selectOption('dark');
  assert.equal(await page.locator('#appearance-custom').evaluate(el=>getComputedStyle(el).colorScheme),'dark');
  await page.locator('#appearance-base').selectOption('sepia');
  assert.equal(await page.locator('#appearance-custom').evaluate(el=>getComputedStyle(el).colorScheme),'light');
  await setText(page,'#appearance-name','Evening ink');
  await setText(page,'#appearance-paper-hex','#202020');
  await setText(page,'#appearance-ink-hex','#222222');
  assert.match(await page.locator('#appearance-contrast').textContent(),/Low contrast/);
  await page.locator('#appearance-contrast-fix').click();
  assert(await page.locator('#appearance-contrast').isHidden());
  await page.locator('#appearance-fonts input[value=mono]').check();
  await setRange(page,'#appearance-size',24);
  await page.locator('.appearance-advanced summary').click();
  assert.equal(await page.locator('#appearance #epub-rustle').count(),1);
  await setRange(page,'#appearance-spacing',1.85);
  await setRange(page,'#appearance-measure',57);
  await setRange(page,'#appearance-margin',12);
  await setRange(page,'#appearance-letter',.04);
  await setRange(page,'#appearance-word',.12);
  await setRange(page,'#appearance-paragraph',1.2);
  await page.locator('#appearance-alignment').selectOption('justify');
  const live=await page.locator('#appearance-preview').evaluate(el=>{
    const css=getComputedStyle(el);return [css.backgroundColor,css.color,css.fontSize,css.fontFamily,css.lineHeight];
  });
  assert.equal(live[0],'rgb(32, 32, 32)');assert.equal(live[1],'rgb(255, 255, 255)');assert.equal(live[2],'24px');
  assert.match(live[3],/monospace/);assert.equal(live[4],'44.4px');
  await page.locator('#appearance-save').click();
  assert.equal(await page.locator('#appearance-custom').count(),1);
  await active(page,'Evening ink');
  const sound=page.getByRole('checkbox',{name:/Page-turn sound/});await sound.waitFor({state:'visible'});await sound.uncheck();assert(!await sound.isChecked());
  await page.reload();await active(page,'Evening ink');
  assert.equal(await page.evaluate(()=>localStorage.getItem('book-reader-epub-rustle-v1')),'muted');
  assert.equal(await page.locator('#surface').evaluate(el=>el.style.getPropertyValue('--page')),'#202020');
  const chrome=await page.evaluate(()=>{
    const s=getComputedStyle(document.body);return {work:s.getPropertyValue('--work'),shell:s.getPropertyValue('--shell'),footer:s.getPropertyValue('--footer'),scheme:s.colorScheme,page:s.getPropertyValue('--page'),custom:document.body.hasAttribute('data-custom-appearance')};
  });
  assert.equal(chrome.page,'#202020');assert.equal(chrome.scheme,'dark');assert(chrome.custom);
  assert.notEqual(chrome.work,'#e7d7b7');assert.notEqual(chrome.shell,'#392a20');assert.notEqual(chrome.footer,'#f5e8ce');
  await openBook(page);
  const epub=await page.evaluate(()=>{
    const view=document.querySelector('foliate-view');const docs=view.renderer.getContents();
    const doc=docs.find(entry=>entry.doc?.querySelector('p')).doc;
    const s=doc.defaultView.getComputedStyle(doc.querySelector('p'));return [s.color,s.fontFamily,s.fontSize,s.lineHeight,s.letterSpacing,s.wordSpacing,s.textAlign,s.marginBlockEnd];
  });
  assert.equal(epub[0],'rgb(255, 255, 255)');assert.match(epub[1],/monospace/);assert.equal(epub[2],'24px');assert.equal(epub[4],'0.96px');assert.equal(epub[5],'2.88px');assert.equal(epub[6],'justify');
  if(!await page.locator('#appearance').evaluate(el=>el.open))await page.locator('#theme').click();
  await page.locator('#appearance-saved summary').click();
  await page.getByRole('button',{name:'Edit Evening ink'}).click();
  assert.equal(await page.locator('#appearance-name').inputValue(),'Evening ink');
  await page.keyboard.press('Escape');
  await page.locator('#appearance-custom').waitFor({state:'hidden'});
  await page.locator('#theme:focus').waitFor({state:'attached'});
  if(!await page.locator('#appearance').evaluate(el=>el.open))await page.locator('#theme').click();
  await page.locator('#theme-options input[value=sepia]').check();
  assert.equal(await page.locator('#surface').evaluate(el=>el.style.getPropertyValue('--page')),'#f3e5c8');
  assert(await page.evaluate(()=>!document.body.hasAttribute('data-custom-appearance')&&document.body.style.getPropertyValue('--work')===''&&getComputedStyle(document.body).getPropertyValue('--work')==='#e7d7b7'));
  await g.close();
  console.log('Guest: modal focus/reload, contrast fix, exact EPUB type/color and built-in independence.');

  const mobile=await browser.newContext({viewport:{width:390,height:740},isMobile:true,serviceWorkers:'block'});
  const phone=await mobile.newPage();
  await phone.goto(url);await openBook(phone);await themeDialog(phone);
  const sizes=await phone.locator('#appearance-custom').evaluate(el=>{
    const controls=el.querySelector('.appearance-editor-controls').getBoundingClientRect();
    const preview=el.querySelector('.appearance-editor-sample').getBoundingClientRect();
    return {width:el.clientWidth,total:el.scrollWidth,stacked:controls.top>=preview.bottom,viewport:innerWidth};
  });
  assert(sizes.stacked&&sizes.width<=sizes.viewport&&sizes.total===sizes.width);
  await setText(phone,'#appearance-name','Phone paper');
  await phone.locator('#appearance-save').click();
  assert(await phone.locator('#appearance-custom').isHidden());
  await mobile.close();
  console.log('Phone: preview stacks; modal scrolls and saves without overflow.');

  }
  if(process.env.APPEARANCE_TEST_MODE!=='guest'){
  async function signup(context,email){
    const res=await context.request.post(url+'/api/auth/sign-up/email',{headers:{Origin:url},data:{email,password:'appearance-test-password',name:'Appearance Test'}});
    assert.equal(res.status(),200,await res.text());
  }
  const a=await browser.newContext({viewport:{width:1200,height:880},serviceWorkers:'block'});
  const b=await browser.newContext({serviceWorkers:'block'});
  await signup(a,'appearance-a@example.invalid');
  await signup(b,'appearance-b@example.invalid');
  const client=await a.newPage();
  await client.goto(url);await themeDialog(client);
  await setText(client,'#appearance-name','Account paper');await setText(client,'#appearance-paper-hex','#ede4d4');
  const saved=client.waitForResponse(r=>r.url()===url+'/api/appearance'&&r.request().method()==='POST');
  await client.locator('#appearance-save').click();
  assert.equal((await saved).status(),200);
  assert.equal((await profile(await a.request.get(url+'/api/appearance'))).presets[0].name,'Account paper');
  assert.equal(await profile(await b.request.get(url+'/api/appearance')),null);
  const offOrigin=await a.request.post(url+'/api/appearance',{headers:{Origin:'https://example.invalid'},data:{version:1,selected:'light',presets:[]}});
  assert.equal(offOrigin.status(),403);
  const device=await browser.newContext({serviceWorkers:'block'});
  const login=await device.request.post(url+'/api/auth/sign-in/email',{headers:{Origin:url},data:{email:'appearance-a@example.invalid',password:'appearance-test-password'}});
  assert.equal(login.status(),200,await login.text());
  const newDevice=await device.newPage();await newDevice.goto(url);
  await active(newDevice,'Account paper');
  assert.equal(await newDevice.locator('#surface').evaluate(el=>el.style.getPropertyValue('--page')),'#ede4d4');
  await device.close();await a.close();await b.close();
  console.log('Isolated Postgres: real Better Auth signup/login, account save, fresh browser restore, owner isolation, origin validation.');
  }
}finally{await browser.close();}


