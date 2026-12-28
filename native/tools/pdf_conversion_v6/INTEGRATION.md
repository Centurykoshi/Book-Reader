# v6 offline asset packaging integration (not applied to shared workflow)
New folder native/tools/pdf_conversion_v6. Copy only source files, manifests,
licenses, build/verification/test scripts and package lock; do not commit
node_modules, generated src/*.generated.ts, proof output, public, assets, or
test fixture build output. Keep native/tools/pdf_conversion (v3) and existing
verify_reader_assets.py unchanged. No main/web production deployment.

## Build order for Windows and Android
From native/tools/pdf_conversion_v6:
    npm ci --ignore-scripts
    npm run build
This verifies 18 exact web source Git hashes and dependency lock versions,
generates offline v6 converter and four packaged OCR assets from exact pinned
npm contents, checks expected-assets.json for every byte and SHA, then
copies exactly 19 files into native/assets/pdf_conversion_v6. No runtime
download. It rejects missing/extra files and symlinks in the target.

Add only these Flutter pubspec entries, retaining all existing v3/reader assets:
    - assets/pdf_conversion_v6/converter-v6.html
    - assets/pdf_conversion_v6/ocr-manifest.json
    - assets/pdf_conversion_v6/source-manifest.json
    - assets/pdf_conversion_v6/NOTICE.txt
    - assets/pdf_conversion_v6/ocr-v1/
    - assets/pdf_conversion_v6/licenses/

Native app must not load OCR assets eagerly; the existing v6 bridge serves
the exact fixed four names from the local bundle only on actual OCR request,
checks byte count and SHA, gives 128KiB bounds, and keeps no shared raw
book/model buffer across owner epochs. Typical prose requires zero OCR asset
reads in actual fixture proof. Native converter asset is separate HTML;
existing EPUB renderer's authored-script CSP stays unchanged.

At repo/native gitignore, add assets/pdf_conversion_v6/ (build output).
At native/.gitattributes, ensure source files LF, notices exact raw bytes:
    tools/pdf_conversion_v6/notices/** -text
    tools/pdf_conversion_v6/tests/fixtures/*.pdf -text
    assets/pdf_conversion_v6/** -text
The existing * text=auto eol=lf rule preserves all 18 pinned source hashes.

## CI changes (separate next v6 integration commit only)
Current official native test workflow guarded to Centurykoshi/Book-Reader
public test branch stays unchanged this turn. Add before each Windows/Android
flutter pub get or build:
    - name: Generate verified local PDF conversion v6 assets
      working-directory: native/tools/pdf_conversion_v6
      run: |
        npm ci --ignore-scripts
        npm run build
PowerShell explicitly check LASTEXITCODE after each command (same existing style).

After existing native/tools/verify_reader_assets.py success:
Windows:
    python ./native/tools/pdf_conversion_v6/verify_bundle.py ./native/dist/windows/Luma-Book-Reader-Windows-x64.zip
Android working-directory native:
    python3 tools/pdf_conversion_v6/verify_bundle.py "$apk" --android
This independently checks exact real package bytes and prints complete package
size, not a guessed APK delta. Existing v3 converter and reader hash gate
continues separately.

On Linux parity job, use official installed Chrome:
    cd native/tools/pdf_conversion_v6
    npm ci --ignore-scripts
    npm run build
    python3 tests/fixtures.py
    LUMA_CHROMIUM=/usr/bin/google-chrome npm test
    python3 -B tests/package_assets.py
Fixture generator uses Pillow and DejaVu Serif (test-only). If runner lacks Pillow,
install the pinned test dependency using an approved package source; no reading
app dependency. Actual production artifact is never inferred from these tests.

## Local VS Code preparation
One time (or after converter revision changes), run the above two npm commands
from native/tools/pdf_conversion_v6; then normal Flutter pub get/run from native.
A deployed APK/EXE includes offline OCR; user doesn't install Node or download
models for reading. If assets absent, build should fail rather than silently
permit remote OCR or fall back to a different converter version.
