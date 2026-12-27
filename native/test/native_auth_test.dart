import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_book_reader_native/platform/native_auth.dart';

class Vault implements NativeCredentialVault {
  String? saved;
  int writes = 0, clears = 0;
  @override
  Future<String?> read() async => saved;
  @override
  Future<void> write(String value) async {
    saved = value;
    writes++;
  }

  @override
  Future<void> clear() async {
    saved = null;
    clears++;
  }
}

class Callback implements NativeAuthCallback {
  final completion = Completer<Uri>();
  @override
  Uri get redirectUri =>
      Uri.parse('http://127.0.0.1:49719/luma-native/callback');
  @override
  Future<Uri> receive() => completion.future;
  @override
  Future<void> close() async {}
}

final now = DateTime.utc(2026, 12, 27, 12);

class Transport implements NativeAuthTransport {
  Map<String, dynamic>? start;
  bool failOffline = false, wrongOwner = false, duplicateRefresh = false;
  int exchanged = 0, revoke = 0, sync = 0;
  Completer<Map<String, dynamic>>? delayed;
  DateTime deadline = now.add(const Duration(minutes: 5));
  String authorizeUrl =
      'https://bookwarmlight.vercel.app/api/native-auth/authorize?flowId=f1';
  Map<String, dynamic> credentials({
    String owner = 'owner-a',
    String refresh = 'r1',
    DateTime? expires,
  }) => {
    'ownerId': owner,
    'sessionId': 'device-a',
    'accessToken': 'a1',
    'refreshToken': refresh,
    'accessExpiresAt': (expires ?? now.add(const Duration(minutes: 15)))
        .toIso8601String(),
    'refreshExpiresAt': now.add(const Duration(days: 20)).toIso8601String(),
    'email': 'synthetic@example.invalid',
  };
  @override
  Future<Map<String, dynamic>> send(
    String path, {
    required String method,
    Map<String, dynamic>? body,
    Map<String, String>? query,
    String? token,
  }) async {
    if (failOffline) throw const SocketException('synthetic offline');
    switch (path) {
      case '/api/native-auth/start':
        start = body;
        return {
          'flowId': 'f1',
          'authorizeUrl': authorizeUrl,
          'expiresAt': deadline.toIso8601String(),
        };
      case '/api/native-auth/exchange':
        exchanged++;
        final v = body!['codeVerifier'] as String;
        expect(
          base64UrlEncode(sha256.convert(ascii.encode(v)).bytes)
              .replaceAll('=', ''),
          start!['codeChallenge'],
        );
        expect(body['redirectUri'], start!['redirectUri']);
        expect(body['state'], start!['state']);
        expect(body['code'], 'single-use-code');
        expect(token, isNull);
        return credentials();
      case '/api/native-auth/session':
        expect(token, isNotNull);
        return {
          'ownerId': wrongOwner ? 'owner-b' : 'owner-a',
          'sessionId': 'device-a',
        };
      case '/api/native-auth/refresh':
        expect(token, isNull);
        return credentials(refresh: duplicateRefresh ? 'r1' : 'r2');
      case '/api/native-auth/revoke':
        expect(token, isNull);
        revoke++;
        return {};
      case '/api/native-sync':
        expect(token, isNotNull);
        sync++;
        return delayed?.future ??
            {'ownerId': wrongOwner ? 'owner-b' : 'owner-a', 'records': []};
      default:
        fail('Unexpected synthetic route $path');
    }
  }
}

class Rig {
  final vault = Vault();
  final transport = Transport();
  final callback = Callback();
  final opened = Completer<void>();
  DateTime at = now;
  late NativeAuthClient client = NativeAuthClient(
    vault: vault,
    transport: transport,
    platform: 'windows',
    callbacks: () async => callback,
    browse: (uri) async {
      expect(uri.host, 'bookwarmlight.vercel.app');
      opened.complete();
    },
    clock: () => at,
  );
  Uri response({String? state, String flow = 'f1', bool replay = false}) {
    return callback.redirectUri.replace(
      queryParameters: {
        'code': 'single-use-code',
        'state': state ?? transport.start!['state'] as String,
        'flowId': flow,
      },
    );
  }

  Future<void> signIn() async {
    final started = client.signIn();
    await opened.future;
    callback.completion.complete(response());
    await started;
  }
}

void main() {
  test(
    'correct state and S256 exchange writes only secure store; scoped sync',
    () async {
      final rig = Rig();
      await rig.signIn();
      expect(rig.vault.writes, 1);
      expect(rig.client.session?.ownerId, 'owner-a');
      expect(rig.client.session?.verifiedOnline, true);
      expect(
        await rig.client.request(
          '/api/native-sync',
          expectedOwnerId: 'owner-a',
        ),
        containsPair('ownerId', 'owner-a'),
      );
      expect(rig.transport.exchanged, 1);
      await rig.client.signOut();
      expect(rig.vault.saved, isNull);
      expect(rig.client.session, isNull);
      expect(rig.transport.revoke, 1);
      await expectLater(
        rig.client.request('/api/native-sync', expectedOwnerId: 'owner-a'),
        throwsA(isA<NativeAuthException>()),
      );
    },
  );
  test('wrong state rejected and never exchanged/saved', () async {
    final rig = Rig();
    final signin = rig.client.signIn();
    await rig.opened.future;
    final check = expectLater(signin, throwsA(isA<NativeAuthException>()));
    rig.callback.completion.complete(rig.response(state: 'other-state'));
    await check;
    expect(rig.transport.exchanged, 0);
    expect(rig.vault.writes, 0);
  });
  test('wrong flow and expired callback rejected', () async {
    for (final expired in [false, true]) {
      final r = Rig();
      final pending = r.client.signIn();
      await r.opened.future;
      final check = expectLater(pending, throwsA(isA<NativeAuthException>()));
      if (expired) r.at = now.add(const Duration(minutes: 6));
      r.callback.completion.complete(
        r.response(flow: expired ? 'f1' : 'wrong-flow'),
      );
      await check;
      expect(r.transport.exchanged, 0);
      expect(r.vault.saved, isNull);
    }
  });
  test('reject changed authorize host before opening any browser', () async {
    final r = Rig();
    r.transport.authorizeUrl =
        'https://untrusted.example.invalid/api/native-auth/authorize?flowId=f1';
    await expectLater(r.client.signIn(), throwsA(isA<NativeAuthException>()));
    expect(r.opened.isCompleted, false);
    expect(r.transport.exchanged, 0);
  });
  test('logout during callback rejects stale exchange', () async {
    final r = Rig();
    final pending = r.client.signIn();
    await r.opened.future;
    final check = expectLater(pending, throwsA(isA<NativeAuthException>()));
    await r.client.signOut();
    r.callback.completion.complete(r.response());
    await check;
    expect(r.transport.exchanged, 0);
    expect(r.vault.saved, isNull);
  });
  test(
    'restore remembers offline status, rejects server owner mismatch',
    () async {
      final r = Rig();
      r.vault.saved = jsonEncode(r.transport.credentials());
      r.transport.failOffline = true;
      final remembered = await r.client.restore();
      expect(remembered?.ownerId, 'owner-a');
      expect(remembered?.verifiedOnline, false);
      expect(r.vault.saved, isNotNull);
      r.transport.failOffline = false;
      r.transport.wrongOwner = true;
      expect(await r.client.restore(), isNull);
      expect(r.vault.saved, isNull);
    },
  );
  test('expired refresh or replayed refresh token not accepted', () async {
    final r = Rig();
    r.vault.saved = jsonEncode(
      r.transport.credentials(
        expires: now.subtract(const Duration(seconds: 5)),
      ),
    );
    r.transport.duplicateRefresh = true;
    expect(await r.client.restore(), isNull);
    expect(r.vault.saved, isNull);
  });
  test('stale scoped response discarded after account logout', () async {
    final r = Rig();
    await r.signIn();
    r.transport.delayed = Completer<Map<String, dynamic>>();
    final call = r.client.request(
      '/api/native-sync',
      expectedOwnerId: 'owner-a',
    );
    final check = expectLater(call, throwsA(isA<NativeAuthException>()));
    await Future<void>.delayed(Duration.zero);
    await r.client.signOut();
    r.transport.delayed!.complete({'ownerId': 'owner-a', 'records': []});
    await check;
  });
  test('sync response owner mismatch rejected even with valid token', () async {
    final r = Rig();
    await r.signIn();
    r.transport.wrongOwner = true;
    await expectLater(
      r.client.request('/api/native-sync', expectedOwnerId: 'owner-a'),
      throwsA(isA<NativeAuthException>()),
    );
    await expectLater(
      r.client.request('/api/auth/shelf', expectedOwnerId: 'owner-a'),
      throwsA(isA<NativeAuthException>()),
    );
  });
  test('reject mismatched, repeated, or unexpected authorize URL query before opening browser', () async {
    for (final query in [
      'flowId=f2',
      'flowId=f1&flowId=f1',
      'flowId=f1&state=unexpected',
      'noFlowId=x',
    ]) {
      final r = Rig();
      r.transport.authorizeUrl =
          'https://bookwarmlight.vercel.app/api/native-auth/authorize?$query';
      await expectLater(r.client.signIn(), throwsA(isA<NativeAuthException>()));
      expect(r.opened.isCompleted, false);
      expect(r.transport.exchanged, 0);
    }
  });
  test(
    'old account queued work cannot be sent under new account credential',
    () async {
      final r = Rig();
      // Owner A queue survives switching to B; only B's session is present.
      r.vault.saved = jsonEncode(r.transport.credentials(owner: 'owner-b'));
      r.transport.failOffline = true;
      expect((await r.client.restore())?.ownerId, 'owner-b');
      r.transport.failOffline = false;
      await expectLater(
        r.client.request(
          '/api/native-sync',
          expectedOwnerId: 'owner-a',
          method: 'POST',
          body: {
            'records': [
              {'key': 'owner-a-only-book', 'value': 'metadata'},
            ],
          },
        ),
        throwsA(isA<NativeAuthException>()),
      );
      expect(r.transport.sync, 0);
    },
  );
}
