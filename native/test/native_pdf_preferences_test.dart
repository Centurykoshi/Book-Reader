// Integration contract test for the actual visual candidate's local controller.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_book_reader_native/core/application_controller.dart';
import 'package:luma_book_reader_native/ui/luma_ui_contract.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('legacy Original preference migrates while preserving custom typography', () async {
    final root = await Directory.systemTemp.createTemp('luma-formatting-');
    NativeReaderController? first, second, third;
    try {
      first = NativeReaderController(root, enableAccount: false);
      await first.initialize();
      expect(
        first.pdfMode,
        LumaPdfMode.automatic,
        reason: 'fresh/legacy defaults to Reading',
      );
      first.setPdfMode(LumaPdfMode.original);
      first.setAppearance(
        const LumaAppearance(
          theme: LumaThemeId.sepia,
          fontFamily: 'Georgia',
          fontSize: 22,
          lineHeight: 1.9,
          measure: 60,
          margin: 41,
          letterSpacing: .08,
          wordSpacing: .2,
          paragraphSpacing: 1.4,
          alignment: LumaTextAlignment.justify,
        ),
      );
      final actual = await first.preferences.read();
      expect(
        actual['pdfMode'],
        'automatic',
        reason: 'legacy mode requests cannot enable the PDF viewer',
      );
      await first.preferences.write({...actual, 'pdfMode': 'original'});
      first.dispose();
      first = null;
      second = NativeReaderController(root, enableAccount: false);
      await second.initialize();
      expect(second.pdfMode, LumaPdfMode.automatic);
      final a = second.appearance;
      expect(a.fontFamily, 'Georgia');
      expect(a.fontSize, 22);
      expect(a.lineHeight, 1.9);
      expect(a.measure, 60);
      expect(a.margin, 41);
      expect(a.letterSpacing, .08);
      expect(a.wordSpacing, .2);
      expect(a.paragraphSpacing, 1.4);
      expect(a.alignment, 'justify');
      second.setPdfMode(LumaPdfMode.automatic);
      await second.preferences.read();
      second.dispose();
      second = null;
      third = NativeReaderController(root, enableAccount: false);
      await third.initialize();
      expect(third.pdfMode, LumaPdfMode.automatic);
      expect(third.appearance.fontFamily, 'Georgia');
      expect(third.appearance.paragraphSpacing, 1.4);
    } finally {
      first?.dispose();
      second?.dispose();
      third?.dispose();
      await root.delete(recursive: true);
    }
  });
}
