# Luma Windows optional Smooth paper preview

This is a new, separately versioned Windows x64 portable prerelease from exact source `cea1c1c23b47d7dc0ecb46d73ba53ddbe73bbe04`. It retains the current working reader and adds an optional smoother paper turn.

## Try the new mode

Close the old Luma app. Extract the complete new ZIP to a separate folder and open the executable there. Do not uninstall, clear local data or run both copies at once. The same existing local reading data root/account identity is retained.

Open the existing **Appearance Quick** panel, find **Paper animation** near Page-turn sound, and select **Smooth**. **Classic** remains the default; you can switch back at any time. The new setting is local to the Windows device, independent of synced appearance, and does not alter page-turn sound, book font, margins, other preferences, positions or annotations. The actual operating system reduced-motion setting is still respected. Unsupported portrait/multi-visible-frame layouts use Classic instead.

Smooth uses actual printed front/back page faces on a simpler two-panel hinge with crease shading. It keeps real text/artwork and the final live DOM and exact reading CFI; it is visually less organic than Classic's diagonal curl. Both effects retain the same one-second animation timing. The actual hosted midframe captures show the simpler panel seam and some stepped clipping; static captures do not establish whether the latter appears during physical motion or capture. Keep Classic if you prefer its organic curl. Neither is a claim about physical monitor FPS.

## Measurement and actual native evidence

- Controlled offline managed-renderer ABBA: at 1500×920, the reported median changing-animation callbacks increased from 17 to 42, p95 gap 133.4→50ms; at 1028×490, 35→60, p95 33.4→16.8ms. Eight turns per mode/size, same fixture/frame dimensions/theme/font and exact CFI, identical before/settled-after RGB, zero external network/errors. These are renderer scheduling measurements, not hardware display FPS; Smooth may have one extra temporary snapshot iframe.
- Exact built Windows binary (same ZIP) actual hosted runtime: confirmed Classic default; chose Smooth through genuine visible Appearance controls; both modes turned via actual Windows-synthesized OS arrows without fallback, painted/persisted the same destination CFI in both directions, and reopened the saved Smooth preference/exact CFI before switching back to Classic through the UI.
- Two timed turns per mode (no screenshot during timing): Classic 48/51 changing-animation callbacks, Smooth 63/63, p95 callback gaps 31.3/31.3→15.7/15.7ms, both about 1 second. Two separate actual Smooth turns captured the owned Windows 1028×681 midframes inside the real active motion. Neither physical human keyboard nor Windows compositor/display FPS was measured.
- The first hosted paper test did not animate; its motion setting was not recorded. The exact same ZIP was reused (no rebuild) in runtime-only run 52377079938, where the fresh disposable runner was found to have client-area animation disabled. A normal-motion test setting was temporarily enabled, verified and restored, and the proof also allowed the initial painted reader to settle. No app/user reduced-motion override was added.
- 158 full Flutter tests, 51 focused reader tests and 3 focused hybrid tests passed. The exact packaged reader's offline browser regression also passed. Real prior V6 history/preview/CFI, hybrid text+art/inline offline dictionary/Save/Highlight and separate OS-keyboard tests remained green. Converter sources, dictionary and account wire are unchanged.

Only Windows receives this option. Android and the live website are unchanged. The separately published Android package remains an offline-only source-tested preview; device runtime and signed-in sync still need real-device verification.

The release has the exact tested executable ZIP, actual synthetic native screenshots, proof JSONs, manifest and checksums. No private user books, credentials or data were uploaded.
