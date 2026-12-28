"""Verify added v7 assets plus unchanged shared v6 model/reader base."""
import argparse, hashlib, importlib.util, json, zipfile
from pathlib import Path
HERE=Path(__file__).resolve().parent
def verify(package: Path, android: bool=False):
    spec=importlib.util.spec_from_file_location('v6_verifier',HERE.parent/'pdf_conversion_v6/verify_bundle.py')
    v6=importlib.util.module_from_spec(spec);spec.loader.exec_module(v6)
    v6_receipt=v6.verify(package,android)
    receipt=json.loads((HERE/'diagnostic-candidate.json').read_text())
    wanted=receipt['assets'];assert receipt['revision']=='english-scan-v7' and receipt['parentRevision']=='english-scan-v6' and set(wanted)=={'converter-v7.html','revision-manifest.json'}
    prefix=('assets/flutter_assets/' if android else 'data/flutter_assets/')+'assets/pdf_conversion_v7/'
    with zipfile.ZipFile(package) as z:
        entries=[x for x in z.infolist() if x.filename.startswith(prefix) and not x.is_dir()]
        names=[i.filename[len(prefix):] for i in entries]
        if len(names)!=len(set(names)) or set(names)!=set(wanted):raise ValueError('Missing, duplicate or unexpected v7 assets')
        total=0; compressed=0
        for i in entries:
            meta=wanted[i.filename[len(prefix):]]
            if ((i.external_attr>>16)&0o170000)==0o120000 or i.file_size!=meta['bytes']:raise ValueError('Unexpected v7 file kind/size')
            h=hashlib.sha256();actual=0
            with z.open(i) as f:
                for b in iter(lambda:f.read(65536),b''):
                    actual+=len(b)
                    if actual>meta['bytes']:raise ValueError('Asset expands beyond declared bytes')
                    h.update(b)
            if actual!=meta['bytes'] or h.hexdigest()!=meta['sha256']:raise ValueError('Unexpected v7 file hash')
            total+=actual;compressed+=i.compress_size
        if total!=receipt['rawBytes']:raise ValueError('Incorrect v7 asset total')
        # Shared OCR assets must appear only once under v6 in Flutter assets.
        shared_root=('assets/flutter_assets/' if android else 'data/flutter_assets/')+'assets/'
        shared_basenames={'worker.min.js','tesseract-core-lstm.wasm.js','tesseract-core-simd-lstm.wasm.js','eng.traineddata.gz'}
        found=[i.filename for i in z.infolist() if i.filename.startswith(shared_root) and i.filename.rsplit('/',1)[-1] in shared_basenames]
        expected=[shared_root+'pdf_conversion_v6/ocr-v1/'+b for b in sorted(shared_basenames)]
        if sorted(found)!=expected:raise ValueError('Duplicate or missing shared OCR payload')
        print(f'Exact v7 assets: {len(entries)}; added raw {total} B, archive entries {compressed} B, shared OCR binaries once')
    return {'parent':v6_receipt,'count':len(entries),'rawBytes':total,'archiveEntryBytes':compressed}
if __name__=='__main__':
    a=argparse.ArgumentParser();a.add_argument('package',type=Path);a.add_argument('--android',action='store_true');args=a.parse_args();verify(args.package,args.android)
