#!/usr/bin/env python3
"""Generate tiny original offline reader test files. No network or third-party assets."""
import hashlib, io, json, zipfile
from pathlib import Path
ROOT=Path(__file__).parent
def epub(alt=False):
    f=io.BytesIO()
    prefix='<?xml version="1.0" encoding="UTF-8"?>'
    items={'mimetype':'application/epub+zip',
      'META-INF/container.xml':prefix+'<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="EPUB/package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
      'EPUB/package.opf':prefix+'''<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="uid">urn:uuid:73424150-6cba-476b-a512-3e5c424304aa</dc:identifier><dc:title>The Little Window</dc:title><dc:creator>Luma test fixture</dc:creator><dc:language>en</dc:language><meta property="dcterms:modified">2026-01-01T00:00:00Z</meta></metadata><manifest><item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/><item id="c1" href="one.xhtml" media-type="application/xhtml+xml"/><item id="c2" href="two.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c1"/><itemref idref="c2"/></spine></package>''',
      'EPUB/nav.xhtml':prefix+'''<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="en"><head><title>Contents</title></head><body><nav epub:type="toc"><h1>Contents</h1><ol><li><a href="one.xhtml">The sill</a></li><li><a href="two.xhtml">The lamp</a></li></ol></nav></body></html>'''}
    for filename,title,body in [('one','The sill',"Reader’s notes: the windowsill was serene. A paper boat rested beside the ink."),('two','The lamp',("A luminous amber lamp" if alt else "A luminous white lamp")+" lit the table. The notebook read: <span lang=\"hi\">उजाला</span>.")]:
        items['EPUB/'+filename+'.xhtml']=prefix+'<html xmlns="http://www.w3.org/1999/xhtml" lang="en"><head><title>'+title+'</title></head><body><h1>'+title+'</h1><p>'+body+'</p></body></html>'
    with zipfile.ZipFile(f,'w') as z:
        for name,data in items.items():
            info=zipfile.ZipInfo(name,date_time=(2026,1,1,0,0,0));info.compress_type=zipfile.ZIP_STORED if name=='mimetype' else zipfile.ZIP_DEFLATED
            info.external_attr=0o644<<16;z.writestr(info,data.encode())
    return f.getvalue()
def pdf(alt=False):
    def stream(txt): return b'<< /Length '+str(len(txt)).encode()+b' >>\nstream\n'+txt+b'\nendstream'
    objects=[b'<< /Type /Catalog /Pages 2 0 R >>',b'<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>']
    for n in (6,7): objects.append(f'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 420 595] /Resources << /Font << /F1 5 0 R >> >> /Contents {n} 0 R >>'.encode())
    objects.append(b'<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>')
    for name,color,desc in [('The sill','0.75 0.23 0.17','A serene windowsill.'),('The lamp','0.10 0.41 0.59','A luminous '+('amber' if alt else 'white')+' lamp.')]:
        objects.append(stream(f'q {color} rg 36 460 48 32 re f Q\nBT /F1 20 Tf 36 540 Td ({name}) Tj 0 -32 Td /F1 12 Tf ({desc}) Tj ET'.encode()))
    out=bytearray(b'%PDF-1.4\n%\xe2\xe3\xcf\xd3\n'); ofs=[0]
    for n,obj in enumerate(objects,1):
        ofs.append(len(out));out.extend(f'{n} 0 obj\n'.encode()+obj+b'\nendobj\n')
    xref=len(out);out.extend(f'xref\n0 {len(ofs)}\n0000000000 65535 f \n'.encode())
    for off in ofs[1:]:out.extend(f'{off:010} 00000 n \n'.encode())
    out.extend(f'trailer\n<< /Size {len(ofs)} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n'.encode());return bytes(out)
def write():
    payloads={}
    for ext,gen in [('epub',epub),('pdf',pdf)]:
        same=gen(); diff=gen(True)
        assert same!=diff
        for n,p in [('original/little-window.',same),('renamed/renamed-local-copy.',same),('altered/little-window.',diff)]:payloads[n+ext]=p
    payloads.update({'broken/truncated.epub':b'PK\x03\x04truncated','broken/invalid.pdf':b'%PDF-1.4\ntruncated'})
    manifest={}
    for key,v in payloads.items():
        path=ROOT/key;path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(v)
        manifest[key]={'bytes':len(v),'sha256':hashlib.sha256(v).hexdigest()}
    (ROOT/'expected.json').write_text(json.dumps(manifest,sort_keys=True,indent=2)+'\n')
if __name__=='__main__': write()
