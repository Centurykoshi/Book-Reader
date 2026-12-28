# Luma Windows compact Appearance and native window preview

This is a separately versioned Windows x64 portable prerelease from exact source `0f022b156dba253c645b5e8a48c04b3f2a3dbdee`. It fixes the compact Appearance popup and Windows title bar/startup, retaining the previous working inline dictionary and optional Smooth paper animation.

## What's changed

- Small theme preset, page-turn sound, and Classic/Smooth selections in the existing Quick Appearance panel now apply in place. The same popup and scroll position remain open. Close it explicitly when you're done. Deliberate Custom and Typography/Layout actions still open the reversible editor; PDF mode can close the popup when replacing the reader representation.
- The real native Windows caption/title bar follows the applied header/footer theme, including custom colors, with readable contrasting title text. Normal native minimize, maximize/restore and close controls remain. Windows versions without supported DWM color attributes retain their normal system frame; system high-contrast is honored.
- Windows starts maximized by default and retains ordinary Restore and Maximize behavior. It does not enter borderless fullscreen.
- The previous optional **Paper animation → Smooth** choice stays device-local, Classic default, and existing reduced-motion system preference respected. No renderer/converter/dictionary/account data format changed.

## Update safely

Close your old Luma instance, extract the complete new ZIP to a separate folder, and launch the executable. The existing local data root/account identity is retained. Do not uninstall, clear local data, or run both versions concurrently.

## Actual verification

- 161 full Flutter tests, 54 focused reader/Appearance tests and 3 focused hybrid tests passed. The native chrome overlay installed from the exact pinned Windows runner template and its idempotence tests passed; actual Windows C++ compilation/package and locked asset checks passed. The compact real widget interaction tests cover unchanged scroll/current route, live small preset/sound/style choices and deliberate Custom/layout editing.
- Actual retained-binary Windows caption runtime: initial maximized, real native Restore then Maximize, standard Win32 window controls, synthetic saved Custom applied, actual live Dark and Light controls in the same open popup, saved Light and maximized state on fresh relaunch. Four genuine owned full-window captures (1040×736, 23px actual native caption) matched all 720 sampled expected background pixels each and readable contrasting title glyphs. The initial harness incorrectly asked DWM to get set-only color attributes; runtime-only retry verified actual pixels, and the unsupported GET returned E_INVALIDARG. The executable was not rebuilt for this retry. This does not claim compatibility with untested older Windows versions or physical user hardware.
- Actual previous native V6 history/preview/CFI, hybrid text+art and inline offline dictionary/Save/Highlight, and separate OS-keyboard regression all remained green. Actual optional Smooth OS turn and exact CFI reopen also passed with Classic53/58 vs Smooth63/63 changing-render callbacks, p95 callback gaps31.4/31.2→15.7/15.7ms, roughly one second each, on hosted Windows. This is not physical monitor FPS. The disposable runner's normal-motion setting was temporarily enabled only for that test, verified and restored; production still respects OS reduced-motion. Actual midframes show real bending faces with the simpler optional hinge; static captures do not establish tear-free physical motion.

Only Windows is changed. Android and the live website remain unchanged. The separate Android preview remains offline-only and source-tested, with physical runtime and sign-in unverified. No actual user books, notes, credentials or user-device settings were used or uploaded.

Exact executable, actual native screenshots, proof receipts, manifest and SHA-256 checksums are included.
