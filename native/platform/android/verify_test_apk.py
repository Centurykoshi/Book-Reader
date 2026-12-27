#!/usr/bin/env python3
"""Inspect an actual release APK, including every offline dictionary asset."""
from __future__ import annotations
import argparse
import hashlib
from pathlib import Path
from zipfile import ZipFile

def verify(apk: Path, expected: Path):
    with ZipFile(apk) as z:
        files=set(z.namelist())
        abis={n.split('/')[1] for n in files if n.startswith('lib/') and n.endswith('.so')}
        assert abis=={'arm64-v8a'}, f'Unexpected native ABIs: {abis!r}'
        for x in ('AndroidManifest.xml','classes.dex','lib/arm64-v8a/libflutter.so','lib/arm64-v8a/libapp.so'):
            assert x in files, f'Missing release application component: {x}'
        assert not any(n.endswith(('kernel_blob.bin','vm_snapshot_data','isolate_snapshot_data')) for n in files), 'Contains debug runtime assets'
        total=0
        lines=expected.read_text().splitlines()
        for line in lines:
            digest,_,name=line.partition('  ')
            with z.open('assets/flutter_assets/'+name) as source:
                h=hashlib.sha256()
                for chunk in iter(lambda:source.read(65536),b''):
                    total+=len(chunk)
                    h.update(chunk)
                assert h.hexdigest()==digest,'Wrong immutable dictionary bytes: '+name
        assert len(lines)==53 and total==7267188,'Missing offline corpus'
        licenses=[n for n in files if n.startswith('assets/flutter_assets/assets/dictionary/') and n.endswith('LICENSE.txt')]
        assert licenses,'Missing dictionary attribution'
        assert 'assets/flutter_assets/assets/dictionary/FreeDict-en-hi-GPL-2.0-or-later.txt' in files
        return len(lines),total

if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('apk',type=Path)
    parser.add_argument('--expected',type=Path,default=Path(__file__).resolve().parents[2]/'test/fixtures/native_sample/dictionary-shards.sha256')
    args=parser.parse_args()
    count,total=verify(args.apk,args.expected)
    print(f'ARM64-only AOT package: {args.apk.stat().st_size:,} bytes; {count} verified offline shards ({total:,} bytes).')
