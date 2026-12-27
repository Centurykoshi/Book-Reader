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

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("windows_directory",type=Path)
    runner=parser.parse_args().windows_directory
    configure(runner)
    install_icon(runner)
