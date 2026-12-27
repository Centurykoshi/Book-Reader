# Luma Book Reader · Windows x64

The application is Flutter/Dart with a Win32 runner. The UI and library run locally; PDF rendering uses PDFium, while WebView2 is used only for book content. This directory is the Windows platform integration for the shared native app in `../../`, not a standalone web build or an installer.

## For the tester

Use **the entire** `Luma-Book-Reader-Windows-x64.zip` from a successful Windows build, not a source ZIP and not the EXE by itself. Extract the whole ZIP to a new folder and start `luma_book_reader_native.exe`. Do not move its DLLs or `data/` away from it. The test bundle is unsigned and has not been submitted to the Microsoft Store. Verify the SHA-256 printed alongside the build. This target is Windows x64; no Windows-on-ARM or x86 test is implied.

On Windows 10/11 the native app uses Microsoft's [x64 Visual C++ runtime](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist) and EPUB rendering uses the [WebView2 Evergreen runtime](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/distribution). Install a missing prerequisite only from Microsoft. Developer Mode and the Flutter SDK are build prerequisites, not something ordinary readers should need for running the compiled bundle.

## Reproduce on a Windows build host

- Windows x64; [Flutter's supported Windows setup](https://docs.flutter.dev/platform-integration/windows/setup), including **Visual Studio Desktop development with C++**, its MSVC toolset, Windows SDK and CMake tools.
- Git, NuGet on PATH, Python 3.10+, PowerShell 5.1+. Enable Developer Mode **on the build host** for plugin symlinks.
- Flutter **3.50.4**, framework revision `fd84ba6db81a704a5cc59ea539c3ecc244c930b3`. Verify `flutter --version --machine` and `flutter doctor -v`. The standard GitHub-hosted Windows image supplies Visual Studio. Use only the official [Flutter archive](https://docs.flutter.dev/install/archive).
- Check out the *native* application source with its own `lib/main.dart` and `pubspec.lock`. From that directory:

```powershell
.\platform\windows\build_windows.ps1
```

The script generates a fresh official Win32 runner if `windows/` is absent, sets the window title and file description to **Luma Book Reader**, installs the existing reader’s mint open-book icon (seven Windows resolutions from `brand/luma.svg`), enforces the checked-in dependency lock, runs shared Flutter tests, compiles the x64 **Release** application, validates its executable, native runtime files, all 53 bundled offline English/Hindi dictionary shards, the dictionary manifest and attribution/source materials, then packages the whole Release directory into `dist/windows/Luma-Book-Reader-Windows-x64.zip` with a SHA-256 sidecar. It refuses an unknown pre-existing runner. Do not pass `-ResolveDependencies` to release CI; it is for deliberately creating a new lock in a development checkout.

The standard public CI test branch builds Windows and Android independently. Only the Windows job can produce this Windows zip. A Linux scaffold, source-only ZIP, or a green Android job does **not** prove the Windows program runs. On Windows CI, `smoke_windows.ps1` extracts the newly produced ZIP, starts its EXE, and requires the titled window to appear and remain responsive. It reports archive/unpacked sizes and observed first-window time; attempts an actual native shell PNG of the owned app window only (no desktop), and warns if capture is unavailable; this is not a measurement on the end user’s computer. After downloading, test a fresh start, file-picker import, offline reopen, window resizing and wheel/keyboard movement with a synthetic PDF and EPUB; verify themes, dictionary and annotations only to the extent enabled by that build. A structural PE/package check is not a reader interaction test. No authentication credentials or books are embedded.

The pinned legacy Windows WebView plugin needs Microsoft's STL1011 opt-in macro when building on MSVC 14.52. The generated Win32 CMake runner applies this definition privately to that one plugin target; no global warning policy or runtime security setting changes.

For engineering details see the [Flutter desktop release guide](https://docs.flutter.dev/deployment/windows) and [file_selector platform support](https://pub.dev/packages/file_selector). The dependency and third-party attribution inventory must ship with the application; do not remove the Flutter asset notices when repackaging.
