import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_book_reader_native/core/appearance.dart';
import 'package:luma_book_reader_native/core/local_json.dart';
import 'package:luma_book_reader_native/core/vocabulary.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('luma-offline-');
  });
  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });
  test('bundled dictionary, concurrent saves and delete persist across cold repository restart', () async {
    final file = File('${temp.path}/words.json');
    final a = NativeDictionary(LocalJson(file));
    await a.initialize();
    final serene = await a.lookup('serene'),
        luminous = await a.lookup('luminous');
    expect(serene, isNotEmpty);
    expect(luminous, isNotEmpty);
    expect(serene.first.hindi, contains('प्रशान्त'));
    expect(luminous.first.hindi, contains('चमकीला'));
    final x = serene.first, y = luminous.first;
    await Future.wait([a.save(x), a.save(y), a.save(x)]);
    final b = NativeDictionary(LocalJson(file));
    await b.initialize();
    expect(b.saved.map((m) => m.key).toSet(), {x.key, y.key});
    await b.remove(x.key);
    final c = NativeDictionary(LocalJson(file));
    await c.initialize();
    expect(c.saved.map((m) => m.key).toList(), [y.key]);
  });
  test('appearance and highlight prefs are exact and previous valid local JSON survives corrupt primary', () async {
    final file = File('${temp.path}/appearance.json');
    final s = LocalJson(file);
    const first = ReaderAppearance();
    final changed = first.copyWith(
      highlight: const Color(0xfff5b8ce),
      customHighlight: const Color(0xff536b99),
    );
    await s.write(first.toJson());
    await s.write(changed.toJson());
    expect(
      ReaderAppearance.fromJson(await LocalJson(file).read()).toJson(),
      changed.toJson(),
    );
    await file.writeAsString('{broken');
    expect(
      ReaderAppearance.fromJson(await LocalJson(file).read()).toJson(),
      first.toJson(),
    );
  });
}
