# Luma Book Reader

Open a book you already own, pick up where you stopped, and save unfamiliar words alongside the passage where you found them. Book files, notes, highlights and original saved-meaning locations stay in the browser. Signed-in titles, reading progress and dictionary meanings sync without book files. See BACKUP.md for account setup and restore of existing file backups.

[Open Luma Book Reader](https://bookwarmlight.vercel.app/)

## Try it with a short book

Save [Field notes.md](docs/reader-guide/field-notes.md) to your device, or use a DRM-free file of your own. The numbered pictures below come from a **local production build of this repository**, using that sample in an empty browser profile. They are not screenshots of a hosted deployment.

### 1. Bring a book onto your shelf

![Empty library: 1 marks Import books in the sidebar; 2 marks Choose a file in the reading room; 3 marks Dictionary.](docs/reader-guide/library.webp)

1. **Import books** opens the device’s file picker. Choose the sample file; the reader adds it to your shelf and opens its text.
2. **Choose a file** starts the same workflow from an empty reading room. You can also drag a file into the room.
3. **Dictionary** opens vocabulary tools and offline pack settings. You don’t need to download a dictionary before importing a book.

### 2. Read and move around

![Opened Markdown sample: 1 marks the library toggle, 2 marks Appearance, and 3 marks Notes and highlights.](docs/reader-guide/reader.webp)

1. The **double chevron** brings your shelf back on desktop. Use the library to find and reopen an imported title rather than importing it each time. On a narrow screen, use **Library**.
2. **Aa Appearance** changes the reading colors. Light, Dark, Sepia, Rose and Slate are available. The reader remembers the choice in this browser. Scans, comics and other artwork can retain their original colors.
3. The **page-shaped notes button** opens this book’s saved marks. It’s useful when you remember a phrase but not its page.

The sample is a continuous Markdown document: scroll to read it. For paginated books, use the page controls instead. Below the reading area, progress shows how far through the document you are. Reloading the sample reopened the same book.

### 3. Look up a word or mark its passage

![The word orchard selected in the actual reader with a definition open, 1 highlighting the Highlight action and 2 pointing to More.](docs/reader-guide/lookup.webp)

In the first paragraph of the sample, select **orchard** and leave it selected for about a second. The reader opens a definition near the word; you don’t need to open a separate dictionary first.

1. **Highlight** marks the selected text. Choose **Note** beside it if you want to write something about the passage. A highlight belongs to this book and location.
2. **More** expands the dictionary entry. **Save** in the definition card is different from Highlight: it saves a vocabulary meaning with its source passage. Hindi equivalents and synonyms depend on what the dictionary has for that sense; a missing translation isn’t filled in by guessing.

### 4. Return to a highlight

![Notes and highlights open on desktop, 1 pointing to the shelf toggle and 2 to Go to passage for orchard.](docs/reader-guide/notes.webp)

1. Open **Notes & highlights** in the reader toolbar. Here the shelf lists the selected word under *Field notes.md*.
2. Choose **Go to passage** to return to the marked text. Use **Add note** to add a comment, or **Remove highlight** to remove the mark.

<details>
<summary>See the same controls at phone width</summary>

<img src="docs/reader-guide/phone.webp" width="300" alt="390-pixel-wide reading view; the notes sheet opens below the text and marker 1 points to Go to passage.">

The notes sheet sits below the reading area. **1** is the same **Go to passage** action. This is a 390-pixel Chromium viewport, not a physical Android or iOS device test.

</details>

## Which files can I open?

| Files | What to expect |
| --- | --- |
| EPUB, FB2, legacy MOBI, standalone KF8/AZW3 | Read DRM-free ebooks. Page layout and selectable text depend on the book. |
| PDF, CBZ | Open document pages or comic images. Image-only pages have no selectable words; this reader does not perform OCR. |
| TXT, Markdown, HTML/HTM, DOCX | Read reflowed text and supported formatting. HTM is an HTML extension, not another file type. DOCX is a reading view, not a Word layout preview. |

Encrypted and DRM-protected files are unsupported. Importing byte-identical copies reopens the existing book; genuinely different files with the same name can coexist.

## Storage and offline reading

- Books and progress are stored in **IndexedDB**. Keep your originals: clearing site data can remove your shelf, notes and saved meanings. **Protect local storage** asks the browser to retain that data; it is not a backup.
- Single-word online lookups can send the selected English word to FreeDictionaryAPI, not the book or surrounding passage. Phrases and sentences use cached dictionaries for local matches; this is not sentence translation.
- Use the library’s **Dictionary** settings to prepare offline English and Hindi packs. Offline use depends on the app and dictionary data remaining in this browser. Photographed text cannot be looked up unless the file provides an actual text layer.

## Run locally

From the repository root:

```sh
npm ci
npm run local
```

Open the local URL printed by Vite. To test the production build:

```sh
npm run build
npm run preview
```

Deploy the contents of `dist/` to a static host. The reader uses Foliate.js, PDF.js, Mammoth, Marked and DOMPurify. See the [dictionary sources and licenses](public/dictionary/NOTICE.txt) and [third-party code notices](public/THIRD-PARTY-NOTICES.txt).


