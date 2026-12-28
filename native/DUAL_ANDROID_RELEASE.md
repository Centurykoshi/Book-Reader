# Luma Book Reader — Android ARM64 dual-edition offline preview

This is a separate side-by-side **source-tested test APK**, based on the same corrected dual-edition native source as the verified Windows preview. It is not a replacement for your installed reader and is not an account-enabled release.

- Application ID: `com.centurykoshi.lumareader.offlinedual20261228`
- Display name: Luma Book Reader Offline Dual Preview
- ABI: ARM64 (`arm64-v8a`); release AOT, verified APK Signature Scheme v2, temporary test signing (certificate SHA-256 `c85374561ea3835cd37575895995d835031c59ce93e134765e5c598a10ccd77e`)
- Includes exact canonical V6 and independent Hybrid1 converter assets, shared offline OCR data (one model), and all bundled dictionary shards. Existing local reading-copy/CFI protections and readable-target correction are included from source.
- No OAuth callback, no sign-in or cloud account sync. The library is a new isolated app library; import a local copy of a book into this preview to test. Your prior app/data remain untouched.
- Exact native shared source passed 131 tests in the verified Windows build. The hosted Linux source suite passed 131 tests and the three focused hybrid tests before packaging. ARM64 APK identity, all native library ELF architectures, locked assets and signing verification passed.

**Actual Android device runtime remains unverified.** This APK has not been installed/run on a physical ARM64 phone in the hosted test. The earlier managed emulator could not establish truly offline radio/default-route state before app launch; no emulator test was rerun or claimed for this package. The source-tested label and intended offline behavior do not imply a verified Android cold restart, performance, real phone OCR/rendering or offline runtime.

Install as a separate app; do not uninstall or clear any previous reader. If Android ever rejects an install/upgrade due to temporary test signing, do not delete your existing library to force it. Real account-capable Android sync needs a separate durable signing identity and a non-conflicting exact browser callback, plus actual secure login/owner-isolation/offline reconnect testing. It is not included here.

Windows has a separate verified preview release at https://github.com/Centurykoshi/Book-Reader/releases/tag/native-dual-preview-20261228. This Android prerelease does not overwrite it or earlier R2 offline assets.
