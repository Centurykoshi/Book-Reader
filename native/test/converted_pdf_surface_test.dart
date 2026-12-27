import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/core/book.dart';
import '../lib/reader/epub_surface.dart';
import '../lib/reader/converted_pdf_surface.dart';

NativeBook raw({
  String id = 'original-pdf',
  BookFormat format = BookFormat.pdf,
  int bytes = 2134,
}) => NativeBook(
  id: id,
  name: 'original.pdf',
  title: 'Original',
  localPath: '/private/original.pdf',
  format: format,
  bytes: bytes,
  addedAt: DateTime.utc(2026),
);
void main() {
  test('derived source is bound to raw PDF and original session identity', () {
    final b = raw();
    final d = DerivedEpubSource(
      sourceId: b.id,
      revision: nativePdfEpubRevision,
      file: File('/private/cache/derived.epub'),
      bytes: 200,
    );
    expect(d.matchesRawPdf(b, b), true);
    expect(d.matchesRawPdf(b, raw(id: 'another-pdf')), false);
    expect(d.matchesRawPdf(raw(format: BookFormat.epub), b), false);
    expect(d.matchesRawPdf(b, raw(bytes: 100)), false);
    expect(
      DerivedEpubSource(
        sourceId: b.id,
        revision: nativePdfEpubRevision,
        file: File(b.localPath),
        bytes: b.bytes,
      ).matchesRawPdf(b, b),
      false,
    );
    expect(
      DerivedEpubSource(
        sourceId: b.id,
        revision: nativePdfEpubRevision,
        file: d.file,
        bytes: 0,
      ).matchesRawPdf(b, b),
      false,
    );
    expect(d.sourceId, b.id);
    expect(b.format, BookFormat.pdf);
    expect(b.localPath, '/private/original.pdf');
  });
  test(
    'same revision preserves genuine CFI but never EPUB/PDF page as raw page',
    () {
      const p = ReaderPosition(
        page: 10,
        pageCount: 50,
        cfi: 'epubcfi(/6/4)',
        chapter: 'Chapter',
        pageOffset: .4,
        fraction: .6,
      );
      final same = convertedPdfPosition(p, sameRevision: true),
          other = convertedPdfPosition(p, sameRevision: false);
      expect(same.cfi, p.cfi);
      expect(same.chapter, p.chapter);
      expect(same.page, isNull);
      expect(same.pageCount, isNull);
      expect(same.pageOffset, isNull);
      expect(other.cfi, isNull);
      expect(other.chapter, isNull);
      expect(other.page, isNull);
      expect(other.fraction, .6);
      expect(nativePdfEpubVariant, 'reflow-prose-dialogue-v3');
    },
  );
}
