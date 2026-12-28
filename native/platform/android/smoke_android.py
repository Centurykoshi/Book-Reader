#!/usr/bin/env python3
"""Android emulator UI smoke. Synthetic fixtures ONLY; never use a user's device."""
from __future__ import annotations
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import time
import xml.etree.ElementTree as ET
from zipfile import ZipFile

APP = "com.centurykoshi.lumareader.syncpreview"
ACTIVITY = "com.centurykoshi.lumareader.MainActivity"
RAW_SHA = "375beb5f1e85e42635d905c06cc5f9892fd4237fa6dafe109176147253e06c55"
EPUB_SHA = "e72eeda32d6026a81fe1b79f4a2c08785f6ffe47f9e45015496c25c52e9ef443"
REV = "prose-dialogue-v3"
MARKER = f"{RAW_SHA}-{REV}.reader-ready.json"
ROOT = Path(__file__).resolve().parents[2]
OUT = Path(os.environ["LUMA_ANDROID_SMOKE_OUTPUT"]).resolve()
SERIAL = os.environ.get("ANDROID_SERIAL", "")
APK = Path(os.environ["LUMA_ANDROID_SMOKE_APK"]).resolve()

def require(ok, msg):
    if not ok:
        raise RuntimeError(msg)

def adb(*args, timeout=30, check=True):
    p = subprocess.run(["adb", "-s", SERIAL, *args], capture_output=True, timeout=timeout)
    if check and p.returncode != 0:
        # No arbitrary stdout or private file paths in output.
        raise RuntimeError(f"ADB {args[0]} failed ({p.returncode})")
    return p.stdout

def shell(*args, timeout=30, check=True):
    return adb("shell", *args, timeout=timeout, check=check).decode("utf-8", "replace").strip()

def guard():
    require(os.environ.get("GITHUB_ACTIONS") == "true", "Hosted CI only")
    require(os.environ.get("GITHUB_REPOSITORY") == "Centurykoshi/Book-Reader", "Wrong repository")
    require(os.environ.get("LUMA_ANDROID_RUNTIME_SMOKE") == RAW_SHA, "Wrong fixture gate")
    require(re.fullmatch(r"emulator-[0-9]{4,5}", SERIAL), "Refusing non-emulator serial")
    require(shell("getprop", "ro.kernel.qemu") == "1", "Refusing non-emulator hardware")
    require(shell("getprop", "sys.boot_completed") == "1", "Android boot incomplete")
    require("x86_64" in shell("getprop", "ro.product.cpu.abilist"), "Wrong emulator ABI")
    require(APK.is_file(), "Expected dedicated debug smoke APK")
    require(f"package:{APP}" not in shell("pm", "list", "packages", APP).splitlines(),
            "Refusing to replace an existing installation")
    require(not OUT.exists(), "Refusing to overwrite previous receipts")
    OUT.mkdir(parents=True)

def tree():
    # The emulator has only our synthetic app and stock DocumentsUI.
    shell("rm", "-f", "/sdcard/luma-runtime-smoke.xml")
    dumped = shell("uiautomator", "dump", "/sdcard/luma-runtime-smoke.xml", timeout=20)
    require("dumped to" in dumped.lower(), "No fresh UI hierarchy")
    xml = adb("exec-out", "cat", "/sdcard/luma-runtime-smoke.xml", timeout=15)
    return ET.fromstring(xml)

def labels(n):
    return [n.get("text", "").strip(), n.get("content-desc", "").strip()]

def norm(s):
    return " ".join(re.findall(r"[a-z0-9]+", s.lower()))

def visible(n):
    if n.get("enabled") == "false":
        return False
    m = re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", n.get("bounds", ""))
    if not m:
        return False
    x, y, xx, yy = map(int, m.groups())
    return xx > x and yy > y

def tap_node(n):
    x, y, xx, yy = map(int, re.findall(r"\d+", n.get("bounds", "")))
    shell("input", "tap", str((x + xx)//2), str((y + yy)//2))

def pick_node(root, predicate):
    return next((n for n in root.iter("node") if visible(n) and any(predicate(v) for v in labels(n) if v)), None)

def wait(label, fn, seconds=45, delay=1):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        try:
            value = fn()
            # XML UI leaf nodes have zero children and are false under Python's
            # legacy ElementTree truthiness, despite matching an actionable control.
            if isinstance(value, ET.Element) or bool(value):
                return value
        except (RuntimeError, subprocess.TimeoutExpired, ET.ParseError):
            pass
        time.sleep(delay)
    raise RuntimeError(f"Timed out: {label}")

def wait_node(pred, label, seconds=45):
    return wait(label, lambda: pick_node(tree(), pred), seconds)

def click_label(value, seconds=45):
    return tap_node(wait_node(lambda x: norm(x) == norm(value), value, seconds))

def screenshot(name):
    p = OUT / name
    data = adb("exec-out", "screencap", "-p")
    require(data.startswith(b"\x89PNG\r\n\x1a\n") and len(data) > 10000, "No real screenshot")
    p.write_bytes(data)
    return p

def image_words(p, psm):
    result = subprocess.run(["tesseract", str(p), "stdout", "--psm", str(psm)],
                            capture_output=True, text=True, timeout=25, check=True)
    return norm(result.stdout)

def visible_words(words, name, seconds=80):
    # Positive proof uses actual rendered pixels, never shell-only labels.
    want = norm(words)
    p = OUT / name
    def check():
        screenshot(name)
        return want in image_words(p, 11) or want in image_words(p, 6)
    wait(f"reader painted {name}", check, seconds)
    return p

def open_picker(filename):
    click_label("Import books")
    def in_picker():
        t = tree()
        return t if any("documentsui" in n.get("package", "") for n in t.iter("node")) else None
    t = wait("Android system document picker", in_picker)
    target = lambda s: norm(s) == norm(filename)
    item = pick_node(t, target)
    if item is None:
        # Stock Android DocumentsUI may initially show Recent. Use actual root
        # controls, not fixed click coordinates or hidden application imports.
        opens = pick_node(t, lambda s: norm(s) in {
            "show roots", "open navigation drawer", "open navigation menu", "navigate up"})
        if opens is not None:
            tap_node(opens)
            downloads = wait_node(lambda s: norm(s) in {"downloads", "download"},
                                  "Downloads root", 20)
            tap_node(downloads)
        else:
            direct = pick_node(t, lambda s: norm(s) in {"downloads", "download"})
            if direct is not None:
                tap_node(direct)
        item = wait_node(target, filename, 30)
    tap_node(item)
    # App must be foregrounded again; no confirming a system dialog by guessing.
    wait("returned to genuine reader", lambda: any(APP == n.get("package", "")
         for n in tree().iter("node")), 60)

def push_fixture(local, remote, digest):
    data = local.read_bytes()
    require(hashlib.sha256(data).hexdigest() == digest, "Wrong original synthetic fixture")
    adb("push", str(local), remote)
    require(hashlib.sha256(adb("exec-out", "cat", remote)).hexdigest() == digest,
            "Emulator fixture differs from checked-in original")
    # DownloadsProvider commonly sees already-present public files via its
    # filesystem view; the media scan is supplemental, not a bypass import.
    shell("am", "broadcast", "-a", "android.intent.action.MEDIA_SCANNER_SCAN_FILE",
          "-d", "file://" + remote, check=False)

def fixture_receipt():
    matches = shell("run-as", APP, "find", ".", "-type", "f", "-name", MARKER)
    paths = [p for p in matches.splitlines() if p.endswith("/" + MARKER)]
    if not paths:
        return False
    require(len(paths) == 1, "Ambiguous fixture receipt")
    p = paths[0]
    require(re.fullmatch(r"\./[a-zA-Z0-9_./-]+", p) and ".." not in p.split("/"), "Unexpected fixture path")
    m = json.loads(adb("exec-out", "run-as", APP, "cat", p))
    require(m.get("schema") == 1 and m.get("sourceId") == RAW_SHA and m.get("revision") == REV,
            "Wrong real renderer receipt identity")
    require(m.get("firstPosition") is True and m.get("fixtureTextVisible") is True,
            "Reader not actually relocated/painted")
    require(m.get("createdAtMs", 0) >= START_MS - 5000, "Stale renderer receipt")
    epub = adb("exec-out", "run-as", APP, "cat", p.removesuffix(".reader-ready.json") + ".epub")
    require(len(epub) == m.get("epubBytes"), "Generated bytes mismatch")
    require(hashlib.sha256(epub).hexdigest() == m.get("epubSha256"), "Generated digest mismatch")
    with ZipFile(io.BytesIO(epub)) as z:
        require(z.read("mimetype") == b"application/epub+zip", "Generated file not EPUB")
    return m

def launch():
    shell("am", "start", "-W", "-n", f"{APP}/{ACTIVITY}")
    wait_node(lambda s: norm(s) == "import books", "Luma library")
    print("Actual library Import books control located", flush=True)

def no_default_network():
    active = re.search(r"^\s*Active default network:\s*(none|null)\s*$",
                       shell("dumpsys", "connectivity"), re.MULTILINE | re.IGNORECASE)
    return bool(active)

def offline():
    shell("cmd", "connectivity", "airplane-mode", "enable")
    shell("svc", "wifi", "disable")
    shell("svc", "data", "disable")
    require(shell("settings", "get", "global", "airplane_mode_on") == "1",
            "Could not establish airplane-mode test")
    require(shell("settings", "get", "global", "wifi_on") == "0", "Wi-Fi still enabled")
    wait("no active default network", no_default_network, 35)

def return_library():
    # The compact Flutter reader owns back-navigation.
    shell("input", "keyevent", "KEYCODE_BACK")
    wait_node(lambda s: norm(s) == "import books", "back to Luma library")

def saved_book_node(root, filename):
    expected = norm(filename)
    require(expected in {"little window", "prose"}, "Unexpected synthetic shelf title")
    nodes = [n for n in root.iter("node") if visible(n) and n.get("package") == APP]
    # NativeBook derives display title from the original selected file name.
    # Prefer the exact visible label. Some Flutter accessibility trees merge
    # metadata into the card's content description; allow only a matching
    # title prefix followed by the expected format, never a generic substring.
    exact = [n for n in nodes if any(norm(s) == expected for s in labels(n))]
    matches = exact or [n for n in nodes if any(norm(s).startswith(expected + " " + fmt)
                for s in labels(n) for fmt in ("epub", "pdf"))]
    by_bounds = {n.get("bounds"): n for n in matches}
    return next(iter(by_bounds.values())) if len(by_bounds) == 1 else None

def open_saved_book(filename):
    t = wait("unique persisted synthetic shelf tile", lambda: saved_book_node(tree(), filename), 45)
    tap_node(t)
    print("Actual persisted shelf tile selected", flush=True)

def dictionary_editable(root):
    # A Flutter TextField may expose its placeholder in a separate hint
    # property or merge it with semantics. Trust the actual focused native
    # accessibility EditText rather than requiring a literal placeholder.
    fields = [n for n in root.iter("node")
              if visible(n) and n.get("package") == APP
              and n.get("class", "").endswith(".EditText")]
    focused = [n for n in fields if n.get("focused") == "true"]
    if len(focused) == 1:
        return focused[0]
    if not focused and len(fields) == 1:
        return fields[0]
    return None

def keyboard_visible(root, diagnostics):
    return (any("inputmethod" in n.get("package", "").lower() for n in root.iter("node"))
            or bool(re.search(r"\b(?:mInputShown|mIsInputViewShown)=true\b", diagnostics)))

def dictionary_check():
    click_label("Dictionary")
    field = wait("focused enabled dictionary EditText", lambda: dictionary_editable(tree()), 45)
    tap_node(field)
    shell("input", "text", "serene")
    def typed():
        n = dictionary_editable(tree())
        return n if n is not None and any("serene" in norm(s) for s in labels(n)) else None
    wait("actual dictionary input contains serene", typed, 15)
    # Prefer the visible dialog's actual search icon. Some Android Flutter
    # accessibility builds omit tooltips; submit through the keyboard then.
    action = pick_node(tree(), lambda s: norm(s) == "look up")
    if action is not None:
        tap_node(action)
    else:
        shell("input", "keyevent", "KEYCODE_ENTER")
    if keyboard_visible(tree(), shell("dumpsys", "input_method")):
        shell("input", "keyevent", "KEYCODE_BACK")
    # Positive proof is the genuine bundled WordNet definition displayed on
    # actual pixels, not an input field containing only the term 'serene'.
    # Bundled English shard entry: "not agitated; without losing self-possession".
    visible_words("not agitated", "android-offline-dictionary.png", 55)
    require(no_default_network(), "Dictionary lookup was not offline")
    close = wait_node(lambda s: norm(s) == "close", "dictionary Close control", 15)
    tap_node(close)
    wait_node(lambda s: norm(s) == "import books", "after dictionary")

def main():
    global START_MS
    guard()
    START_MS = int(time.time()*1000)
    result = {"schema": 1, "androidEmulator": True, "apkMode": "debug x86_64 (not delivered ARM64)",
              "offline": False, "pdfEpubReceipt": False, "pdfScreenshotPaint": False,
              "directEpubPaint": False, "offlineReopen": False, "pageTurn": False,
              "convertedPdfOfflineReopen": False, "dictionaryAttempted": False, "offlineDictionary": False}
    try:
        adb("install", str(APK), timeout=120)
        require(shell("run-as", APP, "id").startswith("uid="), "Dedicated debug package not accessible")
        shell("wm", "size", "1080x1920")
        shell("wm", "density", "440")  # approx 393 logical dp, compact reader
        shell("input", "keyevent", "82")
        push_fixture(ROOT/"test/fixtures/reflow/prose.pdf", "/sdcard/Download/prose.pdf", RAW_SHA)
        push_fixture(ROOT/"test/fixtures/native_sample/original/little-window.epub",
                     "/sdcard/Download/little-window.epub", EPUB_SHA)
        offline()
        result["offline"] = True
        launch()
        screenshot("android-library-before-import.png")
        open_picker("prose.pdf")
        print("Stock DocumentsUI PDF picker returned to app", flush=True)
        m = wait("fresh Android converted EPUB paint + CFI receipt", fixture_receipt, 180, 2)
        (OUT/"conversion-reader-ready.json").write_text(json.dumps(m, indent=2) + "\n")
        result["pdfEpubReceipt"] = True
        print("Generated EPUB digest, actual paint and CFI receipt verified", flush=True)
        visible_words("small luminous window faces the garden", "android-converted-pdf.png")
        result["pdfScreenshotPaint"] = True
        return_library()
        open_picker("little-window.epub")
        visible_words("windowsill was serene", "android-original-epub.png")
        result["directEpubPaint"] = True
        print("Direct original EPUB visibly painted", flush=True)
        # A genuine horizontal swipe in the reading surface exercises the
        # actual WebView gesture / navigation path, not synthetic JS injection.
        shell("input", "swipe", "875", "800", "175", "800", "250")
        visible_words("luminous white lamp", "android-epub-next-page.png", 45)
        result["pageTurn"] = True
        shell("am", "force-stop", APP)
        launch()
        screenshot("android-persisted-shelf-after-restart.png")
        open_saved_book("little-window")
        visible_words("luminous white lamp", "android-epub-reopen.png", 80)
        require(shell("settings", "get", "global", "airplane_mode_on") == "1", "Airplane mode changed")
        require(shell("settings", "get", "global", "wifi_on") == "0", "Wi-Fi changed")
        require(no_default_network(), "Default network returned during offline test")
        result["offlineReopen"] = True
        return_library()
        open_saved_book("prose")
        visible_words("small luminous window faces the garden", "android-converted-pdf-reopen.png")
        result["convertedPdfOfflineReopen"] = True
        print("Converted PDF reopened offline", flush=True)
        return_library()
        result["dictionaryAttempted"] = True
        dictionary_check()
        result["offlineDictionary"] = True
        print("Offline bundled dictionary result verified", flush=True)
    finally:
        (OUT/"runtime-state.json").write_text(json.dumps(result, indent=2) + "\n")
        if not all(result[k] for k in ("offline", "pdfEpubReceipt", "pdfScreenshotPaint",
                 "directEpubPaint", "pageTurn", "offlineReopen", "convertedPdfOfflineReopen", "offlineDictionary")):
            try:
                screenshot("android-runtime-failure.png")
            except Exception:
                pass
        # Only fixture-related stage messages, no full logs or paths.
        try:
            logs = adb("logcat", "-d", "-s", "flutter:I", timeout=10).decode("utf-8", "replace")
            safe = []
            for ln in logs.splitlines():
                p = re.search(r"LUMA_EPUB_STAGE (Trusted local reader and bridge ready|Local book transfer completed|Hosted fixture painted and relocated)", ln)
                if p:
                    safe.append(p.group(0))
            (OUT/"renderer-stage.txt").write_text("\n".join(safe[-20:]) + "\n")
        except Exception:
            pass
    print(json.dumps(result))

if __name__ == "__main__":
    main()
