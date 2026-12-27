import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../lib/core/book.dart';
import '../lib/core/sync/wire.dart';
import '../lib/core/sync/owner_store.dart';
import '../lib/core/sync/shelf_binding.dart';

void require(bool b, String m) {
  if (!b) throw StateError(m);
}

Future<void> rejects(Future<void> Function() f) async {
  var failed = false;
  try {
    await f();
  } on FormatException {
    failed = true;
  }
  require(failed, 'expected safe rejection');
}

Future<NativeBook> book(File f, BookFormat format) async {
  final id = (await sha256.bind(f.openRead()).first).toString();
  return NativeBook(
    id: id,
    name: f.uri.pathSegments.last,
    title: 'Original fixture',
    localPath: f.path,
    format: format,
    bytes: await f.length(),
    addedAt: DateTime.utc(2026),
  );
}

Future<void> main() async {
  final temp = await Directory.systemTemp.createTemp('luma-owner-shelf-');
  try {
    final source = File(
      'test/fixtures/native_sample/original/little-window.pdf',
    ).absolute;
    final epubSource = File(
      'test/fixtures/native_sample/original/little-window.epub',
    ).absolute;
    final pdf = await book(source, BookFormat.pdf),
        epub = await book(epubSource, BookFormat.epub);
    final a = await OwnerSyncStore.open(temp, 'owner-a'),
        b = await OwnerSyncStore.open(temp, 'owner-b');
    final pa = await OwnerShelfProjection.open(temp, 'owner-a'),
        pb = await OwnerShelfProjection.open(temp, 'owner-b');
    require(
      pa.rows([pdf, epub], a).isEmpty,
      'guest inventory auto-shared on sign-in',
    );
    final remote = await ShelfWire.fromBook(
      pdf,
      at: 100,
      position: const ReaderPosition(page: 2, fraction: .65),
      variant: 'pdf',
    );
    await a.mergeRemote('owner-a', [NativeSyncRecord.shelf(remote)]);
    final missing = pa.rows([pdf, epub], a).single;
    require(
      missing.localBook == null &&
          !missing.hasLocalFile &&
          missing.rowId.startsWith('remote:'),
      'remote metadata attached unlinked guest file',
    );
    require(
      pb.rows([pdf, epub], b).isEmpty,
      'owner metadata crossed account boundary',
    );
    await rejects(() async {
      pa.rows([pdf], b);
    });
    final renamed = await source.copy('${temp.path}/renamed.pdf');
    // A wrong edition with the same filename and exactly the same byte size
    // cannot be accepted by the content identity check.
    final altered = await source.readAsBytes();
    altered[50] ^= 1;
    await rejects(() async {
      await pa.verifyAttachment(
        remote,
        Stream.value(altered),
        bytes: pdf.bytes,
        format: BookFormat.pdf,
        journal: a,
      );
    });
    await rejects(() async {
      await pa.verifyAttachment(
        remote,
        Stream.value(await epubSource.readAsBytes()),
        bytes: epub.bytes,
        format: BookFormat.epub,
        journal: a,
      );
    });
    final verified = await pa.verifyAttachment(
      remote,
      renamed.openRead(),
      bytes: pdf.bytes,
      format: BookFormat.pdf,
      journal: a,
    );
    require(
      verified.rawId == pdf.id && verified.key == remote.key,
      'rename exact identity mismatch',
    );
    await rejects(() async {
      await pb.bindImported(pdf, verified);
    });
    await pa.bindImported(pdf, verified);
    final attached = pa.rows([pdf, epub], a).single;
    require(
      attached.hasLocalFile && attached.localBook!.id == pdf.id,
      'verified file not attached',
    );
    require(
      attached.positionFor('pdf')!.page == 2 &&
          attached.positionFor('native-reflow-v1')!.page == null,
      'variant-safe source position mapping failed',
    );
    require(
      attached.positionFor('native-reflow-v1')!.fraction == .65,
      'portable fraction lost',
    );
    await pa.recordPosition(
      pdf,
      const ReaderPosition(
        page: 1,
        pageCount: 2,
        chapter: "local chapter",
        fraction: .1,
        pageOffset: .4,
      ),
      variant: 'native-reflow-v1',
      journal: a,
      now: 99,
    );
    final record = a.getRecord('shelf:${remote.key}')!;
    require(
      record.at > 100 &&
          !record.wire.toString().contains('pageOffset') &&
          !record.wire.toString().contains(pdf.localPath),
      'owner progress leaked local fields or stale clock',
    );
    require(pdf.position == null, 'local guest book mutated');
    final reopened = await OwnerShelfProjection.open(temp, 'owner-a'),
        again = await OwnerSyncStore.open(temp, 'owner-a');
    require(
      reopened.rows([pdf, epub], again).single.hasLocalFile,
      'link lost after restart',
    );
    final localPos = reopened
        .rows([pdf, epub], again)
        .single
        .positionFor('native-reflow-v1')!;
    require(
      localPos.pageOffset == .4 &&
          localPos.chapter == 'local chapter' &&
          localPos.pageCount == 2,
      'fine local position lost after owner restart',
    );
    require(
      !record.wire.toString().contains('local chapter') &&
          !record.wire.toString().contains('pageCount'),
      'local fine position leaked into portable wire',
    );
    final newer = await ShelfWire.fromBook(
      pdf,
      at: record.at + 20,
      position: const ReaderPosition(page: 2, fraction: .8),
      variant: 'pdf',
    );
    await again.mergeRemote('owner-a', [NativeSyncRecord.shelf(newer)]);
    final remoteWins = reopened
        .rows([pdf], again)
        .single
        .positionFor('native-reflow-v1')!;
    require(
      remoteWins.fraction == .8 &&
          remoteWins.pageOffset == null &&
          remoteWins.page == null,
      'newer remote representation did not win over older local fine anchor',
    );
    require(
      reopened.rows([epub], again).single.remote != null,
      'local deletion erased remote shelf',
    );
    await pa.linkLocal(epub);
    await pa.register(epub, a);
    require(pa.rows([pdf, epub], a).length == 2, 'explicit link failed');
    require(pb.rows([pdf, epub], b).isEmpty, 'guest or account B contaminated');
    // Verify chunk identity across boundary and uneven stream blocks.
    final large = File('${temp.path}/multi-chunk.pdf');
    final bytes = Uint8List(4 * 1024 * 1024 + 313);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = (i * 17 + 13) & 255;
    }
    await large.writeAsBytes(bytes);
    final largeBook = await book(large, BookFormat.pdf);
    final expected = await webShelfKeyFor(largeBook);
    final stream = Stream<List<int>>.fromIterable([
      for (var i = 0; i < bytes.length; i += 7919)
        bytes.sublist(i, (i + 7919).clamp(0, bytes.length).toInt()),
    ]);
    final actual = await identifyShelfStream(
      stream,
      format: BookFormat.pdf,
      bytes: bytes.length,
    );
    require(
      actual.key == expected && actual.rawId == largeBook.id,
      'multi-chunk key differs from actual web wire',
    );
    await rejects(() async {
      await identifyShelfStream(
        Stream.value([1, 2, 3]),
        format: BookFormat.pdf,
        bytes: 2,
      );
    });
    print(
      'Owner shelf binding: guest isolation, remote-only rows, same-size wrong edition rejection, cross-owner receipt rejection, renamed reattach, variant-safe reading progress, monotonic timestamp, no local fields, restart fine offset and remote newer wins, local delete preserves remote, explicit link, exact multi-chunk identity PASS',
    );
  } finally {
    await temp.delete(recursive: true);
  }
}
