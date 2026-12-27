#!/usr/bin/env python3
"""Inspect an actual release APK, including every offline dictionary asset."""
from __future__ import annotations
import argparse
import hashlib
import re
import subprocess
import os
from pathlib import Path
from zipfile import ZipFile

PREVIEW_ID='com.centurykoshi.lumareader.syncpreview'
ACTIVITY='com.centurykoshi.lumareader.MainActivity'
CALLBACK_SCHEME='com.centurykoshi.lumareader'

def check_identity(badging:str,manifest:str):
    packages=re.findall(r"(?m)^package: name='([^']+)'",badging)
    launchers=re.findall(r"(?m)^launchable-activity: name='([^']+)'",badging)
    if packages!=[PREVIEW_ID]:
        raise ValueError('Wrong APK applicationId: refusing to deliver over the previous reader')
    if launchers!=[ACTIVITY]:
        raise ValueError('Wrong APK launch activity')
    # aapt XML tree includes both human-readable value and raw value. Require
    # the original callback scheme exactly, not the new applicationId.
    schemes=re.findall(r'android:scheme(?:\([^)]*\))?="([^"]+)"',manifest)
    if schemes.count(CALLBACK_SCHEME)!=1 or PREVIEW_ID in schemes:
        raise ValueError('Native OAuth callback scheme not isolated as expected')
    print('Verified APK identity '+PREVIEW_ID+'; launcher '+ACTIVITY+'; OAuth callback '+CALLBACK_SCHEME)

def verify_identity(apk:Path,aapt:Path):
    if not aapt.is_file():raise ValueError('Android SDK aapt required for compiled APK identity check')
    def run(*args):
        return subprocess.run([str(aapt),*args],text=True,capture_output=True,check=True,timeout=60).stdout
    check_identity(run('dump','badging',str(apk)),run('dump','xmltree',str(apk),'AndroidManifest.xml'))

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
    parser.add_argument('--aapt',type=Path,required=True,help='Exact Android SDK build-tools aapt executable')
    args=parser.parse_args()
    verify_identity(args.apk,args.aapt)
    count,total=verify(args.apk,args.expected)
    print(f'ARM64-only AOT package: {args.apk.stat().st_size:,} bytes; {count} verified offline shards ({total:,} bytes).')
