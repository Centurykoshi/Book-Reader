import 'dart:io';

import 'package:crypto/crypto.dart';

import '../lib/core/book.dart';
import '../lib/core/sync/owner_store.dart';
import '../lib/core/sync/shelf_binding.dart';

Future<void> main() async {
  final root = await Directory.systemTemp.createTemp('luma-oversized-owner-');
  try {
    final file = File('${root.path}/synthetic-large.pdf');
    final handle = await file.open(mode: FileMode.write);
    await handle.writeString('%PDF-1.7\n');
    await handle.truncate(150 * 1024 * 1024 + 1);
    await handle.close();
    final id = (await sha256.bind(file.openRead()).first).toString();
    final book = NativeBook(
      id: id,
      name: 'synthetic-large.pdf',
      title: 'synthetic-large',
      localPath: file.path,
      format: BookFormat.pdf,
      bytes: await file.length(),
      addedAt: DateTime.now(),
    );
    final journal = await OwnerSyncStore.open(root, 'a');
    var shelf = await OwnerShelfProjection.open(root, 'a');
    await shelf.linkLocal(book);
    await shelf.register(book, journal);
    final row = shelf.rows([book], journal).single;
    if (!row.localOnly || row.remote != null || journal.pendingCount != 0)
      throw StateError('Oversized local-only identity leaked');
    await shelf.recordLocalOnlyPosition(
      book,
      const ReaderPosition(page: 2, fraction: .25, pageOffset: .4),
      variant: 'pdf',
      journal: journal,
    );
    shelf = await OwnerShelfProjection.open(root, 'a');
    final restored = shelf.rows([book], journal).single.positionFor('pdf');
    if (restored?.page != 2 ||
        restored?.pageOffset != .4 ||
        journal.pendingCount != 0)
      throw StateError('Local-only position failed');
    final b = await OwnerShelfProjection.open(root, 'b'),
        jb = await OwnerSyncStore.open(root, 'b');
    if (b.rows([book], jb).isNotEmpty)
      throw StateError('Oversized book leaked across owners');
    print(
      'PASS oversized book local-only membership/position/restart/owner isolation; no wire record',
    );
  } finally {
    await root.delete(recursive: true);
  }
}
