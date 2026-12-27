import tempfile
import unittest
from pathlib import Path
import json
import os
from patch_webview_gradle import patch, digest, BEFORE_SHA, AFTER_SHA, ARCHIVE_SHA, OLD, NEW

class WebViewGradlePatch(unittest.TestCase):
    def test_reject_wrong_package_source(self):
        with tempfile.TemporaryDirectory() as folder:
            root=Path(folder)
            (root/'.dart_tool').mkdir()
            pkg=root/'flutter_inappwebview_android-1.1.3'
            (pkg/'android').mkdir(parents=True)
            gradle=pkg/'android/build.gradle'
            gradle.write_bytes(OLD+b'\n'+OLD+b'\n')
            cfg={'packages':[{'name':'flutter_inappwebview_android','rootUri':pkg.as_uri()+'/'}]}
            (root/'.dart_tool/package_config.json').write_text(json.dumps(cfg))
            (root/'pubspec.lock').write_text(f'packages:\n  flutter_inappwebview_android:\n    description:\n      sha256: "{ARCHIVE_SHA}"\n    version: "1.1.3"\n')
            before=gradle.read_bytes()
            with self.assertRaisesRegex(RuntimeError,'source differed'):
                patch(root)
            self.assertEqual(gradle.read_bytes(),before)
            (root/'pubspec.lock').write_text('packages: {}')
            with self.assertRaisesRegex(RuntimeError,'lock changed'):
                patch(root)
            self.assertEqual(gradle.read_bytes(),before)

if __name__=='__main__':
    unittest.main()
