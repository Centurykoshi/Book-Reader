#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${1:-$(cd "$HERE/../.." && pwd)}"
ROOT="$(cd "$ROOT" && pwd)"
[[ -f "$ROOT/pubspec.yaml" && -f "$ROOT/lib/main.dart" ]] || { echo "Expected an integrated Flutter project, not just the Android overlay." >&2; exit 2; }
command -v flutter >/dev/null || { echo "Install the project Flutter SDK and add its bin/ to PATH." >&2; exit 3; }
command -v javac >/dev/null || { echo "A JDK (not just a JRE) is needed. Add its bin/ to PATH." >&2; exit 3; }
command -v python3 >/dev/null || { echo "Python 3 is required for deterministic Android runner setup." >&2; exit 3; }
if [[ ! -d "$ROOT/android" ]]; then
  STAGE=$(mktemp -d)
  trap 'rm -rf -- "$STAGE"' EXIT
  flutter create --no-pub --platforms=android --org com.centurykoshi --project-name luma_book_reader_native "$STAGE/runner"
  python3 "$HERE/configure_runner.py" "$STAGE/runner/android"
  python3 "$HERE/auth/install_auth_runner.py" "$STAGE/runner/android"
  cp -R "$STAGE/runner/android" "$ROOT/android"
else
  python3 "$HERE/configure_runner.py" "$ROOT/android"
  python3 "$HERE/auth/install_auth_runner.py" "$ROOT/android"
fi
cd "$ROOT"
python3 -B -m unittest discover -s "$HERE/auth" -p "test_install_auth.py"
if [[ -f pubspec.lock ]]; then
  flutter pub get --enforce-lockfile
else
  # Only a first-time local/development checkout may generate a lockfile.
  [[ -z "${CI:-}" ]] || { echo "Expected verified pubspec.lock in CI" >&2; exit 4; }
  flutter pub get
fi
python3 "$HERE/patch_webview_gradle.py" "$ROOT"
# Flutter's stock template signs its release variant with a temporary local
# debug key for private sideloading. No publishing identity or secret is used.
flutter build apk --no-pub --release --target-platform android-arm64 --split-per-abi
APK="$ROOT/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk"
test -s "$APK"
AAPT="$(find "${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}/build-tools" -type f -name aapt | sort -V | tail -1)"
test -x "$AAPT"
python3 "$HERE/verify_test_apk.py" "$APK" --aapt "$AAPT"
SIZE=$(wc -c < "$APK")
echo "ARM64 release-mode Android test package: $APK ($SIZE bytes); not store signed."
