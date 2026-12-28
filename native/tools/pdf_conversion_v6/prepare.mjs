import fs from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
import {spawnSync} from 'node:child_process';
const here=path.dirname(fileURLToPath(import.meta.url));
process.chdir(here);
const digest=(b,algo='sha256')=>createHash(algo).update(b).digest('hex');
const source=JSON.parse(await fs.readFile('web-source-manifest.json','utf8'));
if(source.revision!=='english-scan-v6'||source.sourceRef!=='b42e5202fe7bad0c4623280a54d3b7c5933307fa'||source.files.length!==18)throw Error('Unexpected web source revision');
for(const f of source.files){const data=await fs.readFile(f.path);const hash=digest(Buffer.concat([Buffer.from('blob '+data.length+'\0'),data]),'sha1');if(hash!==f.sha)throw Error('Unexpected pinned web source '+f.path);}
const lock=JSON.parse(await fs.readFile('package-lock.json','utf8'));
const deps={'pdfjs-dist':'5.7.284','fflate':'0.8.4','prismjs':'1.30.0','esbuild':'0.28.2','tesseract.js':'6.0.1','tesseract.js-core':'6.0.0','@tesseract.js-data/eng':'1.0.0','wasm-feature-detect':'1.8.0','idb-keyval':'6.2.1'};
for(const [name,version] of Object.entries(deps)){
 const actual=JSON.parse(await fs.readFile(path.join('node_modules',name,'package.json'),'utf8'));
 if(actual.version!==version||lock.packages['node_modules/'+name]?.version!==version)throw Error('Unexpected dependency '+name);
}
if(lock.packages['node_modules/@sparticuz/chromium'])throw Error('Test-only Chromium must not be a package dependency');
const build=spawnSync(process.execPath,['build.mjs'],{cwd:here,stdio:'inherit'});
if(build.status!==0)throw Error('Native v6 generation failed');
const expected=JSON.parse(await fs.readFile('expected-assets.json','utf8'));
if(expected.revision!==source.revision||expected.sourceRef!==source.sourceRef)throw Error('Asset receipt revision mismatch');
// No remote asset names, arbitrary paths, or user-supplied target directory.
const allowed=/^(?:converter-v6\.html|ocr-manifest\.json|source-manifest\.json|NOTICE\.txt|ocr-v1\/(?:worker\.min\.js|tesseract-core-(?:simd-)?lstm\.wasm\.js|eng\.traineddata\.gz)|licenses\/[a-zA-Z0-9._-]+)$/;
const from=name=>name==='source-manifest.json'?'web-source-manifest.json':name==='NOTICE.txt'?'NOTICE.txt':name.startsWith('licenses/')?'notices/'+name.split('/').at(-1):'assets/'+name;
const assetsRoot=path.resolve(here,'../../assets'),target=path.join(assetsRoot,'pdf_conversion_v6');
async function ownedDirectory(dir){try{const info=await fs.lstat(dir);if(info.isSymbolicLink()||!info.isDirectory())throw Error('Invalid generated asset directory');}catch(error){if(error.code!=='ENOENT')throw error;await fs.mkdir(dir);}}
await ownedDirectory(assetsRoot);await ownedDirectory(target);
const required=['converter-v6.html','ocr-manifest.json','source-manifest.json','NOTICE.txt','ocr-v1/worker.min.js','ocr-v1/tesseract-core-lstm.wasm.js','ocr-v1/tesseract-core-simd-lstm.wasm.js','ocr-v1/eng.traineddata.gz','licenses/manifest.json'];
if(Object.keys(expected.assets).length!==19||required.some(name=>!Object.hasOwn(expected.assets,name)))throw Error('Incomplete expected v6 asset receipt');
let total=0;
for(const [name,receipt] of Object.entries(expected.assets)){
 if(!allowed.test(name))throw Error('Unexpected asset name');
 const raw=await fs.readFile(from(name));
 if(raw.length!==receipt.bytes||digest(raw)!==receipt.sha256)throw Error('Native generated asset differs: '+name);
 total+=raw.length;
 const output=path.join(target,...name.split('/'));
 await ownedDirectory(path.dirname(output));
 try{const old=await fs.lstat(output);if(old.isSymbolicLink()||!old.isFile())throw Error('Invalid generated asset target');}catch(error){if(error.code!=='ENOENT')throw error;}
 await fs.writeFile(output,raw);
}
if(total!==expected.rawBytes)throw Error('Unexpected asset size');
async function walk(dir,prefix=''){const names=[];for(const entry of await fs.readdir(dir,{withFileTypes:true})){
 if(entry.isSymbolicLink())throw Error('Unexpected asset symlink');
 if(entry.isDirectory())names.push(...await walk(path.join(dir,entry.name),prefix+entry.name+'/'));
 else names.push(prefix+entry.name);
 }return names;
}
const written=(await walk(target)).sort(),wanted=Object.keys(expected.assets).sort();
if(JSON.stringify(written)!==JSON.stringify(wanted))throw Error('Unexpected generated asset directory contents; do not package stale files');
for(const [name,receipt] of Object.entries(expected.assets)){
 const raw=await fs.readFile(path.join(target,...name.split('/')));
 if(raw.length!==receipt.bytes||digest(raw)!==receipt.sha256)throw Error('Staged asset differs: '+name);
}
console.log('Exact staged offline v6 assets',written.length,'raw bytes',total);
