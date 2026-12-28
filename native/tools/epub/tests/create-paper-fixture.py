"""Deterministic, original synthetic multi-spread EPUB for Windows paper tests.

No external material or dependencies. Stored ZIP entries and a stored-deflate
PNG make the raw fixture byte-identical across Python/zlib/OS versions.
The reading text and RGB image pixels match the original renderer benchmark.
"""
from pathlib import Path
import hashlib
import struct
import sys
import zlib
from zipfile import ZipFile, ZipInfo, ZIP_STORED

def stored_zlib(data):
    out = bytearray(b'\x78\x01')
    for start in range(0, len(data), 65535):
        block = data[start:start + 65535]
        out.append(1 if start + len(block) == len(data) else 0)
        out.extend(struct.pack('<HH', len(block), len(block) ^ 0xffff))
        out.extend(block)
    out.extend(struct.pack('>I', zlib.adler32(data) & 0xffffffff))
    return bytes(out)

def artwork():
    w, h = 100, 60
    def chunk(k, d):
        return struct.pack('>I', len(d)) + k + d + struct.pack('>I', zlib.crc32(k+d) & 0xffffffff)
    rows = b''.join(b'\0' + b''.join(bytes((60+x, 110+y, 140+y)) for x in range(w)) for y in range(h))
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w,h,8,2,0,0,0))
            + chunk(b'IDAT', stored_zlib(rows)) + chunk(b'IEND', b''))

def xhtml(title, body):
    return ('<?xml version="1.0" encoding="UTF-8"?><html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="en" xml:lang="en"><head><title>'
            +title+'</title><style>h1{font-size:1.4em}p{margin:0 0 .8em}figure{margin:1em;text-align:center}img{width:120px;height:auto}span[role="doc-pagebreak"]{display:block;height:0}</style></head><body>'+body+'</body></html>')

PARAS = [
    "The small luminous window faces the garden. The gardener opens a blue notebook and records the shape of the branches, the sound of rain, and the changing color of the morning sky. Outside the quiet room, a bird rests on a stone and waits.",
    "Across the path the old wooden fence shelters a row of mint leaves. When the clouds lift, bright patches move across the grass. A kettle sits on the table, and the painter draws a careful line along the edge of a pale cup.",
    "Each observation becomes a new page in the notebook. The familiar objects seem different when the light changes: the silver leaves, the dark door, and the green hillside all make the little room feel more open. The page records these moments without hurry.",
]
GROUPS = [(1,10),(11,20),(21,31)]

def create(path):
    path.parent.mkdir(parents=True, exist_ok=True)
    items = ''.join(f'<item id="p{a}" href="p{a}.xhtml" media-type="application/xhtml+xml"/>' for a,b in GROUPS)
    spine = ''.join(f'<itemref idref="p{a}"/>' for a,b in GROUPS)
    navlist = ''.join(f'<li><a href="p{a}.xhtml#page-{n}">{n}</a></li>' for a,b in GROUPS for n in range(a,b+1))
    toc = ''.join(f'<li><a href="p{a}.xhtml">Notebook {a}</a></li>' for a,b in GROUPS)
    with ZipFile(path,'w') as z:
        def add(name, contents):
            info = ZipInfo(name, (2026,12,28,0,0,0))
            info.compress_type = ZIP_STORED
            info.create_system = 3
            info.external_attr = 0o600 << 16
            z.writestr(info, contents)
        add('mimetype','application/epub+zip')
        add('META-INF/container.xml','<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="EPUB/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
        add('EPUB/content.opf',f'<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">urn:uuid:c1009fa1-e1d0-4c1d-8a49-321ab7bb9999</dc:identifier><dc:title>Original Garden Notebook</dc:title><dc:creator>Original synthetic benchmark</dc:creator><dc:language>en</dc:language><meta property="dcterms:modified">2026-12-28T00:00:00Z</meta></metadata><manifest><item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/><item id="art" href="art.png" media-type="image/png"/>{items}</manifest><spine>{spine}</spine></package>')
        add('EPUB/nav.xhtml',xhtml('Contents','<nav epub:type="toc" id="toc"><h1>Contents</h1><ol>'+toc+'</ol></nav><nav epub:type="page-list"><h1>Pages</h1><ol>'+navlist+'</ol></nav>'))
        add('EPUB/art.png',artwork())
        for a,b in GROUPS:
            body = ''
            for n in range(a,b+1):
                body += f'<span id="page-{n}" role="doc-pagebreak" epub:type="pagebreak" aria-label="{n}"></span><h1>Notebook entry {n}</h1><p>Page {n}: {PARAS[0]}</p><p>{PARAS[1]}</p><p>{PARAS[2]}</p>'
                if n in (1,11,21):
                    body += '<figure><img src="art.png" alt="Original garden color diagram"/></figure>'
            add(f'EPUB/p{a}.xhtml',xhtml(f'Notebook {a}',body))
    return hashlib.sha256(path.read_bytes()).hexdigest(), path.stat().st_size

if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit('usage: create-paper-fixture.py OUTPUT.epub')
    digest, size = create(Path(sys.argv[1]))
    print(f'{digest} {size}')
