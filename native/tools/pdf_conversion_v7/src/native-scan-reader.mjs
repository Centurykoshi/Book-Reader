import {offlineOcrOptions} from 'luma-v7-offline-ocr';
import {qualityScanReader} from './canvas-reader.mjs';
// Preserve the exact converter contract; its own original-image fallback
// remains untouched. The v7 converter limits this to one active OCR lane.
export function scanReader(signal){
 const reader=qualityScanReader(signal,offlineOcrOptions);
 return {async read(canvas){return (await reader.read(canvas))?.blocks??null;},close:()=>reader.close()};
}
