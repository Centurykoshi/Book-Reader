/// Actual local atomic JSON storage reload without a Flutter engine.
/// Exercises the same preference payload shape the visual controller writes.
import 'dart:io';

import '../lib/core/local_json.dart';

Future<void> main() async {
  final dir = await Directory.systemTemp.createTemp('luma-reflow-storage-');
  try {
    final file = File('${dir.path}/appearance-v1.json');
    final storage = LocalJson(file);
    const format = {
      'fontFamily': 'Georgia',
      'fontSize': 22.0,
      'lineHeight': 1.9,
      'measure': 60.0,
      'margin': 41.0,
      'letterSpacing': .08,
      'wordSpacing': .2,
      'paragraphSpacing': 1.4,
      'alignment': 'justify',
    };
    final first = storage.write({'pdfMode': 'original'});
    final second = storage.write({...format, 'pdfMode': 'original'});
    await Future.wait([first, second]);
    final restarted = LocalJson(file);
    final map = await restarted.read();
    if (map['pdfMode'] != 'original' ||
        !format.entries.every((e) => map[e.key] == e.value)) {
      throw StateError('Formatting or mode lost after actual local restart');
    }
    await restarted.write({...map, 'pdfMode': 'automatic'});
    final again = await LocalJson(file).read();
    if (again['pdfMode'] != 'automatic' ||
        !format.entries.every((e) => again[e.key] == e.value)) {
      throw StateError('Mode toggle erased formatting');
    }
    print(
      'Actual LocalJson preference writes and two fresh reloads: all 9 formatting values and independent PDF mode retained.',
    );
  } finally {
    await dir.delete(recursive: true);
  }
}
