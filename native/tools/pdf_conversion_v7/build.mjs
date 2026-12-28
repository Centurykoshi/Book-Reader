import fs from 'node:fs/promises';
import path from 'node:path';
import {createHash} from 'node:crypto';
import {createRequire} from 'node:module';
import {fileURLToPath} from 'node:url';
const here=path.dirname(fileURLToPath(import.meta.url)),parent=path.join(here,'../pdf_conversion_v6'),v6assets=path.resolve(here,'../../assets/pdf_conversion_v6');
const req=createRequire(path.join(parent,'package.json')), {build}=req('esbuild');
const sha=b=>createHash('sha256').update(b).digest('hex'),replace=(s,a,b)=>{if(s.split(a).length!==2)throw Error('Exact v6 source shape changed');return s.replace(a,b);};
const revision='english-scan-v7',parentRevision='english-scan-v6',sourceRef='b42e5202fe7bad0c4623280a54d3b7c5933307fa';
const parentPins={
 'package-lock.json':'a660e3df2a8a61e7fc054f9ffbd8a530f6b24640142211a51e9b73a9d46903fb',
 'expected-assets.json':'376ea323f91900e886cde353864a81e5aad7071bba184085582e03a857dd4e93',
 'src/native-converter.generated.ts':'3e7e439ae6c7dd5410fdce7cb60f0f7500310c276d162a3738f1bedcae6d0894',
 'src/native-worker-text.ts':'94025978ca0b903b63b7873a1cf426a1abfc8b88ddd918a3bf35856ca5eb18a5',
 'src/native-scan-reader.generated.ts':'5fa3f68e9aa6fe8b5a5ce8b7e3b994a958740db69aa29ec3c39ac2bca694ff6a',
 'src/offline-ocr.ts':'91057b881a8ca238d66e4fca1049cbf9cb0abcd99bfab4b9562d68d8c51c4dcc',
 'src/ocr-manifest.generated.ts':'df28812211ac40f0e40a587f3bb9aa16a9fafce89be84686ecac838d6688c1b7',
 'src/native-entry.ts':'24cfbc5d654b3cb0195160680a5c8d85c3c97903674820c1274c8e394b4975db',
};
for(const [name,expected] of Object.entries(parentPins))if(sha(await fs.readFile(path.join(parent,name)))!==expected)throw Error('Unverified parent source '+name+'; run exact v6 prepare first');
const parentReceipt=JSON.parse(await fs.readFile(path.join(parent,'expected-assets.json'),'utf8'));
if(parentReceipt.revision!==parentRevision||parentReceipt.sourceRef!==sourceRef||Object.keys(parentReceipt.assets).length!==19)throw Error('Wrong v6 receipt');
async function exactFile(file,expected){const st=await fs.lstat(file);if(!st.isFile()||st.isSymbolicLink())throw Error('Unexpected local asset kind');const bytes=await fs.readFile(file);if(bytes.length!==expected.bytes||sha(bytes)!==expected.sha256)throw Error('Pinned parent asset changed');}
for(const [name,receipt] of Object.entries(parentReceipt.assets))await exactFile(path.join(v6assets,...name.split('/')),receipt);
const webSource=JSON.parse(await fs.readFile(path.join(parent,'web-source-manifest.json'),'utf8'));
if(webSource.revision!==parentRevision||webSource.sourceRef!==sourceRef||webSource.files.length!==18)throw Error('Wrong original web source');
for(const f of webSource.files){const bytes=await fs.readFile(path.join(parent,f.path)),git=createHash('sha1').update(Buffer.concat([Buffer.from('blob '+bytes.length+'\0'),bytes])).digest('hex');if(git!==f.sha)throw Error('Parent source drift '+f.path);}
const names=['src/canvas-policy.mjs','src/canvas-reader.mjs','src/native-entry.ts','src/native-scan-reader.mjs'];
const source={};for(const name of names){const data=await fs.readFile(path.join(here,name));source[name]={bytes:data.length,sha256:sha(data)};}
const policy=await fs.readFile(path.join(here,names[0]),'utf8');
if(sha(replace(policy,"from 'luma-v7-scan-prose'","from '../../src/scan-prose.mjs'"))!=='434f869a17d7a210c0ea0e7bf939bcdb6a214ec49259a365de11c854f14ec85c'||source[names[1]].sha256!=='71ae83b03dcf783560d96bcc00023ca87336a3c5f07136f0d68d5c1a09106987')throw Error('Unverified measured OCR policy');
const aliases={
 'luma-v7-converter':path.join(parent,'src/native-converter.generated.ts'),
 'luma-v7-offline-ocr':path.join(parent,'src/offline-ocr.ts'),
 'luma-v7-scan-prose':path.join(parent,'src/scan-prose.mjs'),
 'luma-v7-scan-reader':path.join(here,'src/native-scan-reader.mjs'),
};
const converter=await fs.readFile(aliases['luma-v7-converter'],'utf8');
let adapted=replace(converter,"from './native-scan-reader.generated'","from 'luma-v7-scan-reader'");
adapted=replace(adapted,'const width=Math.max(1,Math.min(limit,candidates.size));','const width=1;');
const result=await build({absWorkingDir:here,entryPoints:[path.join(here,'src/native-entry.ts')],nodePaths:[path.join(parent,'node_modules')],bundle:true,write:false,platform:'browser',format:'iife',target:'chrome110',minify:true,legalComments:'inline',external:['node:*'],logLevel:'warning',plugins:[{name:'exact-v7-native-only',setup(b){
 b.onResolve({filter:/^luma-v7-/},args=>{const target=aliases[args.path];if(!target)throw Error('Unexpected local source alias');return {path:target};});
 b.onLoad({filter:/native-converter\.generated\.ts$/},args=>{if(path.resolve(args.path)!==path.resolve(aliases['luma-v7-converter']))throw Error('Unexpected converter module');return {contents:adapted,loader:'ts',resolveDir:path.dirname(args.path)};});
}}]});
const script=result.outputFiles[0].text.replace(/<\/script/gi,'<\\/script');
const csp="default-src 'none'; script-src 'nonce-lumaV7Proof' blob: 'wasm-unsafe-eval'; worker-src blob:; img-src data: blob:; font-src data: blob:; style-src 'unsafe-inline'; connect-src blob:; object-src 'none'; base-uri 'none'; form-action 'none'";
const html='<!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="'+csp+'"><title>Local PDF conversion v7</title></head><body><script nonce="lumaV7Proof">'+script+'<\/script></body></html>';
const shared=Object.fromEntries(Object.entries(parentReceipt.assets).filter(([name])=>name.startsWith('ocr-v1/')||name==='ocr-manifest.json'||name==='NOTICE.txt'||name.startsWith('licenses/')));
const manifest={schema:1,revision,parentRevision,sourceRef,parentPins,source,adaptedGeneratedConverterSha256:sha(adapted),converterHtmlSha256:sha(html),sharedAssetsRoot:'assets/pdf_conversion_v6/',sharedAssets:shared,ocrLanes:1,model:'4.0.0_best_int',retryOnlyRejected:true,revisionSpecificReceipts:true};
const generated=path.join(here,'assets');await fs.mkdir(generated,{recursive:true});
for(const [name,data] of [['converter-v7.html',html],['revision-manifest.json',JSON.stringify(manifest,null,2)]]){
 const file=path.join(generated,name);try{const st=await fs.lstat(file);if(!st.isFile()||st.isSymbolicLink())throw Error('Unsafe generated output');}catch(e){if(e.code!=='ENOENT')throw e;}
 await fs.writeFile(file,data);
}
console.log('Exact v7 candidate generated; HTML',Buffer.byteLength(html),'shared OCR model assets unchanged',manifest.converterHtmlSha256);
