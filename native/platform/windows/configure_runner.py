"""Configure only known markers in a freshly generated Flutter 3.50.4 Windows runner.

No changes to shared Dart, packages, website, credentials or existing books.
Fails before any write on an unexpected template shape. Idempotent.
"""
from pathlib import Path
import argparse
import base64
import hashlib
import re

TITLE = "Luma Book Reader"
PROJECT = "luma_book_reader_native"

def configure(root: Path) -> None:
    root = root.resolve()
    main = root / "runner" / "main.cpp"
    rc = root / "runner" / "Runner.rc"
    paths = [main, rc]
    for p in paths:
        if p.is_symlink() or root not in p.resolve().parents:
            raise ValueError("unexpected runner path")
    original = {p:p.read_bytes() for p in paths}
    def decoded(p):
        return original[p].decode("utf-8-sig")
    text = decoded(main)
    expected = f'window.Create(L"{PROJECT}",'
    final = f'window.Create(L"{TITLE}",'
    if text.count(expected)+text.count(final) != 1:
        raise ValueError("unrecognized runner window-title marker; source left alone")
    updated = {main:text.replace(expected, final)}
    r = decoded(rc)
    # Preserve binary filename/version/compiler-controlled manifest fields.
    for field, value in [("ProductName", TITLE), ("FileDescription", TITLE)]:
        pattern = rf'(VALUE\s+"{field}",\s*")([^"\r\n]*)(")'
        match = re.search(pattern,r)
        if not match or len(re.findall(pattern,r))!=1:
            raise ValueError("unrecognized version-info marker: "+field)
        prior = match.group(2)
        if prior.removesuffix(r"\0") not in (PROJECT, TITLE):
            raise ValueError("non-template version info; refusing to replace "+field)
        ending = r"\0" if prior.endswith(r"\0") else ""
        r = r[:match.start(2)] + value + ending + r[match.end(2):]
    updated[rc]=r
    for p,s in updated.items():
        bom=b'\xef\xbb\xbf' if original[p].startswith(b'\xef\xbb\xbf') else b''
        encoded=bom+s.encode('utf-8')
        if encoded!=original[p]:
            p.write_bytes(encoded)

def install_icon(root:Path):
    target=root/"runner"/"resources"/"app_icon.ico"
    if not target.is_file() or target.is_symlink() or root.resolve() not in target.resolve().parents:
        raise ValueError("Expected a freshly generated runner app icon")
    source=Path(__file__).with_name("brand")/"app_icon.ico.base64"
    data=base64.b64decode(b"".join(source.read_bytes().split()),validate=True)
    if hashlib.sha256(data).hexdigest()!="52f41dcc648ec5ae55c580573feb3c7b9cb0ce7704c9362178ab03a1760e4b05":
        raise ValueError("Unexpected Luma icon bytes")
    target.write_bytes(data)

def configure_legacy_webview_msvc(root:Path):
    """MSVC STL1011 narrowly scoped upstream plugin compatibility.
    
    The locked flutter_inappwebview_windows 0.6.0 uses /await and
    <experimental/coroutine>. Visual Studio 2026 MSVC 14.52 supports it
    but requires the documented acknowledgement macro. Do not modify
    shared C++ flags, package cache or app code.
    """
    target=root/"CMakeLists.txt"
    raw=target.read_bytes()
    if target.is_symlink() or root.resolve() not in target.resolve().parents:
        raise ValueError("Unexpected Windows CMake path")
    anchor=b"include(flutter/generated_plugins.cmake)"
    define=b"_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS"
    if anchor not in raw or raw.count(anchor)!=1:
        raise ValueError("Unexpected generated plugin inclusion")
    if define in raw:
        if raw.count(define)!=1: raise ValueError("Repeated compatibility define")
        return
    nl=b"\r\n" if b"\r\n" in raw else b"\n"
    block=nl.join([
        b"",
        b"",
        b"# Compatibility for locked flutter_inappwebview_windows 0.6.0 on MSVC 14.52.",
        b"# STL1011 documents this narrow opt-in for its legacy coroutine header.",
        b"if(MSVC AND TARGET flutter_inappwebview_windows_plugin)",
        b"  target_compile_definitions(flutter_inappwebview_windows_plugin PRIVATE",
        b"    _SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)",
        b"endif()",
    ])
    target.write_bytes(raw.replace(anchor,anchor+block))

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("windows_directory",type=Path)
    runner=parser.parse_args().windows_directory
    configure(runner)
    install_icon(runner)
    configure_legacy_webview_msvc(runner)
