from PIL import Image, ImageDraw, ImageFont
import zlib, pathlib, random
D=pathlib.Path('tests/fixtures');D.mkdir(exist_ok=True,parents=True)
textlines=[
'The small luminous window faces the garden.',
'The quiet road curves past the old stone wall.',
'She opened her notebook beside the morning light.',
'The reader paused to record a thoughtful observation.',
'Their conversation continued long after the rain.',
'Each page held a carefully written new idea.',
'At last the familiar path led toward the town.'
]
def image(kind):
 im=Image.new('RGB',(1200,1600),'white');d=ImageDraw.Draw(im)
 if kind=='scan':
  font=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf',39)
  for k,line in enumerate(textlines): d.text((98,180+k*71),line,font=font,fill='black')
 else:
  for k in range(7):
   d.rectangle((70+k*82,130+k*121,1080-k*55,360+k*147),fill=((k*63)%255,(k*127)%255,(k*31)%255))
 return zlib.compress(im.tobytes(),9)
def write(name,pages,pad=0):
 objs=[b'<< /Type /Catalog /Pages 2 0 R >>',None,b'<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>']
 def add(x):objs.append(x);return len(objs)
 def stream(data,attrs=b''):return b'<< /Length '+str(len(data)).encode()+b' '+attrs+b' >>\nstream\n'+data+b'\nendstream'
 ids=[]
 for k,kind in enumerate(pages,1):
  if kind=='text':
   rows=[f'Page {k}: '+textlines[0]]+textlines[1:]
   s='BT /F1 13 Tf 60 735 Td 18 TL '+' T* '.join('('+t+') Tj' for t in rows)+' ET'
   content=add(stream(s.encode()));resources=b'<< /Font << /F1 3 0 R >> >>'
  else:
   im=add(stream(image(kind),b'/Type /XObject /Subtype /Image /Width 1200 /Height 1600 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode'))
   content=add(stream(b'q 540 0 0 720 36 36 cm /Im1 Do Q'));resources=f'<< /XObject << /Im1 {im} 0 R >> >>'.encode()
  ids.append(add(b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources '+resources+f' /Contents {content} 0 R >>'.encode()))
 if pad:add(stream(b'X'*pad))
 objs[1]=b'<< /Type /Pages /Count '+str(len(ids)).encode()+b' /Kids ['+b' '.join(f'{x} 0 R'.encode() for x in ids)+b'] >>'
 out=bytearray(b'%PDF-1.4\n');offsets=[0]
 for i,o in enumerate(objs,1):
  offsets.append(len(out));out+=f'{i} 0 obj\n'.encode()+o+b'\nendobj\n'
 xref=len(out);out+=f'xref\n0 {len(offsets)}\n0000000000 65535 f \n'.encode()
 for off in offsets[1:]:out+=f'{off:010d} 00000 n \n'.encode()
 out+=f'trailer\n<< /Size {len(offsets)} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n'.encode()
 (D/name).write_bytes(out)
write('scan.pdf',['scan'])
write('mixed.pdf',['text','scan','art'])
write('large-mixed.pdf',['text','art'],pad=10_200_000)
write('long31.pdf',['text']*31)
write('short29.pdf',['text']*29)
write('short30.pdf',['text']*30)

write('long-mixed31.pdf',['scan','art']+['text']*29)

# Use the existing repository-owned synthetic formatting fixture if needed.
import shutil
formatting=D/'formatting.pdf'
if not formatting.exists():
 source=pathlib.Path('../../test/fixtures/reflow/formatting.pdf')
 if not source.is_file():raise RuntimeError('Missing repository synthetic formatting fixture')
 shutil.copyfile(source,formatting)
