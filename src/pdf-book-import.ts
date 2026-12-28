import {whileConverting} from './epub-abort';

// Identity without keeping a second copy of the source. Digest fixed-size
// chunks on-device to avoid allocating another full-size PDF on a phone.
export async function importedPdfId(file:Blob,signal:AbortSignal){
  const chunk=4*1024*1024;
  const digests=new Uint8Array(8+32*Math.ceil(file.size/chunk));
  new DataView(digests.buffer).setBigUint64(0,BigInt(file.size));
  for(let start=0,index=8;start<file.size;start+=chunk,index+=32){
    const data=await whileConverting(signal,()=>file.slice(start,start+chunk).arrayBuffer());
    const digest=await whileConverting(signal,()=>crypto.subtle.digest('SHA-256',data));
    digests.set(new Uint8Array(digest),index);
  }
  const id=await whileConverting(signal,()=>crypto.subtle.digest('SHA-256',digests));
  return 'pdf-epub-v1:'+Array.from(new Uint8Array(id),n=>n.toString(16).padStart(2,'0')).join('');
}
export async function makeImportedBook(file:File,id:string,signal:AbortSignal,report:(n:number,total:number,phase:string)=>void=()=>{},preview?:(doc:import('pdfjs-dist').PDFDocumentProxy)=>void,publish?:import('./pdf-to-epub').PublishSection,resume?:import('./pdf-to-epub').SavedSection){
  const {convertOriginal,OriginalOnly}=await whileConverting(signal,()=>import('./pdf-to-epub'));
  try{
    const {blob}=await whileConverting(signal,()=>convertOriginal(file,id,file.name,signal,report,preview,publish,resume));
    return new File([blob],file.name.replace(/\.pdf$/i,'')+'.epub',{type:'application/epub+zip'});
  }catch(error){
    if(signal.aborted)throw error;
    if(error instanceof OriginalOnly){
      if(/budget/iu.test(error.message))
        throw Error('This book is too large or complex for this browser. No book was added.');
      if(/allow text copying/iu.test(error.message))
        throw Error('This file restricts copying its text. No book was added.');
    }
    if(error instanceof Error&&error.name==='PasswordException')throw Error('This file is password-protected. No book was added.');
    throw error instanceof Error?error:Error('The converter could not read this book.');
  }
}
