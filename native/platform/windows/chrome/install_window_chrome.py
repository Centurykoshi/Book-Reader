"""Idempotently install window chrome for the pinned Flutter Win32 runner.

Only exact known template markers are touched, preserving native auth overlay
and standard Win32 window styles. Unknown runner shapes fail before writes.
"""
from pathlib import Path
import sys

def apply(root: Path):
    root = root.resolve()
    runner = root / "runner"
    paths = [runner / name for name in ("flutter_window.cpp", "win32_window.cpp", "CMakeLists.txt")]
    here = Path(__file__).parent
    copies = [runner / name for name in ("window_chrome.h", "window_chrome.cpp")]
    for path in paths + copies:
        if path.is_symlink() or runner.resolve() not in path.resolve().parents:
            raise ValueError("Refusing external runner file")
    original = {p: p.read_bytes() for p in paths}
    changed = {p: value.decode("utf-8") for p, value in original.items()}
    def replace(path, old, new):
        text = changed[path]
        if text.count(new) == 1:
            return
        if text.count(old) != 1:
            raise ValueError("Unexpected generated runner marker: " + old[:75])
        changed[path] = text.replace(old, new, 1)
    flutter, win32, cmake = paths
    # Normalize CRLF only for marker matching, then preserve original EOL.
    for p in paths:
        changed[p] = changed[p].replace("\r\n", "\n")
    replace(flutter, '#include "flutter_window.h"', '#include "flutter_window.h"\n#include "window_chrome.h"')
    marker = '  RegisterPlugins(flutter_controller_->engine());'
    replace(flutter, marker, marker + '\n  RegisterLumaWindowChrome(flutter_controller_->engine()->messenger(), GetHandle());')
    replace(win32, '#include "win32_window.h"', '#include "win32_window.h"\n#include "window_chrome.h"')
    if "WS_OVERLAPPEDWINDOW" not in changed[win32]:
        raise ValueError("Expected standard native window style")
    replace(win32, '  return ShowWindow(window_handle_, SW_SHOWNORMAL);', '''  // First Flutter frame only. Keep all standard restore/minimize/close controls.
  ShowWindow(window_handle_, SW_SHOWMAXIMIZED);
  // A launcher STARTUPINFO may override the first ShowWindow request.
  if (!IsZoomed(window_handle_)) ShowWindow(window_handle_, SW_SHOWMAXIMIZED);
  return IsWindowVisible(window_handle_) != FALSE;''')
    replace(win32, '    case WM_DESTROY:\n      window_handle_ = nullptr;',
            '    case WM_DESTROY:\n      ForgetLumaWindowChrome(hwnd);\n      window_handle_ = nullptr;')
    replace(win32, '''    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;''', '''    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      RefreshLumaWindowChrome(hwnd);
      return 0;
    case WM_SETTINGCHANGE:
    case WM_THEMECHANGED:
      RefreshLumaWindowChrome(hwnd);
      break;''')
    replace(cmake, '  "flutter_window.cpp"', '  "flutter_window.cpp"\n  "window_chrome.cpp"')
    # The pinned runner already links dwmapi.lib for its default theme.
    if '"dwmapi.lib"' not in changed[cmake]:
        raise ValueError("Expected pinned DWM linkage")
    assets = {target: (here / target.name).read_bytes() for target in copies}
    for p, text in changed.items():
        if b"\r\n" in original[p]:
            text = text.replace("\n", "\r\n")
        encoded = text.encode("utf-8")
        if encoded != original[p]:
            p.write_bytes(encoded)
    for target, data in assets.items():
        if not target.exists() or target.read_bytes() != data:
            target.write_bytes(data)

if __name__ == "__main__":
    apply(Path(sys.argv[1]))
