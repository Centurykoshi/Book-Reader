import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import '../lib/reader/epub_surface.dart';

void main() {
  const css = {
    'left': 240.0, 'top': 120.0, 'width': 90.0, 'height': 24.0,
    'viewportWidth': 1500.0, 'viewportHeight': 900.0,
  };
  test('actual CSS selection rect scales to same-aspect logical reader', () {
    expect(nativeEpubSelectionLocalRect(css, const Size(1500, 900)),
      const Rect.fromLTWH(240, 120, 90, 24));
    final scaled = nativeEpubSelectionLocalRect(css, const Size(1200, 720))!;
    expect(scaled.left, closeTo(192, .0001));
    expect(scaled.top, closeTo(96, .0001));
    expect(scaled.width, closeTo(72, .0001));
    expect(scaled.height, closeTo(19.2, .0001));
  });
  test('invalid/stale geometry does not create arbitrary UI anchor', () {
    expect(nativeEpubSelectionLocalRect(css, const Size(1200, 900)), isNull);
    expect(nativeEpubSelectionLocalRect({...css, 'left': -3}, const Size(1500,900)), isNull);
    expect(nativeEpubSelectionLocalRect({...css, 'width': 1300}, const Size(1500,900)), isNull);
    expect(nativeEpubSelectionLocalRect({...css, 'height': double.nan}, const Size(1500,900)), isNull);
    expect(nativeEpubSelectionLocalRect({...css, 'viewportWidth': double.infinity}, const Size(1500,900)), isNull);
    expect(nativeEpubSelectionLocalRect({...css, 'extra': true}, const Size(1500,900)), isNull);
    expect(nativeEpubSelectionLocalRect(null, const Size(1500,900)), isNull);
  });
}
