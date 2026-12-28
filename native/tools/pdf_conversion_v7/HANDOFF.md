# V7 OCR source-only development handoff

This branch is an **unintegrated source snapshot** for Codex, not a built/released app. It is based on the corrected native v6 preview source `c01491cf7cffb6d4593ad66c22691be15332fc21`, which still has an unresolved native final-generation handoff after an actual 30-page checkpoint and page25 CFI persistence. The main development handoff for the safely composable v3 app is `native/development-handoff-20261228` (see its `native/DEVELOPMENT_HANDOFF.md`). Do not force-push the original web main or replace either renderer wholesale.

## Exact v7 candidate

The 13 included files are source, expected receipts, and original synthetic test generators only. The measured conservative rejected-only Canvas OCR benchmark used the same 2.95MB compressed English OCR model and recovered four additional usable pages in the synthetic subset (8→12 of 13 prose), preserved previously accepted text, and rejected two misleading column cases. No general accuracy claim is made.

The separate v7 asset generator was executed twice with exact staged output:
- `assets/pdf_conversion_v7/converter-v7.html` SHA256 `a5bfd36bb6497f0dcaeeae3a9f25152aa2ad40ca899463503a234f8376d2e16d`, 2,393,143 bytes.
- `assets/pdf_conversion_v7/revision-manifest.json` SHA256 `2512681ac5dfae73ce12dad5b30e1ac631bd2ac3599535ccbcb4287ce800a417`.
- Exact expected receipt SHA256 `56aaddc284814d191efe66a11f9b1f39fc16a7ca3058d53cfff4ca261c0b00fa`.

The existing v6 converter source and shared OCR assets remain pinned and unmodified. The two new assets contribute 2,397,653 raw bytes, no duplicate OCR model or licenses. The actual full v7 converter bridge harness was prepared but did not launch successfully in the managed browser due executable path resolution; no native v7 host/runtime, integrated receipt/cache/position dispatch, or Android proof is claimed. Generated assets and synthetic fixture outputs are deliberately excluded from Git.

## Generate / continue

From `native/tools/pdf_conversion_v6` run `npm ci --ignore-scripts` then `npm run build` to generate the exact pinned parent sources/assets. From sibling `pdf_conversion_v7` run `node prepare.mjs`. It uses the pinned existing v6 dependencies and shared OCR manifest, and strictly verifies the two new generated assets. Use a vetted actual local Chrome/Chromium with `LUMA_CHROMIUM` for `node tests/proof.mjs`, after generating the synthetic fixtures via the included test scripts. Never loosen asset hashes to make a failing build appear green or fetch OCR data at reader runtime.

Next, implement explicit allowed revision-specific host dispatch and full identity/receipt checks for `english-scan-v7`, including start/resume/output metadata. Keep every prior exact `prose-dialogue-v3` and `english-scan-v6` edition, owner-isolated cache, CFI and mark history; do not project anchors across revisions. Keep unsafe layouts/cancellation/low-memory fallback working. Register only the two new generated v7 assets in pubspec; do not duplicate or change the shared model bytes. Validate actual browser conversion then actual Windows and Android host/open/paint/position/phone-size behavior before enabling a new revision as a release default. Merge with the reviewed annotation and visual source semantically and regenerate one combined trusted EPUB renderer. No further CI or release was triggered by this source handoff.
