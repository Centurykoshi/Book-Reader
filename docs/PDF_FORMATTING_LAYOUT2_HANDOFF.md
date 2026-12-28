# Development handoff — PDF-to-EPUB formatting (layout2)

**Not a production release.** Sealed, independently reviewed formatting candidate, originally tested against web base `b42e5202fe7bad0c4623280a54d3b7c5933307fa`. The eight exact files were verified unchanged and their base blobs were checked against the later authentication-only main `05339b55a5ab1b145d38ee568b2e919cbd3b828c`; this branch contains only these source/test changes and this handoff. It does not contain portable source-progress or native work. Do not deploy or merge without explicit approval.

## Changes

- Preserve authored paragraph and heading semantics, standalone chapter markers, nested quotations, conservative first-line indentation and inline emphasis.
- Recover font-style metadata after PDF.js asynchronous font loading, with bounded wait and abort cancellation.
- Reject ambiguous staggered columns rather than interleave text. Facsimile pages retain their visible content; unique explicit selectable source chapter labels may add navigation metadata only (no OCR guesses or duplicate headings). Repeated labels dedupe; links reference original source page anchors.
- A distinct explicit improved-copy revision `english-scan-v6-layout2` avoids silently rewriting existing complete reading copies, original files, notes and local CFIs. Historical partial V6 editions retain their committed prefix/bytes and existing revision; subsequent tail generation may use the current converter. A new explicit improved copy uses layout2 throughout. Do not automatically reconvert, delete or remap past editions.
- The separate portable PDF progress candidate must be integrated and reviewed independently. Source-page portability and exact local CFI restoration are different guarantees. The original PDF source fingerprint is the same for same-byte renamed files; a new conversion revision does not make an old CFI valid in the new edition.

## Sealed source

| Changed path | Git blob |
| --- | --- |
| src/pdf-reading-layout.ts | b954f70a752c98b46fc31b222a7412d370361a9d |
| src/pdf-technical-tags.ts | 2adb77957e59bc01f11db113c93f06986c5cac76 |
| src/pdf-to-epub.ts | 61d66ec9ca72055826d815cb5e6afc6ceb47be0b |
| src/pdf-font-recovery.ts | 979b50880e7a758d4caa3bb33dc9fd15befa9648 |
| src/epub-pack.ts | a9123e4d4a3db47d42e956b93c42c65f7000f726 |
| src/epub-pack.worker.ts | 26bf3dd195cab2cc1de6a44e1dfbf73195a55e99 |
| src/pdf-reimport.ts | d582baca344e6d1973f861e07ec25c4fc400127c |
| tests/pdf-formatting-layout.mjs | 9a5418f99a633ce700e7119237df42b8b2704217 |

## Evidence and repeatable local check

Run `node tests/pdf-formatting-layout.mjs` with the repository dependencies installed. This regression covers facsimile-only chapter hints, deduplicated TOC and stable image/page anchors, authored paragraph tags, bold prose, font wait/cancellation, and immutable improved-copy identity.

Earlier actual managed-browser comparisons used self-authored styled and embedded-font PDF samples, and the public-domain USGS *Introduction to Geologic Time* sample identified on the official [agency page](https://www.usgs.gov/media/files/introduction-geologic-time). A controlled font-binding delay reproduced missing styles and the corrected converter restored its three styled spans. Existing image pages in the tested controls retained exact bytes. Independent QA also tested explicit body paragraphs versus headings, chapter labels, nested quotations, bold body versus headings, cancellation, exact XML/CRC/image integrity and immutable identity. This is not a guarantee of all PDFs, fonts, geometry, scripts or the user's actual books.

This sealed layout2 candidate retains the current OCR behavior; it was not the later independent mixed-artwork/OCR-guard proposal. Existing OCR can misread small isolated graphical elements or omit artwork when reconstructing a scanned page, so separately verify those cases and integrate the conservative image-preservation work before claiming a complete converter improvement. The original PDF remains available. It also does not add a new in-app TOC interface.

No fixture binaries, downloaded PDFs, account data, private paths, credentials or generated build artifacts are included. Main/production and the independent native candidate remain untouched.
