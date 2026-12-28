# Immutable hybrid1 PDF reading edition

Revision `english-scan-v6-hybrid1`. This is a separate converter asset for a
per-book edition, not a replacement for english-scan-v6, v3 or v7. Keep each
edition's cache, receipt, exact reading positions and marks independent. Never
automatically rewrite a V6 or V3 reading copy. Host must select the exact
`PdfProgressiveEdition` descriptor, including revision envelope; explicit
previous-copy selection remains available. Old canonical V6 stays compatible.

The exact original PDF remains available. One small non-overlapping, direct,
opaque raster near a verified header/footer boundary can be retained as a
separate decoded PNG; no OCR for already-selectable mixed pages. Actual painted
geometry and pixel agreement must establish the real source raster; unsupported
forms, overlap, rotation, multiple/large artwork or uncertain layout stay visual.
Pure OCR pages retain existing conservative recognition plus the independent
dense-art guard; a scan with unexplained decorative art remains a facsimile.
No new artwork, model, network service or user-provided protected book is used.
Inherited PDF.js, fflate, Tesseract, model and all other notices are the same
pinned licensed canonical V6 assets and are packaged once under its existing
notices/asset directory. New source code is authored for this application.

Build after canonical V6 npm install/prepare (no new npm dependencies):
`node native/tools/pdf_conversion_hybrid1/prepare.mjs`.
It verifies exact parent source/codec/dependency and model hashes, copies the
source into an isolated temporary stage, and uses the pinned V6 generation
transforms with only local dependency resolution/shared model I/O adaptation.
Output under `native/assets/pdf_conversion_hybrid1/` consists of precisely
`converter-hybrid1.html` and `revision-manifest.json`, validated against the
checked-in expected pins. Generated assets are not committed to Git.
Add exactly those two paths to Flutter pubspec; do not copy the model.
Run `python native/tools/pdf_conversion_hybrid1/verify_bundle.py <package>`
(with `--android` for APK) alongside the original V6 asset verifier.

Canonical V6 build/source manifest and model bytes are unchanged. Hybrid1
archive marker, local inline PNG reference/page/dimension/MIME validation and
strict old/new cache/receipt identity must be checked by the native host.

## Local Windows hot reload and hosted gate

From repository root, install the pinned canonical converter dependencies and
generate both asset sets before Flutter reads pubspec, even for a flag-off app:

```sh
npm ci --prefix native/tools/pdf_conversion_v6
node native/tools/pdf_conversion_v6/prepare.mjs
node native/tools/pdf_conversion_hybrid1/prepare.mjs
cd native
flutter pub get
flutter run -d windows --dart-define=LUMA_PDF_V6_PREVIEW=true --dart-define=LUMA_PDF_HYBRID1_ENABLED=true
```

Only use the explicit hybrid-enabled flag on the separately reviewed build; old
revisions remain independently selectable. The current hosted actual Windows
gate does not imply Android media/device behavior or Android package proof.
The generated assets must also exist for a future Android build on this branch,
using the normal platform build lane. Do not download another model.

For exact hosted synthetic fixture bytes, use
`python -m pip install PyMuPDF==1.26.6 Pillow==13.0.0` in the existing test
environment, then `python native/tools/pdf_conversion_hybrid1/tests/create-fixtures.py <output-dir>`.
The script checks both hashes and refuses a platform-dependent output mismatch;
generate under the verified Linux lane and transfer the small ephemeral
self-authored fixture to a Windows job if necessary. Do not check fixture
binaries into Git. No real/user book is used by this test.
