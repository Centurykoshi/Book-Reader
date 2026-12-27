# Native PDF Reading view (isolated 94179fbd baseline)

This is a local EPUB-inspired reflow reader, not an exported EPUB copy. Existing PDF bytes, content hash/library entry and original native PdfViewer remain authoritative. Profile sync excludes the optional new local pageOffset field.

## Integration
- Import lib/renderers/pdf_reflow_surface.dart. Use NativePdfReadingSurface(book, appearance, session, readingMode: PdfReadingMode.auto/original) for PDFs; EPUB renderer untouched.
- Auto is intended default on first launch; explicit Original remains available and can persist in existing appearance preference. Real selected PDF text reaches existing dictionary callback.
- Continuous centered/lazy source page SliverLists permit scrolling both directions. Each visible source page is extracted via real PDFium page geometry. Only one extraction runs and four successful or fallback layouts are cached. Queued offscreen pages are canceled. A source page and normalized within-page offset persist through existing local repository. Offset is reflow-relative rather than an exact paragraph/CFI anchor after typography changes; original viewer preserves source page, not exact subpage position.
- Unsafe pages stay as actual bounded-DPI native PDFium page views in continuous flow. There is no OCR, remote fetch, user data upload, reconstruction of unseen text or deletion of original. Permission-denied/high-page-count documents use complete existing Original viewer. Reflow does not preserve all vector illustration details or elaborate tables; recognized image and ambiguous column pages remain original, and the full original is always an explicit choice. RTL/vertical layout is conservatively retained.
- Reflow honors local reader font, size, spacing, alignment, measure, custom appearance and selection. It is continuous scroll reading, not web page-flip animation or a separate paginated EPUB object. Native EPUB export would be a distinct feature.

## Proof and tests
- dart test/reflow_layout_smoke.dart: pure Dart geometry/paragraph tests without platform runtime. Eight assertions passed.
- flutter test --no-pub test/native_pdf_reflow_test.dart: real PDFium loading of original deterministic 2-page and one-page prose, columns, image, mixed and malformed synthetic PDFs. Real PDFium host run is pending: managed Flutter command stalled, canceled without results. Run on supported CI with pinned PDFium assets, then test actual Android/Windows continuous scroll, source jump, appearance, dictionary selection and original mode.
- Dart analyzer passed with current Flutter deprecation informational notices only on continuous source/model/test. Original fixture generator is retained so tests are reproducible; no copyrighted book included.
