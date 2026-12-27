import { readFile, writeFile, mkdir, copyFile, access } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { createRequire } from 'node:module';
import { createHash } from 'node:crypto';
const here=dirname(new URL(import.meta.url).pathname);
const local=resolve(here,'../../../../node_modules');
const src=process.env.LUMA_EPUB_NODE_MODULES || local;
await access(resolve(src,'foliate-js/view.js'));
const require=createRequire(resolve(src,'esbuild/package.json'));
const {build}=require('esbuild');
const foliate=resolve(src,'foliate-js');
const pinned='78914aef4466eb960965702401634c2cb348e9b1';
const securityChanges=[];
const output=await build({entryPoints:[resolve(here,'reader-entry.mjs')],bundle:true,write:false,format:'iife',minify:true,target:'chrome110',nodePaths:[src],
  plugins:[{name:'native-epub-only',setup(b){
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
      const modified=raw.replace(old,"setAttribute('sandbox', 'allow-same-origin')");
      securityChanges.push({file:a.path.split('/').pop(),sourceSHA256:createHash('sha256').update(raw).digest('hex'),modifiedSHA256:createHash('sha256').update(modified).digest('hex')});
      return {contents:modified,loader:'js',resolveDir:dirname(a.path)};
    });
  }}]});
if(securityChanges.length!==2)throw Error('Expected both iframe security changes');
const js=output.outputFiles[0].text.replace(/<\/script/gi,'<\\/script');
const policy="default-src 'none'; script-src 'nonce-lumaNativeTrustedBundleV1'; style-src 'unsafe-inline' blob:; img-src data: blob:; font-src data: blob:; connect-src blob:; frame-src blob:; object-src 'none'; base-uri 'none'; form-action 'none'; media-src 'none'; worker-src 'none'";
const html='<!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="'+policy+'"><meta name="viewport" content="width=device-width,initial-scale=1"><style>html,body,#content{width:100%;height:100%;margin:0;padding:0;overflow:hidden}html{background:#f3ead7;color:#463b30}foliate-view{display:block;width:100%;height:100%}</style></head><body><main id="content"></main><script nonce="lumaNativeTrustedBundleV1">'+js+'</script></body></html>';
const out=resolve(here,'../../../assets/epub');await mkdir(resolve(out,'licenses'),{recursive:true});
await writeFile(resolve(out,'reader.html'),html);
const licenses=resolve(here,'../../../../public/licenses');
for(const [from,to] of [['foliate-js/LICENSE','foliate-js-LICENSE.txt'],['dompurify/LICENSE','dompurify-LICENSE.txt'],['dompurify/LICENSE-MPL','dompurify-LICENSE-MPL.txt'],['zip.js_zip.js/LICENSE','zip-js-LICENSE.txt'],['fflate/LICENSE','fflate-LICENSE.txt']]){
  const dest=resolve(out,'licenses',to);
  await access(dest).catch(()=>copyFile(resolve(licenses,from),dest));
}
const receipt={folioSource:pinned,securityChanges,dompurify:JSON.parse(await readFile(resolve(src,'dompurify/package.json'),'utf8')).version,esbuild:JSON.parse(await readFile(resolve(src,'esbuild/package.json'),'utf8')).version,assetBytes:Buffer.byteLength(html),htmlSHA256:createHash('sha256').update(html).digest('hex')};
await writeFile(resolve(out,'build-receipt.json'),JSON.stringify(receipt,null,2));
console.log(receipt);
