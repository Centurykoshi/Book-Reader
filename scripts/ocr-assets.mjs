import {mkdir,copyFile} from 'node:fs/promises';
const path='public/ocr-v1';
await mkdir(path,{recursive:true});
for(const file of [
  'tesseract.js/dist/worker.min.js',
  'tesseract.js-core/tesseract-core-lstm.wasm.js',
  'tesseract.js-core/tesseract-core-simd-lstm.wasm.js',
  '@tesseract.js-data/eng/4.0.0_best_int/eng.traineddata.gz'
])await copyFile('node_modules/'+file,path+'/'+file.split('/').pop());
if(process.env.VERCEL_ENV==='preview')await import('../tests/ocr-smoke.mjs');
if(process.env.VERCEL_ENV==='preview')await import('../tests/progressive.mjs');
