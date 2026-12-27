import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../lib/core/book.dart';
import '../lib/core/dictionary_meaning.dart';
import '../lib/core/sync/wire.dart';
import '../lib/core/sync/owner_store.dart';
import '../lib/core/sync/engine.dart';

void check(bool v, String message) {
  if (!v) throw StateError(message);
}

Future<void> expectFailure(
  FutureOr<void> Function() act,
  String message,
) async {
  try {
    await act();
  } catch (_) {
    return;
  }
  throw StateError(message);
}

const meaning = DictionaryMeaning(
  term: 'Serene',
  pos: 'adjective',
  definition: 'calm and peaceful',
  source: 'WordNet 3.0',
  synonyms: ['calm'],
  hindi: ['प्रशान्त'],
);
const second = DictionaryMeaning(
  term: 'Serene',
  pos: 'adjective',
  definition: 'bright and cloudless',
  source: 'WordNet 3.0',
);
String keyOf(DictionaryMeaning v) =>
    canonicalVocabularyKey(v.term, v.pos, v.definition);
NativeSyncRecord record(DictionaryMeaning v, int at) =>
    NativeSyncRecord.vocabulary(VocabularyWire.fromMeaning(v, at)!);
NativeSyncRecord tomb(String key, int at) =>
    NativeSyncRecord.vocabulary(VocabularyWire.tombstone(key, at));

class SimServer {
  final Map<String, Map<String, NativeSyncRecord>> owners = {};
  NativeSyncRecord? current(String owner, String slot) => owners[owner]?[slot];
  NativeSyncRecord write(String owner, NativeSyncRecord inRecord) {
    final rows = owners.putIfAbsent(owner, () => {});
    if (inRecord.newerThan(rows[inRecord.slot])) rows[inRecord.slot] = inRecord;
    return rows[inRecord.slot]!;
  }
}

class SimTransport implements NativeSyncTransport {
  @override
  final String ownerId;
  final SimServer server;
  bool offline = false,
      loseNextAck = false,
      unauthorized = false,
      invalid = false,
      wrongOwner = false;
  int pushes = 0, pulls = 0;
  Completer<void>? delayNext;
  SimTransport(this.ownerId, this.server);
  @override
  Future<SyncAck> push(NativeSyncRecord r) async {
    pushes++;
    if (unauthorized) throw const SyncFailure(SyncFailureCode.unauthorized);
    if (offline) throw const SyncFailure(SyncFailureCode.offline);
    if (invalid) throw const SyncFailure(SyncFailureCode.invalidRecord);
    final gate = delayNext;
    delayNext = null;
    final actual = server.write(ownerId, r);
    if (gate != null) await gate.future;
    if (loseNextAck) {
      loseNextAck = false;
      throw const SyncFailure(SyncFailureCode.offline);
    }
    return SyncAck(wrongOwner ? 'other-owner' : ownerId, actual);
  }

  @override
  Future<SyncPage> pull(SyncKind kind, String? cursor) async {
    pulls++;
    if (unauthorized) throw const SyncFailure(SyncFailureCode.unauthorized);
    if (offline) throw const SyncFailure(SyncFailureCode.offline);
    final rows =
        server.owners[ownerId]?.values.where((r) => r.kind == kind).toList() ??
        [];
    return SyncPage(wrongOwner ? 'other-owner' : ownerId, rows, null);
  }
}

Future<void> main() async {
  final root = await Directory.systemTemp.createTemp('luma-sync-probe-');
  try {
    final vectors = <List<String>>[
      [
        '  ＳＥＲＥＮＥ　',
        'ＮＯＵＮ',
        ' e\u0301lan ',
        '2b0c0cb14f0292145c8c6e79de0bfe69151531f6d7b383244ca4aae63783b189',
      ],
      [
        'İSTANBUL',
        'ADJ',
        'Greek ΣΟΣ',
        '0d31d0b2d583eef9b9643a2df9c0086e086de09acd5ab1dd1ce55de57f852677',
      ],
      [
        'ΟΔΥΣΣΕΎΣ',
        'ΠΟΣ',
        'line\u2028quote " slash \\ end',
        '8bb178cfa6f6f50798a771c13e9d27e3598a53a6b9ab8e05b03e87aba10e2e5b',
      ],
      [
        'प्रशान्त',
        'विशेषण',
        'शांत/पूर्ण',
        'cde8523b1a05a4872394b3756dc366101a6e1fd057e2e9ca279cd75b36c0882c',
      ],
      [
        'Kelvin',
        'Ｎ',
        'ﬃ ① 𝔘',
        '71f41ab60044a1cab4d4110f5d23d0ce8578cdde1d7a5c4925d8535224699f9f',
      ],
      [
        '\u0085hi\u0085',
        ' ',
        '\u0009x\uFEFF',
        'e4a6adee243934f1271b7de90641838caa27a267d265c5e97c9fd4edcb0a4090',
      ],
      [
        '😃',
        'n',
        'simple 😀',
        '75cea915d44c4880860b557e147389308385c4ef3f521208eee3a04b69653727',
      ],
    ];
    for (final v in vectors) {
      check(
        canonicalVocabularyKey(v[0], v[1], v[2]) == v[3],
        'Exact JS canonical vector',
      );
    }
    check(
      keyOf(meaning) != keyOf(second),
      'Different sense should remain separate',
    );
    await expectFailure(
      () => VocabularyWire.fromJson({
        ...record(meaning, 2).wire,
        'passage': 'book source text',
      }),
      'Passage must be rejected',
    );
    await expectFailure(
      () => VocabularyWire.fromJson({
        ...tomb(keyOf(meaning), 2).wire,
        'term': 'Serene',
      }),
      'Tombstone extra rejected',
    );
    check(
      VocabularyWire.fromMeaning(
            const DictionaryMeaning(
              term: 'serene',
              pos: '',
              definition: 'प्रशान्त',
              source: 'FreeDict',
            ),
            3,
          ) ==
          null,
      'FreeDict-only remains local',
    );
    print(
      'PASS 7 actual Node/JS web identity vectors, same-word distinct sense, strict privacy/tombstone fields',
    );

    // Exact old web PDF digest, including a multi-chunk file and renamed identity.
    final f = File('${root.path}/original.pdf');
    final bytes = List<int>.generate(4 * 1024 * 1024 + 37, (i) => i % 251);
    await f.writeAsBytes(bytes);
    final id = sha256.convert(bytes).toString();
    NativeBook b(String path, String name) => NativeBook(
      id: id,
      name: name,
      title: 'Local title',
      localPath: path,
      format: BookFormat.pdf,
      bytes: bytes.length,
      addedAt: DateTime.utc(2026),
    );
    final web = await webShelfKeyFor(b(f.path, 'original.pdf'));
    await f.copy('${root.path}/renamed.pdf');
    check(
      await webShelfKeyFor(b('${root.path}/renamed.pdf', 'renamed.pdf')) == web,
      'PDF rename web key',
    );
    check(
      web == 'pdf:a808e6f2e6c4d5c3d4cb0bb2970176d17d3640af6cc73410f3a1e446927bee3a',
      'Web PDF format',
    );
    final shelf = await ShelfWire.fromBook(
      b(f.path, 'original.pdf'),
      at: 10,
      position: const ReaderPosition(page: 2, fraction: .45),
    );
    check(
      shelf.key == web && shelf.positionForVariant('pdf')!.page == 2,
      'Original PDF source page',
    );
    check(
      shelf.positionForVariant('reflow-prose-dialogue-v3')!.page == null &&
          shelf.positionForVariant('reflow-prose-dialogue-v3')!.fraction == .45,
      'Different representations only portable fraction',
    );
    await expectFailure(
      () => ShelfWire.fromJson({...shelf.json, 'localPath': f.path}),
      'Path must be rejected',
    );
    print(
      'PASS original PDF source compatibility, rename and representation fallback; web key $web',
    );

    var a = await OwnerSyncStore.open(root, 'owner-A');
    var bStore = await OwnerSyncStore.open(root, 'owner-B');
    final server = SimServer();
    final aLink = SimTransport('owner-A', server)..offline = true;
    final engine = NativeSyncEngine(
      journal: a,
      transport: aLink,
      retryDelay: (_) => const Duration(hours: 1),
    );
    await Future.wait([
      a.mutate(
        'vocabulary:${keyOf(meaning)}',
        (at) => record(meaning, at),
        now: 10,
      ),
      a.mutate(
        'vocabulary:${keyOf(second)}',
        (at) => record(second, at),
        now: 10,
      ),
      a.mutate(
        'vocabulary:${keyOf(meaning)}',
        (at) => tomb(keyOf(meaning), at),
        now: 10,
      ),
    ]);
    check(
      a.pendingCount == 2 &&
          a.getRecord('vocabulary:${keyOf(meaning)}')!.wire['deleted'] == true,
      'Concurrent mutations serialized',
    );
    await engine.syncNow();
    check(
      engine.status == SyncEngineStatus.offline && a.pendingCount == 2,
      'Offline preserves pending',
    );
    engine.stop();
    a = await OwnerSyncStore.open(root, 'owner-A');
    check(
      a.pendingCount == 2 && bStore.records.isEmpty,
      'Restart and owner separation',
    );
    await expectFailure(
      () => a.mergeRemote('owner-B', [record(meaning, 12)]),
      'Wrong owner reply rejected',
    );
    final authA = SimTransport('owner-A', server)..loseNextAck = true;
    final e2 = NativeSyncEngine(
      journal: a,
      transport: authA,
      retryDelay: (_) => const Duration(hours: 1),
    );
    await e2.syncNow();
    check(
      a.pendingCount == 2 && server.owners['owner-A']!.isNotEmpty,
      'Applied then lost ack remains retryable',
    );
    e2.stop();
    a = await OwnerSyncStore.open(root, 'owner-A');
    final e3 = NativeSyncEngine(
      journal: a,
      transport: SimTransport('owner-A', server),
    );
    await e3.syncNow();
    check(
      a.pendingCount == 0 && server.owners['owner-A']!.length == 2,
      'Idempotent retry and exact dedup',
    );
    // Old remote active cannot resurrect deletion, but deliberate new save does.
    await a.mergeRemote('owner-A', [record(meaning, 10)]);
    check(
      a.getRecord('vocabulary:${keyOf(meaning)}')!.wire['deleted'] == true,
      'Stale record must not resurrect',
    );
    final copied = await a.importMissing([record(meaning, 9999)]);
    check(copied == 0, 'Guest re-link must not resurrect tombstones');
    await a.mutate(
      'vocabulary:${keyOf(meaning)}',
      (at) => record(meaning, at),
      now: 100,
    );
    await e3.syncNow();
    check(
      server
              .current('owner-A', 'vocabulary:${keyOf(meaning)}')!
              .wire['deleted'] ==
          false,
      'Deliberate resave wins',
    );
    e3.stop();
    print(
      'PASS offline/restart, atomic pending journal, lost response/idempotency, tombstone and deliberate resave',
    );

    // Account switch while an A request is in flight. Its response is ignored,
    // A pending survives, and B sees only its own store.
    await a.mutate(
      'vocabulary:${keyOf(meaning)}',
      (at) => tomb(keyOf(meaning), at),
      now: 200,
    );
    final delayed = SimTransport('owner-A', server);
    final gate = Completer<void>();
    delayed.delayNext = gate;
    final e4 = NativeSyncEngine(journal: a, transport: delayed);
    final running = e4.syncNow();
    await Future<void>.delayed(Duration.zero);
    e4.stop();
    bStore = await OwnerSyncStore.open(root, 'owner-B');
    await bStore.mutate(
      'vocabulary:${keyOf(second)}',
      (at) => record(second, at),
      now: 201,
    );
    final bEngine = NativeSyncEngine(
      journal: bStore,
      transport: SimTransport('owner-B', server),
    );
    await bEngine.syncNow();
    check(bStore.records.length == 1, 'Only B data visible');
    gate.complete();
    await running;
    check(a.pendingCount == 1, 'Late ack after logout not accepted');
    check(
      server.owners['owner-B']!.length == 1 &&
          !server.owners['owner-B']!.containsKey(
            'vocabulary:${keyOf(meaning)}',
          ),
      'No A transfer into B',
    );
    bEngine.stop();
    final expired = SimTransport('owner-A', server)..unauthorized = true;
    final e5 = NativeSyncEngine(journal: a, transport: expired);
    await e5.syncNow();
    check(
      e5.status == SyncEngineStatus.reauthRequired && a.pendingCount == 1,
      '401 retains pending',
    );
    e5.stop();
    final invalid = SimTransport('owner-A', server)..invalid = true;
    final e6 = NativeSyncEngine(journal: a, transport: invalid);
    await e6.syncNow();
    check(
      a.pendingCount == 1 &&
          a.blockedCount == 1 &&
          e6.status == SyncEngineStatus.error,
      'Permanent invalid mutation held',
    );
    e6.stop();
    final e7 = NativeSyncEngine(
      journal: a,
      transport: SimTransport('owner-A', server),
    );
    await e7.retry(includeBlocked: true);
    check(
      a.pendingCount == 0 && a.blockedCount == 0,
      'Explicit retry after correction',
    );
    e7.stop();
    print(
      'PASS account isolation, logout in-flight generation, 401, blocked/retry',
    );

    // Real native appearance wire and shelf metadata persistence; no book bytes
    // or annotation/source text is written to account journal.
    final appearance = NativeSyncRecord.appearance({
      'at': 300,
      'selected': 'custom-0123456789ab',
      'preset': {
        'id': 'custom-0123456789ab',
        'name': 'Native',
        'base': 'light',
        'paper': '#fffef9',
        'text': '#202927',
        'font': 'default',
        'size': 18,
        'spacing': 1.65,
        'measure': 68,
        'fontFamily': 'Georgia',
        'margin': 24,
      },
      'highlightColor': '#e5b744',
    });
    await expectFailure(
      () => NativeSyncRecord.appearance({...appearance.wire, 'notes': 'NO'}),
      'Appearance unknown field blocked',
    );
    await a.enqueue(appearance);
    await a.enqueue(NativeSyncRecord.shelf(shelf));
    final restored = await OwnerSyncStore.open(root, 'owner-A');
    check(restored.pendingCount == 2, 'Other metadata survives restart');
    for (final file
        in root
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('journal.json'))) {
      final raw = await file.readAsString();
      check(
        !raw.contains(f.path) &&
            !raw.contains('localPath') &&
            !raw.contains('passage') &&
            !raw.contains('accessToken') &&
            !raw.contains('refreshToken'),
        'No private paths or credentials in persisted sync journal',
      );
      check(jsonDecode(raw)['ownerId'] is String, 'Owner-bound journal');
    }
    print(
      'PASS appearance + shelf metadata durable, no prohibited fields/credentials',
    );
  } finally {
    await root.delete(recursive: true);
  }
}
