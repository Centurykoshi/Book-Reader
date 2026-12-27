from pathlib import Path
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET
import unittest
import sys
from install_auth_runner import apply,A
class Overlay(unittest.TestCase):
    def test_callback_own_scheme_and_no_backup_changes(self):
        with TemporaryDirectory() as d:
            root=Path(d);base=root/'app/src/main'; main=base/'kotlin/com/centurykoshi/lumareader/MainActivity.kt'
            main.parent.mkdir(parents=True)
            main.write_bytes((Path(__file__).parents[1]/'templates/MainActivity.kt').read_bytes())
            manifest=base/'AndroidManifest.xml';manifest.write_text('<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application android:allowBackup="false"><activity android:name=".MainActivity" android:launchMode="singleTop" android:exported="true"/></application></manifest>')
            apply(root); a=main.read_text(); b=manifest.read_bytes()
            tree=ET.fromstring(b)
            self.assertEqual(tree.find('application').get(A+'allowBackup'),'false')
            self.assertEqual(tree.find('.//intent-filter/data').get(A+'scheme'),'com.centurykoshi.lumareader')
            self.assertIn('nativeAuth?.onIntent(intent)',a)
            self.assertIn('nativeAuth?.close()',a)
            self.assertIn('ACTION_OPEN_DOCUMENT',a)
            self.assertTrue((main.parent/'NativeAuthBridge.kt').exists())
            apply(root);self.assertEqual(main.read_text(),a);self.assertEqual(manifest.read_bytes(),b)
    def test_build_pipeline_repeats_only_known_auth_overlay(self):
        # Mirrors configure_runner -> auth overlay -> configure_runner -> auth
        # overlay, as used by both initial CI and subsequent developer builds.
        sys.path.insert(0,str(Path(__file__).parents[1]))
        from configure_runner import configure,TEMPLATE
        with TemporaryDirectory() as d:
            root=Path(d);base=root/'app/src/main';main=base/'kotlin/com/centurykoshi/luma_book_reader_native/MainActivity.kt'
            main.parent.mkdir(parents=True)
            main.write_text('package '+TEMPLATE+'\n\nimport io.flutter.embedding.android.FlutterActivity\nclass MainActivity : FlutterActivity()\n')
            (root/'app/build.gradle.kts').write_text('android {\n namespace = "'+TEMPLATE+'"\n defaultConfig {\n applicationId = "'+TEMPLATE+'"\n }\n}\n')
            (base/'AndroidManifest.xml').write_text('<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application><activity android:name=".MainActivity" android:launchMode="singleTop" android:exported="true"><intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter></activity></application></manifest>')
            configure(root);apply(root)
            before={str(p.relative_to(root)):p.read_bytes() for p in root.rglob('*') if p.is_file()}
            configure(root);apply(root)
            after={str(p.relative_to(root)):p.read_bytes() for p in root.rglob('*') if p.is_file()}
            self.assertEqual(before,after)
            target=base/'kotlin/com/centurykoshi/lumareader/MainActivity.kt'
            target.write_text(target.read_text()+'\n// unknown user edit')
            with self.assertRaises(ValueError):configure(root)
            with self.assertRaises(ValueError):apply(root)
            self.assertTrue(target.read_text().endswith('// unknown user edit'))
if __name__=='__main__':unittest.main()
