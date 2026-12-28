import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:file_selector/file_selector.dart';
import '../lib/core/application_controller.dart';
import '../lib/main.dart' show LumaNativeApp;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final root = Directory('${(await getApplicationSupportDirectory()).path}/synthetic-smoke');
  final c = NativeReaderController(root, enableAccount: !const bool.fromEnvironment('LUMA_OFFLINE_PREVIEW'));
  runApp(LumaNativeApp(controller: c));
  await c.initialize();
  final first = c.repository.books.isEmpty;
  final words = await c.dictionary.lookup('serene');
  if (!words.first.hindi.contains('प्रशान्त')) throw StateError('dictionary');
  if (first) {
    await c.dictionary.save(words.first);
    final data = await rootBundle.load('test/fixtures/native_sample/original/little-window.epub');
    final file = File('${root.path}/sample.epub');
    await file.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes,data.lengthInBytes));
    await c.repository.importFile(XFile(file.path));
  }
  if (!c.dictionary.saved.any((m)=>m.key==words.first.key)) throw StateError('saved dictionary');
  final book = c.repository.books.single;
  final expected = File('${root.path}/expected-cfi');
  if (!first && book.position?.cfi != await expected.readAsString()) throw StateError('disk CFI');
  await c.openBook(book.id);
  for (var i=0;i<100 && c.session?.canNavigate!=true;i++) {
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }
  if (c.session?.canNavigate!=true) throw StateError('reader not attached');
  await Future<void>.delayed(const Duration(seconds: 2));
  if(first) {
    final before=c.session?.position?.cfi;
    await c.next();
    await Future<void>.delayed(const Duration(seconds: 4));
    final after=c.repository.books.single.position?.cfi;
    if(after==null || after==before || !after.startsWith('epubcfi(')) throw StateError('turn');
    await expected.writeAsString(after,flush:true);
    debugPrint('LUMA_TEST_SAVED');
  } else {
    if(c.session?.position?.cfi != await expected.readAsString()) throw StateError('visible CFI');
    debugPrint('LUMA_TEST_RESTORED');
  }
}
