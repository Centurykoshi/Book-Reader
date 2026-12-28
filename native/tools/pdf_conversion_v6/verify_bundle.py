"""Verify exactly the real v6 local converter + OCR assets and notices in a native ZIP/APK.
Run in addition to (never replace) the existing verify_reader_assets.py.
"""
import argparse, hashlib, json, zipfile
from pathlib import Path
HERE=Path(__file__).resolve().parent
def verify(package: Path, android: bool=False):
    receipt=json.loads((HERE/'expected-assets.json').read_text())
    prefix=('assets/flutter_assets/' if android else 'data/flutter_assets/')+'assets/pdf_conversion_v6/'
    with zipfile.ZipFile(package) as z:
        entries=[x for x in z.infolist() if x.filename.startswith(prefix) and not x.is_dir()]
        wanted=receipt['assets'];names=[i.filename[len(prefix):] for i in entries]
        required={'converter-v6.html','ocr-manifest.json','source-manifest.json','NOTICE.txt','ocr-v1/worker.min.js','ocr-v1/tesseract-core-lstm.wasm.js','ocr-v1/tesseract-core-simd-lstm.wasm.js','ocr-v1/eng.traineddata.gz','licenses/manifest.json'}
        if len(wanted)!=19 or not required<=set(wanted):raise ValueError('Incomplete v6 receipt')
        if len(names)!=len(set(names)) or set(names)!=set(wanted):
            raise ValueError('Missing, duplicate or unexpected v6 offline assets')
        total=0;compressed=0
        for i in entries:
            name=i.filename[len(prefix):];meta=wanted[name]
            if ((i.external_attr >> 16) & 0o170000)==0o120000:raise ValueError('Symlink inside generated v6 assets')
            if i.file_size!=meta['bytes']:raise ValueError('Incorrect packaged asset length '+name)
            h=hashlib.sha256();actual=0
            with z.open(i) as f:
                for b in iter(lambda:f.read(65536),b''):
                    actual+=len(b)
                    if actual>meta['bytes']:raise ValueError('Asset expands beyond declared bytes')
                    h.update(b)
            if actual!=meta['bytes'] or h.hexdigest()!=meta['sha256']:raise ValueError('Incorrect packaged asset hash '+name)
            total+=actual;compressed+=i.compress_size
        if total!=receipt['rawBytes']:raise ValueError('Incorrect v6 asset total')
        print(f'Exact v6 {"APK" if android else "Windows ZIP"} assets: {len(entries)}; raw {total} B; compressed archive entries {compressed} B; package {package.stat().st_size} B')
        return {'count':len(entries),'rawBytes':total,'archiveEntryBytes':compressed,'packageBytes':package.stat().st_size}
if __name__=='__main__':
    parser=argparse.ArgumentParser();parser.add_argument('package',type=Path);parser.add_argument('--android',action='store_true')
    a=parser.parse_args();verify(a.package,a.android)
