"""Read-only validation of an actual fresh hosted native conversion, never a user book."""
from __future__ import annotations
import argparse, hashlib, json, struct, zipfile
from pathlib import Path, PurePosixPath
from xml.etree import ElementTree as ET

RAW='375beb5f1e85e42635d905c06cc5f9892fd4237fa6dafe109176147253e06c55'
REV='prose-dialogue-v3'
SOURCE_BYTES=1042
TEXT_MARKERS=('The small luminous window faces the garden','The painter opens a notebook')

def digest(path):
    with path.open('rb') as f: return hashlib.file_digest(f,'sha256').hexdigest()

def verify(app:Path,fixture:Path,started_ms:int):
    if fixture.stat().st_size!=SOURCE_BYTES or digest(fixture)!=RAW:
        raise ValueError('Not the exact public synthetic prose smoke fixture')
    source=app/'books'/f'{RAW}.pdf'
    cache=app/'guest-conversion'/'derived-pdf-v1'
    stem=f'{RAW}-{REV}';receipt=cache/f'{stem}.json';epub=cache/f'{stem}.epub'
    for p in (source,receipt,epub):
        if not p.is_file() or p.is_symlink() or app.resolve() not in p.resolve().parents:
            raise ValueError('Missing or unexpected native conversion artifact: '+p.name)
        if p.stat().st_mtime_ns//1_000_000 < started_ms-1500:
            raise ValueError('Artifact not written by fresh native launch: '+p.name)
    if source.stat().st_size!=SOURCE_BYTES or digest(source)!=RAW:
        raise ValueError('Saved raw PDF differs from synthetic fixture')
    # Same exact importedPdfId algorithm used by shared web/native recipe.
    data=source.read_bytes()
    hashed=struct.pack('>Q',len(data))+b''.join(hashlib.sha256(data[i:i+4*1024*1024]).digest() for i in range(0,len(data),4*1024*1024))
    expected_web='pdf-epub-v1:'+hashlib.sha256(hashed).hexdigest()
    if receipt.stat().st_size>8192:raise ValueError('Unexpectedly large conversion receipt')
    meta=json.loads(receipt.read_text(encoding='utf-8'))
    if set(meta)!= {'sourceId','webId','revision','bytes','pages','fixed','sha256'}:
        raise ValueError('Unexpected conversion receipt schema')
    if meta['sourceId']!=RAW or meta['webId']!=expected_web or meta['revision']!=REV:
        raise ValueError('Raw identity/web recipe/revision mismatch')
    if any(type(meta[x]) is not int for x in ('bytes','pages','fixed')) or meta['pages']!=1 or meta['fixed']!=0:
        raise ValueError('Synthetic prose should be one reflowed page, no fixed pages')
    if not 80<meta['bytes']<=128*1024*1024 or epub.stat().st_size!=meta['bytes'] or digest(epub)!=meta['sha256']:
        raise ValueError('Derived EPUB bytes or actual SHA mismatch')
    with zipfile.ZipFile(epub) as z:
        entries=z.infolist()
        if len(entries)>1000 or sum(e.file_size for e in entries)>160*1024*1024:
            raise ValueError('Unexpected EPUB size/entry count')
        names=z.namelist()
        if len(names)!=len(set(names)) or any(PurePosixPath(n).is_absolute() or '..' in PurePosixPath(n).parts or '\\' in n for n in names):
            raise ValueError('Unsafe or ambiguous EPUB paths')
        if not entries or entries[0].filename!='mimetype' or entries[0].compress_type!=zipfile.ZIP_STORED or z.read('mimetype')!=b'application/epub+zip':
            raise ValueError('Invalid canonical EPUB mimetype')
        if z.testzip() is not None:raise ValueError('Derived EPUB CRC check failed')
        container=ET.fromstring(z.read('META-INF/container.xml'))
        roots=container.findall('.//{*}rootfile')
        if len(roots)!=1:raise ValueError('Expected one EPUB package root')
        opf=roots[0].attrib.get('full-path','')
        package=ET.fromstring(z.read(opf))
        if not package.findall('.//{*}itemref'):raise ValueError('EPUB spine missing readable items')
        text=' '.join(' '.join(ET.fromstring(z.read(n)).itertext()) for n in names if n.endswith(('.xhtml','.html')))
        if not all(m in ' '.join(text.split()) for m in TEXT_MARKERS):
            raise ValueError('Known original synthetic prose absent from converted EPUB')
    return {'test':'actual fresh native PDF-to-EPUB conversion',**meta,'rawPdfBytes':SOURCE_BYTES,
            'verifiedZipMimetype':True,'verifiedContainerAndSpine':True,'verifiedFixtureText':True}
def verify_reader_ready(app:Path,meta:dict,started_ms:int):
    marker=app/'guest-conversion'/'derived-pdf-v1'/f'{RAW}-{REV}.reader-ready.json'
    if not marker.is_file() or marker.is_symlink() or app.resolve() not in marker.resolve().parents:
        raise ValueError('Missing or unexpected native EPUB ready artifact')
    if marker.stat().st_size>8192 or marker.stat().st_mtime_ns//1_000_000 < started_ms-1500:
        raise ValueError('Native EPUB ready artifact not fresh or too large')
    evidence=json.loads(marker.read_text(encoding='utf-8'))
    expected={'schema':1,'sourceId':RAW,'revision':REV,'epubBytes':meta['bytes'],
              'epubSha256':meta['sha256'],'firstPosition':True,'fixtureTextVisible':True}
    if set(evidence)!=set(expected)|{'createdAtMs'} or any(evidence[k]!=v for k,v in expected.items()):
        raise ValueError('Native EPUB ready identity or render proof mismatch')
    if type(evidence['schema']) is not int or type(evidence['epubBytes']) is not int or type(evidence['firstPosition']) is not bool or type(evidence['fixtureTextVisible']) is not bool:
        raise ValueError('Native EPUB ready field types invalid')
    if type(evidence['createdAtMs']) is not int or evidence['createdAtMs']<started_ms-1500:
        raise ValueError('Native EPUB ready timestamp not from fresh launch')
    return {**meta,'verifiedActualReaderPosition':True,'verifiedSyntheticVisibleText':True}

if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('app',type=Path);parser.add_argument('fixture',type=Path);parser.add_argument('started_ms',type=int)
    parser.add_argument('--reader-ready',action='store_true')
    args=parser.parse_args()
    receipt=verify(args.app,args.fixture,args.started_ms)
    if args.reader_ready: receipt=verify_reader_ready(args.app,receipt,args.started_ms)
    print(json.dumps(receipt,indent=2))
