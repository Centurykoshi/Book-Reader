import fs from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
const tool=path.dirname(fileURLToPath(import.meta.url));
export async function prepareSources(){
 const root=process.env.LUMA_WEB_SOURCE_ROOT||path.resolve(tool,'../../..');
 const manifest=JSON.parse(await fs.readFile(path.join(tool,'web-source-manifest.json'),'utf8'));
 for(const item of manifest.files){
  if(!/^src\/[a-zA-Z0-9.-]+\.ts$/.test(item.path))throw Error('Invalid source manifest path');
  let data=await fs.readFile(path.join(root,item.path));
  const gitBlob=b=>createHash('sha1').update('blob '+b.length+'\0').update(b).digest('hex');
  // Hosted Windows checkout may use CRLF. Only accept canonical LF bytes
  // when their full Git hash matches the exact source object.
  if(gitBlob(data)!==item.sha)data=Buffer.from(data.toString('utf8').replace(/\r\n/g,'\n'));
  if(gitBlob(data)!==item.sha)throw Error('Exact b579b743 source changed: '+item.path);
  const target=path.join(tool,item.path);
  await fs.mkdir(path.dirname(target),{recursive:true});
  await fs.writeFile(target,data);
 }
 console.log('Verified all '+manifest.files.length+' original web Git blobs at '+manifest.ref);
 return manifest;
}
