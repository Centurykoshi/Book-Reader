import 'dart:math' as math;

/// Reflow output is a local view of the original source page, not a new EPUB
/// library identity. Unsupported pages keep their actual PDF representation.
class ReflowBlock {
  final String text;
  final bool heading;
  const ReflowBlock(this.text, {this.heading = false});
}

class ReflowPage {
  final int sourcePage;
  final List<ReflowBlock> blocks;
  final String? originalReason;
  const ReflowPage(this.sourcePage, this.blocks, {this.originalReason});
  bool get supported => originalReason == null && blocks.isNotEmpty;
}

class ReflowLine {
  final String text;
  final double left, right, y, height;
  const ReflowLine(this.text, this.left, this.right, this.y, this.height);
}

double _median(List<double> values, double fallback) {
  if (values.isEmpty) return fallback;
  values.sort();
  return values[values.length ~/ 2];
}

String _join(String a, String b) {
  if (a.endsWith('\u00ad')) return a.substring(0, a.length - 1) + b;
  if (RegExp(r'[A-Za-z][-‐‑]$').hasMatch(a) && RegExp(r'^[a-z]').hasMatch(b))
    return a + b;
  return '$a $b';
}

bool _heading(ReflowLine l, double em, double width) =>
    l.text.length < 120 &&
    (l.height > em * 1.3 ||
        RegExp(
          r'^(chapter|part|section|appendix)\s+\S',
          caseSensitive: false,
        ).hasMatch(l.text) ||
        (l.text.length < 55 &&
            l.text == l.text.toUpperCase() &&
            RegExp('[A-Z]').hasMatch(l.text) &&
            l.right - l.left < width * .75));
bool _bullet(String s) => RegExp(r'^([•‣◦▪●*–—]|\d{1,3}[.)])\s+').hasMatch(s);

/// Conservative single-column layout from real text geometry. Reimplements
/// the existing web reader's median-height, gutter, paragraph and hyphen rules.
/// Wide synchronized gutters/tables/uncertain columns are not guessed.
ReflowPage layoutPdfLines(
  int sourcePage,
  List<ReflowLine> input,
  double pageWidth, {
  bool hasImages = false,
}) {
  ReflowPage original(String reason) =>
      ReflowPage(sourcePage, const [], originalReason: reason);
  if (hasImages)
    return original('Page contains an image; original layout preserved.');
  if (!pageWidth.isFinite || pageWidth <= 0 || input.length > 2500)
    return original('Complex page; original layout preserved.');
  final lines = input
      .where(
        (l) =>
            l.text.trim().isNotEmpty &&
            l.height.isFinite &&
            l.height > 0 &&
            l.y.isFinite &&
            l.left.isFinite &&
            l.right.isFinite &&
            l.right > l.left,
      )
      .toList();
  final count = lines.fold<int>(0, (n, l) => n + l.text.length);
  if (count < 55 || lines.length < 3)
    return original('Not enough selectable text for Reading view.');
  if (count > 100000 ||
      lines.length != input.where((l) => l.text.trim().isNotEmpty).length)
    return original('Text layout could not be safely inferred.');
  final em = _median(lines.map((l) => l.height).toList(), 12);
  lines.sort((a, b) => b.y.compareTo(a.y));
  // If rows have distinct simultaneous text columns or unexplained overlap,
  // preserve the original. PDF source order is not safe to guess.
  final rows = <List<ReflowLine>>[];
  for (final l in lines) {
    if (rows.isNotEmpty && (rows.last.first.y - l.y).abs() < em * .42) {
      rows.last.add(l);
    } else {
      rows.add([l]);
    }
  }
  final merged = <ReflowLine>[];
  for (final row in rows) {
    row.sort((a, b) => a.left.compareTo(b.left));
    var left = row.first.left,
        right = row.first.right,
        text = row.first.text.trim(),
        h = row.first.height;
    for (final item in row.skip(1)) {
      final gap = item.left - right;
      if (gap > em * 2.6 || gap < -em * .2)
        return original(
          'Multiple columns or overlapping text; original layout preserved.',
        );
      text = (gap > em * .15 ? '$text ' : text) + item.text.trim();
      right = math.max(right, item.right);
      h = math.max(h, item.height);
    }
    merged.add(ReflowLine(text, left, right, row.first.y, h));
  }
  // Staggered multi-columns can have different baselines; detect a sustained
  // central gutter with overlapping vertical extent in both narrow columns.
  final middle = pageWidth * .5;
  final left = merged.where((l) => l.right < middle - em * .4).toList();
  final right = merged.where((l) => l.left > middle + em * .4).toList();
  if (left.length >= 3 &&
      right.length >= 3 &&
      math.min(left.first.y, right.first.y) -
              math.max(left.last.y, right.last.y) >
          em * 2) {
    return original('Multiple columns; original layout preserved.');
  }
  final prose = merged.where((l) => !_heading(l, em, pageWidth)).toList();
  if (prose.length < 2)
    return original(
      'Page is primarily a title or label; original layout preserved.',
    );
  final baseLeft = _median(prose.map((l) => l.left).toList(), 0);
  final endRight = _median(prose.map((l) => l.right).toList(), pageWidth);
  final step = _median([
    for (var i = 1; i < merged.length; i++)
      if (merged[i - 1].y - merged[i].y > em * .4 &&
          merged[i - 1].y - merged[i].y < em * 2.4)
        merged[i - 1].y - merged[i].y,
  ], em * 1.35);
  final blocks = <ReflowBlock>[];
  ReflowLine? prev;
  String body = '';
  bool prevWasBullet = false;
  void flush() {
    if (body.isNotEmpty) {
      blocks.add(ReflowBlock(body));
      body = '';
    }
  }

  for (final l in merged) {
    if (_heading(l, em, pageWidth)) {
      flush();
      blocks.add(ReflowBlock(l.text, heading: true));
      prev = l;
      prevWasBullet = false;
      continue;
    }
    final bullet = _bullet(l.text);
    final indented = l.left > baseLeft + em * .7;
    final lastShort = prev != null && prev.right < endRight - em * 1.7;
    final split =
        prev != null &&
        (prev.y - l.y > step * 1.55 ||
            (indented && l.left - prev.left > em * .7) ||
            bullet ||
            prevWasBullet && l.left < prev.left ||
            lastShort && RegExp(r'[.!?][”’"\)]?$').hasMatch(prev.text.trim()));
    if (split) flush();
    body = _join(body, l.text).trim();
    prev = l;
    prevWasBullet = bullet;
  }
  flush();
  return ReflowPage(sourcePage, List.unmodifiable(blocks));
}
