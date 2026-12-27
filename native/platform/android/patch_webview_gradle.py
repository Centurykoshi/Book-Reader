#!/usr/bin/env python3
"""Apply a precise AGP compatibility correction to the locked WebView plugin.

R8 remains enabled; all original plugin rules and source remain unchanged.
Fail closed if package metadata or the only modified file does not match.
"""
import hashlib
import json
from pathlib import Path
import re
import sys
from urllib.parse import urljoin, urlparse, unquote

VERSION = '1.1.3'
ARCHIVE_SHA = '62557c15a5c2db5d195cb3892aab74fcaec266d7b86d59a6f0027abd672cddba'
BEFORE_SHA = '82b483da0a2885adb5b5a5601bdad16289a0a68631b596ffb1001b6016fc0690'
AFTER_SHA = '25661c285c7e2204b595849e5b6cc92380765820e7f91567e26bc2a771e9627e'
OLD = b"getDefaultProguardFile('proguard-android.txt')"
NEW = b"getDefaultProguardFile('proguard-android-optimize.txt')"

def digest(data):
    return hashlib.sha256(data).hexdigest()

def patch(project):
    lock = (project / 'pubspec.lock').read_text()
    entry = re.search(r'^  flutter_inappwebview_android:\n((?:    [^\n]*\n)+)', lock, re.M)
    if not entry or not re.search(r'^    version: "1\.1\.3"$', entry.group(1), re.M) or f'sha256: "{ARCHIVE_SHA}"' not in entry.group(1):
        raise RuntimeError('WebView package lock changed; review compatibility patch instead of applying blindly.')
    config = project / '.dart_tool/package_config.json'
    matches = [v for v in json.loads(config.read_text())['packages'] if v['name']=='flutter_inappwebview_android']
    if len(matches)!=1:
        raise RuntimeError('Expected one resolved WebView Android package.')
    uri = urlparse(urljoin(config.as_uri(),matches[0]['rootUri']))
    if uri.scheme!='file' or uri.netloc not in ('','localhost'):
        raise RuntimeError('Expected a local package root.')
    pkg = Path(unquote(uri.path))
    if pkg.name != f'flutter_inappwebview_android-{VERSION}':
        raise RuntimeError('Resolved package path and lock disagree.')
    gradle = pkg / 'android/build.gradle'
    orig = gradle.read_bytes()
    h = digest(orig)
    if h==AFTER_SHA:
        print('Locked WebView AGP compatibility patch already applied.')
        return
    if h!=BEFORE_SHA or orig.count(OLD)!=2:
        raise RuntimeError('Locked WebView Gradle source differed; refusing unsafe patch.')
    fixed = orig.replace(OLD, NEW)
    if digest(fixed)!=AFTER_SHA:
        raise RuntimeError('Unexpected patched content.')
    gradle.write_bytes(fixed)
    print('Applied locked WebView AGP compatibility patch (2 default ProGuard references, R8 retained).')

if __name__=='__main__':
    patch(Path(sys.argv[1]).resolve())
