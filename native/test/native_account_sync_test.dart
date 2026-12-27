import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_book_reader_native/core/local_json.dart';
import 'package:luma_book_reader_native/core/vocabulary.dart';
import 'package:luma_book_reader_native/core/sync/account.dart';
import 'package:luma_book_reader_native/core/sync/engine.dart';
import 'package:luma_book_reader_native/core/sync/wire.dart';
import 'package:luma_book_reader_native/platform/native_auth.dart';

class TestVault implements NativeCredentialVault {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String x) async {
    value = x;
  }

  @override
  Future<void> clear() async {
    value = null;
  }

  void select(String owner) {
    final now = DateTime.now().toUtc();
    value = jsonEncode({
      'ownerId': owner,
      'sessionId': 'device-$owner',
      'accessToken': 'access-$owner',
      'refreshToken': 'refresh-$owner',
      'accessExpiresAt': now.add(const Duration(hours: 1)).toIso8601String(),
      'refreshExpiresAt': now.add(const Duration(days: 1)).toIso8601String(),
    });
  }
}

class OwnerServer implements NativeAuthTransport {
  bool offline = false;
  final ownerRecords = <String, Map<String, NativeSyncRecord>>{};
  final sent = <String>[];
  @override
  Future<Map<String, dynamic>> send(
    String path, {
    required String method,
    Map<String, dynamic>? body,
    Map<String, String>? query,
    String? token,
  }) async {
    if (offline) throw const SocketException('synthetic disconnected');
    if (path == '/api/native-auth/revoke') return {'revoked': true};
    final owner = token!.substring('access-'.length);
    if (path == '/api/native-auth/session')
      return {'ownerId': owner, 'sessionId': 'device-$owner'};
    expect(path, '/api/native-sync');
    final records = ownerRecords.putIfAbsent(owner, () => {});
    if (method == 'POST') {
      final record = NativeSyncRecord.fromJson(body);
      sent.add('$owner:${record.slot}');
      if (record.newerThan(records[record.slot])) records[record.slot] = record;
      return {'ownerId': owner, 'record': records[record.slot]!.toJson()};
    }
    return {
      'ownerId': owner,
      'records': records.values
          .where((r) => r.kind.name == query!['kind'])
          .map((x) => x.toJson())
          .toList(),
      'next': null,
    };
  }
}

Future<void> until(bool Function() check) async {
  for (var n = 0; n < 1000; n++) {
    if (check()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Account state did not converge');
}

const guestWord = DictionaryMeaning(
  term: 'guest',
  pos: 'noun',
  definition: 'Guest-only definition.',
  source: 'WordNet 3.0',
);
const ownerWord = DictionaryMeaning(
  term: 'serene',
  pos: 'adjective',
  definition: 'Calm and peaceful.',
  source: 'WordNet 3.0',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('actual owner adapter: guest isolation, offline restart, tombstone, explicit link, logout and different owner', () async {
    final root = await Directory.systemTemp.createTemp('luma-owner-account-');
    NativeAccountSync? account;
    final vault = TestVault(), server = OwnerServer();
    try {
      final guest = NativeDictionary(
        LocalJson(File('${root.path}/guest.json')),
      );
      await guest.initialize();
      await guest.save(guestWord);
      NativeAccountSync fresh() => NativeAccountSync(
        root,
        guest,
        auth: NativeAuthClient(
          vault: vault,
          transport: server,
          platform: 'windows',
        ),
      );
      vault.select('a');
      account = fresh();
      await account.initialize();
      await until(() => account!.signedIn && !account.transitioning);
      await until(() => account!.engine?.status == SyncEngineStatus.synced);
      expect(account.saved, isEmpty);
      expect(server.sent, isEmpty);
      server.offline = true;
      await account.save(ownerWord);
      await until(() => account!.engine?.status == SyncEngineStatus.offline);
      expect(account.contains(ownerWord), true);
      expect(account.journal!.pendingCount, 1);
      account.dispose();
      account = fresh();
      await account.initialize();
      await until(() => account!.signedIn && !account.transitioning);
      expect(account.contains(ownerWord), true);
      expect(account.saved.map((x) => x.term).toList(), ['serene']);
      server.offline = false;
      await account.engine!.retry();
      await until(() => account!.engine?.status == SyncEngineStatus.synced);
      expect(account.journal!.pendingCount, 0);
      expect(server.sent.any((x) => x.startsWith('a:vocabulary:')), true);
      await account.remove(ownerWord);
      await until(() => account!.engine?.status == SyncEngineStatus.synced);
      expect(account.contains(ownerWord), false);
      expect(server.ownerRecords['a']!.values.single.wire['deleted'], true);
      expect(await account.linkGuestWords(), 1);
      await until(() => account!.engine?.status == SyncEngineStatus.synced);
      expect(account.saved.map((x) => x.term).toList(), ['guest']);
      await account.signOut();
      expect(account.saved.map((x) => x.term).toList(), ['guest']);
      expect(vault.value, isNull);
      vault.select('b');
      await account.initialize();
      await until(() => account!.signedIn && !account.transitioning);
      await until(() => account!.engine?.status == SyncEngineStatus.synced);
      expect(account.saved, isEmpty);
      expect(server.ownerRecords['b'], isEmpty);
      expect(server.sent.every((x) => x.startsWith('a:')), true);
      final bStore = account.journal;
      await account.signOut();
      vault.select('b');
      await account.initialize();
      await until(() => account!.signedIn && !account.transitioning);
      expect(identical(account.journal, bStore), true);
      await until(() => account!.engine?.status == SyncEngineStatus.synced);
      await account.signOut();
      vault.select('a');
      await account.initialize();
      await until(() => account!.signedIn && !account.transitioning);
      expect(account.saved.map((x) => x.term).toList(), ['guest']);
      await until(() => account!.engine?.status == SyncEngineStatus.synced);
      expect(account.contains(ownerWord), false);
      expect(guest.saved.map((x) => x.term).toList(), ['guest']);
    } finally {
      account?.dispose();
      await root.delete(recursive: true);
    }
  });
}
