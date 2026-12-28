"""Check the source-only idempotent runner overlay. Full AOT is a later CI gate."""
import tempfile
import unittest
from pathlib import Path
from install_window_chrome import apply


class ChromeOverlayTest(unittest.TestCase):
    def setup(self, root):
        runner = root / "runner"
        runner.mkdir()
        (runner / "flutter_window.cpp").write_text(
            '#include "flutter_window.h"\n#include "native_auth.h"\n'
            '  RegisterPlugins(flutter_controller_->engine());\n'
            '  RegisterLumaNativeAuth(flutter_controller_->engine()->messenger());\n'
        )
        (runner / "win32_window.cpp").write_text(
            '#include "win32_window.h"\nWS_OVERLAPPEDWINDOW\n'
            '  return ShowWindow(window_handle_, SW_SHOWNORMAL);\n'
            '    case WM_DESTROY:\n      window_handle_ = nullptr;\n'
            '    case WM_DWMCOLORIZATIONCOLORCHANGED:\n'
            '      UpdateTheme(hwnd);\n      return 0;\n'
        )
        (runner / "CMakeLists.txt").write_text(
            '  "flutter_window.cpp"\n  "native_auth.cpp"\n'
            'target_link_libraries(\x24{BINARY_NAME} PRIVATE "dwmapi.lib")\n'
        )
        return runner

    def test_idempotent_and_preserves_standard_and_auth(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            runner = self.setup(root)
            apply(root)
            first = {p.name: p.read_bytes() for p in runner.iterdir()}
            apply(root)
            self.assertEqual(first, {p.name: p.read_bytes() for p in runner.iterdir()})
            flutter = (runner / "flutter_window.cpp").read_text()
            win32 = (runner / "win32_window.cpp").read_text()
            self.assertIn("RegisterLumaNativeAuth", flutter)
            self.assertEqual(flutter.count("RegisterLumaWindowChrome"), 1)
            self.assertIn("SW_SHOWMAXIMIZED", win32)
            self.assertIn("WS_OVERLAPPEDWINDOW", win32)
            self.assertNotIn("WS_POPUP", win32)
            self.assertIn("RefreshLumaWindowChrome", win32)
            self.assertTrue((runner / "window_chrome.cpp").is_file())

    def test_unknown_runner_rejected_before_write(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            runner = self.setup(root)
            (runner / "win32_window.cpp").write_text("unknown")
            before = {p.name: p.read_bytes() for p in runner.iterdir()}
            with self.assertRaises(ValueError):
                apply(root)
            self.assertEqual(before, {p.name: p.read_bytes() for p in runner.iterdir()})
