import { readdir, writeFile } from 'node:fs/promises';
if(process.env.VITE_BOOK_QA==='1')process.exit(0);
const assets=await readdir('dist/assets');
const codecs=await readdir('dist/pdf-codecs');
const tag=assets.find(s=>/^index-.*\.css$/.test(s))+'-'+assets.find(s=>/^index-.*\.js$/.test(s));
const files=['/','/mark.svg','/manifest.webmanifest',...assets.map(p=>'/assets/'+p),...codecs.map(p=>'/pdf-codecs/'+p)];
await writeFile('dist/reader-worker.js',`const version=${JSON.stringify('book-reader-app-'+tag)};const files=${JSON.stringify(files)};
self.addEventListener('install', e=>e.waitUntil((async()=>{const cache=await caches.open(version);await cache.addAll(files);await self.skipWaiting()})()));
self.addEventListener('activate',e=>e.waitUntil((async()=>{const keys=await caches.keys();await Promise.all(keys.filter(s=>s.startsWith('book-reader-app-')&&s!==version).map(s=>caches.delete(s)));await self.clients.claim()})()));
self.addEventListener('fetch',e=>{const req=e.request;const url=new URL(req.url);
 if(req.method!=='GET'||url.origin!==self.location.origin)return;
 if(req.mode==='navigate'){e.respondWith((async()=>{try {return await fetch(req)}catch{const cached=await (await caches.open(version)).match('/');if(cached)return cached;throw Error('Book Reader is not cached')}})());return}
 if(files.includes(url.pathname)&&url.pathname!=='/')e.respondWith((async()=>{const c=await caches.open(version);const saved=await c.match(url.pathname);return saved??fetch(req)})());
});
`);
