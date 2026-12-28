// Standalone bridge regression helper: only synthetic fixture test data.
// Invoked in independent Dart processes by actual Chromium mark proof.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../lib/marks/local_marks.dart';

Future<void> main(List<String> args) async {
  if (args.length != 3 ||
      !p.basename(args[0]).startsWith('luma-annotation-renderer-') ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(args[1]) ||
      !{'save', 'load', 'remove-highlight', 'remove-note'}.contains(args[2])) {
    throw const FormatException('Synthetic mark probe arguments only.');
  }
  final root = Directory(args[0]);
  final store = LocalMarks(root, null, args[1]);
  final action = args[2];
  if (action == 'save') {
    final v = jsonDecode(await stdin.transform(utf8.decoder).join()) as Map;
    if (v['text'] != 'shadows' || v['cfi'] is! String)
      throw const FormatException('Unexpected synthetic selection.');
    final target = MarkTarget.parse('epub', {
      'kind': 'epub',
      'cfi': v['cfi'],
    }, v['text'] as String);
    await store.edit(
      target,
      highlight: true,
      selectedColor: '#add7f3',
      note: 'Synthetic field note',
    );
  } else if (action.startsWith('remove-')) {
    final rows = await store.list('epub');
    final target = rows.single.target;
    if (action == 'remove-highlight')
      await store.edit(target, highlight: false);
    else
      await store.edit(target, note: '');
  }
  final rows = await store.list('epub');
  stdout.writeln(
    jsonEncode({
      'rows': rows.map((r) => r.toPaint()).toList(),
      'storedNoteVerified': rows.any((r) => r.note == 'Synthetic field note'),
      'storedColorVerified': rows.any((r) => r.color == '#add7f3'),
    }),
  );
}
