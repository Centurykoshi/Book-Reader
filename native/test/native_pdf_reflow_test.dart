import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_book_reader_native/core/pdf_reflow.dart';
import 'package:luma_book_reader_native/core/book.dart';
import 'package:pdfrx/pdfrx.dart';

void main() {
  test('single-column page is reflowed with heading and paragraph gap', () {
    final p = layoutPdfLines(3, const [
      ReflowLine('Chapter One', 30, 130, 760, 24),
      ReflowLine(
        'The small luminous window faces the garden and the path.',
        30,
        540,
        720,
        12,
      ),
      ReflowLine(
        'The serene breeze carries falling petals into the courtyard.',
        30,
        540,
        703,
        12,
      ),
      ReflowLine('A short ending.', 30, 120, 686, 12),
      ReflowLine(
        'The painter turns to notice the shifting light beyond the leaves.',
        30,
        540,
        650,
        12,
      ),
      ReflowLine(
        'A new day begins in the garden with a gentle warmth.',
        30,
        540,
        633,
        12,
      ),
    ], 612);
    expect(p.supported, isTrue);
    expect(p.sourcePage, 3);
    expect(p.blocks.first.heading, isTrue);
    expect(p.blocks[1].text, contains('path. The serene'));
    expect(p.blocks.last.text, contains('leaves. A new'));
    expect(p.blocks.length, 3);
  });
  test(
    'multi-column and image pages are explicitly original, no fabricated prose',
    () {
      final columns = <ReflowLine>[
        for (var i = 0; i < 5; i++) ...[
          ReflowLine(
            'Left column paragraph text number $i',
            20,
            235,
            700 - i * 16.0,
            12,
          ),
          ReflowLine(
            'Right column paragraph text number $i',
            350,
            565,
            700 - i * 16.0,
            12,
          ),
        ],
      ];
      expect(layoutPdfLines(2, columns, 612).supported, isFalse);
      expect(
        layoutPdfLines(1, columns, 612, hasImages: true).supported,
        isFalse,
      );
      expect(layoutPdfLines(4, [], 612).supported, isFalse);
    },
  );
  test('staggered column gutters also preserve original', () {
    final nested = <ReflowLine>[
      for (var i = 0; i < 5; i++) ...[
        ReflowLine(
          'Left column paragraph text number $i',
          20,
          235,
          700 - i * 16.0,
          12,
        ),
        ReflowLine(
          'Right column paragraph text number $i',
          350,
          565,
          692 - i * 16.0,
          12,
        ),
      ],
    ];
    expect(layoutPdfLines(2, nested, 612).supported, isFalse);
  });
  test('PDFium wrapped-hyphen control marker preserves printed text', () {
    expect(normalizePdfiumReflowText('long\u0002 term'), 'long-term');
    expect(normalizePdfiumReflowText('long\ufffe term'), 'long-term');
    final p = layoutPdfLines(1, const [
      ReflowLine('There is a visible long\u0002', 30, 160, 720, 12),
      ReflowLine(
        'term distinction in the printed word when a line wraps.',
        30,
        480,
        703,
        12,
      ),
      ReflowLine(
        'The soft break remains distinguishable from real punctuation.',
        30,
        480,
        686,
        12,
      ),
    ], 612);
    expect(p.blocks.map((b) => b.text).join(' '), contains('long-term'));
  });
  test('reflow source location survives JSON and legacy positions', () {
    const p = ReaderPosition(
      page: 4,
      pageCount: 15,
      fraction: .24,
      pageOffset: .6,
    );
    final restored = ReaderPosition.fromJson(p.toJson());
    expect(restored.page, 4);
    expect(restored.pageOffset, .6);
    expect(
      ReaderPosition.fromJson({'page': 4, 'fraction': .2}).pageOffset,
      isNull,
    );
    expect(ReaderPosition.fromJson({'pageOffset': 2}).pageOffset, 1);
  });
  // These are real PDFium reads of original local synthetic fixtures, not
  // mocked screenshots. The actual native PDFium runtime must be available.
  TestWidgetsFlutterBinding.ensureInitialized();
  test('actual local PDF extraction and source-page fallback', () async {
    // The Flutter test host has no native path_provider plugin. pdfrx's
    // documented cacheDirectoryPath is a real filesystem path; configure it
    // directly, then initialize and exercise the actual native PDFium engine.
    final cache = await Directory.systemTemp.createTemp('luma-pdfium-test-');
    Pdfrx.cacheDirectoryPath = cache.path;
    addTearDown(() async {
      if (await cache.exists()) await cache.delete(recursive: true);
    });
    await pdfrxFlutterInitialize();
    Future<PdfDocument> open(String name) =>
        PdfDocument.openFile('test/fixtures/reflow/$name.pdf');
    for (final name in ['prose', 'columns', 'image', 'mixed']) {
      final doc = await open(name);
      try {
        final page = await extractReflowPage(doc.pages.first);
        expect(page.sourcePage, 1);
        if (name == 'prose') {
          expect(page.supported, isTrue, reason: page.originalReason);
          expect(
            page.blocks.map((b) => b.text).join(' '),
            contains('luminous window'),
          );
          expect(
            page.blocks.map((b) => b.text).join(' '),
            contains('serene breeze'),
          );
        } else {
          expect(
            page.supported,
            isFalse,
            reason: '$name must keep the original page',
          );
          expect(page.blocks, isEmpty);
        }
      } finally {
        await doc.dispose();
      }
    }
    final two = await open('two-prose');
    try {
      expect(two.pages.length, 2);
      final first = await extractReflowPage(two.pages[0]);
      final second = await extractReflowPage(two.pages[1]);
      expect(first.supported, isTrue, reason: first.originalReason);
      expect(second.supported, isTrue, reason: second.originalReason);
      expect(first.sourcePage, 1);
      expect(second.sourcePage, 2);
      expect(second.blocks.map((b) => b.text).join(' '), contains('long-term'));
    } finally {
      await two.dispose();
    }
    final formatting = await open('formatting');
    try {
      final p = await extractReflowPage(formatting.pages.first);
      expect(p.supported, isTrue, reason: p.originalReason);
      expect(p.blocks.first.heading, isTrue);
      expect(
        p.blocks.any((b) => b.indentEm >= .65 && b.text.startsWith('A sketch')),
        isTrue,
      );
      expect(
        p.blocks.any((b) => b.quote && b.text.contains('artist pays')),
        isTrue,
      );
      expect(
        p.blocks.any(
          (b) =>
              b.list &&
              b.text.startsWith('1.') &&
              b.text.contains('ordinary room'),
        ),
        isTrue,
      );
      expect(
        p.blocks.any((b) => b.caption && b.text.contains('Figure 1')),
        isTrue,
      );
    } finally {
      await formatting.dispose();
    }
    await expectLater(open('broken'), throwsA(anything));
  });
}
