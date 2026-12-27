"""Development-only unit tests; synthetic PE headers are not executable builds."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from configure_runner import configure, PROJECT, TITLE
from verify_bundle import validate

class Runner(unittest.TestCase):
    def setUp(self):
        self.t=TemporaryDirectory()
        self.addCleanup(self.t.cleanup)
        self.r=Path(self.t.name); d=self.r/'runner'; d.mkdir()
        self.main=d/'main.cpp'; self.rc=d/'Runner.rc'
        self.main.write_bytes(b'\xef\xbb\xbf'+(' if (!window.Create(L"'+PROJECT+'", origin, size)) {\r\n').encode())
        self.rc.write_bytes(('VALUE "FileDescription", "'+PROJECT+'\\0"\r\nVALUE "ProductName", "'+PROJECT+'\\0"\r\n').encode())
    def test_brand_once_preserves_bom_and_line_endings(self):
        configure(self.r)
        a=self.main.read_bytes(); b=self.rc.read_bytes()
        self.assertTrue(a.startswith(b'\xef\xbb\xbf'))
        self.assertIn(TITLE.encode(), a)
        self.assertEqual(b.count(TITLE.encode()),2)
        self.assertTrue(b.endswith(b'\\0"\r\n'))
        configure(self.r)
        self.assertEqual(a,self.main.read_bytes()); self.assertEqual(b,self.rc.read_bytes())
    def test_unfamiliar_runner_left_unmodified(self):
        self.rc.write_bytes(self.rc.read_bytes().replace(b'ProductName',b'OtherName'))
        a=self.main.read_bytes()
        with self.assertRaises(ValueError): configure(self.r)
        self.assertEqual(a,self.main.read_bytes())
    def test_reject_file_outside_runner(self):
        try:
            self.main.unlink()
            self.main.symlink_to(self.rc)
        except OSError: self.skipTest('symlinks not permitted in this runner')
        with self.assertRaises(ValueError): configure(self.r)

class Bundle(unittest.TestCase):
    def setUp(self):
        self.t=TemporaryDirectory(); self.addCleanup(self.t.cleanup); self.r=Path(self.t.name)
        data=self.r/'data'; assets=data/'flutter_assets'; assets.mkdir(parents=True)
        for f in [data/'app.so',data/'icudtl.dat',assets/'AssetManifest.bin']: f.write_bytes(b'test only')
        self.dnames=['luma_book_reader_native.exe','flutter_windows.dll','pdfium.dll','pdfrx_pdfium_gate.dll','flutter_inappwebview_windows_plugin.dll','file_selector_windows_plugin.dll']
        for name in self.dnames:
            data=bytearray(128); data[:2]=b'MZ'; data[60:64]=(80).to_bytes(4,'little'); data[80:86]=b'PE\0\0\x64\x86'
            (self.r/name).write_bytes(data)
    def test_expected_structural_inventory(self):
        self.assertEqual(validate(self.r)['architecture'],'x64')
    def test_missing_book_engine_rejected(self):
        (self.r/'pdfium.dll').unlink()
        with self.assertRaisesRegex(ValueError,'missing pdfium'): validate(self.r)
    def test_truncated_library_rejected(self):
        (self.r/'flutter_windows.dll').write_bytes(b'MZ')
        with self.assertRaisesRegex(ValueError,'truncated'): validate(self.r)
    def test_wrong_platform_rejected(self):
        p=self.r/self.dnames[0]; b=bytearray(p.read_bytes()); b[84:86]=bytes.fromhex('64aa'); p.write_bytes(b)
        with self.assertRaisesRegex(ValueError,'not a Windows x64'): validate(self.r)
    def test_missing_app_payload_rejected(self):
        (self.r/'data/app.so').write_bytes(b'')
        with self.assertRaisesRegex(ValueError,'missing data/app.so'): validate(self.r)

if __name__=='__main__': unittest.main()
