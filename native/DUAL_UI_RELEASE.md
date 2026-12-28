# Luma Windows reader controls and selection preview

This is a new portable Windows x64 prerelease from exact source `0409d350d591490bc5ec06e3cce381c7dc53b7a1`. It adds Windows arrow-key routing, an anchored text-selection menu with Dictionary, Highlight and Note, a wider default reading measure for supported generated EPUB editions on large Windows panes, and removes the unused visible pen control and redundant fully-rendered conversion-ready strip. Existing custom appearance, mobile behavior and validated previous reading editions remain intact.

## Use the updated portable build

Close the previous Luma instance. Extract the complete new ZIP into a separate folder and launch the executable there. Do not uninstall Luma, clear its app data, run both copies concurrently or copy/delete its data directory. The Windows app deliberately retains the existing local data root and account identity so your existing local books, positions, notes and saved vocabulary remain accessible.

The dual converter and separate immutable editions remain unchanged (the same previously verified large-document routing and hybrid text+original artwork support). Uncertain scans can still stay as original page images: the converter does not pretend unreadable images are selectable text. No files or annotations are uploaded by this release.

## Actual native checks

- Full Flutter suite: 143 passing tests, plus 36 focused reader tests and 3 focused hybrid tests; exact renderer and both converter/asset pins checked.
- Actual hosted Windows native V6 test: historical source page 17 rendered, previous/next via actual Flutter hit-tested UI, preview staged source page 22 without moving or persisting, Go displayed and persisted that actual source page, conversion 30→31 completed and reopened at the exact saved CFI. Both native V6 and hybrid checks use self-authored synthetic fixtures.
- Same built executable, fresh Windows runner: actual Windows OS-synthesized Right/Left key down+up events through owned foreground HWND (SendInput), each produced a genuinely different chapter and persisted reading CFI; reverse navigation restored the earlier chapter. No Flutter-key fallback was used. This is not a claim that a human physical keyboard or every real-world focus/input state has been tested.
- Actual native hybrid: genuine source-page 2 and 3 text and original decoded artwork pixels visible, the selection bridge matched the real selected word CFI and saved source-page 3, prior V6 bytes and reading position unchanged. The actual Windows screenshot shows the anchored Dictionary, Highlight and Note toolbar above the selected word. Hosted selection was a legitimate synthetic DOM Range, not physical dragging. Separately actual managed Foliate double-click, clear and reselect passed; continuous human drag on Windows remains to be confirmed.
- Wider default geometry and animation were measured in an actual managed renderer at 1919/1500 wide, not on your physical Windows hardware. The Windows runner capped the attempted wide capture at 1028×749; no native wide screenshot is included and the stored CFI was unchanged. Do not interpret managed renderer frame counts as installed-device FPS. A loading animation screenshot was not captured in this final run.

The release contains actual hosted native screenshots and original machine-readable receipts, manifest and SHA-256 checksums. No real user books or account credentials were used in these tests.

Android is not included in this Windows update. The separately released dual Android build remains an offline-only, source-tested preview; actual Android cold restart, device runtime and sign-in/sync are not established. Production web portable reading-position support is separately deployed, but authenticated real-device two-way sync still requires user confirmation.
