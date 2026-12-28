import 'dart:io';

import 'package:crypto/crypto.dart';

import '../lib/core/book.dart';
import '../lib/core/sync/owner_store.dart';
import '../lib/core/sync/shelf_binding.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<NativeBook> fromFile(File file) async => NativeBook(
  id: (await sha256.bind(file.openRead()).first).toString(),
  name: file.uri.pathSegments.last,
  title: 'Synthetic portable source',
  localPath: file.path,
  format: BookFormat.pdf,
  bytes: await file.length(),
  addedAt: DateTime.utc(2026),
);

Future<void> main() async {
  final root = await Directory.systemTemp.createTemp('luma-v6-sync-');
  try {
    final aDir = Directory('${root.path}/device-a')..createSync();
    final bDir = Directory('${root.path}/device-b')..createSync();
    final original = File(
      'test/fixtures/native_sample/original/little-window.pdf',
    ).absolute;
    final renamed = await original.copy('${bDir.path}/renamed.pdf');
    final aBook = await fromFile(original), bBook = await fromFile(renamed);
    check(aBook.id == bBook.id, 'content identity must survive rename');
    final ja = await OwnerSyncStore.open(aDir, 'same-owner');
    final jb = await OwnerSyncStore.open(bDir, 'same-owner');
    final a = await OwnerShelfProjection.open(aDir, 'same-owner');
    final b = await OwnerShelfProjection.open(bDir, 'same-owner');
    await a.linkLocal(aBook);
    await a.register(aBook, ja);
    // Locally recorded prior legacy data remains exact and independent.
    await a.recordPosition(
      aBook,
      const ReaderPosition(cfi: 'epubcfi(/6/2)', page: 1, fraction: 0),
      variant: 'reflow-prose-dialogue-v3',
      journal: ja,
      now: 100,
    );
    final first = await a.recordPosition(
      aBook,
      const ReaderPosition(
        representation: nativePdfSourcePageVariant,
        page: 1,
        pageCount: 2,
        fraction: 0,
      ),
      variant: nativePdfSourcePageVariant,
      journal: ja,
      now: 101,
    );
    final progress = first.wire['progress'] as Map;
    check(
      progress['page'] == 1 &&
          progress['fraction'] == 0 &&
          !progress.containsKey('cfi') &&
          !progress.containsKey('pageCount'),
      'only portable fields allowed',
    );
    check(ja.pendingCount > 0, 'offline edit must stay queued');
    await jb.mergeRemote('same-owner', [first]);
    final missing = b.rows([bBook], jb).single;
    check(!missing.hasLocalFile, 'remote row may not expose unlinked content');
    await b.linkLocal(bBook);
    final onB = b.rows([bBook], jb).single;
    check(
      onB.pdfSourcePosition?.page == 1,
      'renamed same-byte import missed remote source page',
    );
    check(
      onB.pdfRemoteSupersedesLocalPage == null,
      'new device must not invent a local timestamp',
    );
    final second = await b.recordPosition(
      bBook,
      const ReaderPosition(
        representation: nativePdfSourcePageVariant,
        page: 2,
        pageCount: 2,
        fraction: 1,
      ),
      variant: nativePdfSourcePageVariant,
      journal: jb,
      now: 102,
    );
    await ja.mergeRemote('same-owner', [second]);
    final back = a.rows([aBook], ja).single;
    check(
      back.pdfSourcePosition?.page == 2,
      'newer compatible remote source page not selected',
    );
    check(
      back.pdfRemoteSupersedesLocalPage == 1,
      'prior local synced source marker absent',
    );
    check(
      back.localEditionPosition('reflow-prose-dialogue-v3')?.cfi ==
          'epubcfi(/6/2)',
      'new portable progress overwrote previous edition CFI',
    );
    // No cloud data or local original position should mutate on another owner.
    final otherJ = await OwnerSyncStore.open(aDir, 'another-owner');
    final other = await OwnerShelfProjection.open(aDir, 'another-owner');
    check(other.rows([aBook], otherJ).isEmpty, 'owner data leaked');
    check(
      aBook.position == null && bBook.position == null,
      'raw position mutated',
    );
    final reopened = await OwnerShelfProjection.open(aDir, 'same-owner');
    final reopenedJ = await OwnerSyncStore.open(aDir, 'same-owner');
    final restored = reopened.rows([aBook], reopenedJ).single;
    check(
      restored.pdfSourcePosition?.page == 2 &&
          restored.pdfRemoteSupersedesLocalPage == 1,
      'source resume lost after disk reopen',
    );
    check(reopenedJ.pendingCount > 0, 'offline pending lost on restart');
    stdout.writeln(
      'PASS: same-owner two-device renamed source, portable fields, newer remote marker, offline queue/reopen, owner isolation and raw preservation',
    );
  } finally {
    await root.delete(recursive: true);
  }
}
