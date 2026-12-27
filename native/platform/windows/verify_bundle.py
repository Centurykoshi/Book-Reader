"""Read-only structural QA of a compiled x64 bundle, not a Windows launch test."""
from pathlib import Path
import json, struct, sys

def amd64(p:Path):
    if p.stat().st_size < 96: raise ValueError('truncated '+p.name)
    with p.open('rb') as f:
        if f.read(2) != b'MZ': raise ValueError('not Windows PE: '+p.name)
        f.seek(0x3c)
        header=struct.unpack('<I',f.read(4))[0]
        if header > min(1<<20,p.stat().st_size-24): raise ValueError('bad PE header '+p.name)
        f.seek(header)
        if f.read(4)!=b'PE\0\0' or f.read(2)!=b'\x64\x86':
            raise ValueError('not a Windows x64 image: '+p.name)
def validate(root:Path):
    exe=root/'luma_book_reader_native.exe'
    engine=root/'flutter_windows.dll'
    for p in (exe,engine): amd64(p)
    for name in ['data/app.so','data/icudtl.dat']:
        if not (root/name).is_file() or (root/name).stat().st_size==0: raise ValueError('missing '+name)
    assets=root/'data'/'flutter_assets'
    if not assets.is_dir() or not any(p.is_file() and p.stat().st_size for p in assets.rglob('*')):
        raise ValueError('missing Flutter assets')
    dlls=list(root.rglob('*.dll'))
    groups={
      'pdfium':[p for p in dlls if p.name.lower() in ('pdfium.dll','libpdfium.dll')],
      'pdfiumProcessGate':[p for p in dlls if 'pdfrx_pdfium_gate' in p.name.lower()],
      'bookWebView':[p for p in dlls if 'inappwebview' in p.name.lower()],
      'filePicker':[p for p in dlls if 'file_selector' in p.name.lower()]
    }
    for name,items in groups.items():
        if not items: raise ValueError('missing '+name+' runtime; inspect actual plugin install output before distributing')
        for p in items: amd64(p)
    return {'exe':exe.name,'architecture':'x64','checks':'structural, not runtime','runtimeLibraries':{s:[p.relative_to(root).as_posix() for p in ps] for s,ps in groups.items()}}
if __name__=='__main__': print(json.dumps(validate(Path(sys.argv[1])),indent=2))
