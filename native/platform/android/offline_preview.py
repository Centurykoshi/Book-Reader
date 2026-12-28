#!/usr/bin/env python3
"""Isolated offline sideload test identity. Never re-sign or overwrite old APKs."""
from __future__ import annotations
import argparse
import re
import subprocess
import tempfile
from pathlib import Path
import xml.etree.ElementTree as ET
from verify_test_apk import verify

A = '{http://schemas.android.com/apk/res/android}'
ET.register_namespace('android', A[1:-1])
PREVIEW_ID = 'com.centurykoshi.lumareader.offlinecorrected20261228'
OLD_ID = 'com.centurykoshi.lumareader.syncpreview'
LABEL = 'Luma Book Reader Offline Preview R2'
ACTIVITY = 'com.centurykoshi.lumareader.MainActivity'
AUTH_SCHEME = 'com.centurykoshi.lumareader'

def configure(runner: Path):
    runner = runner.resolve()
    gradle = runner / 'app/build.gradle.kts'
    manifest = runner / 'app/src/main/AndroidManifest.xml'
    if any(not p.is_file() or p.is_symlink() or runner not in p.resolve().parents for p in (gradle, manifest)):
        raise ValueError('Expected fresh recognized Flutter runner')
    source = gradle.read_text()
    pattern = r'(?m)^(\s*applicationId\s*=\s*")([^"]+)(")'
    matches = list(re.finditer(pattern, source))
    if len(matches) != 1 or matches[0].group(2) not in (OLD_ID, PREVIEW_ID):
        raise ValueError('Unrecognized preview identity; refusing to modify another app')
    if len(re.findall(r'(?m)^\s*namespace\s*=\s*"com\.centurykoshi\.lumareader"\s*$', source)) != 1:
        raise ValueError('Unrecognized namespace')
    root = ET.parse(manifest).getroot()
    application = root.find('application')
    if application is None or application.get(A+'label') not in ('Luma Book Reader Sync Preview', LABEL):
        raise ValueError('Unrecognized app label')
    if application.get(A+'allowBackup') != 'false' or application.get(A+'usesCleartextTraffic') != 'false':
        raise ValueError('Preview isolation/privacy settings missing')
    activities = [x for x in application.findall('activity') if x.get(A+'name') == ACTIVITY]
    if len(activities) != 1:
        raise ValueError('Unrecognized launch activity')
    # The new offline-only test must not register any browser callback to
    # avoid capturing sign-in from another already-installed Luma preview.
    if any(x.get(A+'scheme') for x in root.iter('data')):
        raise ValueError('Unexpected deep-link scheme in offline preview')
    application.set(A+'label', LABEL)
    source = re.sub(pattern, lambda m: m.group(1)+PREVIEW_ID+m.group(3), source)
    ET.indent(root, space='    ')
    gradle.write_text(source)
    manifest.write_bytes(ET.tostring(root, encoding='utf-8', xml_declaration=True)+b'\n')

def check_identity(badging: str, manifest: str):
    packages = re.findall(r"(?m)^package: name='([^']+)'", badging)
    launchers = re.findall(r"(?m)^launchable-activity: name='([^']+)'", badging)
    if packages != [PREVIEW_ID] or launchers != [ACTIVITY]:
        raise ValueError('APK identity or launcher mismatch')
    if f"application-label:'{LABEL}'" not in badging:
        raise ValueError('Distinct offline test label missing')
    schemes = re.findall(r'android:scheme(?:\([^)]*\))?="([^"]+)"', manifest)
    if AUTH_SCHEME in schemes or PREVIEW_ID in schemes:
        raise ValueError('APK must not intercept native account callback')
    print('Verified isolated offline-only APK identity', PREVIEW_ID, 'label', LABEL)

def test():
    with tempfile.TemporaryDirectory() as directory:
        runner = Path(directory)
        gradle = runner/'app/build.gradle.kts'; gradle.parent.mkdir()
        manifest = runner/'app/src/main/AndroidManifest.xml'; manifest.parent.mkdir(parents=True)
        gradle.write_text('namespace = "com.centurykoshi.lumareader"\napplicationId = "'+OLD_ID+'"\n')
        manifest.write_text('<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application android:label="Luma Book Reader Sync Preview" android:allowBackup="false" android:usesCleartextTraffic="false"><activity android:name="'+ACTIVITY+'"/></application></manifest>')
        configure(runner)
        state = (gradle.read_bytes(), manifest.read_bytes())
        configure(runner)
        assert state == (gradle.read_bytes(), manifest.read_bytes())
        assert PREVIEW_ID in gradle.read_text() and LABEL in manifest.read_text()
        gradle.write_text(gradle.read_text().replace(PREVIEW_ID, 'com.foreign.app'))
        unchanged = (gradle.read_bytes(), manifest.read_bytes())
        try: configure(runner)
        except ValueError: pass
        else: raise RuntimeError('Foreign application ID accepted')
        assert unchanged == (gradle.read_bytes(), manifest.read_bytes())
        good=f"package: name='{PREVIEW_ID}' versionCode='1'\napplication-label:'{LABEL}'\nlaunchable-activity: name='{ACTIVITY}' label=''\n"
        check_identity(good, '')
        try: check_identity(good, f'android:scheme(0x1)="{AUTH_SCHEME}"')
        except ValueError: pass
        else: raise RuntimeError('Conflicting callback accepted')
        print('Side-by-side identity, no overwrite, no shared auth callback tests passed')

if __name__ == '__main__':
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest='command', required=True)
    c = sub.add_parser('configure'); c.add_argument('runner', type=Path)
    v = sub.add_parser('verify'); v.add_argument('apk', type=Path); v.add_argument('--aapt', type=Path, required=True)
    sub.add_parser('test')
    args=p.parse_args()
    if args.command == 'configure': configure(args.runner)
    elif args.command == 'test': test()
    else:
        def run(*words):
            return subprocess.run([str(args.aapt),*words],check=True,capture_output=True,text=True,timeout=60).stdout
        check_identity(run('dump','badging',str(args.apk)), run('dump','xmltree',str(args.apk),'AndroidManifest.xml'))
        count,total=verify(args.apk,Path(__file__).resolve().parents[2]/'test/fixtures/native_sample/dictionary-shards.sha256')
        print(f'ARM64 AOT preview {args.apk.stat().st_size:,} bytes, {count} verified offline shards ({total:,} bytes)')
