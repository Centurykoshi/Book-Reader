# Luma Windows dual-edition reader preview

This is a new Windows x64 portable preview in the existing Luma Book Reader repository, not the older R2 offline Android release. It includes the current canonical progressive V6 converter and an independently keyed Hybrid1 reading-copy engine. Existing local files, account data, saved reading positions, and annotations remain in their existing owner/edition-scoped storage.

## Updating without losing books

Close the earlier native app first. Extract this ZIP to a **new folder** and open the supplied `luma_book_reader_native.exe`; keep the previous package until you are satisfied. Do not clear/uninstall your library or delete its application data. Avoid running two versions concurrently against the same data. Existing validated reading copies remain available. For a previously converted reading copy, use the explicit improved-copy action to try Hybrid1 while keeping the previous validated copy. New imports without a validated previous edition use the improved conversion in this preview.

## What was actually verified

- Pinned build and package asset verification, locked offline dictionary, canonical V6 and Hybrid1 assets (shared OCR model, no duplicated model), complete Flutter suite (131 tests), focused native widget/legacy-policy checks, and metadata-only synthetic two-device same-book/rename/offline/reconnect checks.
- Actual Windows synthetic native UI proof, not a mockup: prior Original source page17 opened with current V6 route, real hit-tested Next and Previous painted and persisted, preview card staged a different target without moving, actual Go painted target text and persisted its source CFI, progressive 30→31 preserved real position then reopened exact final CFI. Raw source and shelf unchanged.
- Same Windows executable on a second independent self-authored five-page hybrid fixture: real displayed source text and original decoded artwork on pages2/3, normal text-selection CFI, persisted source page3, and prior V6 raw/receipt/EPUB/sidecar bytes unchanged. See actual PNGs and JSON receipts. The actual loader stage was observed; a valid loader still PNG was not retained because the live checkpoint opened during capture, so none is presented as a final loader screenshot.
- Independent large-book canonical V6 test on a separate self-authored 302-page/50.8MB source completed first-30 checkpoint, cancel, restart and full completion. That proves progressive conversion capacity, not OCR text recovery for every scanned page.
- Hybrid only converts trustworthy digital text with bounded independently extractable inline art. Ambiguous scanned+art, overlapping mixed content and other unsafe layouts remain as original-page facsimile rather than inventing text.

## Limits

The native host interaction was a real managed Windows app with programmatic Flutter hit-testing/renderer selection, not a physical mouse/keyboard or the user's laptop. Real device FPS/audio and all original-PDF modes have not been independently measured. Exact same-owner cloud progress across real signed-in devices still needs genuine user testing; only metadata and global dictionary are intended to sync, not raw book files or local marks. The separately reviewed web portable-source compatibility update is tracked independently; do not infer real signed-in web/native two-device behavior from synthetic tests. Android is not included in this Windows release; the earlier R2 Android source-tested offline-only APK remains separate. No physical Android or account-capable hybrid Android claim.

The source commit and actual run are captured in the release manifest. This is a pre-release and neither overwrites older native assets nor changes the live website on its own.
