# Luma Book Reader — native releases

The native Windows and Android applications are part of this repository. Find published test packages on the [Book-Reader GitHub Releases page](https://github.com/Centurykoshi/Book-Reader/releases). The existing [web reader](https://bookwarmlight.vercel.app/) is separate and is not replaced or deployed by a native release.

## Download the correct build

Use the binary assets attached to a **named native release**, not GitHub's automatically generated "Source code" ZIP or tarball. Read that release's exact source commit, build mode, architecture, checksum and verification notes. A native preview is not a Microsoft Store or Play Store release.

| Platform | Asset | What you need |
| --- | --- | --- |
| Windows 10/11 x64 | Versioned portable Windows x64 ZIP | Extract the complete folder; Microsoft x64 Visual C++ runtime and WebView2 Evergreen runtime if not already installed. |
| Android ARM64 (arm64-v8a) | Versioned release-mode preview APK | A compatible ARM64 Android device; package identity and signing details in the release notes. No other ABI or physical-device claim is implied. |
| Source | GitHub's source archive for the exact release tag | Flutter/Dart development environment; not an installable program. |

Verify each binary against its published SHA-256 value before opening or installing. On Windows: `Get-FileHash -Algorithm SHA256 -LiteralPath <downloaded-file>`. On Linux: `sha256sum <downloaded-file>`. Compare every character with the matching release checksum. A checksum identifies these bytes; it is not a publisher signature.

### Windows: run the portable reader

1. Extract the entire Windows ZIP into a new folder. Do not run from inside the archive, or copy only the EXE.
2. Open `luma_book_reader_native.exe`. Leave the DLLs and `data/` folder alongside it.
3. If a required runtime is missing, obtain the [x64 Visual C++ redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist) or [WebView2 Evergreen runtime](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/distribution) from Microsoft. Ordinary readers do not need Visual Studio, Flutter, or Developer Mode.
4. Import a DRM-free EPUB or PDF using **Import books**. Use **Original** when a PDF's fixed layout needs to be preserved. Converting a PDF creates a separate local reading copy; the original is retained.

The portable ZIP may be unsigned. Do not disable your system's security protections or trust an unrelated download. The application stores its library separately from the extracted program folder, under its private Windows app-data directory. When testing an update, close the old reader first and extract the new program to another folder; keep the old folder and original books. For the current Windows identity, private data is under `%APPDATA%\com.centurykoshi\Luma Book Reader\luma-native-v1`. If this contains important reading data, make a private offline backup while the app is closed. A backup is not a verified cross-version migration; never overwrite an existing library to try a restore.

### Android: install without risking an existing library

Download the ARM64 APK from the exact release, then open it with Android's normal package installer. Only grant installation permission to the trusted source you chose. Do not disable Play Protect or other security protection.

**Keep your earlier Luma app installed.** Earlier preview APKs used temporary test signatures. Android updates require the same application ID, a compatible signing certificate and version code; a newly generated test key should not be expected to update an older APK. If installation reports a signature conflict, stop. Never uninstall an existing reader or clear its data merely to install a new test build. Those actions can delete your local library, notes and reading progress.

A release explicitly labelled **side-by-side offline test** uses a separately identified package, so it does not overwrite the older app or its private files. It starts with its own empty library; import original files again if needed. It does not register the older app's OAuth callback or support account sign-in. A separate package is not a migration. To provide normal updates in the future, the owner must control and consistently reuse a securely stored signing key; never commit or distribute the private key.

The package's exact Android application ID, visible label, version code and signing-certificate SHA-256 must be named in its release notes. The Android documentation explains [application identity](https://developer.android.com/build/configure-app-module) and [signing](https://developer.android.com/studio/publish/app-signing).

## What is local, and what can sync?

- PDF and standards-compliant DRM-free EPUB files, their locally generated reading copies, book notes/highlights (where enabled), selected passages and private file paths stay on the importing device. There is no new full-file upload. Keep your original books; app-data clearing, browser storage clearing and uninstalling are not backups.
- The native reader's English WordNet and Hindi FreeDict dictionaries are packaged, not downloaded as a first-use requirement. Lookup availability depends on the bundled entry; the reader does not invent missing translations.
- When a specific package explicitly supports sign-in, its system-browser OAuth/account path can sync supported shelf metadata, reading positions, appearance and saved vocabulary meanings using the existing account service. A same-byte renamed book can reconnect to the same identity, but the other device still needs the original file. Notes/highlights, local book bytes and saved-meaning source locations are not synced. Guest and signed-in local data are separate; account authentication and signed-in two-device behavior require their own real tests. Offline-only packages omit sign-in.
- Newer progressive PDF→EPUB/OCR revisions are available only in packages whose release notes explicitly name the enabled revision and verified behavior. An English OCR engine can recognize suitable scanned pages; unsupported pages may retain their original image layout. A valid local checkpoint is not the same thing as a finished conversion. Older derived editions and saved positions are preserved; conversion data is isolated by complete source identity, owner and revision. Native progressive-reader positions can have representation-specific local storage and should not be described as cloud-synced without proof.
- The native app is not a browser wrapper: Flutter supplies the application/library, PDFium renders Original PDF, and only trusted local EPUB/conversion views use WebView. External book scripts and network resources are blocked. The existing web site remains independently available.

## Build from the exact source tag

These are developer instructions, not required to use the downloadable packages. The pinned native toolchain is **Flutter 3.50.4** (framework revision `fd84ba6db81a704a5cc59ea539c3ecc244c930b3`) and **Dart 3.14.4**. Install Flutter from the [official SDK archive](https://docs.flutter.dev/install/archive) and verify `flutter --version --machine` and `flutter doctor -v`.

```sh
git clone https://github.com/Centurykoshi/Book-Reader.git
cd Book-Reader
git checkout <native-release-tag>
cd native
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
```

- **Windows x64 build host:** install Visual Studio's Desktop development with C++ workload, MSVC/Windows SDK/CMake, Git, NuGet, Python and PowerShell; enable Developer Mode on the build host when required. Run `.\platform\windows\build_windows.ps1` from `native/` for the default supported native build. The script creates an official runner if absent, preserves a recognized existing runner, verifies runtime files/dictionary, and writes `dist/windows/Luma-Book-Reader-Windows-x64.zip` plus SHA-256. See [Windows build details](platform/windows/README.md).
- **Android build host:** install JDK 17, Android SDK command-line/build/platform tools and the NDK required by the pinned Flutter/PDF dependencies; validate `flutter doctor -v`. From `native/` in Bash with Python 3, run `bash platform/android/build_test_apk.sh` for the default native preview; it creates an official runner when missing and produces `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`. See [Android build details](platform/android/README.md). This default script uses a test signature and may select a different package/feature configuration than a separately labelled offline release.

The exact release workflow and tag define generated converter assets, revision flags, offline/authorized auth settings, package identity and signing configuration. The generic development builds above do **not** automatically reproduce a gated experimental conversion or offline-package identity; use the release's exact committed workflow and build configuration. Do not bypass scoped CI guards, regenerate the dependency lock during release, change a user’s existing app ID, or manually mix assets between revisions. Generated converter/OCR assets must be produced deterministically from the exact checked-in web source and lock, then included with the app; no runtime OCR download is intended.

## Release verification

Read the release-specific verification receipt. Compilation, package integrity, source/widget tests, a hosted Windows app, an Android x86_64 emulator and a physical ARM64 phone are different evidence. Do not infer actual phone behavior, audible page-turn sound, touch input, sign-in, a full conversion lifecycle or exact saved-position restore merely from a successful build.

Distribute the original native/dictionary/PDFium/EPUB/converter license and notice assets with both packages. See `assets/native-notices/`, `assets/dictionary/NOTICE.txt`, `assets/epub/licenses/` and the exact converter/OCR notices included in that tagged build.
