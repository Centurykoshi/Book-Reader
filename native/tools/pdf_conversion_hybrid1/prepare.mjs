// Separate immutable hybrid reading edition. Canonical V6 sources, builder,
// dependencies and OCR assets are read-only pinned parents, never overwritten.
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
import {spawnSync} from 'node:child_process';
const here=path.dirname(fileURLToPath(import.meta.url)),parent=path.resolve(here,'../pdf_conversion_v6'),
 target=path.resolve(here,'../../assets/pdf_conversion_hybrid1'),revision='english-scan-v6-hybrid1';
const sha=b=>createHash('sha256').update(b).digest('hex');
const git=b=>createHash('sha1').update(Buffer.concat([Buffer.from('blob '+Buffer.byteLength(b)+'\0'),Buffer.from(b)])).digest('hex');
const pins={'build.mjs':'90231b31143c9ef8b624443a6fd4212103658909','src/offline-ocr.ts':'c2cb5d59141f0d844837366b73bc2713ef6c50f8','web-source-manifest.json':'5a56038dcde0a5930fa8541ff4be7b1317ab3722','package-lock.json':'08441b7142dad3c163210983c2ce464ecc164479','expected-assets.json':'087e7a50527e17021fd2f891782d11cc8fc36fe0'};
for(const [name,pin] of Object.entries(pins))if(git(await fs.readFile(path.join(parent,name)))!==pin)throw Error('Parent V6 source drift '+name);
const parentManifest=JSON.parse(await fs.readFile(path.join(parent,'web-source-manifest.json'),'utf8'));
const assets=JSON.parse(await fs.readFile(path.join(parent,'expected-assets.json'),'utf8'));
if(parentManifest.revision!=='english-scan-v6'||parentManifest.sourceRef!=='b42e5202fe7bad0c4623280a54d3b7c5933307fa'||parentManifest.files.length!==18||assets.revision!==parentManifest.revision)throw Error('Wrong pinned parent');
const changes=['pdf-inline-art.ts','pdf-to-epub.ts','epub-pack.worker.ts','epub-pack.ts','scan-prose.mjs','native-entry.ts'];
const stage=await fs.mkdtemp(path.join(os.tmpdir(),'luma-hybrid1-build-'));
try{
 await fs.mkdir(path.join(stage,'src'));
 await fs.writeFile(path.join(stage,'package.json'),JSON.stringify({type:'module'}));
 for(const f of parentManifest.files){
  if(!/^src\/[A-Za-z0-9._-]+$/.test(f.path))throw Error('Unexpected parent source path');
  const b=await fs.readFile(path.join(parent,f.path));if(git(b)!==f.sha)throw Error('Parent source drift '+f.path);
  await fs.writeFile(path.join(stage,f.path),b);
 }
 await fs.copyFile(path.join(parent,'src/offline-ocr.ts'),path.join(stage,'src/offline-ocr.ts'));
 const overridePins={};
 for(const name of changes){const b=await fs.readFile(path.join(here,'overrides',name));overridePins[name]={bytes:b.length,sha256:sha(b)};await fs.writeFile(path.join(stage,'src',name),b);}
 const expectedDeps={'pdfjs-dist':'5.7.284','fflate':'0.8.4','prismjs':'1.30.0','esbuild':'0.28.2','tesseract.js':'6.0.1','tesseract.js-core':'6.0.0','@tesseract.js-data/eng':'1.0.0','wasm-feature-detect':'1.8.0','idb-keyval':'6.2.1'};
 const nodeModules=path.join(parent,'node_modules');
 for(const [name,v] of Object.entries(expectedDeps))if(JSON.parse(await fs.readFile(path.join(nodeModules,name,'package.json'),'utf8')).version!==v)throw Error('Dependency version drift '+name);
 // Reuse the exact V6 builder's guarded source transforms and codec pins.
 // Adapt only its local dependency resolver and skip copying shared model
 // files; verify the exact parent model digests instead.
 let builder=await fs.readFile(path.join(parent,'build.mjs'),'utf8');
 const once=(from,to)=>{if(builder.split(from).length!==2)throw Error('Pinned builder shape changed '+from.slice(0,80));builder=builder.replace(from,to);};
 once("import {build,transform} from 'esbuild';","");
 once("const require=createRequire(import.meta.url),hash=bytes=>createHash('sha256').update(bytes).digest('hex');",
  "const require=createRequire("+JSON.stringify(path.join(parent,'package.json'))+"),{build:rawBuild,transform}=require('esbuild'),build=options=>rawBuild({...options,nodePaths:["+JSON.stringify(nodeModules)+"]}),hash=bytes=>createHash('sha256').update(bytes).digest('hex');");
 once("await fs.mkdir('assets/ocr-v1',{recursive:true});await fs.mkdir('public/ocr-v1',{recursive:true});","await fs.mkdir('assets',{recursive:true});");
 const ocrPins=Object.fromEntries(Object.entries(assets.assets).filter(([name])=>name.startsWith('ocr-v1/')));
 once(" await fs.writeFile('assets/ocr-v1/'+name,data);await fs.writeFile('public/ocr-v1/'+name,data);",
 " const pin="+JSON.stringify(ocrPins)+"['ocr-v1/'+name];if(!pin||pin.bytes!==data.length||pin.sha256!==hash(data))throw Error('Shared OCR asset drift');");
 await fs.writeFile(path.join(stage,'build.mjs'),builder);
 const build=spawnSync(process.execPath,[path.join(stage,'build.mjs')],{cwd:stage,stdio:'inherit'});
 if(build.status!==0)throw Error('Hybrid converter build failed');
 const html=await fs.readFile(path.join(stage,'assets/converter-v6.html'));
 const receipt={schema:1,revision,parentRevision:parentManifest.revision,sourceRef:parentManifest.sourceRef,parentPins:pins,overrides:overridePins,converterHtmlSha256:sha(html),converterBytes:html.length,sharedOcrRoot:'assets/pdf_conversion_v6/ocr-v1/',sharedOcrAssets:ocrPins};
 async function ownedDir(dir){try{const st=await fs.lstat(dir);if(!st.isDirectory()||st.isSymbolicLink())throw Error('Unexpected generated directory');}catch(e){if(e.code!=='ENOENT')throw e;await fs.mkdir(dir);}}
 await ownedDir(path.dirname(target));await ownedDir(target);
 const files={'converter-hybrid1.html':html,'revision-manifest.json':Buffer.from(JSON.stringify(receipt,null,2))};
 const expectedPath=path.join(here,'expected-assets.json');
 const expected=JSON.parse(await fs.readFile(expectedPath,'utf8'));
 if(expected.revision!==revision)throw Error('Wrong expected hybrid revision');
 for(const [name,data] of Object.entries(files)){
  const pin=expected.assets[name];if(!pin||pin.bytes!==data.length||pin.sha256!==sha(data))throw Error('Hybrid asset does not match pin '+name+' '+sha(data));
  const file=path.join(target,name);
  try{const st=await fs.lstat(file);if(!st.isFile()||st.isSymbolicLink())throw Error('Unsafe asset target');}catch(e){if(e.code!=='ENOENT')throw e;}
  await fs.writeFile(file,data);
 }
 const actual=(await fs.readdir(target)).sort(),wanted=Object.keys(files).sort();
 if(JSON.stringify(actual)!==JSON.stringify(wanted))throw Error('Unexpected hybrid asset directory contents');
 console.log('Exact hybrid asset',html.length,'SHA',sha(html),'shared OCR not copied');
} finally {await fs.rm(stage,{recursive:true,force:true});}
