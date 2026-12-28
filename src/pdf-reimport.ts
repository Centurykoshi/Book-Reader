import {assertConverting,whileConverting} from './epub-abort';
import type {Book} from './store';

// Bump only for a meaningful new PDF-to-EPUB conversion revision, not site UI changes.
export const pdfConversionRevision='english-scan-v6-layout2';
export const isPdfCopyKey=(key:string)=>/^pdf-epub-v1:[a-f0-9]{64}$/u.test(key);

type ShelfCopy=Pick<Book,'id'|'ext'|'pdfSourceKey'|'pdfConversionRevision'|'pdfOriginalLibraryId'>;
export function pdfCopyShelfBadges(books:readonly ShelfCopy[]){
  const ids=new Map(books.map(b=>[b.id,b]));
  const roles=new Map<string,'Improved'|'Saved copy'>();
  for(const b of books){
    if(b.ext!=='epub'||!b.pdfConversionRevision||!b.pdfSourceKey||b.pdfSourceKey===b.id||
      !isPdfCopyKey(b.id)||!isPdfCopyKey(b.pdfSourceKey))continue;
    roles.set(b.id,'Improved');
    const saved=ids.get(b.pdfSourceKey)??(b.pdfOriginalLibraryId?ids.get(b.pdfOriginalLibraryId):undefined);
    if(saved&&saved.id!==b.id&&['pdf','epub'].includes(saved.ext)&&!roles.has(saved.id))roles.set(saved.id,'Saved copy');
  }
  return roles;
}

export async function improvedPdfCopyKey(sourceKey:string,signal:AbortSignal){
  if(!isPdfCopyKey(sourceKey))throw Error('Could not identify this PDF.');
  // A separate local identity namespace with the same proven chunk-store schema.
  const bytes=new TextEncoder().encode('luma:improved-pdf-copy\0'+pdfConversionRevision+'\0'+sourceKey);
  const digest=await whileConverting(signal,()=>crypto.subtle.digest('SHA-256',bytes));
  return 'pdf-epub-v1:'+Array.from(new Uint8Array(digest),b=>b.toString(16).padStart(2,'0')).join('');
}
export type PdfChoice='saved'|'improved'|'cancel';
type CopyOptions={sourceKey:string;improvedKey:string;saved?:Book;improved?:Book;legacySourceId?:string};
type ChoiceOptions={saved:Book;improved?:Book;canCreate:boolean};
export type PdfSourcePlan={kind:'cancel'}|{kind:'open';id:string}|{
  kind:'create';id:string;sourceKey:string;improved:boolean;legacySourceId?:string;
};
const canCreate=(options:CopyOptions)=>!!options.saved&&options.saved.pdfConversionRevision!==pdfConversionRevision;
export async function inspectPdfCopy(
  sourceKey:string,signal:AbortSignal,read:(id:string)=>Promise<Book|undefined>,
  findLegacy:()=>Promise<Book|undefined>,
):Promise<CopyOptions>{
  const improvedKey=await improvedPdfCopyKey(sourceKey,signal);
  const [canonical,copy]=await whileConverting(signal,()=>Promise.all([read(sourceKey),read(improvedKey)]));
  // Only a row produced for these exact source bytes/revision can count as the improved copy.
  const improved=copy?.ext==='epub'&&copy.pdfSourceKey===sourceKey&&copy.pdfConversionRevision===pdfConversionRevision?copy:undefined;
  const legacy=canonical?undefined:await whileConverting(signal,findLegacy);
  const saved=canonical??legacy??improved;
  return {sourceKey,improvedKey,saved,improved:saved?.id===improvedKey?undefined:improved,
    legacySourceId:legacy?.id??canonical?.pdfOriginalLibraryId??improved?.pdfOriginalLibraryId};
}
export async function decidePdfCopy(
  options:CopyOptions,signal:AbortSignal,ask:(view:ChoiceOptions)=>Promise<PdfChoice>,
):Promise<PdfSourcePlan>{
  assertConverting(signal);
  const fresh={kind:'create' as const,id:options.sourceKey,sourceKey:options.sourceKey,improved:false};
  if(!options.saved)return fresh;
  const create=canCreate(options);
  const answer=await whileConverting(signal,()=>ask({saved:options.saved!,improved:options.improved,canCreate:create}));
  switch(answer){
    case 'saved': return {kind:'open',id:options.saved.id};
    case 'improved':
      if(options.improved)return {kind:'open',id:options.improved.id};
      if(create)return {kind:'create',id:options.improvedKey,sourceKey:options.sourceKey,improved:true,
        legacySourceId:options.legacySourceId};
  }
  return {kind:'cancel'};
}
