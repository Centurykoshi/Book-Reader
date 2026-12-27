"""Deterministic original PDF fixtures, no real user books."""
from pathlib import Path
root=Path(__file__).parent
def pdf(name, contents, image=None):
    resources='<< /Font << /F1 4 0 R >>'+(' /XObject << /Im1 6 0 R >>' if image else '')+' >>'
    objs=[b'<< /Type /Catalog /Pages 2 0 R >>',b'<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
          f'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources {resources} /Contents 5 0 R >>'.encode(),
          b'<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
          f'<< /Length {len(contents)} >>\nstream\n'.encode()+contents+b'\nendstream']
    if image:
        objs.append(f'<< /Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length {len(image)} >>\nstream\n'.encode()+image+b'\nendstream')
    data=bytearray(b'%PDF-1.4\n');offs=[0]
    for i,obj in enumerate(objs,1):
        offs.append(len(data));data.extend(f'{i} 0 obj\n'.encode()+obj+b'\nendobj\n')
    xref=len(data)
    data.extend(f'xref\n0 {len(offs)}\n0000000000 65535 f \n'.encode())
    for off in offs[1:]:data.extend(f'{off:010} 00000 n \n'.encode())
    data.extend(f'trailer\n<< /Size {len(offs)} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n'.encode())
    (root/name).write_bytes(data)
def two_pages(name, first, second):
    objs=[b'<< /Type /Catalog /Pages 2 0 R >>',
          b'<< /Type /Pages /Kids [3 0 R 6 0 R] /Count 2 >>',
          b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
          b'<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
          f'<< /Length {len(first)} >>\nstream\n'.encode()+first+b'\nendstream',
          b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 7 0 R >>',
          f'<< /Length {len(second)} >>\nstream\n'.encode()+second+b'\nendstream']
    data=bytearray(b'%PDF-1.4\n');offs=[0]
    for i,obj in enumerate(objs,1):
        offs.append(len(data));data.extend(f'{i} 0 obj\n'.encode()+obj+b'\nendobj\n')
    xref=len(data)
    data.extend(f'xref\n0 {len(offs)}\n0000000000 65535 f \n'.encode())
    for off in offs[1:]:data.extend(f'{off:010} 00000 n \n'.encode())
    data.extend(f'trailer\n<< /Size {len(offs)} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n'.encode())
    (root/name).write_bytes(data)
def line(x,y,s,size=12):
    return f'BT /F1 {size} Tf {x} {y} Td ({s}) Tj ET\n'.encode()
prose=[line(72,730,'Chapter One',22),line(72,695,'The small luminous window faces the garden. Beyond its glass'),
       line(72,678,'the pale morning settles upon quiet leaves and waking flowers.'),
       line(72,661,'A serene breeze carries a few falling petals.'),line(72,626,'The painter opens a notebook and observes the changing light.'),
       line(72,609,'It takes time to notice the little things that make a day special.')]
pdf('prose.pdf',b''.join(prose))
second=[line(72,730,'Chapter Two',22),
 line(72,695,'The open window reveals a long-'),
 line(72,678,'term change in the way the painter studies the moving shadows.'),
 line(72,661,'The notebook holds observations that will become a new painting.'),
 line(88,626,'Indented text begins a separate paragraph about luminous colors.'),
 line(72,609,'The artist continues until the garden is filled with sun.')]
two_pages('two-prose.pdf',b''.join(prose),b''.join(second))
cols=[]
for i in range(6):
    cols.extend([line(52,710-i*17,f'Left column line {i+1} has text.'),line(330,710-i*17,f'Right column line {i+1} has text.')])
pdf('columns.pdf',b''.join(cols))
formatting=[
 line(245,755,'Chapter Three',21),
 line(40,720,'The morning colors are changing across the whole garden.'),
 line(40,703,'The painter studies them from the window of the studio.'),
 line(60,670,'A sketch records the first pale shades upon the leaves.'),
 line(40,653,'The ordinary book keeps the memory of the quiet day.'),
 line(85,620,'"A little detail can change the whole picture'),
 line(85,603,'when the artist pays close attention."'),
 line(58,570,'1. Collect a few colors for the painting.'),
 line(75,553,'and observe them in the ordinary room.'),
 line(58,536,'2. Draw the shape of the leaves.'),
 line(214,500,'Figure 1: Morning colors',9),
 line(40,465,'The final painting is an observation of the passing light.'),
 line(40,448,'The colors become warmer as the day goes on in the garden.')]
pdf('formatting.pdf',b''.join(formatting))
pdf('image.pdf',b'q 450 0 0 480 72 160 cm /Im1 Do Q',bytes([210,120,80,80,120,210,80,160,80,245,230,180]))
pdf('mixed.pdf',b''.join(prose)+b'q 100 0 0 90 72 460 cm /Im1 Do Q',bytes([210,120,80,80,120,210,80,160,80,245,230,180]))
(root/'broken.pdf').write_bytes(b'%PDF-1.4\ntruncated')
