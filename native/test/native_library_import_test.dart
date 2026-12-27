import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_book_reader_native/core/book.dart';
import 'package:luma_book_reader_native/core/library_repository.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory working;
  late LibraryRepository repo;
  final fixtures = Directory(p.join('test', 'fixtures', 'native_sample'));
  XFile file(String rel) => XFile(p.join(fixtures.path, rel));
  late Map<String, dynamic> fingerprints;
  setUpAll(() async {
    fingerprints = jsonDecode(
      await File(p.join(fixtures.path, 'expected.json')).readAsString(),
    ) as Map<String, dynamic>;
  });
  setUp(() async {
    working = await Directory.systemTemp.createTemp('luma-native-library-');
    repo = LibraryRepository(working);
    await repo.initialize();
  });
  tearDown(() async {
    if (await working.exists()) await working.delete(recursive: true);
  });

  for (final format in ['pdf', 'epub']) {
    test(
      '$format survives rename and restart; different bytes with original name stay separate',
      () async {
        final source = 'original/little-window.$format';
        final original = await repo.importFile(file(source));
        expect(original.id, fingerprints[source]['sha256']);
        expect(original.bytes, fingerprints[source]['bytes']);
        final renamed = await repo.importFile(
          file('renamed/renamed-local-copy.$format'),
        );
        expect(renamed.id, original.id);
        expect(repo.books, hasLength(1));
        final different = await repo.importFile(
          file('altered/little-window.$format'),
        );
        expect(different.id, isNot(original.id));
        expect(repo.books, hasLength(2));
        final pos = format == 'pdf'
            ? const ReaderPosition(page: 2, pageCount: 2, fraction: .5)
            : const ReaderPosition(chapter: 'EPUB/two.xhtml', fraction: .5);
        await repo.savePosition(original.id, pos);
        final afterRestart = LibraryRepository(working);
        await afterRestart.initialize();
        final restored = await afterRestart.openBook(original.id);
        expect(restored.hasLocalFile, isTrue);
        expect(restored.id, original.id);
        expect(restored.position!.toJson(), pos.toJson());
        expect(
          await File(restored.localPath).readAsBytes(),
          await File(file(source).path).readAsBytes(),
        );
        await afterRestart.removeBook(original.id);
        expect(await File(original.localPath).exists(), isFalse);
        expect(
          await File(file(source).path).exists(),
          isTrue,
          reason: 'Removing a local shelf entry must not remove the selected original',
        );
        expect(afterRestart.books.single.id, different.id);
      },
    );

    test(
      '$format missing file reconnect accepts only original edition and retains position',
      () async {
        final original = await repo.importFile(
          file('original/little-window.$format'),
        );
        const pos = ReaderPosition(page: 2, pageCount: 2, fraction: 1);
        await repo.savePosition(original.id, pos);
        await File(original.localPath).delete();
        await expectLater(
          repo.openBook(original.id),
          throwsA(isA<FileSystemException>()),
        );
        await expectLater(
          repo.importFile(
            file('altered/little-window.$format'),
            reconnectId: original.id,
          ),
          throwsFormatException,
        );
        expect(repo.books, hasLength(1));
        expect(repo.getBook(original.id)!.hasLocalFile, isFalse);
        final relink = await repo.importFile(
          file('renamed/renamed-local-copy.$format'),
          reconnectId: original.id,
        );
        expect(relink.id, original.id);
        expect(relink.hasLocalFile, isTrue);
        expect(
          (await repo.openBook(original.id)).position!.toJson(),
          pos.toJson(),
        );
      },
    );
  }

  for (final format in ['epub', 'pdf']) {
    test(
      'malformed $format produces no library entry or leftover import folders',
      () async {
        await expectLater(
          repo.importFile(
            file(
              format == 'pdf' ? 'broken/invalid.pdf' : 'broken/truncated.epub',
            ),
          ),
          throwsFormatException,
        );
        expect(repo.books, isEmpty);
        expect(
          await working
              .list()
              .where((e) => p.basename(e.path).startsWith('import-'))
              .isEmpty,
          isTrue,
        );
      },
    );
  }
}
