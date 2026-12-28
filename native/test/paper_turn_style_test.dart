import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_book_reader_native/core/appearance.dart';
import 'package:luma_book_reader_native/core/paper_turn_style.dart';

void main() {
  test('local paper style defaults, persists, reopens and never modifies appearance', () async {
    final root = await Directory.systemTemp.createTemp('luma-paper-style-');
    try {
      final old = File('${root.path}/appearance-v1.json');
      await old.writeAsString('{"theme":"custom","fontSize":23}');
      final file = File('${root.path}/paper-turn-style-v1.json');
      final pref = PaperTurnStylePreference(file);
      expect(await pref.read(), PaperTurnStyle.classic);
      await pref.write(PaperTurnStyle.smooth);
      expect(await PaperTurnStylePreference(file).read(), PaperTurnStyle.smooth);
      await pref.write(PaperTurnStyle.classic);
      expect(await PaperTurnStylePreference(file).read(), PaperTurnStyle.classic);
      expect(await old.readAsString(), '{"theme":"custom","fontSize":23}');
      await file.writeAsString('{"version":1,"paperTurnStyle":"unknown"}');
      expect(await pref.read(), PaperTurnStyle.classic);
    } finally {
      await root.delete(recursive: true);
    }
  });

  test('render-only choice preserves all existing values and wire JSON', () {
    const original = ReaderAppearance(
      theme: 'custom', fontFamily: 'Georgia', fontSize: 23, lineHeight: 1.8,
      margin: 12, letterSpacing: .1, wordSpacing: .1, paragraphSpacing: 2,
      pageTurnSound: false,
    );
    final local = original.forPaperTurn(PaperTurnStyle.smooth);
    expect(local.paperTurnStyle, PaperTurnStyle.smooth);
    expect(local.toJson(), original.toJson());
    expect(local.toJson().containsKey('paperTurnStyle'), false);
    expect(ReaderAppearance.fromJson({
      ...local.toJson(), 'paperTurnStyle': 'smooth',
    }).paperTurnStyle, PaperTurnStyle.classic);
    expect(local.pageTurnSound, false);
  });
}
