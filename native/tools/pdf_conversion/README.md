# Exact web PDF conversion, native content-only bridge

Source files listed in web-source-manifest.json byte-match Git blobs at b579b743.
The build transforms only worker URL/transport wiring, retains original source,
PDF.js, text layout/structure/permission/budget/fixed PNG behavior and EPUB pack.
The generated trusted HTML is committed at ../../assets/pdf_conversion/converter.html.
No externally loaded page or book bytes are used.

Reproduce with the repository root's existing npm lock (PDF.js 5.7.284,
fflate 0.8.4, Prism 1.30.0, esbuild 0.28.2, Vite 7.3.8,
Playwright core 1.66.1). Run npm ci from the repository root to install
the existing exact web dependency tree; no independent tool dependency
resolution is required. Then cd native/tools/pdf_conversion and run npm run build.
Source file integrity can be checked via Git blob SHA-1 from the manifest.
The native app directly uses the checked-in asset; users need no Node/npm.

Use LUMA_CHROMIUM to point the test at an authorized hosted Chromium/Edge binary
and run npm test from this directory. It executes the **unmodified** original
web converter with a real Blob in Vite and the native local file-origin
converter with actual bounded native-like range/ZIP chunk bridge. Compares all
generated ZIP entries excluding only OPF timestamp, plus fixed-page/fallback
decisions for original synthetic fixtures. Native file will retain the real
source-page EPUB layout and mixed images. Managed browser executable is absent
and official headless download blocked, so runtime proof is pending hosted CI.
Actual Flutter bridge tests exercise bounded source reads, wrong chunk rejection,
atomic cache, ZIP validation, identities, original preservation; fixture EPUB
used there is test data, not claimed conversion.

No production website deployment, no network for conversion itself. A source
hash keyed app-private cache stores actual derived EPUB and receipt; original
PDF is retained. The shell uses NativePdfConversionView and Scout's actual
NativeConvertedPdfSurface; any failure must show readable Original with
honest reason, not approximate PDFium reflow.

The original source files are not duplicated in the repository: prepare_sources.mjs
recreates local build/test copies only after verifying every Git blob hash against
the existing b579b743-equivalent root src tree. A changed source fails rather than
silently rebuilding an unrelated converter. The parity runner also checks the
checked-in HTML digest before execution, discovers real hosted Edge/Chrome binaries
and refuses to claim parity if the browser is missing. Malformed PDFs must fallback
on both paths; safely exposed Native error detail can differ from raw parser error.
