import fs from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
import {spawnSync} from 'node:child_process';
const here=path.dirname(fileURLToPath(import.meta.url)),hash=b=>createHash('sha256').update(b).digest('hex');
const expected=JSON.parse(await fs.readFile(path.join(here,'diagnostic-candidate.json'),'utf8')),names=['converter-v7.html','revision-manifest.json'];
if(expected.schema!==1||expected.revision!=='english-scan-v7'||expected.parentRevision!=='english-scan-v6'||expected.sourceRef!=='b42e5202fe7bad0c4623280a54d3b7c5933307fa'||Object.keys(expected.assets).sort().join(',')!==names.sort().join(','))throw Error('Unexpected v7 asset receipt');
const build=spawnSync(process.execPath,[path.join(here,'build.mjs')],{cwd:here,stdio:'inherit'});
if(build.status!==0)throw Error('Exact v7 build failed');
const root=path.resolve(here,'../../assets'),target=path.join(root,'pdf_conversion_v7');
async function dir(file){try{const s=await fs.lstat(file);if(!s.isDirectory()||s.isSymbolicLink())throw Error('Unsafe generated asset directory');}catch(e){if(e.code!=='ENOENT')throw e;await fs.mkdir(file);}}
async function check(file,receipt){const s=await fs.lstat(file);if(s.isSymbolicLink()||!s.isFile()||s.size!==receipt.bytes)throw Error('Unexpected generated asset length/type');const b=await fs.readFile(file);if(hash(b)!==receipt.sha256)throw Error('Generated v7 asset digest differs');return b;}
await dir(root);await dir(target);let total=0;
for(const name of names){const receipt=expected.assets[name],raw=await check(path.join(here,'assets',name),receipt),to=path.join(target,name);try{const s=await fs.lstat(to);if(!s.isFile()||s.isSymbolicLink())throw Error('Unsafe staged asset');}catch(e){if(e.code!=='ENOENT')throw e;}await fs.writeFile(to,raw);await check(to,receipt);total+=raw.length;}
if(total!==expected.rawBytes||(await fs.readdir(target)).sort().join(',')!==names.join(','))throw Error('Unexpected v7 asset files; do not package stale output');
console.log('Exact staged v7 assets',names.length,'raw bytes',total,'zero duplicate OCR binaries');
