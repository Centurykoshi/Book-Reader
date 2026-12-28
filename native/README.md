# Luma Book Reader — native preview

**Development handoff, not a release.** Read [DEVELOPMENT_HANDOFF.md](DEVELOPMENT_HANDOFF.md) first for the exact completed source, separately published v6/v7 work, verified and unverified behavior, and build/testing instructions. [Native releases](RELEASES.md) explains installation and upgrade safety. The capability table below describes the earlier native preview baseline; the handoff records subsequent work.

A separate Flutter/Dart app for Windows and Android. This native account integration milestone uses the existing Luma website only for explicit account authentication and metadata sync, never for its application interface or book rendering. It does not wrap the website. Native Flutter widgets provide the library, Appearance controls and reading chrome; the original PDF is rendered by native PDFium (pdfrx). The isolated EPUB-content view alone uses a packaged Foliate renderer, with untrusted book scripts and external resource requests blocked.

## Current milestone and honest limits
| Capability | Native preview |
|---|---|
| PDF and standards-compliant DRM-free EPUB | Actual local native renderer adapters; verify on target devices |
| File picker, exact-byte SHA-256 renamed-file dedup, missing-file reconnect | Device-private files; same hash only; no book upload |
| Reading position, library, appearance | Local-first, separate owner and guest data. Existing web metadata schema only; oversize/local-only books and unsupported local dictionary entries stay on device. |
| WordNet English and FreeDict Hindi dictionary, synonyms, saved meanings | Bundled original licensed offline packs; lazy shard decoding, no network |
| Library search, recent books, visual themes/custom font/EPUB layout | Actual Flutter UI and EPUB styling |
| PDF artwork and page navigation | Original colors and native PDFium; Auto uses the original web PDF.js conversion revision to generate an actual local EPUB, then the same Foliate reading engine. Original PDF remains available; on unsupported conversion, Original opens with a clear nonblocking reason. Real same-input parity and hosted native rendering must pass before delivery. |
| Google sign-in, cross-device account vocabulary/appearance/shelf sync | Internal platform/auth integration candidate; system-browser OAuth/PKCE, OS-protected session, owner-scoped offline journal. Actual signed-in user/device flow must be verified. Guest/local files remain independent; explicit link copies metadata only. |
| Actual EPUB/converted PDF page-turn effect and paper sound | Existing web flip animation and local CC0 rustle; preference saved locally. Actual target-device animation/audio verification pending. |
| Notes, pen/ink, saved highlights and selected H color applying to marks | Pending actual renderer/anchor persistence; controls stay disabled |
| Other web formats (MOBI, AZW3, FB2, CBZ, TXT, Markdown, HTML, DOCX) | Not supported in this native milestone |
| Windows and Android packages | Build and verify separately on their platform CI; not an installer/store release |

The original licensed dictionary data contains 53 gzip shards (7,267,188 bytes), plus redistribution notices/source. All are installed so first launch works offline. Book files, annotation content, source passages and local file paths are never uploaded by the native preview. Do not uninstall an Android preview containing important local reading data.

## Build
Pinned Flutter stable **3.50.4** / Dart **3.14.4**. See `platform/windows/README.md` (Windows with Visual Studio C++; portable directory ZIP) and `platform/android/README.md` (Android toolchain; ARM64 release-mode preview APK, ephemeral test signature). The native build workflow is scoped exclusively to the authorized branch `native/windows-android-preview`.

From this `native/` project:
```sh
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
```

The tests use tiny original synthetic PDF/EPUB fixtures, renamed identical bytes, changed content and malformed inputs; no personal books or authenticated data. Do not infer actual renderer or target-device runtime verification from source-only, model or packaging tests.

## Licenses
See included exact platform PDFium notices in `assets/native-notices/`, dictionary `NOTICE.txt`, WordNet license, FreeDict GPL source and notices, and the EPUB engine licenses in `assets/epub/licenses/`. PDFium and pdfrx have their own dependency notices; the packaged native binaries and all runtime dependencies must be preserved together.
