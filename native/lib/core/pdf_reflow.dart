import 'dart:math' as math;

import 'package:pdfrx/pdfrx.dart';

import 'pdf_reflow_layout.dart';
export 'pdf_reflow_layout.dart';

/// Reads only the requested page. Blocked permissions, images, vertical
/// layout, character extraction errors and ambiguous content fall back.
Future<ReflowPage> extractReflowPage(PdfPage page) async {
  ReflowPage original(String reason) =>
      ReflowPage(page.pageNumber, const [], originalReason: reason);
  try {
    final images = await page.loadImages();
    // Conservatively keep any visible raster content, including photos, diagrams
    // or scan pages with a hidden OCR text layer. No embedded image decode.
    if (images.any(
      (x) =>
          x.bounds.isNotEmpty &&
          x.bounds.right > 0 &&
          x.bounds.left < page.width &&
          x.bounds.top > 0 &&
          x.bounds.bottom < page.height,
    )) {
      return original('Page contains images; original layout preserved.');
    }
    final result = await page.loadStructuredText();
    if (result.fullText.length > 100000 || result.fragments.length > 4000)
      return original('Page exceeds the safe reflow budget.');
    final lines = <ReflowLine>[];
    for (final fragment in result.fragments) {
      if (fragment.text.trim().isEmpty) continue;
      if (fragment.direction != PdfTextDirection.ltr &&
          fragment.direction != PdfTextDirection.unknown)
        return original('Complex text direction; original layout preserved.');
      // A structured fragment can span line breaks; preserve character bounds
      // and split at row changes, rather than treating a paragraph as one line.
      final s = fragment.text;
      if (fragment.charRects.length != s.length)
        return original('Text bounds could not be matched to the source.');
      var start = 0;
      PdfRect? rect;
      void flush(int end) {
        if (rect != null) {
          final r = rect!;
          final text = s.substring(start, end).trim();
          if (text.isNotEmpty)
            lines.add(
              ReflowLine(
                text,
                r.left,
                r.right,
                (r.top + r.bottom) / 2,
                r.height,
              ),
            );
        }
        rect = null;
        start = end;
      }

      for (var i = 0; i < s.length; i++) {
        final ch = s[i], box = fragment.charRects[i];
        if (ch == '\r' || ch == '\n') {
          flush(i);
          start = i + 1;
          continue;
        }
        if (box.isEmpty) continue;
        if (rect != null &&
            ((rect!.top + rect!.bottom - box.top - box.bottom) / 2).abs() >
                math.max(rect!.height, box.height) * .55) {
          flush(i);
        }
        if (rect == null) {
          rect = box;
        } else {
          rect = PdfRect(
            math.min(rect!.left, box.left),
            math.max(rect!.top, box.top),
            math.max(rect!.right, box.right),
            math.min(rect!.bottom, box.bottom),
          );
        }
      }
      flush(s.length);
    }
    return layoutPdfLines(page.pageNumber, lines, page.width);
  } catch (_) {
    return original(
      'Text could not be extracted safely; original layout preserved.',
    );
  }
}
