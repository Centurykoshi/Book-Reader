import type {PDFDataRangeTransport} from 'pdfjs-dist/legacy/build/pdf.mjs';

/** A local Blob reader. A document/worker can fetch only the PDF byte ranges
 * needed by the thumbnail; there is no whole-file copy and no remote URL. */
export function localPdfRange(Transport:typeof PDFDataRangeTransport, file:Blob, fail:()=>void){
  class Local extends Transport {
    private stopped=false;
    constructor(){super(file.size,new Uint8Array(0),true);}
    override requestDataRange(begin:number,end:number){
      if(this.stopped)return;
      if(!Number.isSafeInteger(begin)||!Number.isSafeInteger(end)||begin<0||end<=begin||end>file.size){
        this.stopped=true;fail();return;
      }
      void file.slice(begin,end).arrayBuffer().then(buffer=>{
        if(this.stopped)return;
        if(buffer.byteLength!==end-begin){this.stopped=true;fail();return;}
        this.onDataRange(begin,new Uint8Array(buffer));
      }).catch(()=>{
        if(!this.stopped){this.stopped=true;fail();}
      });
    }
    override abort(){this.stopped=true;}
  }
  return new Local();
}
