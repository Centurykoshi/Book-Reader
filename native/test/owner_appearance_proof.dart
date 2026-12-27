import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../lib/core/sync/owner_appearance_store.dart';
import '../lib/core/sync/owner_store.dart';
import '../lib/core/sync/wire.dart';

Map<String, dynamic> defaults() => {
  'theme': 'light',
  'background': 0xfffffef9,
  'foreground': 0xff202927,
  'fontFamily': '',
  'fontSize': 18.0,
  'lineHeight': 1.65,
  'measure': 68.0,
  'margin': null,
  'letterSpacing': null,
  'wordSpacing': null,
  'paragraphSpacing': null,
  'alignment': 'bookDefault',
  'highlight': 0xffe5b744,
  'customHighlight': 0xffd8b6ee,
  'primary': null,
  'selection': 0xffe5c97f,
  'pdfZoom': 1.0,
  'originalPdf': true,
};
Map<String, dynamic> custom() => {
  ...defaults(),
  'theme': 'custom',
  'background': 0xff5a3030,
  'foreground': 0xfff5e5e0,
  'fontSize': 20.0,
};
NativeSyncRecord built(String selected, int at, {String h = '#f5b8ce'}) =>
    NativeSyncRecord.appearance({
      'at': at,
      'selected': selected,
      'highlightColor': h,
    });
void check(bool v, String label) {
  if (!v) throw StateError(label);
  print('PASS $label');
}

String key(String owner) => sha256.convert(utf8.encode(owner)).toString();
File disk(Directory root, String owner) =>
    File(p.join(root.path, 'owners-v1', key(owner), 'appearance-v1.json'));
Future<void> main() async {
  final root = Directory.systemTemp.createTempSync('luma-owner-appearance-');
  final otherRoot = Directory.systemTemp.createTempSync('luma-owner-crash-');
  try {
    final owner = 'verified-A';
    // Guest preferences are deliberately not used as a seed.
    File(p.join(root.path, 'appearance-v1.json'))
        .writeAsStringSync(jsonEncode({...custom(), 'fontSize': 44}));
    var journal = await OwnerSyncStore.open(root, owner);
    await journal.mergeRemote(owner, [built('dark', 100)]);
    var store = await OwnerAppearanceStore.open(
      root,
      owner,
      journal,
      neutralDefaults: defaults(),
    );
    check(
      store.value['theme'] == 'dark' &&
          store.value['fontSize'] == 18.0 &&
          store.value['highlight'] == 0xfff5b8ce &&
          journal.pendingCount == 0,
      'owner loads actual remote selected and H, never guest preferences or outbound copy',
    );
    final j2 = await OwnerSyncStore.open(root, 'verified-B');
    final b = await OwnerAppearanceStore.open(
      root,
      'verified-B',
      j2,
      neutralDefaults: defaults(),
    );
    check(
      b.value['theme'] == 'light' &&
          b.value['highlight'] == 0xffe5b744 &&
          j2.pendingCount == 0,
      'different owner starts neutral, no cross-owner settings',
    );
    var wrong = false;
    try {
      await OwnerAppearanceStore.open(
        root,
        'wrong',
        journal,
        neutralDefaults: defaults(),
      );
    } on FormatException {
      wrong = true;
    }
    check(wrong, 'mismatched owner journal denied');

    await store.setAppearance(custom(), now: 101);
    final stable = store.customPresetId;
    final pending = journal.pending.single;
    check(
      pending.record.at == 101 &&
          pending.record.wire['selected'] == stable &&
          store.value['theme'] == 'custom',
      'local custom exact immutable journal patch',
    );
    final saved = jsonDecode(disk(root, owner).readAsStringSync()) as Map;
    check(
      saved['dirty']['record']['at'] == 101 && saved['enqueued'] == true,
      'dirty record and enqueue receipt durable',
    );
    await store.setPdfMode('original');
    check(
      store.mode == 'original' && journal.pending.single.record.at == 101,
      'PDF view mode local-only no new remote patch',
    );

    // Simulate process restart with a pending operation.
    journal = await OwnerSyncStore.open(root, owner);
    store = await OwnerAppearanceStore.open(
      root,
      owner,
      journal,
      neutralDefaults: defaults(),
    );
    check(
      store.customPresetId == stable &&
          store.mode == 'original' &&
          journal.pending.single.record.at == 101 &&
          store.value['background'] == 0xff5a3030,
      'restart retains custom identity mode and exact pending time',
    );

    // Simulate interruption after sidecar commit, before journal commit.
    final crashDisk = disk(otherRoot, owner);
    await crashDisk.parent.create(recursive: true);
    crashDisk.writeAsStringSync(jsonEncode({...saved, 'enqueued': false}));
    final crashJournal = await OwnerSyncStore.open(otherRoot, owner);
    final recovered = await OwnerAppearanceStore.open(
      otherRoot,
      owner,
      crashJournal,
      neutralDefaults: defaults(),
    );
    check(
      crashJournal.pending.single.record.at == 101 &&
          recovered.customPresetId == stable,
      'crash recovery requeues same exact original timestamp',
    );
    check(
      jsonEncode(crashJournal.pending.single.record.toJson()) ==
          jsonEncode(pending.record.toJson()),
      'crash requeues identical immutable server payload',
    );

    // Actual owner journal acknowledgement then refresh; no write-back.
    await journal.acknowledge(
      owner,
      journal.pending.single,
      journal.pending.single.record,
    );
    await store.applyRemote();
    check(
      journal.pendingCount == 0 &&
          store.dirty == null &&
          store.value['theme'] == 'custom',
      'matching server receipt clears dirty and never writes back',
    );
    // Server can clamp future timestamp. Authoritative ack for exact operation wins.
    await store.setAppearance({
      ...custom(),
      'highlight': 0xffa7e4e0,
    }, now: 1000000);
    final future = journal.pending.single;
    await journal.acknowledge(
      owner,
      future,
      NativeSyncRecord.appearance({...future.record.wire, 'at': 120}),
    );
    await store.applyRemote();
    check(
      store.dirty == null &&
          store.value['highlight'] == 0xffa7e4e0 &&
          journal.pendingCount == 0,
      'clamped exact ack authoritative and no requeue',
    );
    // Explicit local unsupported custom should not degrade on its own H-only echo.
    await store.setAppearance({
      ...custom(),
      'background': 0xff112233,
      'fontSize': 48.0,
      'margin': 70.0,
      'highlight': 0xffadd7f3,
    }, now: 121);
    final held = journal.pending.single;
    check(
      store.selectionDeferred &&
          held.record.wire['preset'] == null &&
          held.record.at == 121,
      'deferred native custom emits only actual changed H against existing selection',
    );
    final authoritative = NativeSyncRecord.appearance({
      ...future.record.wire,
      'at': 121,
      'highlightColor': '#add7f3',
    });
    await journal.acknowledge(owner, held, authoritative);
    await store.applyRemote();
    check(
      store.value['fontSize'] == 48.0 &&
          store.value['margin'] == 70.0 &&
          store.value['background'] == 0xff112233 &&
          store.selectionDeferred,
      'own H-only echo preserves unsupported local custom and color',
    );
    // Actual newer remote selected theme wins, native-only out of range stays local.
    await journal.mergeRemote(owner, [built('sepia', 122, h: '#f6c29b')]);
    await store.applyRemote();
    check(
      store.value['theme'] == 'sepia' &&
          store.value['background'] == 0xfff3e5c8 &&
          store.value['fontSize'] == 48.0 &&
          store.value['highlight'] == 0xfff6c29b &&
          store.mode == 'original',
      'newer remote actual theme/H wins, native-only range and local PDF preserved',
    );
    check(journal.pendingCount == 0, 'remote pull does not enqueue write-back');

    // Rapid local changes preserve distinct monotonic times, only latest pending.
    await Future.wait([
      store.setAppearance({...defaults(), 'highlight': 0xffbce5ac}, now: 123),
      store.setAppearance({...defaults(), 'highlight': 0xffd8bb9c}, now: 123),
    ]);
    check(
      journal.pending.single.record.at == 124 &&
          journal.pending.single.record.wire['highlightColor'] == '#d8bb9c',
      'rapid serialized edits preserve new timestamp and latest actual value',
    );
    await journal.mergeRemote(owner, [built('rose', 200)]);
    await store.applyRemote();
    check(
      store.value['theme'] == 'rose' && store.dirty == null,
      'remote newer wins without deleting journal pending prematurely',
    );
    check(
      journal.pendingCount == 1,
      'only matching journal acknowledgement removes pending',
    );
    // Guest bytes unchanged and distinct owner remains neutral.
    final guest = jsonDecode(
      File(p.join(root.path, 'appearance-v1.json')).readAsStringSync(),
    );
    check(
      guest['fontSize'] == 44 && b.value['theme'] == 'light',
      'guest and other owner preference maps untouched',
    );
  } finally {
    root.deleteSync(recursive: true);
    otherRoot.deleteSync(recursive: true);
  }
}
