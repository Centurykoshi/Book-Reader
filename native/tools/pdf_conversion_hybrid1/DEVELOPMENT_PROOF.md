# Hybrid reading-copy development evidence

This branch preserves the canonical `english-scan-v6` converter, old cache/receipt/CFI/mark identities, and introduces a separate immutable `english-scan-v6-hybrid1` edition. The explicit `LUMA_PDF_HYBRID1_ENABLED` build flag permits improved conversion of new same-hash imports without a validated previous edition and opt-in improved reading copies. Existing validated copies remain available; no migration, no book content upload, and no foreign CFI projection.

## Proofs completed before hosted application verification

- The pinned parent V6 actual synthetic 302-page/50,826,114-byte source completed first 30, cancellation/restart, all intermediate 30-page checkpoints and final 302. Final 26,025,699-byte EPUB; 60 text pages and 242 original-image pages; zero network/page errors. That verifies progressive budget behavior, not OCR quality on every page.
- The old and hybrid converters were exercised against the same self-authored 5-page mixed-source specimen. The old path OCR'd digital source text and lost a raster footer on one page and used whole-page fallback for another. Hybrid preserved the digital headings, paragraphs, contents and exact original inline image pixels, retained safe pure-scan OCR and kept ambiguous scanned+art as original-page fallback. No OCR hallucination from the digital footer.
- The exact pinned hybrid package artifact, not just an early prototype, passed actual 5-page conversion and 31-page 30→31 checkpoint/cancel/reopen tests with stable prior XHTML and inline image hashes, zero external requests/errors. Old revision envelopes are rejected by the new bridge; exact new revision required. Both real hybrid packaged EPUBs passed native receipt validation and cold reopen. Malformed inline source references, dimension/MIME, orphan/duplicate and missing revision were rejected.
- Actual same-source store tests preserved old/new receipt and CFI bytes on opposite revisions, isolated owners, separate marks even for matching CFI strings, exact original identity and previous copy. 39 local assertions plus 18 portable policy assertions and prior 25 selector assertions passed.
- Native packaged renderer actual source-only page17 seed uses a real visible DOM marker CFI (not a requested-value echo), Next/Previous change actual rendered history, same-section 17→18 uses distinct genuine marker CFIs and old supplied CFI remains readable. Two actual Chromium viewport proofs succeeded; Windows hosted native UI proof is a separate release gate.
- Win native and Android physical-device behavior, real signed-in cross-device account behavior, and all possible scanned page formats are **not established** by these pre-host proofs.

## Reproduce the local same-source dual-edition test

Generate both locked converter asset sets using the steps in INTEGRATION.md. Use an existing local Chromium executable and the repository's locked browser harness dependencies.

```sh
python -m pip install PyMuPDF==1.26.6 Pillow==13.0.0
python native/tools/pdf_conversion_hybrid1/tests/create-fixtures.py /tmp/luma-proof/fixtures
LUMA_CHROMIUM=<existing-chromium-executable> node native/tools/pdf_conversion_hybrid1/tests/compare-native.mjs /tmp/luma-proof
cd native
dart -DLUMA_PDF_V6_PREVIEW=true -DLUMA_PDF_HYBRID1_ENABLED=true test/native_pdf_hybrid_edition_smoke.dart /tmp/luma-proof
```

The portable regeneration harness is source/syntax checked; the previously generated actual pinned conversion archives and strict Dart tests are the evidence described above. Do not check fixture binaries, personal book files, logs, or generated HTML into Git. Do not mark the hosted app or a new installer ready until the independent actual native Windows gate passes.
