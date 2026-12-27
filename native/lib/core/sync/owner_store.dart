import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../local_json.dart';
import 'wire.dart';

class PendingSync {
  final int revision;
  final NativeSyncRecord record;
  final String? blocked;
  const PendingSync(this.revision, this.record, {this.blocked});
  Map<String, dynamic> toJson() => {
    'revision': revision,
    'value': record.toJson(),
    if (blocked != null) 'blocked': blocked,
  };
  factory PendingSync.fromJson(Object? input) {
    if (input is! Map ||
        input['revision'] is! int ||
        input['revision'] < 1 ||
        input.keys.any((k) => !{'revision', 'value', 'blocked'}.contains(k)))
      throw const FormatException('Invalid queued operation');
    final reason = input['blocked'];
    if (reason != null && reason != 'INVALID_RECORD' && reason != 'CONFLICT')
      throw const FormatException('Invalid queue status');
    return PendingSync(
      input['revision'],
      NativeSyncRecord.fromJson(input['value']),
      blocked: reason,
    );
  }
  PendingSync mark(String? reason) =>
      PendingSync(revision, record, blocked: reason);
}

/// An owner-bound, atomic journal. Cache and pending mutations are committed
/// together before a local success is reported. There is never a token,
/// source book path, bytes, annotation, or account email in its contents.
class OwnerSyncStore {
  final String ownerId;
  final LocalJson _disk;
  OwnerSyncStore._(this.ownerId, this._disk);
  final Map<String, NativeSyncRecord> _records = {};
  final Map<String, PendingSync> _pending = {};
  int _revision = 0;
  DateTime? _lastSynced;
  Future<void> _tail = Future.value();
  bool _loaded = false;
  DateTime? get lastSynced => _lastSynced;
  List<NativeSyncRecord> get records => List.unmodifiable(_records.values);
  List<PendingSync> get pending => List.unmodifiable(
    _pending.values.toList()..sort((a, b) => a.revision.compareTo(b.revision)),
  );
  int get pendingCount => _pending.length;
  int get blockedCount =>
      _pending.values.where((v) => v.blocked != null).length;
  NativeSyncRecord? getRecord(String slot) => _records[slot];

  static Future<OwnerSyncStore> open(
    Directory root,
    String verifiedOwnerId,
  ) async {
    if (verifiedOwnerId.isEmpty ||
        verifiedOwnerId.length > 512 ||
        verifiedOwnerId.runes.any((x) => x < 32))
      throw const FormatException('Invalid verified owner');
    final ownerKey = sha256.convert(utf8.encode(verifiedOwnerId)).toString();
    final disk = LocalJson(
      File(p.join(root.path, 'owners-v1', ownerKey, 'journal.json')),
    );
    final value = OwnerSyncStore._(verifiedOwnerId, disk);
    await value._initialize();
    return value;
  }

  Future<void> _initialize() async {
    final value = await _disk.read();
    if (value.isNotEmpty) {
      if (value['version'] != 1 ||
          value['ownerId'] != ownerId ||
          value['revision'] is! int ||
          value['revision'] < 0 ||
          value['records'] is! List ||
          value['pending'] is! List ||
          value.keys.any(
            (x) => !{
              'version',
              'ownerId',
              'revision',
              'records',
              'pending',
              'lastSynced',
            }.contains(x),
          ))
        throw const FormatException('Invalid owner-specific journal');
      _revision = value['revision'];
      for (final r in value['records'] as List) {
        final record = NativeSyncRecord.fromJson(r);
        if (_records.containsKey(record.slot))
          throw const FormatException('Duplicate cached sync record');
        _records[record.slot] = record;
      }
      for (final r in value['pending'] as List) {
        final entry = PendingSync.fromJson(r);
        if (entry.revision > _revision ||
            _pending.containsKey(entry.record.slot))
          throw const FormatException('Invalid pending sync revision');
        _pending[entry.record.slot] = entry;
        final cached = _records[entry.record.slot];
        if (cached == null || entry.record.newerThan(cached))
          _records[entry.record.slot] = entry.record;
      }
      if (value['lastSynced'] is String)
        _lastSynced = DateTime.tryParse(value['lastSynced']);
    }
    _loaded = true;
  }

  Future<T> _serialized<T>(Future<T> Function() fn) {
    final work = _tail.then((_) => fn());
    _tail = work.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return work;
  }

  void _ready() {
    if (!_loaded) throw StateError('Sync journal is not initialized');
  }

  Future<void> _commit(
    Map<String, NativeSyncRecord> records,
    Map<String, PendingSync> pending,
    int revision, {
    DateTime? synced,
  }) async {
    await _disk.write({
      'version': 1,
      'ownerId': ownerId,
      'revision': revision,
      'records': records.values.map((x) => x.toJson()).toList(),
      'pending': pending.values.map((x) => x.toJson()).toList(),
      if ((synced ?? _lastSynced) != null)
        'lastSynced': (synced ?? _lastSynced)!.toUtc().toIso8601String(),
    });
    _records
      ..clear()
      ..addAll(records);
    _pending
      ..clear()
      ..addAll(pending);
    _revision = revision;
    if (synced != null) _lastSynced = synced.toUtc();
  }

  Future<int> nextTimestamp(String slot, {int? now}) => _serialized(() async {
    _ready();
    final current = _records[slot]?.at ?? 0;
    final t = now ?? DateTime.now().millisecondsSinceEpoch;
    return t > current ? t : current + 1;
  });

  /// Mutation generators run in the same serialized transaction so rapid
  /// delete/re-save cannot reserve identical timestamps.
  Future<NativeSyncRecord> mutate(
    String slot,
    NativeSyncRecord Function(int timestamp) build, {
    int? now,
  }) => _serialized(() async {
    _ready();
    final current = _records[slot]?.at ?? 0;
    final time = now ?? DateTime.now().millisecondsSinceEpoch;
    final at = time > current ? time : current + 1;
    final record = build(at);
    if (record.slot != slot || record.at != at)
      throw const FormatException('Mutation identity changed');
    await _enqueue(record);
    return record;
  });
  Future<void> enqueue(NativeSyncRecord record) => _serialized(() async {
    _ready();
    await _enqueue(record);
  });
  Future<void> _enqueue(NativeSyncRecord record) async {
    final old = _records[record.slot];
    if (old != null && !record.newerThan(old)) return;
    final records = {..._records, record.slot: record};
    final next = _revision + 1;
    final pending = {..._pending, record.slot: PendingSync(next, record)};
    await _commit(records, pending, next);
  }

  /// First account-link copying of *explicitly selected* existing local
  /// vocabulary. Caller must have pulled remote tombstones beforehand.
  /// Any known canonical record (even deleted) wins over imported guest data.
  Future<int> importMissing(List<NativeSyncRecord> candidates) =>
      _serialized(() async {
        _ready();
        final records = {..._records}, pending = {..._pending};
        int revision = _revision;
        int count = 0;
        for (final record in candidates) {
          if (record.kind != SyncKind.vocabulary)
            throw const FormatException(
              'Only explicitly selected vocabulary can be imported',
            );
          if (records.containsKey(record.slot)) continue;
          records[record.slot] = record;
          pending[record.slot] = PendingSync(++revision, record);
          count++;
        }
        if (count > 0) await _commit(records, pending, revision);
        return count;
      });
  Future<void> mergeRemote(
    String authenticatedOwner,
    List<NativeSyncRecord> records,
  ) => _serialized(() async {
    _ready();
    if (authenticatedOwner != ownerId)
      throw const FormatException('Sync response owner mismatch');
    final next = {..._records};
    bool changed = false;
    for (final r in records) {
      if (r.newerThan(next[r.slot])) {
        next[r.slot] = r;
        changed = true;
      }
    }
    // Never discard pending operations based on a fetch. Only matching
    // successful acknowledgements may remove a pending operation.
    if (changed) await _commit(next, {..._pending}, _revision);
  });
  Future<void> acknowledge(
    String authenticatedOwner,
    PendingSync sent,
    NativeSyncRecord server,
  ) => _serialized(() async {
    _ready();
    if (authenticatedOwner != ownerId || server.slot != sent.record.slot)
      throw const FormatException('Sync acknowledgement mismatch');
    final records = {..._records}, pending = {..._pending};
    final current = pending[server.slot];
    if (current != null && current.revision == sent.revision) {
      // Server may clamp future client time or resolve a newer conflicting
      // write. Its authoritative answer for this exact operation wins.
      records[server.slot] = server;
      pending.remove(server.slot);
    } else if (current != null) {
      // A newer local edit arrived while this request was in flight.
      // Acknowledge old network response without dropping the new pending.
      if (server.newerThan(records[server.slot])) records[server.slot] = server;
    } else if (server.newerThan(records[server.slot])) {
      records[server.slot] = server;
    }
    await _commit(records, pending, _revision);
  });
  Future<void> block(PendingSync sent, String reason) => _serialized(() async {
    _ready();
    if (reason != 'INVALID_RECORD' && reason != 'CONFLICT')
      throw const FormatException('Invalid blocked state');
    final current = _pending[sent.record.slot];
    if (current == null || current.revision != sent.revision) return;
    final pending = {..._pending, current.record.slot: current.mark(reason)};
    await _commit({..._records}, pending, _revision);
  });
  Future<void> retryBlocked() => _serialized(() async {
    _ready();
    if (blockedCount == 0) return;
    final pending = {
      for (final op in _pending.entries) op.key: op.value.mark(null),
    };
    await _commit({..._records}, pending, _revision);
  });
  Future<void> markSynced(DateTime at) => _serialized(() async {
    _ready();
    await _commit({..._records}, {..._pending}, _revision, synced: at);
  });
}
