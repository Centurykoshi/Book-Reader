# Diagnostic build only

The handoff receipt is preserved. Its HTML (2393143 bytes) could not be reproduced from the committed sources. Do not release this build as the handoff artifact. The separate diagnostic receipt binds the 2391956-byte output and its full source manifest reproduced on three clean Linux jobs in run 52307004721. Run 52307243983 tested this exact HTML in Chromium, including cancellation, cross-revision rejection, and checkpoint resume. The synthetic scan set returned 12 recognized pages of 20 compared with 10 for v6. No general accuracy guarantee.

The diagnostic Windows build uses both preview defines, revision-specific cache, metadata, position and marks, with the original v6 OCR payload present only once. Use only a disposable test library. The regular prepare.mjs and verify_bundle.py retain their original pins.
