# Android runner • Luma Book Reader

This builds a native Flutter Android runner for the integrated project; it does not embed the public site or change its deployment. Runtime rendering and available book formats are defined in the shared Dart source. The current overlay is not itself an APK.

## Build a private APK

Install the SDK version pinned by the application, JDK 17+ as supported by that Flutter/Gradle combination, Android SDK platform/build tools, command-line tools and the NDK required by the PDF dependency. Keep the Android SDK licenses under the developer's own account. Validate with `flutter doctor -v`; setting up an emulator is optional for building, but a device or emulator is needed to verify reading.

On Linux/macOS, or a Windows shell with Bash + Python 3:

```sh
bash platform/android/build_test_apk.sh
```

The script creates **only** an Android runner when it is missing, using the exact installed Flutter template in a temporary directory. It never regenerates shared Dart code, the app pubspec, or the Windows runner. For an existing, recognized Flutter runner it applies only the local app's metadata and backup policy. Third-party application IDs are refused. The primary test target is an **ARM64-only release-mode APK**. This excludes other CPU architectures and the debug VM. The expected output is `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`. The standard generated Flutter project signs its release variant with a local test/debug key for sideloading; this is not store signing or a long-term upgrade path. Transient runner keys may differ on rebuilt packages. No signing key is committed. Do not uninstall a previous version without backing up valuable local reader data; Android removes app-private files on uninstall.

Install on an authorized test device via normal Android APK installation, or `adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` if USB debugging was separately enabled by the owner. No real device attachment is assumed.

## Storage and privacy

- Auth-enabled test application ID: `com.centurykoshi.lumareader.syncpreview` (label “Luma Book Reader Sync Preview”). It installs beside the earlier `com.centurykoshi.lumareader` preview without uninstalling or overwriting that app. The Kotlin namespace remains `com.centurykoshi.lumareader`, and only the new auth app registers the exact existing callback scheme `com.centurykoshi.lumareader:/oauth/callback`. No local book migration between Android packages is implied; browser and earlier app-private files remain separate.
- Import through Android's native system document picker; the custom MethodChannel returns just a cache-file path. Unlike the standard Flutter Android file selector, the native bridge never materializes full book bytes in Dart. Native copying uses a 64 KiB buffer, checks real free storage, and cleans up failed/cancelled imports. Stream selected bytes into app-private storage, not a shared volume. A copied book stays readable offline even after its provider grant or temporary cache expires. Opening an existing renamed file should reuse the content identity.
- Do not request broad storage/media permissions. Manifest merger explicitly removes them.
- Books/annotations should not be shipped to Android Auto Backup or cloud drive on OS backup. `allowBackup=false`, old backup rules, and modern cloud/device transfer exclusions are applied. Clearing app data locally loses the app's local copies.
- Cleartext network access is disabled. Externally hosted EPUB resources and in-book JavaScript are outside this runner's permission scope. Only enable actual authenticated HTTPS services in shared code where approved.

## Test boundaries

`python3 -m unittest discover -s platform/android -p test_runner.py` checks deterministic runner personalization, native launcher metadata preservation, no broad storage, no accidental signer, backup exclusions, and refusing unrelated runners. It does **not** compile Dart, run Android, verify PDFs/EPUBs, or validate signing. The build inspects the actual ZIP to confirm only ARM64 release libraries, no debug VM assets, and all 53 pinned English/Hindi dictionary shards (7,267,188 bytes) plus notices so definitions work from first launch without a network connection. Final output should also be checked with `apksigner verify --verbose`, `apkanalyzer manifest print`, and on-device open/import → offline/rename/relaunch → read and switch document scenarios. Verify rotation, back navigation, app restart, and larger PDFs on an actual Android device.

Official references: [Flutter Android setup](https://docs.flutter.dev/platform-integration/android/setup), [Flutter deployment](https://docs.flutter.dev/deployment/android), [Android system document access](https://developer.android.com/training/data-storage/shared/documents-files), [Android backup rules](https://developer.android.com/identity/data/autobackup).
