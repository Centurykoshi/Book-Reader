import 'dart:async';

import 'owner_store.dart';
import 'wire.dart';

class SyncPage {
  final String ownerId;
  final List<NativeSyncRecord> records;
  final String? next;
  const SyncPage(this.ownerId, this.records, this.next);
}

class SyncAck {
  final String ownerId;
  final NativeSyncRecord record;
  const SyncAck(this.ownerId, this.record);
}

enum SyncFailureCode { offline, unauthorized, invalidRecord, conflict }

class SyncFailure implements Exception {
  final SyncFailureCode code;
  const SyncFailure(this.code);
}

abstract interface class NativeSyncTransport {
  /// Bound to the authorized owner when constructed. Internal bearer never
  /// leaves the native auth adapter or appears in the journal.
  String get ownerId;
  Future<SyncAck> push(NativeSyncRecord record);
  Future<SyncPage> pull(SyncKind kind, String? cursor);
}

enum SyncEngineStatus {
  idle,
  syncing,
  synced,
  queued,
  offline,
  reauthRequired,
  error,
}

/// Single-revision owner engine. An explicit lifecycle stop invalidates all
/// pending completions and timers. An old account can never reuse transport
/// for a new account or publish a late response into its UI.
class NativeSyncEngine {
  final OwnerSyncStore journal;
  final NativeSyncTransport transport;
  final void Function()? onChanged;
  final Duration Function(int failureCount) retryDelay;
  final DateTime Function() now;
  NativeSyncEngine({
    required this.journal,
    required this.transport,
    this.onChanged,
    Duration Function(int)? retryDelay,
    DateTime Function()? now,
  }) : retryDelay =
           retryDelay ??
           ((attempt) => Duration(
             milliseconds: (2500 * (1 << (attempt > 5 ? 5 : attempt)))
                 .clamp(2500, 60000)
                 .toInt(),
           )),
       now = now ?? DateTime.now {
    if (journal.ownerId != transport.ownerId)
      throw const FormatException('Transport owner mismatch');
  }
  SyncEngineStatus status = SyncEngineStatus.idle;
  int _failures = 0, _generation = 0;
  Timer? _timer;
  Future<void>? _inflight;
  bool _stopped = false, _again = false;
  DateTime? get lastSynced => journal.lastSynced;
  int get pendingCount => journal.pendingCount;
  int get blockedCount => journal.blockedCount;
  bool _active(int generation) => !_stopped && generation == _generation;
  void _notify(int generation) {
    if (_active(generation)) onChanged?.call();
  }

  void _state(int generation, SyncEngineStatus value) {
    if (!_active(generation)) return;
    status = value;
    _notify(generation);
  }

  void start() {
    if (!_stopped) unawaited(syncNow());
  }

  /// Wake on foreground or connectivity return; no heavy background polling.
  void wake() {
    if (_stopped) return;
    _timer?.cancel();
    _timer = null;
    unawaited(syncNow());
  }

  void changed() {
    if (_stopped) return;
    _state(_generation, SyncEngineStatus.queued);
    if (_timer == null) unawaited(syncNow());
  }

  Future<void> retry({bool includeBlocked = false}) async {
    if (_stopped) return;
    if (includeBlocked) await journal.retryBlocked();
    _timer?.cancel();
    _timer = null;
    _failures = 0;
    await syncNow();
  }

  void _later(int g) {
    if (!_active(g) || _timer != null) return;
    _timer = Timer(retryDelay(_failures++), () {
      _timer = null;
      if (_active(g)) unawaited(syncNow());
    });
  }

  Future<void> syncNow() {
    if (_stopped) return Future.value();
    if (_inflight != null) {
      _again = true;
      return _inflight!;
    }
    final g = _generation;
    final task = _run(g);
    _inflight = task;
    return task.whenComplete(() {
      _inflight = null;
      final another = _again;
      _again = false;
      if (_active(g) &&
          another &&
          _timer == null &&
          status != SyncEngineStatus.reauthRequired)
        unawaited(syncNow());
    });
  }

  Future<void> _run(int g) async {
    _state(g, SyncEngineStatus.syncing);
    try {
      for (final sent in journal.pending.where((x) => x.blocked == null)) {
        if (!_active(g)) return;
        try {
          final answer = await transport.push(sent.record);
          if (!_active(g)) return;
          await journal.acknowledge(answer.ownerId, sent, answer.record);
          _notify(g);
        } on SyncFailure catch (e) {
          if (!_active(g)) return;
          if (e.code == SyncFailureCode.invalidRecord ||
              e.code == SyncFailureCode.conflict) {
            await journal.block(
              sent,
              e.code == SyncFailureCode.conflict
                  ? 'CONFLICT'
                  : 'INVALID_RECORD',
            );
            continue;
          }
          rethrow;
        }
      }
      for (final kind in SyncKind.values) {
        String? cursor;
        final seen = <String>{};
        int pages = 0;
        do {
          if (!_active(g)) return;
          final page = await transport.pull(kind, cursor);
          if (!_active(g)) return;
          if (page.ownerId != journal.ownerId ||
              page.records.any((r) => r.kind != kind) ||
              page.records.length > 200 ||
              ++pages > 50)
            throw const FormatException('Invalid sync response');
          await journal.mergeRemote(page.ownerId, page.records);
          cursor = page.next;
          if (cursor != null && (!seen.add(cursor) || cursor.length > 200))
            throw const FormatException('Invalid sync cursor');
        } while (cursor != null);
      }
      if (!_active(g)) return;
      await journal.markSynced(now());
      _failures = 0;
      if (journal.blockedCount > 0) {
        _state(g, SyncEngineStatus.error);
      } else if (journal.pendingCount > 0) {
        _state(g, SyncEngineStatus.queued);
        _again = true;
      } else
        _state(g, SyncEngineStatus.synced);
    } on SyncFailure catch (e) {
      if (!_active(g)) return;
      if (e.code == SyncFailureCode.unauthorized) {
        _state(g, SyncEngineStatus.reauthRequired);
      } else {
        _state(g, SyncEngineStatus.offline);
        _later(g);
      }
    } on FormatException {
      if (_active(g)) {
        _state(g, SyncEngineStatus.error);
        _later(g);
      }
    } catch (_) {
      if (_active(g)) {
        _state(g, SyncEngineStatus.offline);
        _later(g);
      }
    }
  }

  void stop() {
    if (_stopped) return;
    _stopped = true;
    _generation++;
    _again = false;
    _timer?.cancel();
    _timer = null;
  }
}
