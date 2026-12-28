# Luma native development handoff — 2026-12-28

**This is a development snapshot for Codex to continue. It is not a newly built or certified release.** The working web project is not modified. Keep the existing main branch and the user's local libraries intact; do not force-push or delete any older preview.

## Start here

This branch, `native/development-handoff-20261228`, is the safely composable v3-native source integration on exact app parent `7a8354a6d8232daa0d895c04e1d3c1d467e30e2b`. It combines the approved local annotations/edition controls and visual improvements: genuine EPUB CFI selection, local highlight/note store, edition-aware reveal, scoped current-book switches, search/filename/size, accessible book cards, responsive/IME fixes, searchable custom appearance/fonts, motion, actual conversion loader, real spread fold, and derived-PDF serif. The generated EPUB HTML is pinned to SHA256 `4b46a7c8752702725ee29e24a9f7f5fee6fbc404d76ba1f4ddfff12785c3b97d`, matching its receipt and verifier.

Source/analyzer and focused actual offline Chromium/Dart store proofs were completed for these source slices. The combined handoff tree has **not** been built and exercised as one native package. Do not infer full parity from it. In particular actual physical/native highlight and note selection, complete Android dictionary/reopen, and exact native Windows page-turn/reopen still need proof. Ordinary EPUB authored typography is preserved; the local annotation edition is not mapped to other revisions.

## Separate exact branches and continued work

All are in this existing repository, Centurykoshi/Book-Reader:

| Branch / commit | Meaning |
|---|---|
| `main` — `b42e5202fe7bad0c4623280a54d3b7c5933307fa` | Original web source at handoff; production website remains untouched. |
| `native/windows-android-preview` — `6a656a7804b972edd259b44329eb8015526a4183` | Earlier Windows development binary (57 Flutter tests and actual local converted PDF and direct EPUB openings; hosted OS input could not deliver page-turn/reopen). |
| `native/android-arm64-offline-preview` — `0176bd6f7e783086ca1d06f4215ec9c5bdd6da84` | Fresh ARM64 offline sideload package, distinct ID, ephemeral test signing, no shared OAuth callback; source parent 7a8354. Built/verified 37,133,446 bytes, APK SHA256 `c61830635b479a9fa4dfda03136555a9e6a87a948a7da54bd5f62c93a9168a1d`. |
| `native/windows-v6-preview` — `c01491cf7cffb6d4593ad66c22691be15332fc21` | Separate exact current-web PDF converter v6 source, compact full owner/raw/revision SHA cache, native host lifecycle under test. **Do not replace this branch with the v3 handoff renderer.** |
| `native/windows-path-diagnostic` — `232a29e2d506cef9a164e15c4acf0bd0c31ff15e` | Standalone Windows Dart path diagnostic, no app changes. |
| `native/v7-ocr-source-handoff` | Separate source-only measured OCR preprocessing candidate built on pinned v6 source/assets. Not a native runtime-ready integration. See its own handoff document. |

Current remaining v6 blocker is precise: exact Windows Dart 3.14.4 revealed normal directory listing fails at 258/263 characters and temp-directory creation fails at 250+ characters (errno 3); compact full-digest path correction passed 66 Flutter tests and all 14 actual native preparation stages. Actual native 30-page checkpoint painted, page25 CFI was saved, and normal final 31-page display was triggered. It timed out before the final same-CFI paint/page31 receipt. Do not weaken the actual same-CFI/visible final proof. Linux actual current-web vs native v6 converter eight cases and source-anchored browser page 25/31 passed, zero remote requests. See Actions run `52300271030` and path diagnostic `52298016181`. The final handoff stage is unresolved.

V7 quality candidate uses the same pinned compressed English OCR model and conservative rejected-only preprocessing. The measured isolated Canvas benchmark recovered 4 pages (8→12 usable/13 prose in the tested subset), kept previously accepted text unchanged, and eliminated two unsafe column false accepts; this is not production or a general OCR accuracy guarantee. It requires a new immutable revision (`english-scan-v7`), explicit revision-specific converter/receipt/cache/position wiring, pubspec asset registration, and actual native runtime tests. Do not relabel v6 files or project CFI/marks across editions. Keep v3, v6 and v7 stored books/annotations and old preferences intact.

## Build and verification

Pinned Flutter **3.50.4** / Dart **3.14.4**. Windows build requires Visual Studio C++ desktop tooling; Android requires JDK/Android SDK. From `native/`:

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub --no-fatal-infos
flutter test --no-pub
```

On Windows use `platform/windows/build_windows.ps1` for a fresh portable ZIP. On Android use `platform/android/build_test_apk.sh` for existing release-mode ARM64 preview. Both are test packages; keep every Windows DLL/data file together; old Android signatures differ, so never uninstall/clear data to force an update. The distinct offline test build branch avoids shared OAuth callback registration. A future normal signed release requires a privately held durable signing identity; no private key is checked in.

From repository root use `npm ci --ignore-scripts` for the existing JS browser proof dependencies. The focused annotation proof `native/tools/epub/tests/marks-offline.mjs` can run in `native/` with `LUMA_MARKS_DART` set to the exact Dart executable after locked pub get for genuine Dart persistent-store proof, rather than the fallback browser-only mode. Additional reader tests include `navigation-reader-ready.mjs`, `static-spread-fold-ready.mjs`, and `derived-default-font-ready.mjs`. Use actual installed Chromium/Chrome and original synthetic fixtures only. Check exact generated reader HTML and receipt with `native/tools/verify_reader_assets.py` after rebuilding.

For the separate v6 branch, run from `native/tools/pdf_conversion_v6/`:
```sh
npm ci --ignore-scripts
npm run build
```
This generates pinned local assets, no runtime OCR network or model downloads. Read its `INTEGRATION.md`, exact host smoke workflow and `native/tool/pdf_conversion_v6_receipts_proof.dart`; the latter is standalone proof, not a Flutter-discovered widget test. The v6 isolated host build flag and synthetic fixture rules must remain explicit.

## Next priorities for Codex

1. Reproduce the final v6 generation handoff using exact trace and failure image from the indicated run. Keep raw source identity, old v3 cache, generation receipts, local bookmark/CFI, owner-private storage and safe Original fallback.
2. Integrate reviewed v3 annotation/rendering and visual hooks into the v6/v7 source **semantically**, not by wholesale replacing either renderer or controller. Merge source-page/paint/position intent and mark selection/reveal guards together; rebuild one generated EPUB HTML and update exact verifier pin. Enable marks only on an accepted exact edition, not an unverified checkpoint.
3. Integrate v7 only with separate immutable revision and validated fallback, then prove actual native Windows and Android OCR and full reader lifecycle. Preserve existing v3/v6 editions even if a new conversion is requested. Do not ship experimental quality claim until native tests.
4. Run integrated Flutter widgets, real browser features, native Windows/Android reading and offline persistence. Keep file/annotation contents local; account sync only approved metadata/dictionary. Do not use private user books or credentials in CI.
5. When accepted, publish explicitly versioned prerelease or release in this same repo with complete source, exact binary hashes/provenance and [installation instructions](RELEASES.md). No new release or binary is created by this handoff.

All content in this handoff is source, documentation and original synthetic test code; generated OCR models/temporary browser data, runner outputs, device files, credentials and signing keys are not added. The current web main and prior native refs are preserved.
