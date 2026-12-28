**Android warning — hold off on installing this APK.** The x86_64 emulator saved the dictionary entry and reading position but failed to reopen the book after process death when account restoration blocked offline access. Never clear data or uninstall an earlier reader. The Windows ZIP passed its native reopening test.

# Luma native reader • integration preview

This is an offline development preview. It leaves the website and earlier releases in place. Use only the named binary attachments. The automatic GitHub source archives are for developers.

## Installation

Verify each download against its SHA-256 before installing. On Windows use `Get-FileHash -Algorithm SHA256 -LiteralPath <path>`. On Linux use `sha256sum <path>`.

* Windows 10/11 x64 — close Luma. Back up the private library under `%APPDATA%\com.centurykoshi\Luma Book Reader\luma-native-v1` while the reader is closed. Extract the **whole ZIP** into a new directory and launch `luma_book_reader_native.exe`. Keep the DLLs and data folder together. This unsigned development build requires the Microsoft x64 Visual C++ runtime and WebView2 Evergreen. Keep normal system security protections enabled.
* Android ARM64 — keep your existing installation and data. This APK uses a separate offline application ID and an ephemeral test signature. It has its own empty library and cannot automatically see earlier private books, annotations or positions. Install with the Android package installer. Stop if there is a signature conflict. Never uninstall an existing reader or clear its data to resolve a conflict. Sign-in is unavailable.

## Checks and limits

* In offline Chrome, eight synthetic v6 conversion cases matched the web converter. A 30-page checkpoint opened, a page-25 jump persisted across final conversion with an exact matching CFI, and page 31 became visible. Direct EPUB keyboard turns, reopening, reduced-motion fold, typography, highlight and note painting, passage navigation and independent removal passed.
* These tests use original synthetic books. They do not establish physical keyboard, touch, audio, migration, or complete visual parity on reader devices.
* The separate OCR v7 experiment remains outside these packages. Use Original for layouts that need fixed positioning. No CFI or annotation migration across editions is attempted.

## Build evidence

* [Windows x64 release-mode ZIP](https://github.com/Centurykoshi/Book-Reader/actions/runs/52308777790) from `97c4e6574e8316f971cb631415fd8da210419b7b`. The Windows job passed 103 tests. Actual WebView2 rendered the 30-page checkpoint, saved page 25, restored its exact CFI in the final 31-page book, navigated to page 31, saved it, and displayed the same CFI in a newly created WebView. Raw source and shelf identity passed verification. This was a programmatic reader command test within one app process. Full Windows process restart, physical page-turn keys, audio output and touch were not tested. The same workflow's initial Android download was rate limited.
* [Android ARM64 release-mode build](https://github.com/Centurykoshi/Book-Reader/actions/runs/52309889306) from `b5388c5288299716df198ac5eb364f247c3bfb4c`. Only the CI workflow differs from the Windows commit. Package ID `com.centurykoshi.lumareader.offlineintegration20261228`. Tests include bundled dictionary lookup and saved-word persistence, position isolation, edition switching for guest and owner, appearance controls, and book card focus.
* Flutter 3.50.4, pinned framework commit `fd84ba6db81a704a5cc59ea539c3ecc244c930b3`. [Offline web renderer evidence](https://github.com/Centurykoshi/Book-Reader/actions/runs/52307733472) used the same generated HTML as both builds.
* The Windows client and desktop website both use a pale toolbar, serif reading area, central fold, and bottom progress indicator. Windows adds a conversion status line and source-page count. The screenshots show different synthetic books and viewport sizes.

