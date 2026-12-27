/// Pure Dart smoke harness: no Flutter engine, PDFium, platform SDK or mock UI.
import '../lib/core/pdf_reflow_layout.dart';

void expect(bool b, String m) {
  if (!b) throw StateError(m);
}

void main() {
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
  expect(p.supported, 'prose unexpectedly fixed: ${p.originalReason}');
  expect(
    p.sourcePage == 3 && p.blocks.length == 3 && p.blocks.first.heading,
    'wrong heading / paragraph / source anchor',
  );
  expect(
    p.blocks[1].text.contains('path. The serene') &&
        p.blocks.last.text.contains('leaves. A new'),
    'line stitching failed',
  );
  final cols = [
    for (var i = 0; i < 5; i++) ...[
      ReflowLine(
        'Left column text number $i long enough',
        20,
        235,
        700 - i * 16.0,
        12,
      ),
      ReflowLine(
        'Right column text number $i long enough',
        350,
        565,
        700 - i * 16.0,
        12,
      ),
    ],
  ];
  expect(
    !layoutPdfLines(2, cols, 612).supported,
    'unsafe synchronized columns reflowed',
  );
  final staggered = [
    for (var i = 0; i < 5; i++) ...[
      ReflowLine(
        'Left column text number $i long enough',
        20,
        235,
        700 - i * 16.0,
        12,
      ),
      ReflowLine(
        'Right column text number $i long enough',
        350,
        565,
        692 - i * 16.0,
        12,
      ),
    ],
  ];
  expect(
    !layoutPdfLines(2, staggered, 612).supported,
    'unsafe staggered columns reflowed',
  );
  expect(
    !layoutPdfLines(2, cols, 612, hasImages: true).supported,
    'unsafe image reflowed',
  );
  expect(!layoutPdfLines(4, [], 612).supported, 'empty source converted');
  final hyphen = layoutPdfLines(1, const [
    ReflowLine('There is a visible long-', 30, 160, 720, 12),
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
  expect(
    hyphen.supported &&
        hyphen.blocks.map((b) => b.text).join(' ').contains('long-term'),
    'hyphen lost',
  );
  final formatted = layoutPdfLines(7, const [
    ReflowLine('Chapter Three', 245, 365, 755, 21),
    ReflowLine(
      'The morning colors are changing across the whole garden.',
      40,
      550,
      720,
      12,
    ),
    ReflowLine(
      'The painter studies them from the window of the studio.',
      40,
      550,
      703,
      12,
    ),
    ReflowLine(
      'A sketch records the first pale shades upon the leaves.',
      60,
      550,
      670,
      12,
    ),
    ReflowLine(
      'The ordinary book keeps the memory of the quiet day.',
      40,
      550,
      653,
      12,
    ),
    ReflowLine(
      '"A little detail can change the whole picture',
      85,
      480,
      620,
      12,
    ),
    ReflowLine('when the artist pays close attention."', 85, 480, 603, 12),
    ReflowLine('1. Collect a few colors for the painting.', 58, 500, 570, 12),
    ReflowLine('and observe them in the ordinary room.', 75, 500, 553, 12),
    ReflowLine('2. Draw the shape of the leaves.', 58, 500, 536, 12),
    ReflowLine('Figure 1: Morning colors', 214, 390, 500, 9),
    ReflowLine(
      'The final painting is an observation of the passing light.',
      40,
      550,
      465,
      12,
    ),
    ReflowLine(
      'The colors become warmer as the day goes on in the garden.',
      40,
      550,
      448,
      12,
    ),
  ], 612);
  expect(formatted.supported, 'formatted text unexpectedly fixed');
  expect(
    formatted.blocks.first.heading && formatted.blocks.first.centered,
    'measured chapter heading',
  );
  expect(
    formatted.blocks.any(
      (b) => b.indentEm >= 1 && b.text.startsWith('A sketch'),
    ),
    'indent lost',
  );
  expect(
    formatted.blocks.any((b) => b.quote && b.text.contains('artist pays')),
    'quoted passage not retained',
  );
  expect(
    formatted.blocks.any(
      (b) =>
          b.list && b.text.startsWith('1.') && b.text.contains('ordinary room'),
    ),
    'list marker or continuation lost',
  );
  expect(
    formatted.blocks.any(
      (b) => b.caption && b.text == 'Figure 1: Morning colors',
    ),
    'explicit caption lost',
  );
  expect(
    normalizePdfiumReflowText('long\u0002 term') == 'long-term',
    'PDFium hyphen control marker leaked',
  );
  final marker = layoutPdfLines(1, const [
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
  expect(
    marker.supported &&
        marker.blocks.map((b) => b.text).join(' ').contains('long-term'),
    'PDFium actual wrap marker failed',
  );
  print(
    'Pure layout smoke: 16 assertions passed (prose headings, merged lines, paragraphs, source, synchronized/staggered columns, image and empty fallback, hyphen, source indentation, quote, numbered list and caption).',
  );
}
