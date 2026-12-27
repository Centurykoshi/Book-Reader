# Local native EPUB surface
Copy `lib/reader/epub_surface.dart` and `assets/epub/` to the Flutter application. Add the exact assets to pubspec:
```yaml
flutter:
  assets:
    - assets/epub/reader.html
    - assets/epub/licenses/
```
Use `NativeEpubSurface(book: book, appearance: appearance, session: session)`. Core native session supplies progress/previous/next/seek and optional selected text. Optional callback provides genuine selection range EPUB CFI. Fixed layout positions report original spine page number; reflowable EPUB only location/fraction/CFI. No fake fixed page count. No highlights persistence, dictionary UI, public sync, EPUB DRM, PDF conversion or other formats in this renderer milestone.

The compiled native shell owns file loading. The bundled trusted HTML asset is a dedicated content surface never loading a website. No network or local HTTP server. Native app-private EPUB bytes are transferred via bounded awaited JS chunks, without disclosing the file path. The trusted Foliate engine is the existing MIT source commit 78914aef4466eb960965702401634c2cb348e9b1; build patches only both iframe sandbox values to drop script permission, bundles only EPUB path and exact local DOMPurify 3.5.1. Blob chapter documents are sanitized and CSP-protected before assigning to script-disabled frames. Top-level navigation and native windows blocked, Android network loading disabled, CSP forbids HTTP(S) subresources/connection, book sections cannot access native bridge. Native handler checks random per-session token, bounded known typed events; no credential or arbitrary URL/command channel.

From `native/tools/epub`, after installing the existing web dependency lockfile at repository root, rebuild with `node scripts/build-epub.mjs`. Exact local old web reader dependency tree and upstream license files are reused; build-receipt.json records source hashes. Test `node tests/zip-preflight.mjs`; actual native device still requires installable Android APK/Windows WebView2 runner acceptance. Browser fixture smoke test requires a real Chromium binary, `node tests/epub-renderer.mjs`.
