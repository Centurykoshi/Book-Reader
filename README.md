# Luma Book Reader
A static, local-first reader for phone and laptop. The app keeps your books and reading positions in this browser's IndexedDB; there is no file upload, server-side library, account requirement inside the app, or cross-device sync. Keep originals and note that browser storage clearing can remove the local library and saved meanings.

## Formats
PDF, EPUB, legacy MOBI, AZW3 (standalone Kindle KF8), FB2, CBZ, TXT, Markdown, HTML, DOCX. HTM is an HTML alias, not a separate format. DOCX is reflowed for reading, not Word-perfect layout. DRM and encrypted files are unsupported. Scans and comics render visually; there is no OCR in this version. Remote images, fonts and scripts embedded in personal files are blocked. Handwritten ink and colored highlights are intentionally not part of this first reading + dictionary build.

## Reading and vocabulary
Import a downloaded file, then select an English word and leave it selected for one second. The popup opens beside the text without clicking Define. Supported formats with selectable text include PDFs, reflowable ebooks, and converted documents. Definitions, synonyms and available Hindi translations keep their provider's actual English sense mapping. A separate Hindi word list is explicitly labeled when used, never attached to an unrelated sense. Save a specific meaning and revisit the card with its source passage.

Online lookup uses FreeDictionaryAPI.com (Wiktionary) first, sending only the explicitly selected single English word to the provider. No book, sentence, browser-referrer header or credential is sent in that request. It falls back locally after an error, timeout, no online result or if offline-only is selected. Download the dictionary packs once via Dictionary to use without connectivity. Scope: English word definitions and Hindi equivalents, not sentence translation. The offline Hindi list has limited and variable quality; no equivalent is invented when absent. The service worker caches the app shell on supporting browsers; offline operation is dependent on retaining browser storage.

Offline download: English 7,039,866 bytes; Hindi 227,322 bytes; totals exclude the reader assets. [Dictionary notices](public/dictionary/NOTICE.txt) include required license texts, original FreeDict source + authors, and the exact filtering script. [Third-party code notices](public/THIRD-PARTY-NOTICES.txt) are included with the site. Reader engines: Foliate.js, PDF.js, Mammoth, Marked and DOMPurify.

## Build
`npm ci && npm run build`. Deploy the contents of `dist` as static. `npm run local` is a dev server; `npm run preview` previews the compiled app.

## Verified
Cloud Chromium used actual standards-based fixtures for all ten types, including v6 MOBI and v8 KF8. Desktop 1363 px and phone layout 388 px: 10/10 plus PDF paging and reopening at the saved page. Browser lookup smoke tests at both widths: online word and Hindi value, save with source passage, offline PDF and EPUB selection. Offline packs installed successfully through UI. The phone-width check is an emulated viewport, not physical iOS/Android validation. Cold airplane-mode reopen on a real phone is not verified. This candidate has not been deployed.

## Revision 2
- Saved meanings have an Open original passage action. New PDF entries retain page-relative word rectangles; older entries can reopen their recorded PDF page without pretending to know the word's pixel location. EPUB entries return by their stored text anchor. An entry whose book or location is unavailable is kept with an explanation. Passage visits do not overwrite the ordinary reading position; Resume regular reading returns to it.
- File deduplication compares local bytes in bounded chunks among books of the same format and length. Different same-name files remain separate and display a copy number. An exactly identical copy reopens the existing book and its progress. No browser database version/key or upload behavior changed.
- The library has a direct Offline dictionaries button with pack sizes and coverage notes, and download status is checked against the cached pack files.

## Revision 3: appearance
- Appearance offers Light, Dark, Sepia, Rose and Slate across the reading room, library, dictionary and text content. The choice is saved in this browser. Ordinary text PDFs render with PDF.js page colors rather than a backdrop behind a white page. Photo-bearing, scanned, and complex PDF pages retain their original page pixels; Original PDF colors overrides theming for all PDFs without changing the current page. Fixed-layout books and comics keep their original artwork.
- Previous/Next (click or tap) and page or arrow keys show a brief directional paper sweep on paginated books and PDFs, not a physical page curl. Continuous documents still scroll; seek, resume and color changes do not play the effect. System Reduce Motion disables the sweep.

## Revision 4: automatic lookup
A stable selection opens the dictionary near the selected text after one second. Escape and outside clicks dismiss it; Tab can enter an open result. A single selected word can use the online-first route. Short phrases and whole sentences use only cached dictionaries; matches give phrase definitions or a glossary, not a sentence interpretation or translation.
