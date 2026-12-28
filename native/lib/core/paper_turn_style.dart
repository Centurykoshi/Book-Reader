import 'dart:io';

import 'local_json.dart';

/// A device-local renderer preference, never part of account appearance.
enum PaperTurnStyle { classic, smooth }

class PaperTurnStylePreference {
  final LocalJson _json;
  PaperTurnStylePreference(File file) : _json = LocalJson(file);

  Future<PaperTurnStyle> read() async {
    try {
      final saved = await _json.read();
      if (saved['version'] == 1 && saved['paperTurnStyle'] == 'smooth') {
        return PaperTurnStyle.smooth;
      }
    } catch (_) {
      // An unavailable optional preference must not prevent reading books.
    }
    return PaperTurnStyle.classic;
  }

  Future<void> write(PaperTurnStyle style) =>
      _json.write({'version': 1, 'paperTurnStyle': style.name});
}
