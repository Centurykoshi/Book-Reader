import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';

import '../lib/core/book.dart';
import '../lib/core/library_repository.dart';

void check(bool v, String label) {
  if (!v) throw StateError(label);
  print('PASS $label');
}

Future<void> verifyLibraryScopes() async {
  final root = Directory.systemTemp.createTempSync('luma-library-scopes-');
  final picked = Directory.systemTemp.createTempSync('luma-picked-books-');
  const a = 'verified-owner-A@example.invalid',
      b = 'verified-owner-B@example.invalid';
  try {
    final fixture = Directory('test/fixtures/native_sample');
    final sourcePdf = File('${fixture.path}/original/little-window.pdf');
    final changedPdf = File('${fixture.path}/altered/little-window.pdf');
    final sourceEpub = File('${fixture.path}/original/little-window.epub');
    final legacyBytes = changedPdf.readAsBytesSync();
    final legacyId = sha256.convert(legacyBytes).toString();
    final originals = Directory('${root.path}/books')..createSync();
    final oldPath = '${originals.path}/$legacyId.pdf';
    File(oldPath).writeAsBytesSync(legacyBytes);
    final legacy = NativeBook(
      id: legacyId,
      name: 'Legacy guest.pdf',
      title: 'Legacy guest',
      localPath: oldPath,
      format: BookFormat.pdf,
      bytes: legacyBytes.length,
      addedAt: DateTime.utc(2026),
      position: const ReaderPosition(page: 2, pageCount: 2, fraction: .8),
    );
    File('${root.path}/library-v1.json').writeAsStringSync(
      jsonEncode({
        'version': 1,
        'books': [legacy.toJson()],
      }),
    );
    var repo = LibraryRepository(root);
    await repo.initialize();
    check(
      repo.guestBooks.single.id == legacyId &&
          repo.guestBooks.single.position!.fraction == .8 &&
          repo.booksForOwner(a).isEmpty &&
          repo.booksForOwner(b).isEmpty,
      'legacy v1 rows/position preserved guest, no silent account link',
    );
    final fileA = sourcePdf.copySync('${picked.path}/A-private-title.pdf'),
        fileB = sourcePdf.copySync('${picked.path}/B-own-title.pdf'),
        fileGuest = sourcePdf.copySync('${picked.path}/Guest-title.pdf');
    final imported = await repo.importFile(XFile(fileA.path), ownerId: a);
    final id = imported.id;
    check(
      repo.booksForOwner(a).single.title == 'A-private-title' &&
          repo.booksForOwner(b).isEmpty &&
          repo.getBook(id) == null &&
          repo.guestBooks.length == 1,
      'A-only imported title/bytes membership not visible guest or B',
    );
    await repo.openBook(id, ownerId: a);
    await repo.savePosition(
      id,
      const ReaderPosition(page: 2, pageCount: 2, fraction: .65),
      ownerId: a,
    );
    var blocked = false;
    try {
      await repo.openBook(id);
    } on StateError {
      blocked = true;
    }
    check(
      blocked && repo.getBookForOwner(id, b) == null,
      'known A content hash cannot open guest or B',
    );
    await repo.savePosition(id, const ReaderPosition(fraction: .1));
    await repo.removeBook(id);
    check(
      repo.getBookForOwner(id, a)!.position!.fraction == .65 &&
          File(imported.localPath).existsSync(),
      'unauthorized unscoped save/remove cannot alter A or bytes',
    );
    final renamed = await repo.importFile(XFile(fileB.path), ownerId: b);
    check(
      renamed.id == id &&
          renamed.localPath == imported.localPath &&
          renamed.title == 'B-own-title' &&
          renamed.position == null,
      'explicit B same-bytes import dedup original storage but independent title/position',
    );
    await repo.savePosition(id, const ReaderPosition(fraction: .2), ownerId: b);
    final reimportA = await repo.importFile(XFile(fileB.path), ownerId: a);
    check(
      reimportA.title == 'A-private-title' &&
          reimportA.position!.fraction == .65 &&
          repo.getBookForOwner(id, b)!.position!.fraction == .2,
      'same-owner renamed reimport preserves its original metadata only',
    );
    final guest = await repo.importFile(XFile(fileGuest.path));
    check(
      guest.id == id && guest.title == 'Guest-title' && guest.position == null,
      'explicit guest import of same bytes creates separate guest metadata',
    );
    await repo.removeBook(id);
    check(
      repo.getBook(id) == null &&
          File(imported.localPath).existsSync() &&
          repo.getBookForOwner(id, a) != null &&
          repo.getBookForOwner(id, b) != null,
      'guest removal retains both owner memberships/shared original bytes',
    );

    final linked = await repo.linkGuestBookToOwner(legacyId, a);
    check(
      linked.title == 'Legacy guest' &&
          linked.position == null &&
          repo.getBook(legacyId)!.position!.fraction == .8,
      'explicit guest link creates owner membership without copying guest reading position',
    );
    await repo.savePosition(
      legacyId,
      const ReaderPosition(fraction: .4),
      ownerId: a,
    );
    final relink = await repo.linkGuestBookToOwner(legacyId, a);
    check(
      relink.position!.fraction == .4,
      'repeated explicit link never overwrites existing owner metadata',
    );
    await repo.removeBook(legacyId);
    check(
      repo.guestBooks.isEmpty &&
          File(oldPath).existsSync() &&
          repo.getBookForOwner(legacyId, a) != null,
      'legacy guest removal does not delete still-linked owner file',
    );

    final onlyEpub = await repo.importFile(XFile(sourceEpub.path), ownerId: a);
    await repo.savePosition(
      onlyEpub.id,
      const ReaderPosition(cfi: 'epubcfi(/6/2)', fraction: .5),
      ownerId: a,
    );
    check(
      repo.getBook(onlyEpub.id) == null &&
          repo.getBookForOwner(onlyEpub.id, b) == null,
      'A-only EPUB hidden in guest/B',
    );
    blocked = false;
    try {
      await repo.linkGuestBookToOwner(onlyEpub.id, b);
    } on StateError {
      blocked = true;
    }
    check(blocked, 'B cannot claim A-only content through guest link');
    File(onlyEpub.localPath).deleteSync();
    blocked = false;
    try {
      await repo.importFile(
        XFile(sourcePdf.path),
        reconnectId: onlyEpub.id,
        ownerId: a,
      );
    } on FormatException {
      blocked = true;
    }
    check(
      blocked && !File(onlyEpub.localPath).existsSync(),
      'wrong reconnect source rejected without adding membership',
    );
    final restored = await repo.importFile(
      XFile(sourceEpub.path),
      reconnectId: onlyEpub.id,
      ownerId: a,
    );
    check(
      restored.id == onlyEpub.id &&
          restored.position!.fraction == .5 &&
          restored.position!.cfi == 'epubcfi(/6/2)' &&
          repo.getBook(restored.id) == null,
      'exact A reconnect retains owner reading position, no guest leak',
    );

    repo = LibraryRepository(root);
    await repo.initialize();
    check(
      repo.guestBooks.isEmpty &&
          repo.booksForOwner(a).length == 3 &&
          repo.booksForOwner(b).length == 1,
      'cold restart A/B scopes exact, guest logout empty',
    );
    check(
      repo.getBookForOwner(id, a)!.title == 'A-private-title' &&
          repo.getBookForOwner(id, b)!.title == 'B-own-title' &&
          repo.getBookForOwner(id, a)!.position!.fraction == .65 &&
          repo.getBookForOwner(id, b)!.position!.fraction == .2,
      'cold restart independently preserves names/positions',
    );
    final manifest = File('${root.path}/library-v1.json').readAsStringSync();
    final parsed = jsonDecode(manifest);
    check(
      parsed['version'] == 2 &&
          !manifest.contains(a) &&
          !manifest.contains(b) &&
          manifest.contains(sha256.convert(utf8.encode(a)).toString()),
      'atomic scoped manifest contains owner hashes only, no verified owner raw string',
    );
    await repo.removeBook(id, ownerId: b);
    check(
      File(imported.localPath).existsSync() &&
          repo.getBookForOwner(id, a) != null &&
          repo.getBookForOwner(id, b) == null,
      'B removal leaves A membership and shared bytes',
    );
    await repo.removeBook(id, ownerId: a);
    check(
      !File(imported.localPath).existsSync() &&
          fileA.existsSync() &&
          fileB.existsSync() &&
          fileGuest.existsSync(),
      'last membership releases only derived local copy, never picked originals',
    );
    check(
      File(oldPath).existsSync() && File(onlyEpub.localPath).existsSync(),
      'unrelated owner content preserved',
    );
  } finally {
    root.deleteSync(recursive: true);
    picked.deleteSync(recursive: true);
  }
}

Future<void> main() => verifyLibraryScopes();
