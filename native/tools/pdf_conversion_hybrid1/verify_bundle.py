"""Independent APK/Windows ZIP gate for the separate hybrid edition.
Use in addition to the canonical V6 asset verifier; never duplicate the OCR model.
"""
import argparse, hashlib, json, zipfile
from pathlib import Path
HERE=Path(__file__).resolve().parent
def verify(package: Path, android: bool=False):
    receipt=json.loads((HERE/'expected-assets.json').read_text())
    if receipt.get('revision')!='english-scan-v6-hybrid1':raise ValueError('Wrong hybrid revision')
    prefix=('assets/flutter_assets/' if android else 'data/flutter_assets/')+'assets/pdf_conversion_hybrid1/'
    wanted=receipt['assets']
    if set(wanted)!={'converter-hybrid1.html','revision-manifest.json'}:raise ValueError('Wrong hybrid receipt assets')
    with zipfile.ZipFile(package) as z:
        entries=[i for i in z.infolist() if i.filename.startswith(prefix) and not i.is_dir()]
        names=[i.filename[len(prefix):] for i in entries]
        if len(names)!=len(set(names)) or set(names)!=set(wanted):raise ValueError('Missing, duplicate, or unexpected hybrid assets')
        for i in entries:
            name=i.filename[len(prefix):];meta=wanted[name]
            if ((i.external_attr>>16)&0o170000)==0o120000 or i.file_size!=meta['bytes']:raise ValueError('Unsafe hybrid entry '+name)
            h=hashlib.sha256();total=0
            with z.open(i) as f:
                for b in iter(lambda:f.read(65536),b''):
                    total+=len(b)
                    if total>meta['bytes']:raise ValueError('Hybrid output too large')
                    h.update(b)
            if total!=meta['bytes'] or h.hexdigest()!=meta['sha256']:raise ValueError('Hybrid asset hash mismatch '+name)
        return {'count':len(entries),'rawBytes':sum(i.file_size for i in entries),'archiveEntryBytes':sum(i.compress_size for i in entries)}
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('package',type=Path);p.add_argument('--android',action='store_true')
    a=p.parse_args();print('Exact hybrid package assets',verify(a.package,a.android))
