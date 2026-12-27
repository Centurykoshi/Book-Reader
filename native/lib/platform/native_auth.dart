/// Native account authorization. No browser cookies are read or copied.
/// No account credentials are exposed to reader widgets, EPUB or sync queues.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _origin = 'https://bookwarmlight.vercel.app';
const _channel = MethodChannel('art.luma.reader/nativeAuth');
const androidNativeRedirect = 'com.centurykoshi.lumareader:/oauth/callback';

class NativeAuthException implements Exception {
  final String reason;
  const NativeAuthException(this.reason);
  @override
  String toString() => 'Native authorization: $reason';
}

class NativeAuthHttpException extends NativeAuthException {
  final int status;
  const NativeAuthHttpException(this.status) : super('Request rejected');
}

class NativeAuthSession {
  final String ownerId;
  final String? email, displayName;
  final DateTime expiresAt;
  final bool verifiedOnline;
  const NativeAuthSession({
    required this.ownerId,
    this.email,
    this.displayName,
    required this.expiresAt,
    required this.verifiedOnline,
  });
}

abstract interface class NativeCredentialVault {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class OsNativeCredentialVault implements NativeCredentialVault {
  @override
  Future<String?> read() => _channel.invokeMethod<String>('vaultRead');
  @override
  Future<void> write(String value) async {
    if (utf8.encode(value).length > 2048) {
      throw const NativeAuthException('Credential exceeds permitted size');
    }
    await _channel.invokeMethod<void>('vaultWrite', {'value': value});
  }

  @override
  Future<void> clear() => _channel.invokeMethod<void>('vaultClear');
}

abstract interface class NativeAuthTransport {
  Future<Map<String, dynamic>> send(
    String path, {
    required String method,
    Map<String, dynamic>? body,
    Map<String, String>? query,
    String? token,
  });
}

class HttpsNativeAuthTransport implements NativeAuthTransport {
  static final _base = Uri.parse(_origin);
  @override
  Future<Map<String, dynamic>> send(
    String path, {
    required String method,
    Map<String, dynamic>? body,
    Map<String, String>? query,
    String? token,
  }) async {
    // Exact origin and route family; don't forward authorization on redirects.
    if (!RegExp(r'^/api/(native-auth/[a-z-]+|native-sync(?:/[a-z-]+)?)$')
        .hasMatch(path)) {
      throw const NativeAuthException('Invalid native endpoint');
    }
    if (!{'GET', 'POST', 'PUT', 'DELETE', 'PATCH'}.contains(method)) {
      throw const NativeAuthException('Invalid request method');
    }
    final uri = _base.replace(path: path, queryParameters: query);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client
          .openUrl(method, uri)
          .timeout(const Duration(seconds: 15));
      req.followRedirects = false;
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (token != null)
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode < 200 || res.statusCode >= 300)
        throw NativeAuthHttpException(res.statusCode);
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(const Duration(seconds: 20))) {
        if (bytes.length + chunk.length > 4 * 1024 * 1024)
          throw const NativeAuthException('Response too large');
        bytes.add(chunk);
      }
      final data = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (data is! Map<String, dynamic>)
        throw const NativeAuthException('Invalid response');
      return data;
    } finally {
      client.close(force: true);
    }
  }
}

/// Callback channel returns an untrusted URL. It is validated again against the
/// exact registered redirect, state, flow ID and live deadline before exchange.
abstract interface class NativeAuthCallback {
  Uri get redirectUri;
  Future<Uri> receive();
  Future<void> close();
}

typedef NativeCallbackFactory = Future<NativeAuthCallback> Function();

class WindowsLoopbackCallback implements NativeAuthCallback {
  final HttpServer _server;
  final _received = Completer<Uri?>();
  WindowsLoopbackCallback._(this._server) {
    _server.listen((request) async {
      final uri = request.uri;
      final valid =
          request.method == 'GET' &&
          request.connectionInfo?.remoteAddress.address == '127.0.0.1' &&
          request.headers.value(HttpHeaders.hostHeader) ==
              '127.0.0.1:${_server.port}' &&
          uri.path == '/luma-native/callback' &&
          uri.toString().length <= 2048;
      request.response.headers.set('Cache-Control', 'no-store');
      request.response.headers.set('Referrer-Policy', 'no-referrer');
      request.response.headers.set(
        'Content-Security-Policy',
        "default-src 'none'",
      );
      request.response.headers.contentType = ContentType.text;
      request.response.statusCode = valid ? 200 : 404;
      request.response.write(
        valid
            ? 'Return to Luma Book Reader to finish signing in.'
            : 'Not found.',
      );
      await request.response.close();
      if (valid && !_received.isCompleted) {
        _received.complete(redirectUri.replace(query: uri.query));
      }
    });
  }
  static Future<WindowsLoopbackCallback> open() async =>
      WindowsLoopbackCallback._(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0, shared: false),
      );
  @override
  Uri get redirectUri =>
      Uri.parse('http://127.0.0.1:${_server.port}/luma-native/callback');
  @override
  Future<Uri> receive() async {
    final result = await _received.future;
    if (result == null) throw const NativeAuthException('Sign-in cancelled');
    return result;
  }

  @override
  Future<void> close() async {
    if (!_received.isCompleted) _received.complete(null);
    await _server.close(force: true);
  }
}

class AndroidNativeCallback implements NativeAuthCallback {
  bool _closed = false;
  static Future<AndroidNativeCallback> open() async {
    await _channel.invokeMethod<void>('callbackReset');
    return AndroidNativeCallback();
  }

  @override
  Uri get redirectUri => Uri.parse(androidNativeRedirect);
  @override
  Future<Uri> receive() async {
    while (!_closed) {
      final value = await _channel.invokeMethod<String>('callbackTake');
      if (value != null) return Uri.parse(value);
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw const NativeAuthException('Sign-in cancelled');
  }

  @override
  Future<void> close() async {
    _closed = true;
    await _channel.invokeMethod<void>('callbackReset');
  }
}

class _Credential {
  final String access, refresh, ownerId, sessionId;
  final String? email, displayName;
  final DateTime accessExpires, refreshExpires;
  const _Credential(
    this.access,
    this.refresh,
    this.ownerId,
    this.sessionId,
    this.email,
    this.displayName,
    this.accessExpires,
    this.refreshExpires,
  );
  factory _Credential.parse(Map<String, dynamic> data) {
    String requiredString(String name) {
      final v = data[name];
      if (v is! String ||
          v.isEmpty ||
          v.length > 900 ||
          v.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
        throw const NativeAuthException('Invalid server credential');
      }
      return v;
    }

    DateTime date(String key) => DateTime.parse(requiredString(key)).toUtc();
    String? optional(String key) => data[key] is String
        ? (data[key] as String).substring(
            0,
            min((data[key] as String).length, 256),
          )
        : null;
    final c = _Credential(
      requiredString('accessToken'),
      requiredString('refreshToken'),
      requiredString('ownerId'),
      requiredString('sessionId'),
      optional('email'),
      optional('displayName'),
      date('accessExpiresAt'),
      date('refreshExpiresAt'),
    );
    if (c.accessExpires.isAfter(c.refreshExpires))
      throw const NativeAuthException('Invalid credential expiry');
    return c;
  }
  Map<String, dynamic> encode() => {
    'accessToken': access,
    'refreshToken': refresh,
    'ownerId': ownerId,
    'sessionId': sessionId,
    'email': email,
    'displayName': displayName,
    'accessExpiresAt': accessExpires.toIso8601String(),
    'refreshExpiresAt': refreshExpires.toIso8601String(),
  };
  NativeAuthSession session(bool verified) => NativeAuthSession(
    ownerId: ownerId,
    email: email,
    displayName: displayName,
    expiresAt: accessExpires,
    verifiedOnline: verified,
  );
}

class NativeAuthClient extends ChangeNotifier {
  final NativeCredentialVault _vault;
  final NativeAuthTransport _transport;
  final NativeCallbackFactory _callbacks;
  final Future<void> Function(Uri) _browse;
  final DateTime Function() _clock;
  final String platform;
  _Credential? _credential;
  NativeAuthSession? _session;
  NativeAuthCallback? _callback;
  Future<void> _vaultTail = Future.value();
  Future<_Credential>? _refreshing;
  int _generation = 0;
  bool _signingIn = false;
  bool _disposed = false;
  NativeAuthSession? get session => _session;
  bool get signingIn => _signingIn;
  NativeAuthClient({
    NativeCredentialVault? vault,
    NativeAuthTransport? transport,
    NativeCallbackFactory? callbacks,
    Future<void> Function(Uri)? browse,
    DateTime Function()? clock,
    String? platform,
  }) : _vault = vault ?? OsNativeCredentialVault(),
       _transport = transport ?? HttpsNativeAuthTransport(),
       platform =
           platform ??
           (Platform.isWindows
               ? 'windows'
               : Platform.isAndroid
               ? 'android'
               : 'unsupported'),
       _callbacks =
           callbacks ??
           (Platform.isWindows
               ? WindowsLoopbackCallback.open
               : AndroidNativeCallback.open),
       _browse =
           browse ??
           ((uri) => _channel.invokeMethod<void>('openBrowser', {
             'url': uri.toString(),
           })),
       _clock = clock ?? DateTime.now;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _persist(String? value) {
    final action = _vaultTail.then(
      (_) => value == null ? _vault.clear() : _vault.write(value),
    );
    _vaultTail = action.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return action;
  }

  void _requireGeneration(int expected) {
    if (expected != _generation || _disposed)
      throw const NativeAuthException('Session changed');
  }

  static String _random() {
    final rng = Random.secure();
    return base64Url
        .encode(List<int>.generate(32, (_) => rng.nextInt(256)))
        .replaceAll('=', '');
  }

  static String _challenge(String v) => base64Url
      .encode(sha256.convert(ascii.encode(v)).bytes)
      .replaceAll('=', '');
  static bool _same(String a, String b) {
    final aa = utf8.encode(a), bb = utf8.encode(b);
    int result = aa.length ^ bb.length;
    for (int i = 0; i < max(aa.length, bb.length); i++)
      result |= (i < aa.length ? aa[i] : 0) ^ (i < bb.length ? bb[i] : 0);
    return result == 0;
  }

  Future<void> _accept(_Credential c, int expected) async {
    _requireGeneration(expected);
    if (!c.refreshExpires.isAfter(_clock()) ||
        !c.accessExpires.isAfter(_clock())) {
      throw const NativeAuthException('Credential expired');
    }
    final encoded = jsonEncode(c.encode());
    if (utf8.encode(encoded).length > 2048)
      throw const NativeAuthException('Credential exceeds permitted size');
    await _persist(encoded);
    _requireGeneration(expected);
    _credential = c;
    _session = c.session(true);
    _notify();
  }

  Future<NativeAuthSession?> restore() async {
    if (_signingIn) return _session;
    final generation = ++_generation;
    try {
      await _vaultTail;
      final raw = await _vault.read();
      _requireGeneration(generation);
      if (raw == null) return null;
      final data = jsonDecode(raw);
      if (data is! Map<String, dynamic>)
        throw const NativeAuthException('Invalid saved session');
      final c = _Credential.parse(data);
      if (!c.refreshExpires.isAfter(_clock())) {
        await _persist(null);
        return null;
      }
      _credential = c;
      _session = c.session(false);
      _notify();
      try {
        final current = await _access(generation);
        final info = await _transport.send(
          '/api/native-auth/session',
          method: 'GET',
          token: current.access,
        );
        _requireGeneration(generation);
        if (info['ownerId'] != current.ownerId ||
            info['sessionId'] != current.sessionId) {
          throw const NativeAuthException('Owner mismatch');
        }
        _session = current.session(true);
        _notify();
      } on SocketException {
        /* Offline remembered identity, never claim online verified. */
      } on TimeoutException {
      } on NativeAuthHttpException catch (e) {
        if (e.status < 500) rethrow;
      }
      return _session;
    } catch (_) {
      if (generation == _generation) {
        _credential = null;
        _session = null;
        await _persist(null);
        _notify();
      }
      return null;
    }
  }

  Future<void> signIn() async {
    if (_signingIn)
      throw const NativeAuthException('Sign-in already in progress');
    if (platform != 'windows' && platform != 'android')
      throw const NativeAuthException('Unsupported platform');
    _signingIn = true;
    _notify();
    final generation = ++_generation;
    NativeAuthCallback? cb;
    try {
      // Do not leave prior credentials installed when the user switches account.
      final old = _credential;
      _credential = null;
      _session = null;
      await _persist(null);
      _notify();
      if (old != null) {
        try {
          await _transport.send(
            '/api/native-auth/revoke',
            method: 'POST',
            body: {'refreshToken': old.refresh},
          );
        } catch (_) {}
      }
      _requireGeneration(generation);
      cb = await _callbacks();
      _requireGeneration(generation);
      _callback = cb;
      final verifier = _random(), state = _random();
      final redirect = cb.redirectUri.toString();
      final start = await _transport.send(
        '/api/native-auth/start',
        method: 'POST',
        body: {
          'platform': platform,
          'codeChallenge': _challenge(verifier),
          'codeChallengeMethod': 'S256',
          'state': state,
          'redirectUri': redirect,
        },
      );
      _requireGeneration(generation);
      final flow = start['flowId'];
      final authorize = start['authorizeUrl'];
      final expiry = start['expiresAt'];
      if (flow is! String ||
          flow.isEmpty ||
          flow.length > 128 ||
          authorize is! String ||
          expiry is! String)
        throw const NativeAuthException('Invalid sign-in flow');
      final deadline = DateTime.parse(expiry).toUtc();
      final available = deadline.difference(_clock());
      if (available <= Duration.zero || available > const Duration(minutes: 10))
        throw const NativeAuthException('Invalid flow expiry');
      final url = Uri.parse(authorize);
      if (url.origin != _origin ||
          url.userInfo.isNotEmpty ||
          url.path != '/api/native-auth/authorize' ||
          url.hasFragment ||
          url.queryParametersAll.length != 1 ||
          url.queryParametersAll['flowId']?.length != 1 ||
          !_same(url.queryParametersAll['flowId']!.single, flow)) {
        throw const NativeAuthException('Rejected browser destination');
      }
      await _browse(url);
      final result = await cb.receive().timeout(available);
      _requireGeneration(generation);
      if (!deadline.isAfter(_clock()) ||
          result.hasFragment ||
          result.replace(query: '').toString() !=
              cb.redirectUri.replace(query: '').toString()) {
        throw const NativeAuthException('Invalid or expired callback');
      }
      final q = result.queryParametersAll;
      if (q.keys.any((k) => !{'state', 'code', 'flowId'}.contains(k)) ||
          q.values.any((v) => v.length != 1) ||
          q['state'] == null ||
          q['flowId'] == null ||
          !_same(q['state']!.single, state) ||
          !_same(q['flowId']!.single, flow) ||
          q['code']?.single.isNotEmpty != true ||
          q['code']!.single.length > 512) {
        throw const NativeAuthException('Callback state or flow mismatch');
      }
      // Consume local callback before attempting server one-time exchange.
      await cb.close();
      _callback = null;
      cb = null;
      final data = await _transport.send(
        '/api/native-auth/exchange',
        method: 'POST',
        body: {
          'flowId': flow,
          'code': q['code']!.single,
          'codeVerifier': verifier,
          'redirectUri': redirect,
          'state': state,
        },
      );
      final next = _Credential.parse(data);
      try {
        await _accept(next, generation);
      } catch (_) {
        // Revocation is best effort for a credential returned after cancellation.
        try {
          await _transport.send(
            '/api/native-auth/revoke',
            method: 'POST',
            body: {'refreshToken': next.refresh},
          );
        } catch (_) {}
        rethrow;
      }
    } finally {
      try {
        if (cb != null) await cb.close();
      } finally {
        _callback = null;
        _signingIn = false;
        _notify();
      }
    }
  }

  Future<_Credential> _access(int generation) async {
    _requireGeneration(generation);
    final c = _credential;
    if (c == null) throw const NativeAuthException('Sign in first');
    if (c.accessExpires.isAfter(_clock().add(const Duration(seconds: 30))))
      return c;
    if (!c.refreshExpires.isAfter(_clock()))
      throw const NativeAuthException('Session expired');
    final existing = _refreshing;
    if (existing != null) return existing;
    final task = () async {
      final data = await _transport.send(
        '/api/native-auth/refresh',
        method: 'POST',
        body: {'refreshToken': c.refresh},
      );
      final newValue = _Credential.parse(data);
      if (newValue.ownerId != c.ownerId ||
          newValue.sessionId != c.sessionId ||
          _same(newValue.refresh, c.refresh)) {
        throw const NativeAuthException('Invalid refresh rotation');
      }
      await _accept(newValue, generation);
      return newValue;
    }();
    _refreshing = task;
    try {
      return await task;
    } finally {
      if (identical(_refreshing, task)) _refreshing = null;
    }
  }

  Future<Map<String, dynamic>> request(
    String path, {
    required String expectedOwnerId,
    String method = 'GET',
    Map<String, dynamic>? body,
    Map<String, String>? query,
  }) async {
    if (!RegExp(r'^/api/native-sync(?:/[a-z-]+)?$').hasMatch(path))
      throw const NativeAuthException('Invalid sync path');
    final generation = _generation;
    if (expectedOwnerId.isEmpty || _credential?.ownerId != expectedOwnerId) {
      throw const NativeAuthException('Sync owner changed before request');
    }
    final c = await _access(generation);
    _requireGeneration(generation);
    if (c.ownerId != expectedOwnerId ||
        _credential?.ownerId != expectedOwnerId) {
      throw const NativeAuthException('Sync owner changed before request');
    }
    final Map<String, dynamic> result;
    try {
      result = await _transport.send(
        path,
        method: method,
        body: body,
        query: query,
        token: c.access,
      );
    } on NativeAuthHttpException catch (e) {
      // Never replay a write automatically. A revoked/expired access token is
      // an explicit failure; the queue retains the owner-scoped pending entry.
      if (e.status == 401 && generation == _generation) {
        ++_generation;
        _credential = null;
        _session = null;
        try {
          await _persist(null);
        } finally {
          _notify();
        }
      }
      rethrow;
    }
    _requireGeneration(generation);
    if (result['ownerId'] != c.ownerId)
      throw const NativeAuthException('Sync owner mismatch');
    return result;
  }

  Future<void> signOut() async {
    ++_generation;
    final previous = _credential;
    _credential = null;
    _session = null;
    _refreshing = null;
    try {
      await _callback?.close();
    } catch (_) {
    } finally {
      _callback = null;
    }
    try {
      await _persist(null);
    } finally {
      _notify();
    }
    if (previous != null) {
      try {
        await _transport.send(
          '/api/native-auth/revoke',
          method: 'POST',
          body: {'refreshToken': previous.refresh},
        );
      } catch (_) {
        /* Local logout remains effective even without network. */
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    unawaited(_callback?.close());
    super.dispose();
  }
}
