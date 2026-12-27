import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../platform/native_auth.dart';
import '../local_json.dart';
import '../vocabulary.dart';
import 'engine.dart';
import 'owner_store.dart';
import 'owner_appearance.dart';
import 'shelf_binding.dart';
import 'wire.dart';

class AuthSyncTransport implements NativeSyncTransport {
  final NativeAuthClient auth;
  @override
  final String ownerId;
  const AuthSyncTransport(this.auth, this.ownerId);

  Future<Map<String, dynamic>> _request({
    String method = 'GET',
    Map<String, dynamic>? body,
    Map<String, String>? query,
  }) async {
    try {
      return await auth.request(
        '/api/native-sync',
        expectedOwnerId: ownerId,
        method: method,
        body: body,
        query: query,
      );
    } on NativeAuthHttpException catch (e) {
      throw SyncFailure(switch (e.status) {
        401 || 403 => SyncFailureCode.unauthorized,
        400 || 413 => SyncFailureCode.invalidRecord,
        409 => SyncFailureCode.conflict,
        _ => SyncFailureCode.offline,
      });
    } on NativeAuthException {
      if (auth.session?.ownerId != ownerId) {
        throw const SyncFailure(SyncFailureCode.unauthorized);
      }
      rethrow;
    }
  }

  @override
  Future<SyncAck> push(NativeSyncRecord record) async {
    final x = await _request(method: 'POST', body: record.toJson());
    if (x['ownerId'] != ownerId)
      throw const FormatException('Sync owner mismatch');
    return SyncAck(ownerId, NativeSyncRecord.fromJson(x['record']));
  }

  @override
  Future<SyncPage> pull(SyncKind kind, String? cursor) async {
    final x = await _request(
      query: {'kind': kind.name, if (cursor != null) 'after': cursor},
    );
    if (x['ownerId'] != ownerId ||
        x['records'] is! List ||
        (x['next'] != null && x['next'] is! String)) {
      throw const FormatException('Invalid sync page');
    }
    return SyncPage(
      ownerId,
      (x['records'] as List).map(NativeSyncRecord.fromJson).toList(),
      x['next'] as String?,
    );
  }
}

class _OwnerResources {
  final OwnerSyncStore journal;
  final OwnerShelfProjection shelf;
  final OwnerAppearance appearance;
  final NativeDictionary local;
  const _OwnerResources(this.journal, this.shelf, this.appearance, this.local);
}

/// Isolates account caches and local-only dictionary meanings. Guest storage
/// is not copied automatically or modified when connected to an account.
class NativeAccountSync extends ChangeNotifier {
  final Directory root;
  final NativeAuthClient auth;
  final NativeDictionary guest;
  NativeAccountSync(this.root, this.guest, {NativeAuthClient? auth})
    : auth = auth ?? NativeAuthClient() {
    this.auth.addListener(_authChanged);
  }
  // Re-use the same serialized owner stores across rapid logout/re-login.
  // Old network generations stop; already queued local writes finish on the
  // same journal instead of racing a second instance and its .new file.
  final _resources = <String, Future<_OwnerResources>>{};
  OwnerSyncStore? _journal;
  OwnerShelfProjection? _shelf;
  OwnerAppearance? _appearance;
  NativeSyncEngine? _engine;
  NativeDictionary? _ownerLocal;
  String? _openingOwner;
  int _epoch = 0;
  bool _disposed = false, _initializing = false;
  String? error;
  OwnerSyncStore? get journal => _journal;
  OwnerShelfProjection? get shelf => _shelf;
  OwnerAppearance? get appearance => _appearance;
  String get scope => signedIn
      ? 'owner:${_journal!.ownerId}:$_epoch'
      : blocked
      ? 'blocked:$_epoch'
      : transitioning
      ? 'transition:$_epoch'
      : 'guest:$_epoch';
  NativeSyncEngine? get engine => _engine;
  bool get initializing => _initializing;
  bool get signedIn =>
      _journal != null && auth.session?.ownerId == _journal!.ownerId;
  bool get blocked => auth.session != null && !signedIn && error != null;
  bool get transitioning =>
      auth.signingIn ||
      (_initializing && auth.session == null) ||
      _openingOwner != null ||
      (auth.session != null && !signedIn && error == null);
  NativeAuthSession? get session => signedIn ? auth.session : null;

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  bool _current(int g, String owner) =>
      !_disposed && g == _epoch && auth.session?.ownerId == owner;
  void _clear() {
    _epoch++;
    _engine?.stop();
    _engine = null;
    _journal = null;
    _shelf = null;
    _appearance = null;
    _ownerLocal = null;
    _openingOwner = null;
  }

  void _authChanged() {
    if (_disposed) return;
    final owner = auth.session?.ownerId;
    if (owner == null) {
      _clear();
      _tell();
      return;
    }
    if (_journal?.ownerId == owner || _openingOwner == owner) {
      _tell();
      return;
    }
    _clear();
    _openingOwner = owner;
    error = null;
    final generation = _epoch;
    _tell();
    unawaited(_open(owner, generation));
  }

  Future<void> _open(String owner, int g) async {
    final task = _resources.putIfAbsent(owner, () async {
      final j = await OwnerSyncStore.open(root, owner);
      final shelf = await OwnerShelfProjection.open(root, owner);
      final appearance = await OwnerAppearance.open(root, owner, j);
      final hash = sha256.convert(utf8.encode(owner)).toString();
      final local = NativeDictionary(
        LocalJson(
          File(p.join(root.path, 'owners-v1', hash, 'local-vocabulary.json')),
        ),
      );
      await local.initialize();
      return _OwnerResources(j, shelf, appearance, local);
    });
    try {
      final resources = await task;
      if (!_current(g, owner)) return;
      final j = resources.journal,
          shelf = resources.shelf,
          appearance = resources.appearance,
          local = resources.local;
      _journal = j;
      _shelf = shelf;
      _appearance = appearance;
      _ownerLocal = local;
      _openingOwner = null;
      _engine = NativeSyncEngine(
        journal: j,
        transport: AuthSyncTransport(auth, owner),
        onChanged: () {
          if (_current(g, owner)) {
            _tell();
            unawaited(_applyAppearance(g, owner, appearance));
          }
        },
      );
      _tell();
      _engine!.start();
    } catch (_) {
      if (identical(_resources[owner], task)) _resources.remove(owner);
      if (_current(g, owner)) {
        _openingOwner = null;
        error = 'Could not open saved account data. Nothing was deleted.';
        _tell();
      }
    }
  }

  Future<void> _applyAppearance(
    int g,
    String owner,
    OwnerAppearance current,
  ) async {
    try {
      await current.applyRemote();
      if (_current(g, owner) && identical(current, _appearance)) _tell();
    } catch (_) {
      if (_current(g, owner)) {
        error = 'Unable to apply account appearance. Local settings preserved.';
        _tell();
      }
    }
  }

  Future<bool> waitForLocalScope({
    Duration limit = const Duration(seconds: 8),
  }) async {
    if (!transitioning) return true;
    final complete = Completer<bool>();
    void check() {
      if (!transitioning && !complete.isCompleted) complete.complete(true);
    }

    addListener(check);
    try {
      check();
      return await complete.future.timeout(limit, onTimeout: () => false);
    } finally {
      if (!_disposed) removeListener(check);
    }
  }

  Future<void> initialize() async {
    if (_disposed || _initializing) return;
    _initializing = true;
    _tell();
    try {
      await auth.restore();
    } catch (_) {
      error = 'Could not restore account. Your local data is unchanged.';
    } finally {
      _initializing = false;
      _tell();
    }
  }

  Future<void> signIn() async {
    error = null;
    try {
      await auth.signIn();
    } catch (_) {
      error = 'Could not complete sign-in. Try again.';
      _tell();
    }
  }

  Future<void> signOut() async {
    _clear();
    _tell();
    try {
      await auth.signOut();
    } catch (_) {
      error = 'Unable to clear saved sign-in. Try again.';
      _tell();
    }
  }

  Future<void> retry() async {
    if (_engine != null) {
      await _engine!.retry(includeBlocked: true);
    } else if (auth.session != null) {
      _authChanged();
    } else {
      await initialize();
    }
  }

  void wake() => _engine?.wake();

  List<DictionaryMeaning> get saved {
    if ((transitioning || blocked) && !signedIn) return const [];
    final j = _journal;
    if (j == null) return guest.saved;
    return List.unmodifiable([
      ...j.records
          .where((x) => x.kind == SyncKind.vocabulary)
          .map((x) => VocabularyWire.fromJson(x.wire).toMeaning())
          .whereType<DictionaryMeaning>(),
      ...?_ownerLocal?.saved,
    ]);
  }

  VocabularyWire? _safeWire(DictionaryMeaning m, int at) {
    try {
      return VocabularyWire.fromMeaning(m, at);
    } on FormatException {
      return null;
    }
  }

  bool contains(DictionaryMeaning m) {
    final j = _journal;
    if (j == null)
      return !transitioning &&
          !blocked &&
          guest.saved.any((x) => x.key == m.key);
    final w = _safeWire(m, 1);
    if (w == null)
      return _ownerLocal?.saved.any((x) => x.key == m.key) ?? false;
    final r = j.getRecord('vocabulary:${w.key}');
    return r != null && !VocabularyWire.fromJson(r.wire).deleted;
  }

  Future<void> save(DictionaryMeaning m) async {
    if ((transitioning || blocked) && !signedIn)
      throw StateError('Account changing');
    final j = _journal;
    if (j == null) {
      await guest.save(m);
      _tell();
      return;
    }
    final w = _safeWire(m, 1);
    if (w == null) {
      await _ownerLocal!.save(m);
      _tell();
      return;
    }
    await j.mutate(
      'vocabulary:${w.key}',
      (t) => NativeSyncRecord.vocabulary(VocabularyWire.fromMeaning(m, t)!),
    );
    if (identical(j, _journal)) {
      _engine?.changed();
      _tell();
    }
  }

  Future<void> remove(DictionaryMeaning m) async {
    if ((transitioning || blocked) && !signedIn)
      throw StateError('Account changing');
    final j = _journal;
    if (j == null) {
      await guest.remove(m.key);
      _tell();
      return;
    }
    final w = _safeWire(m, 1);
    if (w == null) {
      await _ownerLocal!.remove(m.key);
      _tell();
      return;
    }
    await j.mutate(
      'vocabulary:${w.key}',
      (t) => NativeSyncRecord.vocabulary(VocabularyWire.tombstone(w.key, t)),
    );
    if (identical(j, _journal)) {
      _engine?.changed();
      _tell();
    }
  }

  /// Explicit import only, after full server pull. A remote tombstone
  /// always wins; stale guest copies cannot silently resurrect deleted words.
  Future<int> linkGuestWords() async {
    final j = _journal, e = _engine;
    if (j == null || e == null) throw StateError('Sign in first');
    await e.syncNow();
    if (!identical(j, _journal) || e.status != SyncEngineStatus.synced)
      throw StateError('Sync must complete first');
    final records = <NativeSyncRecord>[];
    for (final m in guest.saved) {
      final w = _safeWire(m, DateTime.now().millisecondsSinceEpoch);
      if (w != null) records.add(NativeSyncRecord.vocabulary(w));
    }
    final count = await j.importMissing(records);
    if (identical(j, _journal)) {
      e.changed();
      _tell();
    }
    return count;
  }

  @override
  void dispose() {
    _disposed = true;
    _clear();
    _resources.clear();
    auth.removeListener(_authChanged);
    auth.dispose();
    super.dispose();
  }
}
