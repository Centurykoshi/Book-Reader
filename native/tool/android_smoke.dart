import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:file_selector/file_selector.dart';
import '../lib/core/application_controller.dart';
import '../lib/main.dart' show LumaNativeApp;

const _fixture = 'e72eeda32d6026a81fe1b79f4a2c08785f6ffe47f9e45015496c25c52e9ef443';
String _digest(String value) => sha256.convert(utf8.encode(value)).toString();

Future<String> _painted(NativeReaderController c, File receipt,
    {required int chapter, required bool moved, String? exact}) async {
  for (var i = 0; i < 100; i++) {
    final cfi = c.session?.position.cfi;
    if (c.session?.canNavigate == true && cfi != null &&
        cfi.startsWith('epubcfi(') && (exact == null || cfi == exact) &&
        (!moved || c.repository.books.single.position?.cfi == cfi) &&
        await receipt.exists()) {
      try {
        final events = (await receipt.readAsLines()).map(jsonDecode).whereType<Map>().toList();
        final digest = _digest(cfi);
        if (events.any((e) => e['stage'] == 'paint' && e['chapter'] == chapter && e['cfiSha256'] == digest) &&
            events.any((e) => e['stage'] == 'position' && e['moved'] == moved && e['cfiSha256'] == digest)) {
          return cfi;
        }
      } on FormatException {
        // Retry a partial line while the actual renderer appends its receipt.
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }
  throw StateError('actual chapter $chapter not painted at expected relocation');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Platform.isAndroid || !kDebugMode ||
      !const bool.fromEnvironment('LUMA_OFFLINE_PREVIEW') ||
      const String.fromEnvironment('LUMA_ANDROID_EPUB_NAV_SMOKE') != _fixture) {
    throw StateError('synthetic offline Android debug harness only');
  }
  final root = Directory('${(await getApplicationSupportDirectory()).path}/synthetic-smoke');
  final c = NativeReaderController(root, enableAccount: !const bool.fromEnvironment('LUMA_OFFLINE_PREVIEW'));
  runApp(LumaNativeApp(controller: c));
  await c.initialize();
  if (c.enableAccount || !c.initialized || c.loading || c.account.transitioning || c.account.blocked || c.account.auth.session != null || !c.account.scope.startsWith('guest:')) {
    throw StateError('offline guest scope not ready');
  }
  final first = c.repository.books.isEmpty;
  final expected = File('${root.path}/expected-cfi');
  if (first == await expected.exists()) throw StateError('inconsistent fixture lifecycle');
  final words = await c.dictionary.lookup('serene');
  if (!words.first.hindi.contains('प्रशान्त')) throw StateError('dictionary');
  if (first) {
    await c.account.save(words.first);
    final data = await rootBundle.load('test/fixtures/native_sample/original/little-window.epub');
    final file = File('${root.path}/sample.epub');
    await file.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    await c.repository.importFile(XFile(file.path));
  }
  if (!c.account.contains(words.first) || !c.account.saved.any((m) => m.key == words.first.key)) throw StateError('saved dictionary');
  final book = c.repository.books.single;
  final raw = File(book.localPath);
  if (book.id != _fixture || book.bytes != 1817 || await raw.length() != 1817 || (await sha256.bind(raw.openRead()).first).toString() != _fixture) throw StateError('fixture identity');
  final previous = first ? null : await expected.readAsString();
  if (!first && book.position?.cfi != previous) throw StateError('disk CFI');
  final receipt = File('${raw.path}.nav-${first ? 'first' : 'reopen'}.jsonl');
  if (await receipt.exists()) throw StateError('stale renderer receipt');
  await c.openBook(book.id);
  if (first) {
    final before = await _painted(c, receipt, chapter: 1, moved: false);
    await c.next();
    final after = await _painted(c, receipt, chapter: 2, moved: true);
    if (before == after) throw StateError('turn');
    await expected.writeAsString(after, flush: true);
    debugPrint('LUMA_TEST_SAVED');
  } else {
    await _painted(c, receipt, chapter: 2, moved: false, exact: previous);
    if (c.repository.books.single.position?.cfi != previous) throw StateError('restore changed disk CFI');
    debugPrint('LUMA_TEST_RESTORED');
  }
}
