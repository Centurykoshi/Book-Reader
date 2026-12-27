"""Original synthetic 2-page PDF: prose plus genuine JPEG2000 raster.
No external art, photographs or books; requires Pillow with JPEG2000 support.
"""
from PIL import Image
from io import BytesIO
from pathlib import Path
p=Path(__file__).parent
im=Image.new('RGB',(64,64))
for y in range(64):
 for x in range(64):
  im.putpixel((x,y),((x*4+y*2)%256,(y*4+x*3)%256,(50+(x-y)**2)%256))
stream=BytesIO();im.save(stream,format='JPEG2000');jpx=stream.getvalue()
def line(x,y,s,size=12):
 return f'BT /F1 {size} Tf {x} {y} Td ({s}) Tj ET\n'.encode()
text=b''.join([line(72,730,'Chapter One',22),
 line(72,695,'The small luminous window faces the garden. Beyond its glass'),
 line(72,678,'the pale morning settles upon quiet leaves and waking flowers.'),
 line(72,661,'A serene breeze carries a few falling petals.'),
 line(72,626,'The painter opens a notebook and observes the changing light.'),
 line(72,609,'It takes time to notice the little things that make a day special.')])
draw=b'q 450 0 0 450 72 170 cm /Im1 Do Q'
def objstream(b):return f'<< /Length {len(b)} >>\nstream\n'.encode()+b+b'\nendstream'
objs=[b'<< /Type /Catalog /Pages 2 0 R >>',
 b'<< /Type /Pages /Kids [3 0 R 6 0 R] /Count 2 >>',
 b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
 b'<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
 objstream(text),
 b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /XObject << /Im1 8 0 R >> >> /Contents 7 0 R >>',
 objstream(draw),
 f'<< /Type /XObject /Subtype /Image /Width 64 /Height 64 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /JPXDecode /Length {len(jpx)} >>\nstream\n'.encode()+jpx+b'\nendstream']
data=bytearray(b'%PDF-1.5\n');offsets=[0]
for i,o in enumerate(objs,1):
 offsets.append(len(data));data.extend(f'{i} 0 obj\n'.encode()+o+b'\nendobj\n')
xref=len(data);data.extend(f'xref\n0 {len(offsets)}\n0000000000 65535 f \n'.encode())
for k in offsets[1:]:data.extend(f'{k:010} 00000 n \n'.encode())
data.extend(f'trailer\n<< /Size {len(offsets)} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n'.encode())
(p/'text-and-jpx.pdf').write_bytes(data)
