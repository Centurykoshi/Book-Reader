import hashlib
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
import xml.etree.ElementTree as ET
from configure_runner import A, APP, APP_ID, BLOCKED, T, TEMPLATE, configure

class AndroidRunnerTest(unittest.TestCase):
    def setUp(self):
        self.tmp=TemporaryDirectory(); self.addCleanup(self.tmp.cleanup)
        self.runner=Path(self.tmp.name)
        self.main=self.runner/'app/src/main'
        path=self.main/'kotlin/com/centurykoshi/luma_book_reader_native/MainActivity.kt'
        path.parent.mkdir(parents=True)
        path.write_text(f'package {TEMPLATE}\n\nimport io.flutter.embedding.android.FlutterActivity\nclass MainActivity : FlutterActivity()\n')
        (self.runner/'app/build.gradle.kts').write_text(f'android {{\n namespace = "{TEMPLATE}"\n defaultConfig {{\n applicationId = "{TEMPLATE}"\n }}\n}}\n')
        (self.main/'AndroidManifest.xml').write_text('<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application android:name="${applicationName}" android:label="starter"><activity android:name=".MainActivity" android:exported="true"><intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter></activity><meta-data android:name="flutterEmbedding" android:value="2"/></application></manifest>')
    def snapshot(self):
        return {str(x.relative_to(self.runner)):hashlib.sha256(x.read_bytes()).hexdigest() for x in self.runner.rglob('*') if x.is_file()}
    def test_render_and_repeat(self):
        configure(self.runner); first=self.snapshot(); configure(self.runner)
        self.assertEqual(first,self.snapshot())
        root=ET.parse(self.main/'AndroidManifest.xml').getroot(); a=root.find('application')
        self.assertEqual(a.get(A+'label'),'Luma Book Reader Sync Preview')
        self.assertEqual(a.find('activity').get(A+'name'),APP+'.MainActivity')
        self.assertEqual(a.get(A+'allowBackup'),'false'); self.assertEqual(a.get(A+'usesCleartextTraffic'),'false')
        self.assertEqual(a.get(A+'name'),'${applicationName}')
        self.assertEqual(a.find("activity/intent-filter/category").get(A+'name'),'android.intent.category.LAUNCHER')
        self.assertEqual(a.find('meta-data').get(A+'value'),'2')
        self.assertEqual({x.get(A+'name') for x in root.findall('uses-permission') if x.get(T+'node')=='remove'},set(BLOCKED))
        self.assertEqual(len(list((self.main/'kotlin').rglob('MainActivity.kt'))),1)
        self.assertIn('package '+APP,(self.main/'kotlin/com/centurykoshi/lumareader/MainActivity.kt').read_text())
        self.assertIn('applicationId = "'+APP_ID+'"',(self.runner/'app/build.gradle.kts').read_text())
        self.assertIn('namespace = "'+APP+'"',(self.runner/'app/build.gradle.kts').read_text())
        xml=ET.parse(self.main/'res/xml/luma_data_extraction_rules.xml').getroot()
        for elem in ('cloud-backup','device-transfer'):
            self.assertTrue(all(x.get('path')=='.' for x in xml.find(elem)))
            self.assertEqual(len(xml.find(elem).findall('exclude')),9)
        self.assertEqual(ET.parse(self.main/'res/drawable/luma_reader_icon.xml').getroot().tag,'vector')
    def test_reject_foreign_runner_without_edits(self):
        f=self.runner/'app/build.gradle.kts';f.write_text(f.read_text().replace(TEMPLATE,'other.owner.app'))
        original=self.snapshot()
        with self.assertRaisesRegex(ValueError,'another app'): configure(self.runner)
        self.assertEqual(original,self.snapshot())
    def test_reject_conflicting_permissions_without_edits(self):
        f=self.main/'AndroidManifest.xml'
        f.write_text(f.read_text().replace('<application','<uses-permission android:name="android.permission.MANAGE_EXTERNAL_STORAGE"/><application'))
        original=self.snapshot()
        with self.assertRaisesRegex(ValueError,'broad storage'):configure(self.runner)
        self.assertEqual(original,self.snapshot())
    def test_previous_preview_application_id_not_overwritten(self):
        f=self.runner/'app/build.gradle.kts'
        f.write_text(f.read_text().replace('applicationId = "'+TEMPLATE+'"','applicationId = "'+APP+'"'))
        original=self.snapshot()
        with self.assertRaisesRegex(ValueError,'another app'):configure(self.runner)
        self.assertEqual(original,self.snapshot())
    def test_no_unexpected_release_keystore_files(self):
        configure(self.runner)
        self.assertFalse(any(x.suffix.lower() in ['.jks','.keystore'] for x in self.runner.rglob('*')))

class CompiledIdentityParsingTest(unittest.TestCase):
    def test_exact_preview_id_launcher_and_scheme(self):
        from verify_test_apk import check_identity
        good="package: name='com.centurykoshi.lumareader.syncpreview' versionCode='1'\nlaunchable-activity: name='com.centurykoshi.lumareader.MainActivity' label='' icon=''\n"
        xml='    A: android:scheme(0x01010027)="com.centurykoshi.lumareader" (Raw: "com.centurykoshi.lumareader")'
        check_identity(good,xml)
        with self.assertRaises(ValueError):check_identity(good.replace('.syncpreview',''),xml)
        with self.assertRaises(ValueError):check_identity(good.replace('lumareader.MainActivity','lumareader.syncpreview.MainActivity'),xml)
        with self.assertRaises(ValueError):check_identity(good,xml.replace('lumareader"','lumareader.syncpreview"'))
if __name__=='__main__': unittest.main()
