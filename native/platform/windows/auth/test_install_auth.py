from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from install_auth_runner import apply
class Overlay(unittest.TestCase):
    def test_only_expected_owned_runner_files(self):
        with TemporaryDirectory() as d:
            root=Path(d);run=root/'runner';run.mkdir()
            src=run/'flutter_window.cpp';cmake=run/'CMakeLists.txt'
            src.write_text('#include "flutter_window.h"\n  RegisterPlugins(flutter_controller_->engine());\n')
            cmake.write_text('add_executable(${BINARY_NAME} WIN32\n  "flutter_window.cpp"\n)')
            apply(root); a=src.read_text(); b=cmake.read_text()
            self.assertIn('RegisterLumaNativeAuth(flutter_controller_->engine()->messenger());',a)
            self.assertIn('target_link_libraries(${BINARY_NAME} PRIVATE Advapi32 Shell32)',b)
            self.assertTrue((run/'native_auth.cpp').exists())
            apply(root);self.assertEqual(a,src.read_text());self.assertEqual(b,cmake.read_text())
    def test_unknown_template_not_overwritten(self):
        with TemporaryDirectory() as d:
            root=Path(d);run=root/'runner';run.mkdir()
            src=run/'flutter_window.cpp';cmake=run/'CMakeLists.txt'
            src.write_text('foreign runner');cmake.write_text('foreign project')
            with self.assertRaises(ValueError):apply(root)
            self.assertEqual(src.read_text(),'foreign runner')
            self.assertFalse((run/'native_auth.cpp').exists())
if __name__=='__main__':unittest.main()
