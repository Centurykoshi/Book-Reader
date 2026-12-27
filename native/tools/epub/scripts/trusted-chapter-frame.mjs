/** Exact local reader only: file:// blob iframe navigation loses usable same
 * origin on Windows Chromium. A sandboxed srcdoc inherits the trusted parent
 * document's origin. The input was sanitized in reader-entry and receives
 * its strict CSP and an engine marker after all authored meta tags are removed.
 * No arbitrary file/network URL and no script permission is enabled. */
export async function loadTrustedChapterFrame(iframe,src,onLoad){
 if(typeof src!=='string'||!src.startsWith('blob:')||iframe.getAttribute('sandbox')!=='allow-same-origin')throw Error('Untrusted chapter transport');
 const response=await fetch(src);
 if(!response.ok)throw Error('Local chapter unavailable');
 const html=await response.text();
 if(!html.includes('<meta name="luma-native-chapter" content="1">'))throw Error('Unvalidated chapter transport');
 return new Promise((resolve,reject)=>{
  let finished=false;
  const cleanup=()=>{clearTimeout(deadline);iframe.removeEventListener('load',loaded);};
  const complete=(error,value)=>{if(finished)return;finished=true;cleanup();error?reject(error):resolve(value);};
  const loaded=()=>{
   try{
    const doc=iframe.contentDocument;
    // A newly appended iframe may report its initial about:blank before
    // srcdoc. Never accept that phantom document as an actual chapter.
    if(doc?.URL==='about:blank')return;
    if(!doc||doc.URL!=='about:srcdoc'||!doc.head||!doc.body||!doc.querySelector('meta[name="luma-native-chapter"][content="1"]'))throw Error('Inert chapter document unavailable');
    complete(null,onLoad(doc));
   }catch(e){complete(e);}
  };
  const deadline=setTimeout(()=>complete(Error('Local chapter frame did not load')),15000);
  iframe.addEventListener('load',loaded);
  // The entire sanitized HTML document already has strict section CSP.
  // srcdoc avoids an opaque-origin blob navigation; sandbox is unchanged.
  iframe.srcdoc=html;
 });
}
