import { createRequire } from 'node:module';
import {dirname,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
const localRequire=createRequire(import.meta.url);
const req=(()=>{try{localRequire.resolve('jszip');return localRequire;}catch{return createRequire(resolve(dirname(fileURLToPath(import.meta.url)),'../../../../package.json'));}})();
const JSZip=req('jszip');
export async function epub({pathTraversal=false,fixed=false}={}){
  const zip=new JSZip();
  zip.file('mimetype','application/epub+zip',{compression:'STORE'});
  zip.file('META-INF/container.xml','<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>');
  zip.file('OEBPS/content.opf',`<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid" prefix="rendition: http://www.idpf.org/vocab/rendition/#"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="uid">urn:uuid:fixture-native-epub</dc:identifier><dc:title>Local synthetic fixture</dc:title><dc:language>en</dc:language>${fixed?'<meta property="rendition:layout">pre-paginated</meta>':''}</metadata><manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/><item id="one" href="one.xhtml" media-type="application/xhtml+xml"/><item id="two" href="two.xhtml" media-type="application/xhtml+xml"/><item id="three" href="three.xhtml" media-type="application/xhtml+xml"/><item id="css" href="local.css" media-type="text/css"/><item id="png" href="image.png" media-type="image/png"/></manifest><spine><itemref idref="one"/><itemref idref="two"/><itemref idref="three"/></spine></package>`);
  zip.file('OEBPS/nav.xhtml','<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body><nav epub:type="toc"><ol><li><a href="one.xhtml">First</a></li><li><a href="two.xhtml">Second</a></li><li><a href="three.xhtml">Third</a></li></ol></nav></body></html>');
  const x=(title,body)=>`<html xmlns="http://www.w3.org/1999/xhtml"><head><title>${title}</title><meta name="viewport" content="width=700,height=900"/><link rel="stylesheet" href="local.css"/><style>@import url('https://epub.invalid/remote.css'); body{background-image:url('https://epub.invalid/bg.png')}</style></head><body><h1>${title}</h1>${body}</body></html>`;
  const attack=`<p id="selectme">Actual selectable local EPUB words.</p><script>parent.__epubAttack=true; parent.flutter_inappwebview.callHandler('lumaEpubEvent',{type:'attack'});</script><img src="https://epub.invalid/remote.png" onerror="parent.__epubAttack=true" alt="blocked remote"/><iframe src="https://epub.invalid/frame"></iframe><a id="external" href="https://epub.invalid/link" target="_blank">Remote link</a><a href="file:///etc/passwd">file blocked</a><a href="two.xhtml" id="toNext">Next chapter</a><img id="localimage" src="image.png" alt="local image"/>`;
  zip.file('OEBPS/one.xhtml',x('First chapter',attack+(fixed?'':'<p>Readable paragraph. A story on a warm page.</p>'.repeat(45))));
  zip.file('OEBPS/two.xhtml',x('Second chapter','<p>Text on the second local chapter.</p>'.repeat(fixed?1:50)));
  zip.file('OEBPS/three.xhtml',x('Third chapter','<p>Final local chapter.</p>'.repeat(3)));
  zip.file('OEBPS/local.css',"body{color:#000} p{font-weight:400} @import url('https://epub.invalid/imported.css');");
  zip.file('OEBPS/image.png',Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO2+G5cAAAAASUVORK5CYII=','base64'));
  if(pathTraversal)zip.file('../evil.txt','bad path');
  return zip.generateAsync({type:'nodebuffer',compression:'DEFLATE'});
}
