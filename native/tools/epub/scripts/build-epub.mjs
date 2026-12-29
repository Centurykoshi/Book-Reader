import { readFile, writeFile, mkdir, copyFile, access, realpath } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { createRequire } from 'node:module';
import { createHash } from 'node:crypto';
const here=dirname(new URL(import.meta.url).pathname);
const local=resolve(here,'../../../../node_modules');
const src=await realpath(process.env.LUMA_EPUB_NODE_MODULES || local);
await access(resolve(src,'foliate-js/view.js'));
const require=createRequire(resolve(src,'esbuild/package.json'));
const {build}=require('esbuild');
const foliate=resolve(src,'foliate-js');
const pinned='78914aef4466eb960965702401634c2cb348e9b1';
const flipVersion=JSON.parse(await readFile(resolve(src,'page-flip/package.json'),'utf8')).version;
if(flipVersion!=='2.0.7')throw Error('Unexpected StPageFlip version');
const securityChanges=[];
const output=await build({entryPoints:[resolve(here,'reader-entry.mjs')],bundle:true,write:false,format:'iife',minify:true,target:'chrome110',nodePaths:[src],loader:{'.mp3':'binary'},
  plugins:[{name:'native-epub-only',setup(b){
    // Each Classic turn owns a short-lived PageFlip. Upstream 2.0.7 keeps
    // rendering detached pages forever and skips resize cleanup in non-mouse
    // mode. Patch only our private bundle and fail closed on source drift.
    b.onLoad({filter:/page-flip\.module\.js$/},async a=>{
      let code=await readFile(a.path,'utf8');
      function patch(before,after){
        if(code.split(before).length!==2)throw Error('Unexpected PageFlip lifecycle');
        code=code.replace(before,after);
      }
      patch('const t=e=>{this.render(e),requestAnimationFrame(t)};requestAnimationFrame(t)',
        'const tick=time=>{if(this.lumaStopped)return;this.render(time);if(!this.lumaStopped)this.lumaFrame=requestAnimationFrame(tick)};this.lumaFrame=requestAnimationFrame(tick)');
      patch('destroy(){this.ui.destroy(),this.block.remove()}',
        'destroy(){if(this.render){this.render.lumaStopped=true;cancelAnimationFrame(this.render.lumaFrame)}this.ui.destroy();this.block.remove()}');
      patch('this.app.getSettings().useMouseEvents&&this.removeHandlers()','this.removeHandlers()');
      return {contents:code,loader:'js'};
    });
    // Do not include unused PDF/MOBI/CBZ/FB2 engines in first native EPUB milestone.
    b.onResolve({filter:/^\.\/(pdf|mobi|fb2|comic-book)\.js$/},a=>{
      if(a.importer===resolve(foliate,'view.js'))return {path:a.path,namespace:'disabled-format'};});
    b.onLoad({filter:/.*/,namespace:'disabled-format'},()=>({contents:'export const makePDF=undefined, makeComicBook=undefined, makeFB2=undefined, isMOBI=undefined, MOBI=undefined;'}));
    b.onLoad({filter:/(paginator|fixed-layout)\.js$/},async a=>{
      if(dirname(a.path)!==foliate)return null;
      const raw=await readFile(a.path,'utf8');
      const sourceHash=createHash('sha256').update(raw).digest('hex');
      const expected={'fixed-layout.js':'7aee1d15d8e0479b8a6c59a20304b250dafc4c7dc158147a2b2c6bed9e180b4c','paginator.js':'51cec81572d5d182e231fe68ce9c3b5489a0976b36172060516336ba893565ea'};
      if(expected[a.path.split('/').pop()]!==sourceHash)throw Error('Unexpected Foliate source identity');
      const old="setAttribute('sandbox', 'allow-same-origin allow-scripts')";
      if(raw.split(old).length!==2)throw Error('Unexpected Foliate sandbox source: '+a.path);
      let modified=raw.replace(old,"setAttribute('sandbox', 'allow-same-origin')");
      if(a.path.endsWith('/paginator.js')) for(const method of ['#onTouchStart(e) {','#onTouchMove(e) {','#onTouchEnd() {']){
        if(modified.split(method).length!==2)throw Error('Unrecognized pinned Foliate turn guard '+method);
        modified=modified.replace(method,method+"\n        if (this.hasAttribute('data-luma-epub-turn')) return");
      }
      // Exact hash-guarded replacements of only the two bundled iframe
      // transport callbacks. Keep Foliate layout, location, CFI and turns.
      const once=(from,to)=>{
        if(modified.split(from).length!==2)throw Error('Unexpected pinned Foliate chapter frame: '+a.path);
        modified=modified.replace(from,to);
      };
      if(a.path.endsWith('/paginator.js')){
        // A palette-only change keeps the same font metrics. Preserve the
        // normal font-ready expansion for chapter load and typography edits.
        once("    setStyles(styles) {","    setStyles(styles, palette = null) {");
        once("        this.#view?.document?.fonts?.ready?.then(() => this.#view.expand())",
          "        if (!palette) this.#view?.document?.fonts?.ready?.then(() => this.#view.expand())");
        // Use inline color variables for a live palette swap so snapshots
        // serialize the actual colors. New chapters get the latest CSS fallbacks.
        once("        if (Array.isArray(styles)) {", `        const rootStyle = this.#view.document.documentElement.style
        for (const name of ['paper','ink','selection']) {
            const prop = '--luma-native-' + name
            if (palette) rootStyle.setProperty(prop, palette[name], 'important')
            else rootStyle.removeProperty(prop)
        }
        if (palette && $style.textContent) {
            // Keep live text ranges intact on color-only updates.
        } else if (Array.isArray(styles)) {`);
        // Luma serializes navigation itself. In a paginated chapter the
        // synchronous scroll has already emitted relocate before this wait.
        // Keep the upstream settling period across chapters and in scroll mode.
        once("if (shouldGo || !this.hasAttribute('animated')) await wait(100)",
          "if (shouldGo || (!this.hasAttribute('animated') && (this.scrolled || !this.hasAttribute('data-luma-epub-turn')))) await wait(100)");
        once("return new Promise(resolve => {\n            this.#iframe.addEventListener('load', () => {\n                const doc = this.document", "return loadTrustedChapterFrame(this.#iframe, src, doc => {");
        once("                resolve()\n            }, { once: true })\n            this.#iframe.src = src\n        })", "        })");
      }else{
        once("return new Promise(resolve => {\n            iframe.addEventListener('load', () => {\n                const doc = iframe.contentDocument", "return loadTrustedChapterFrame(iframe, src, doc => {");
        once("                resolve({\n                    element, iframe,\n                    width: parseFloat(width),\n                    height: parseFloat(height),\n                    onZoom,\n                })\n            }, { once: true })\n            iframe.src = src\n        })", "                return {\n                    element, iframe,\n                    width: parseFloat(width),\n                    height: parseFloat(height),\n                    onZoom,\n                }\n        })");
      }
      // The only checkout-dependent text is the resolved absolute import.
      // Hash its canonical relative spelling in the provenance receipt; the
      // actual compiled input keeps the same exact absolute trusted module.
      const canonical='import {loadTrustedChapterFrame} from '+JSON.stringify('./trusted-chapter-frame.mjs')+';\n'+modified;
      modified='import {loadTrustedChapterFrame} from '+JSON.stringify(resolve(here,'trusted-chapter-frame.mjs'))+';\n'+modified;
      securityChanges.push({file:a.path.split('/').pop(),sourceSHA256:createHash('sha256').update(raw).digest('hex'),modifiedSHA256:createHash('sha256').update(canonical).digest('hex')});
      return {contents:modified,loader:'js',resolveDir:dirname(a.path)};
    });
  }}]});
if(securityChanges.length!==2)throw Error('Expected both iframe security changes');
const js=output.outputFiles[0].text.replace(/<\/script/gi,'<\\/script');
const policy="default-src 'none'; script-src 'nonce-lumaNativeTrustedBundleV1'; style-src 'unsafe-inline' blob:; img-src data: blob:; font-src data: blob:; connect-src blob:; frame-src blob:; object-src 'none'; base-uri 'none'; form-action 'none'; media-src 'none'; worker-src 'none'";
const turnCss=await readFile(resolve(here,'epub-page-curl.css'),'utf8');
const html='<!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="'+policy+'"><meta name="viewport" content="width=device-width,initial-scale=1"><style>html,body,#content{width:100%;height:100%;margin:0;padding:0;overflow:hidden}html{background:#f3ead7;color:#463b30}#content{position:relative}foliate-view{display:block;width:100%;height:100%}'+turnCss+'</style></head><body><main id="content"></main><script nonce="lumaNativeTrustedBundleV1">'+js+'</script></body></html>';
const out=resolve(here,'../../../assets/epub');await mkdir(resolve(out,'licenses'),{recursive:true});
await writeFile(resolve(out,'reader.html'),html);
const licenses=resolve(here,'../../../../public/licenses');
for(const [from,to] of [['foliate-js/LICENSE','foliate-js-LICENSE.txt'],['dompurify/LICENSE','dompurify-LICENSE.txt'],['dompurify/LICENSE-MPL','dompurify-LICENSE-MPL.txt'],['zip.js_zip.js/LICENSE','zip-js-LICENSE.txt'],['fflate/LICENSE','fflate-LICENSE.txt']]){
  const dest=resolve(out,'licenses',to);
  await access(dest).catch(()=>copyFile(resolve(licenses,from),dest));
}
securityChanges.sort((a,b)=>a.file<b.file?-1:a.file>b.file?1:0);
const receipt={folioSource:pinned,securityChanges,dompurify:JSON.parse(await readFile(resolve(src,'dompurify/package.json'),'utf8')).version,esbuild:JSON.parse(await readFile(resolve(src,'esbuild/package.json'),'utf8')).version,pageFlip:JSON.parse(await readFile(resolve(src,'page-flip/package.json'),'utf8')).version,rustleSHA256:createHash('sha256').update(await readFile(resolve(here,'page-turn.mp3'))).digest('hex'),assetBytes:Buffer.byteLength(html),htmlSHA256:createHash('sha256').update(html).digest('hex')};
await writeFile(resolve(out,'build-receipt.json'),JSON.stringify(receipt,null,2));
console.log(receipt);
