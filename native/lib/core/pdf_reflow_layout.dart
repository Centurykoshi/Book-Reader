import 'dart:math' as math;

/// Reflow output is a local view of the original source page, not a new EPUB
/// library identity. Unsupported pages keep their actual PDF representation.
class ReflowBlock {
  final String text;
  final bool heading, centered, quote, list, caption;

  /// Only measured source geometry; not guessed font weight or italic.
  final double indentEm;
  const ReflowBlock(
    this.text, {
    this.heading = false,
    this.centered = false,
    this.quote = false,
    this.list = false,
    this.caption = false,
    this.indentEm = 0,
  });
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

/// PDFium character extraction uses U+0002 (and text-buffer U+FFFE) for
/// the hyphen glyph at a wrapped line. Preserve the printed hyphen rather
/// than dropping it as a control character or displaying invisible U+0002.
/// Call only after indexing source character geometry (length may change).
String normalizePdfiumReflowText(String text) => text
    .replaceAllMapped(
      RegExp(r'([A-Za-z])[\u0002\ufffe]\s+(?=[a-z])'),
      (m) => '${m[1]}-',
    )
    .replaceAll(RegExp(r'[\u0002\ufffe]'), '-');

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
        text = normalizePdfiumReflowText(row.first.text).trim(),
        h = row.first.height;
    for (final item in row.skip(1)) {
      final gap = item.left - right;
      if (gap > em * 2.6 || gap < -em * .2)
        return original(
          'Multiple columns or overlapping text; original layout preserved.',
        );
      text =
          (gap > em * .15 ? '$text ' : text) +
          normalizePdfiumReflowText(item.text).trim();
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
  // Robust body margins: median may drift inward when a page has many
  // intentionally indented quote/list lines. Quartiles keep that structure.
  final leftMargins = prose.map((l) => l.left).toList()..sort();
  final rightMargins = prose.map((l) => l.right).toList()..sort();
  final baseLeft = leftMargins[(leftMargins.length - 1) ~/ 4];
  final endRight = rightMargins[((rightMargins.length - 1) * 3) ~/ 4];
  final step = _median([
    for (var i = 1; i < merged.length; i++)
      if (merged[i - 1].y - merged[i].y > em * .4 &&
          merged[i - 1].y - merged[i].y < em * 2.4)
        merged[i - 1].y - merged[i].y,
  ], em * 1.35);
  final blocks = <ReflowBlock>[];
  ReflowLine? prev;
  String body = '';
  bool bodyList = false, bodyQuote = false;
  double bodyIndent = 0;
  bool captionLike(ReflowLine l) =>
      RegExp(
        r'^(?:figure|fig[.]|table|plate)\s+\d+[a-z]?(?:[. :–—]|$)',
        caseSensitive: false,
      ).hasMatch(l.text) &&
      (l.height < em * .93 || l.right - l.left < pageWidth * .58);
  bool openingQuote(String s) =>
      s.startsWith('“') ||
      s.startsWith('"') ||
      s.startsWith('‘') ||
      s.startsWith('«');
  bool endingQuote(String s) =>
      s.endsWith('”') || s.endsWith('"') || s.endsWith('’') || s.endsWith('»');
  double indent(ReflowLine l) =>
      ((l.left - baseLeft) / em).clamp(0, 4).toDouble();
  bool centered(ReflowLine l) =>
      ((l.left + l.right) / 2 - pageWidth * .5).abs() < em * 1.6;
  void flush() {
    if (body.isNotEmpty) {
      blocks.add(
        ReflowBlock(
          body,
          list: bodyList,
          quote: bodyQuote,
          indentEm: bodyIndent,
        ),
      );
      body = '';
      bodyList = false;
      bodyQuote = false;
      bodyIndent = 0;
    }
  }

  for (final l in merged) {
    if (captionLike(l)) {
      flush();
      blocks.add(ReflowBlock(l.text, caption: true, centered: centered(l)));
      prev = l;
      continue;
    }
    if (_heading(l, em, pageWidth)) {
      flush();
      final chapter = RegExp(
        r'^(chapter|part)\s+',
        caseSensitive: false,
      ).hasMatch(l.text);
      blocks.add(
        ReflowBlock(l.text, heading: true, centered: centered(l) || chapter),
      );
      prev = l;
      continue;
    }
    final bullet = _bullet(l.text);
    final indented = l.left > baseLeft + em * .7;
    final lastShort = prev != null && prev.right < endRight - em * 1.7;
    final insetQuote = indented && l.right < endRight - em * .4;
    // Only promote an unmistakably quoted and inset passage; plain prose
    // first-line indents and dialogue remain prose.
    final startsQuote = insetQuote && openingQuote(l.text);
    final continuesQuote =
        bodyQuote &&
        prev != null &&
        !endingQuote(prev.text.trim()) &&
        insetQuote &&
        (l.left - prev.left).abs() < em * .8 &&
        prev.y - l.y < step * 1.6;
    final continuesList =
        bodyList &&
        !bullet &&
        prev != null &&
        l.left >= baseLeft + bodyIndent * em - em * .3 &&
        prev.y - l.y < step * 1.5;
    final split =
        prev != null &&
        (prev.y - l.y > step * 1.55 ||
            bullet ||
            bodyQuote && !continuesQuote ||
            startsQuote && !bodyQuote ||
            bodyList && !continuesList ||
            !continuesQuote &&
                !continuesList &&
                ((indented && l.left - prev.left > em * .7) ||
                    lastShort &&
                        RegExp(r'[.!?][”’"\)]?$').hasMatch(prev.text.trim())));
    if (split) flush();
    if (body.isEmpty) {
      bodyList = bullet;
      bodyQuote = startsQuote;
      bodyIndent = indent(l);
    }
    body = _join(body, l.text).trim();
    prev = l;
  }
  flush();
  return ReflowPage(sourcePage, List.unmodifiable(blocks));
}
