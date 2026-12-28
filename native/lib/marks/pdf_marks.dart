import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import 'local_marks.dart';

Rect normalizedPdfMarkRect(PdfRect bounds, PdfPage page) {
  if (page.width <= 0 || page.height <= 0) return Rect.zero;
  final source = bounds.toRect(page: page);
  return Rect.fromLTRB(
    source.left / page.width,
    source.top / page.height,
    source.right / page.width,
    source.bottom / page.height,
  ).intersect(const Rect.fromLTWH(0, 0, 1, 1));
}

Future<MarkTarget?> capturePdfMark(
  PdfTextSelection sel,
  PdfViewerController controller,
) async {
  if (!sel.isCopyAllowed ||
      sel.isSelectingAllText ||
      !sel.hasSelectedText ||
      !controller.isReady)
    return null;
  final points = sel.textSelectionPointRange;
  if (points == null ||
      points.start.text.pageNumber != points.end.text.pageNumber ||
      (points.end.index - points.start.index).abs() >= 5000)
    return null;
  final ranges = await sel.getSelectedTextRanges();
  if (!controller.isReady || ranges.length != 1) return null;
  final r = ranges.single;
  if (r.pageNumber < 1 ||
      r.pageNumber > controller.pageCount ||
      r.pageNumber != points.start.text.pageNumber ||
      r.text.trim().isEmpty ||
      r.text.length > 5000)
    return null;
  final page = controller.pages[r.pageNumber - 1];
  final rects = <MarkJson>[];
  final fragments = r.pageText.fragments.isEmpty
      ? [r.bounds]
      : r.enumerateFragmentBoundingRects().map((item) => item.bounds);
  for (final bounds in fragments) {
    // Use pdfrx's coordinate transform (including intrinsic /Rotate); the
    // persisted unit rectangle is relative to the displayed page, not screen.
    final clipped = normalizedPdfMarkRect(bounds, page);
    if (clipped.isEmpty || !clipped.isFinite) continue;
    rects.add({
      'x': clipped.left,
      'y': clipped.top,
      'w': clipped.width,
      'h': clipped.height,
    });
    if (rects.length > 150) return null;
  }
  if (rects.isEmpty) return null;
  return MarkTarget.parse('pdf', {
    'kind': 'pdf',
    'page': r.pageNumber,
    'rects': rects,
  }, r.text);
}

void paintPdfMarks(
  Canvas canvas,
  Rect pageRect,
  PdfPage page,
  Iterable<LocalMark> rows,
) {
  for (final row in rows) {
    final a = row.target.anchor;
    if (row.target.variant != 'pdf' ||
        a['page'] != page.pageNumber ||
        a['kind'] != 'pdf')
      continue;
    for (final r in a['rects']) {
      final rect = Rect.fromLTWH(
        pageRect.left + (r['x'] as double) * pageRect.width,
        pageRect.top + (r['y'] as double) * pageRect.height,
        (r['w'] as double) * pageRect.width,
        (r['h'] as double) * pageRect.height,
      );
      if (row.highlight) {
        final value = row.color == null
            ? 0xe5b744
            : int.parse(row.color!.substring(1), radix: 16);
        canvas.drawRect(
          rect,
          Paint()
            ..color = Color(
              value | (row.color == null ? 0x70000000 : 0x4f000000),
            ),
        );
        if (row.color != null) {
          canvas.drawLine(
            rect.bottomLeft,
            rect.bottomRight,
            Paint()
              ..color = const Color(0x66000000)
              ..strokeWidth = 1,
          );
          canvas.drawLine(
            rect.topLeft,
            rect.topRight,
            Paint()
              ..color = const Color(0x88ffffff)
              ..strokeWidth = 1,
          );
        }
      }
      if (row.note.isNotEmpty)
        canvas.drawLine(
          rect.bottomLeft,
          rect.bottomRight,
          Paint()
            ..color = const Color(0xff597fe1)
            ..strokeWidth = 2,
        );
    }
  }
}
