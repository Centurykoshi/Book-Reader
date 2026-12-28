import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../lib/core/pdf_conversion_v6_receipts.dart';

void check(bool ok, String label) {
  if (!ok) throw StateError(label);
  print('PASS $label');
}

Future<void> rejected(Future<dynamic> Function() f, String title) async {
  bool did = false;
  try {
    await f();
  } catch (_) {
    did = true;
  }
  check(did, title);
}

const one = '0123456789abcdef0123456789abcdef',
    two = 'abcdef0123456789abcdef0123456789';
Future<void> send(PdfV6ReceiptStore s, String token, File file) async {
  final b = await file.readAsBytes();
  for (var off = 0; off < b.length;) {
    final end = min(off + pdfV6Chunk, b.length);
    if (!await s.write(token, off, base64Encode(b.sublist(off, end))))
      throw StateError('valid write rejected');
    off = end;
  }
}

Future<void> main() async {
  final root = await Directory.systemTemp.createTemp('luma-v6-receipt-proof-');
  final source = File('tests/fixtures/long-mixed31.pdf'),
      cp = File('tests/host-fixtures/long-mixed31.pdf.checkpoint-30.epub'),
      fin = File('tests/host-fixtures/long-mixed31.pdf.native.epub');
  final hash = (await sha256.bind(source.openRead()).first).toString(),
      size = await source.length();
  // Full tuple SHA256 key, Windows casefold-safe and fixed depth.
  final guestDir = pdfV6CacheDirectory(
    root: root,
    ownerScope: 'guest',
    rawId: hash,
  );
  final guestOwner = sha256.convert(utf8.encode('guest')).toString();
  final expected = sha256
      .convert(utf8.encode(jsonEncode([guestOwner, hash, pdfV6Revision])))
      .toString();
  check(
    p.basename(guestDir.path) == expected &&
        RegExp(r'^[0-9a-f]{64}$').hasMatch(expected),
    'compact directory retains complete lowercase SHA256 tuple key',
  );
  final otherOwnerDir = pdfV6CacheDirectory(
    root: root,
    ownerScope: 'different-owner',
    rawId: hash,
  );
  final otherRawDir = pdfV6CacheDirectory(
    root: root,
    ownerScope: 'guest',
    rawId: List.filled(64, 'f').join(),
  );
  final traversalOwner = pdfV6CacheDirectory(
    root: root,
    ownerScope: '../../owner',
    rawId: hash,
  );
  check(
    guestDir.path != otherOwnerDir.path && guestDir.path != otherRawDir.path,
    'compact key isolates owner and raw book',
  );
  check(
    p.dirname(traversalOwner.path) == p.dirname(guestDir.path),
    'owner never becomes path component',
  );
  await rejected(() async {
    pdfV6CacheDirectory(root: root, ownerScope: 'guest', rawId: '../escape');
  }, 'reject unsafe raw identity path');
  final differentRevision = sha256
      .convert(utf8.encode(jsonEncode([guestOwner, hash, 'english-scan-v7'])))
      .toString();
  check(differentRevision != expected, 'revision participates in compact key');
  final windowsRoot =
      r'C:\Users\runneradmin\AppData\Roaming\com.centurykoshi\Luma Book Reader\luma-native-v1';
  final windowsCache = p.windows.join(windowsRoot, 'derived-pdf-v6', expected);
  final windowsFile = p.windows.join(
    windowsCache,
    'gen-' + List.filled(32, 'a').join(),
    'book.epub',
  );
  check(
    windowsCache.length < 248 && windowsFile.length < 260,
    'hosted Windows cache and generation fit legacy path limits',
  );
  final legacyV6 = Directory(
    p.join(root.path, 'derived-pdf-v6', guestOwner, '$hash-$pdfV6Revision'),
  );
  await legacyV6.create(recursive: true);
  final legacySentinel = File(p.join(legacyV6.path, 'untouched.txt'));
  await legacySentinel.writeAsString('never removed or merged');
  final stages = <String>[];
  final prior = Directory(p.join(root.path, 'derived-pdf-v1'));
  await prior.create();
  final v3 = File(p.join(prior.path, '$hash-prose-dialogue-v3.epub'));
  await v3.writeAsString('older edition preserved');
  final cpMeta = (jsonDecode(
    await File('tests/host-fixtures/long-mixed31.pdf.checkpoint-30.json')
        .readAsString(),
  ) as Map).cast<String, dynamic>()..['kind'] = 'checkpoint';
  final report = jsonDecode(
    await File('tests/host-fixtures/report.json').readAsString(),
  ) as Map;
  final stats = (report['results'] as List).firstWhere(
    (x) => x['name'] == 'long-mixed31.pdf',
  )['resumeStats'];
  final finalMeta = {
    'kind': 'final',
    'ready': 31,
    'total': 31,
    'bytes': await fin.length(),
    'stats': stats,
  };
  bool epoch = true;
  Future<PdfV6ReceiptStore> open(
    String token, {
    String owner = 'guest',
    File? other,
  }) async {
    final f = other ?? source;
    return PdfV6ReceiptStore.prepare(
      root: root,
      source: f,
      ownerScope: owner,
      rawId: (await sha256.bind(f.openRead()).first).toString(),
      sourceBytes: await f.length(),
      token: token,
      isCurrentOwner: () => epoch,
      onPrepareStage: stages.add,
    );
  }

  PdfV6ReceiptStore? store;
  try {
    store = await open(one);
    check(
      store.cache.path == guestDir.path,
      'store and controller path helper identical',
    );
    check(
      stages.join(',') ==
          [
            'prepare-validate',
            'prepare-source-type',
            'prepare-source-hash',
            'prepare-root',
            'prepare-base',
            'prepare-cache',
            'prepare-lock-open',
            'prepare-lock-acquire',
            'prepare-source-open',
            'prepare-cleanup',
            'prepare-recover',
            'prepare-ready',
          ].join(','),
      'prepare diagnostic stages fixed and ordered',
    );
    check(
      await legacySentinel.readAsString() == 'never removed or merged',
      'legacy v6 directory preserved',
    );
    for (final name in [
      'script',
      'gap',
      'traversal',
      'duplicate',
      'spine',
      'bad-crc',
    ]) {
      final malicious = File('tests/host-fixtures/malicious-$name.epub');
      final claim = PdfV6Output.fromJson({
        ...cpMeta,
        'bytes': await malicious.length(),
      });
      await rejected(
        () => validatePdfV6Archive(malicious, claim, store!.webId),
        'reject generated-archive mutation $name',
      );
    }
    check(store.latest == null, 'fresh owner no receipt');
    await rejected(() => open(two), 'parallel same-owner job rejected');
    check(!await store.start(two, cpMeta), 'stale token start rejected');
    check(
      !await store.start(one, finalMeta),
      '31-page final cannot bypass first checkpoint',
    );
    check(
      !await store.start(one, {...cpMeta, 'ready': 29}),
      'partial 29-page checkpoint rejected',
    );
    check(
      base64Decode(await store.readSource(one, 0, 100)).join(',') ==
          (await source.openRead(0, 100).first).join(','),
      'bounded actual PDF source range',
    );
    await rejected(
      () => store!.readSource(one, 0, pdfV6Chunk + 1),
      'oversized input rejected',
    );
    check(
      !await store.start(one, {...cpMeta, 'extra': true}),
      'unexpected output field rejected',
    );
    check(await store.start(one, cpMeta), 'actual 30-page checkpoint started');
    check(!await store.write(one, 5, 'QQ=='), 'wrong offset rejected');
    await send(store, one, cp);
    final checkpoint = await store.commit(one, cpMeta);
    check(
      checkpoint != null &&
          checkpoint.output.ready == 30 &&
          await checkpoint.file.exists(),
      'actual checkpoint atomically committed',
    );
    final generation = checkpoint!.generation,
        checkpointDigest = checkpoint.sha256Hex;
    check(await store.start(one, finalMeta), 'final stage started');
    check(await store.write(one, 0, 'QQ=='), 'partial final write accepted');
    await store.pause();
    check(
      store.cancelled && await checkpoint.file.exists(),
      'pause retains committed generation',
    );
    await rejected(
      () => open(two),
      'paused reader still holds same-source lock',
    );
    check(
      !await store.start(one, finalMeta),
      'paused converter rejects new write',
    );
    await store.close();
    store = null;
    check(
      await checkpoint.file.exists() &&
          (await sha256.bind(checkpoint.file.openRead()).first).toString() ==
              checkpointDigest,
      'cancel preserves prior immutable EPUB',
    );
    store = await open(two);
    check(
      store.resume?.generation == generation &&
          store.resume?.output.stats.recognized == 1 &&
          store.resume?.output.stats.fixed == 1,
      'reopen validates exact checkpoint and cumulative counts',
    );
    check(
      base64Decode(await store.readCheckpoint(two, 0, cpMeta['bytes']))
              .join(',') ==
          (await cp.readAsBytes()).join(','),
      'actual checkpoint range read',
    );
    await rejected(
      () => store!.readCheckpoint(one, 0, 20),
      'stale-token checkpoint read rejected',
    );
    final badStats = {'recognized': 1, 'fixed': 0, 'textChars': 9824};
    check(
      !await store.start(two, {...finalMeta, 'stats': badStats}),
      'regressing fixed counter rejected',
    );
    check(
      !await store.start(two, {
        ...finalMeta,
        'stats': {'recognized': 5, 'fixed': 1, 'textChars': 9824},
      }),
      'cumulative count increment cannot exceed next page',
    );
    check(await store.start(two, finalMeta), 'resumed final stage starts');
    await send(store, two, fin);
    check(
      await store.commit(two, {
            ...finalMeta,
            'bytes': (finalMeta['bytes'] as int) + 1,
          }) ==
          null,
      'commit declaration mismatch rejected',
    );
    check(
      store.latest?.generation == generation,
      'failed commit preserves earlier checkpoint',
    );
    check(await store.start(two, finalMeta), 'correct retry starts');
    await send(store, two, fin);
    epoch = false;
    check(
      await store.commit(two, finalMeta) == null,
      'owner epoch changed before commit rejected',
    );
    await store.close();
    store = null;
    epoch = true;
    store = await open(two);
    check(
      store.resume?.generation == generation,
      'owner cancellation preserves checkpoint',
    );
    check(await store.start(two, finalMeta), 'valid resume final starts');
    await send(store, two, fin);
    final finalReceipt = await store.commit(two, finalMeta);
    check(
      finalReceipt != null &&
          finalReceipt.isFinal &&
          finalReceipt.output.stats.recognized == 1 &&
          finalReceipt.output.stats.fixed == 1 &&
          finalReceipt.output.stats.textChars == 9824,
      'actual final committed with exact cumulative metadata',
    );
    store.pin(generation);
    // Simulate retained duplicate immutable checkpoint generations from
    // interrupted previous sessions, using the actual validated EPUB bytes.
    final duplicates = <String, Directory>{};
    for (var i = 1; i <= 3; i++) {
      final id = 'g-' + i.toRadixString(16).padLeft(32, '0'),
          dir = Directory(p.join(store.cache.path, id));
      await dir.create();
      await checkpoint.file.copy(p.join(dir.path, 'book.epub'));
      final metadata = {
        ...checkpoint.toJson(),
        'generation': id,
        'createdAtMs': checkpoint.createdAtMs - i,
      };
      await File(p.join(dir.path, 'receipt.json'))
          .writeAsString(jsonEncode(metadata), flush: true);
      duplicates[id] = dir;
    }
    final late = duplicates.keys.last;
    final pruning = store.pruneRetired();
    await Future<void>.delayed(Duration.zero);
    store.pin(late);
    await pruning;
    check(
      await duplicates[late]!.exists(),
      'pin added during prune remains protected',
    );
    check(
      !await duplicates[duplicates.keys.elementAt(1)]!.exists(),
      'obsolete unpinned generation pruned',
    );
    store.unpin(late);
    check(
      await checkpoint.file.exists(),
      'pinned older reader generation retained',
    );
    await store.close();
    store = null;
    store = await open(one, owner: 'different-owner');
    check(store.latest == null, 'other owner isolated');
    await store.close();
    store = null;
    store = await open(one, other: File('tests/fixtures/long31.pdf'));
    check(
      await store.start(one, cpMeta),
      'different raw source transaction staged',
    );
    await send(store, one, cp);
    check(
      await store.commit(one, cpMeta) == null && store.latest == null,
      'wrong-source EPUB rejected by OPF identity',
    );
    await store.close();
    store = null;
    store = await open(one);
    check(
      store.latest?.generation == finalReceipt!.generation &&
          store.latest!.isFinal,
      'restart recovers verified final',
    );
    await store.close();
    store = null;
    // Deliberate corruption of the test-only latest file, old valid generation remains.
    await finalReceipt.file.writeAsBytes([0, 1, 2], flush: true);
    store = await open(two);
    check(
      store.resume?.generation == generation,
      'corrupt final falls back to earlier valid immutable checkpoint',
    );
    check(
      await v3.readAsString() == 'older edition preserved' &&
          await source.length() == size &&
          (await sha256.bind(source.openRead()).first).toString() == hash,
      'original PDF and v3 edition untouched',
    );
    print('PASS transactional v6 actual generated EPUB fixture suite');
  } finally {
    await store?.close();
    await root.delete(recursive: true);
  }
}
