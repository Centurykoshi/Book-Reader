"""Build original synthetic raster-only PDF, lossless image XObjects."""
from pathlib import Path
from PIL import Image
import json, zlib, hashlib, shutil
HERE=Path(__file__).resolve().parent
records=[]
for folder in ('fixtures','holdout'):
    for f in json.loads((HERE/folder/'manifest.json').read_text()):
        records.append({**f,'folder':folder})
objs=[None,None]
def add(x):objs.append(x);return len(objs)
pages=[]
for f in records:
    src=HERE/f['folder']/(f['name']+'.png')
    with Image.open(src) as img:
        color='/DeviceGray' if img.mode=='L' else '/DeviceRGB'
        i=img.convert('L' if img.mode=='L' else 'RGB')
        w,h=i.size; pixels=i.tobytes();stream=zlib.compress(pixels,6)
        f['width']=w;f['height']=h;f['rgbSha256']=hashlib.sha256(i.convert('RGB').tobytes()).hexdigest()
    im=add(f'<< /Type /XObject /Subtype /Image /Width {w} /Height {h} /ColorSpace {color} /BitsPerComponent 8 /Filter /FlateDecode /Length {len(stream)} >>\nstream\n'.encode()+stream+b'\nendstream')
    content=f'q {w} 0 0 {h} 0 0 cm /Im0 Do Q\n'.encode()
    c=add(f'<< /Length {len(content)} >>\nstream\n'.encode()+content+b'endstream')
    p=add(f'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {w} {h}] /Resources << /XObject << /Im0 {im} 0 R >> >> /Contents {c} 0 R >>'.encode());pages.append(p)
objs[0]=b'<< /Type /Catalog /Pages 2 0 R >>'
objs[1]=(f'<< /Type /Pages /Count {len(pages)} /Kids ['+' '.join(f'{n} 0 R' for n in pages)+'] >>').encode()
pdf=bytearray(b'%PDF-1.4\n%\xe2\xe3\xcf\xd3\n'); offsets=[0]
for i,o in enumerate(objs,1):
    offsets.append(len(pdf));pdf+=f'{i} 0 obj\n'.encode()+o+b'\nendobj\n'
xref=len(pdf);pdf+=f'xref\n0 {len(offsets)}\n0000000000 65535 f \n'.encode()
for off in offsets[1:]:pdf+=f'{off:010d} 00000 n \n'.encode()
pdf+=f'trailer\n<< /Size {len(offsets)} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n'.encode()
assert len(pdf)<10*1024*1024,'Fixture must stay in exact lossless fallback budget'
(HERE/'fixtures'/'original-scan20.pdf').write_bytes(pdf)
(HERE/'fixtures'/'original-scan20.json').write_text(json.dumps(records,indent=2,ensure_ascii=False)+'\n')
print('Original authored scans embedded losslessly',len(records),'pages',len(pdf),'bytes',hashlib.sha256(pdf).hexdigest())
