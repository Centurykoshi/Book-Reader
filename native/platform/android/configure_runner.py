#!/usr/bin/env python3
"""Personalize an Android runner produced by THIS installed Flutter SDK.
Rewrites only recognized starter template application IDs, never shared sources.
"""
from pathlib import Path
import argparse
import re
import xml.etree.ElementTree as ET
from auth.install_auth_runner import render_activity

APP = 'com.centurykoshi.lumareader' # Kotlin namespace; OAuth scheme remains unchanged
APP_ID = 'com.centurykoshi.lumareader.syncpreview' # side-by-side auth preview
TEMPLATE = 'com.centurykoshi.luma_book_reader_native'
A = '{http://schemas.android.com/apk/res/android}'
T = '{http://schemas.android.com/tools}'
ET.register_namespace('android', A[1:-1])
ET.register_namespace('tools', T[1:-1])

BLOCKED = [
    'android.permission.READ_EXTERNAL_STORAGE', 'android.permission.WRITE_EXTERNAL_STORAGE',
    'android.permission.MANAGE_EXTERNAL_STORAGE', 'android.permission.READ_MEDIA_IMAGES',
    'android.permission.READ_MEDIA_VIDEO', 'android.permission.READ_MEDIA_AUDIO',
]

def save(path: Path, root: ET.Element):
    ET.indent(root, space='    ')
    out = ET.tostring(root, encoding='utf-8', xml_declaration=True) + b'\n'
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists() or path.read_bytes() != out:
        path.write_bytes(out)

def configure(runner: Path):
    main = runner / 'app/src/main'
    manifest = main / 'AndroidManifest.xml'
    gradle = next((x for x in [runner/'app/build.gradle.kts',runner/'app/build.gradle'] if x.is_file()),None)
    if not manifest.is_file() or gradle is None:
        raise ValueError('No valid Flutter android/app runner; run build_test_apk.sh.')
    source = gradle.read_text()
    ids_by_prop={'namespace':APP,'applicationId':APP_ID}
    for prop,expected in ids_by_prop.items():
        pattern=r'(?m)^(\s*'+prop+r'\s*(?:=\s*)?["\'])([^"\']+)(["\'])'
        matches=list(re.finditer(pattern,source))
        if len(matches)!=1 or matches[0].group(2) not in (expected,TEMPLATE):
            raise ValueError('Unrecognized Android '+prop+'; refusing to modify another app.')
        source=re.sub(pattern,lambda m:m.group(1)+expected+m.group(3),source)
    tree = ET.parse(manifest)
    root = tree.getroot()
    application = root.find('application')
    if application is None: raise ValueError('Missing Android application')
    source_activity = list((main/'kotlin').rglob('MainActivity.kt'))+list((main/'java').rglob('MainActivity.java'))
    if len(source_activity)!=1: raise ValueError('Expected exactly one Flutter MainActivity')
    activity = source_activity[0]
    body = activity.read_text()
    package = re.search(r'(?m)^package\s+([a-zA-Z0-9_.]+)\s*;?$',body)
    if not package or package.group(1) not in (APP,TEMPLATE): raise ValueError('Unrecognized MainActivity package')
    new_location = main / ('kotlin' if activity.suffix=='.kt' else 'java') / Path(*APP.split('.')) / activity.name
    if new_location != activity and new_location.exists(): raise ValueError('Destination activity conflict')
    if application.get(A+'usesCleartextTraffic')=='true': raise ValueError('Unexpected existing cleartext policy; inspect before replacing')
    # Preserve Flutter activity, its configChanges, themes, intent filters and metadata.
    application.set(A+'label','Luma Book Reader Sync Preview')
    activities=[x for x in application.findall('activity') if x.get(A+'name') in ('.MainActivity',APP+'.MainActivity')]
    if len(activities)!=1: raise ValueError('Unrecognized MainActivity manifest')
    activities[0].set(A+'name',APP+'.MainActivity')
    application.set(A+'icon','@drawable/luma_reader_icon')
    application.set(A+'allowBackup','false')
    application.set(A+'fullBackupContent','@xml/luma_backup_rules')
    application.set(A+'dataExtractionRules','@xml/luma_data_extraction_rules')
    application.set(A+'usesCleartextTraffic','false')
    for perm in BLOCKED:
        found=root.find(f'uses-permission[@{A}name="{perm}"]')
        if found is not None and found.get(T+'node')!='remove': raise ValueError('Unexpected broad storage permission')
        if found is None:
            root.insert(0,ET.Element('uses-permission',{A+'name':perm,T+'node':'remove'}))
    # A compiled default Flutter Android project is required; do not invent SDK/Gradle pins.
    template=(Path(__file__).resolve().parent/'templates/MainActivity.kt').read_text()
    intended = body[:package.start(1)] + APP + body[package.end(1):]
    auth_template=render_activity(template)
    if intended.strip() not in (template.strip(),auth_template.strip()) and (activity.suffix!='.kt' or not re.fullmatch(r'(?s)\s*package\s+com\.centurykoshi\.lumareader\s+import\s+io\.flutter\.embedding\.android\.FlutterActivity\s+class\s+MainActivity\s*:\s*FlutterActivity\s*\(\s*\)\s*(?:\{\s*\})?\s*',intended)):
        raise ValueError('Unrecognized MainActivity implementation; do not replace user code')
    gradle.write_text(source)
    new_location.parent.mkdir(parents=True,exist_ok=True)
    new_location.write_text(auth_template if intended.strip()==auth_template.strip() else template)
    if new_location!=activity: activity.unlink()
    save(manifest,root)
    domains=['root','file','database','sharedpref','external','device_root','device_file','device_database','device_sharedpref']
    legacy=ET.Element('full-backup-content')
    for domain in domains: ET.SubElement(legacy,'exclude',{'domain':domain,'path':'.'})
    xml=main/'res/xml'
    save(xml/'luma_backup_rules.xml',legacy)
    modern=ET.Element('data-extraction-rules')
    for kind in ['cloud-backup','device-transfer']:
        rules=ET.SubElement(modern,kind)
        for domain in domains: ET.SubElement(rules,'exclude',{'domain':domain,'path':'.'})
    save(xml/'luma_data_extraction_rules.xml',modern)
    # Existing site mark.svg translated to Android vector paths, no bitmap overhead.
    icon=ET.Element('vector',{A+'width':'48dp',A+'height':'48dp',A+'viewportWidth':'96',A+'viewportHeight':'96'})
    ET.SubElement(icon,'path',{A+'fillColor':'#81D4BC',A+'pathData':'M24,0H72a24,24 0,0 1,24 24V72a24,24 0,0 1,-24 24H24a24,24 0,0 1,-24 -24V24A24,24 0,0 1,24 0Z'})
    ET.SubElement(icon,'path',{A+'fillColor':'#00000000',A+'strokeColor':'#16252A',A+'strokeWidth':'5',A+'strokeLineJoin':'round',A+'pathData':'M19,26c11,-3 21,0 29,6 8,-6 18,-9 29,-6v40c-11,-3 -21,0 -29,6 -8,-6 -18,-9 -29,-6z'})
    ET.SubElement(icon,'path',{A+'fillColor':'#00000000',A+'strokeColor':'#16252A',A+'strokeWidth':'4',A+'pathData':'M48,32v39'})
    save(main/'res/drawable/luma_reader_icon.xml',icon)

if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('runner',type=Path)
    args=p.parse_args()
    configure(args.runner.resolve())
