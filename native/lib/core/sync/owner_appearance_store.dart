import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../local_json.dart';
import 'appearance_mapping.dart';
import 'owner_store.dart';
import 'wire.dart';

const _slot = 'appearance:appearance';
const _keepLayout = {
  'fontSize',
  'fontFamily',
  'lineHeight',
  'measure',
  'margin',
  'letterSpacing',
  'wordSpacing',
  'paragraphSpacing',
  'alignment',
};
Map<String, dynamic> _copy(Map<String, dynamic> x) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(x)));
bool _same(NativeSyncRecord? a, NativeSyncRecord? b) =>
    a != null && b != null && jsonEncode(a.toJson()) == jsonEncode(b.toJson());
NativeSyncRecord? _record(Object? x) {
  if (x == null) return null;
  final r = NativeSyncRecord.fromJson(x);
  if (r.slot != _slot) throw const FormatException('Not an appearance record');
  return r;
}

/// Pure owner-specific, local-first sidecar. No guest preference is passed in:
/// caller supplies neutral defaults only. A dirty immutable patch survives a
/// crash before journal enqueue, and does not allocate a new timestamp.
class OwnerAppearanceStore {
  OwnerAppearanceStore._(
    this.ownerId,
    this._ownerKey,
    this._journal,
    this._disk,
    this._value,
  );
  final String ownerId, _ownerKey;
  final OwnerSyncStore _journal;
  final LocalJson _disk;
  Map<String, dynamic> _value;
  String _mode = 'automatic', _customId = newNativeAppearancePresetId();
  String _customBase = 'light';
  Set<String> _localOnly = {};
  NativeSyncRecord? _previousRemote, _dirty;
  bool _enqueued = false, _selectionDeferred = false, _dirtyDeferred = false;
  Future<void> _tail = Future.value();
  Map<String, dynamic> get value => _copy(_value);
  String get mode => _mode;
  Set<String> get localOnlyFields => Set.unmodifiable(_localOnly);
  bool get selectionDeferred => _selectionDeferred;
  NativeSyncRecord? get dirty => _dirty;
  String get customPresetId => _customId;

  static Future<OwnerAppearanceStore> open(
    Directory root,
    String verifiedOwnerId,
    OwnerSyncStore journal, {
    required Map<String, dynamic> neutralDefaults,
  }) async {
    if (verifiedOwnerId.isEmpty ||
        verifiedOwnerId.length > 512 ||
        verifiedOwnerId.runes.any((x) => x < 32) ||
        journal.ownerId != verifiedOwnerId)
      throw const FormatException('Appearance owner mismatch');
    final ownerKey = sha256.convert(utf8.encode(verifiedOwnerId)).toString();
    final disk = LocalJson(
      File(p.join(root.path, 'owners-v1', ownerKey, 'appearance-v1.json')),
    );
    final s = OwnerAppearanceStore._(
      verifiedOwnerId,
      ownerKey,
      journal,
      disk,
      _copy(neutralDefaults),
    );
    final saved = await disk.read();
    if (saved.isNotEmpty) {
      if (saved['version'] != 1 ||
          saved['ownerKey'] != ownerKey ||
          saved['value'] is! Map ||
          saved['customId'] is! String ||
          !RegExp(r'^custom-[a-f0-9-]{10,36}$').hasMatch(saved['customId']) ||
          !{'automatic', 'original'}.contains(saved['mode']) ||
          !{
            'light',
            'dark',
            'sepia',
            'rose',
            'slate',
          }.contains(saved['customBase']) ||
          saved['localOnly'] is! List ||
          saved['enqueued'] is! bool ||
          saved['selectionDeferred'] is! bool ||
          saved['dirtyDeferred'] is! bool)
        throw const FormatException('Invalid owner appearance sidecar');
      s._value = Map<String, dynamic>.from(saved['value']);
      s._mode = saved['mode'];
      s._customId = saved['customId'];
      s._customBase = saved['customBase'];
      s._localOnly = (saved['localOnly'] as List).whereType<String>().toSet();
      s._previousRemote = _record(saved['previousRemote']);
      s._dirty = _record(saved['dirty']);
      s._enqueued = saved['enqueued'];
      s._selectionDeferred = saved['selectionDeferred'];
      s._dirtyDeferred = saved['dirtyDeferred'];
    }
    await s._recover();
    return s;
  }

  Future<T> _serial<T>(Future<T> Function() f) {
    final work = _tail.then((_) => f());
    _tail = work.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return work;
  }

  Future<void> _save() => _disk.write({
    'version': 1,
    'ownerKey': _ownerKey,
    'value': _value,
    'mode': _mode,
    'customId': _customId,
    'customBase': _customBase,
    'localOnly': _localOnly.toList()..sort(),
    'previousRemote': _previousRemote?.toJson(),
    'dirty': _dirty?.toJson(),
    'enqueued': _enqueued,
    'selectionDeferred': _selectionDeferred,
    'dirtyDeferred': _dirtyDeferred,
  });
  PendingSync? get _pending {
    for (final op in _journal.pending) {
      if (op.record.slot == _slot) return op;
    }
    return null;
  }

  NativeSyncRecord? get _cached => _journal.getRecord(_slot);

  Future<void> _recover() async {
    final dirty = _dirty;
    if (dirty != null) {
      final pending = _pending, cached = _cached;
      if (_same(pending?.record, dirty)) {
        if (!_enqueued) {
          _enqueued = true;
          await _save();
        }
      } else if (cached != null &&
          ((pending == null && _enqueued) || cached.at >= dirty.at) &&
          !_same(pending?.record, cached)) {
        // Genuine authoritative cached result (including clamped server
        // receipt) rather than a local patch still waiting in the outbox.
        await _accept(
          cached,
          ownReceipt: _enqueued && pending == null && cached.at <= dirty.at,
        );
      } else if (cached == null || cached.at < dirty.at) {
        // A crash before queue commit. Never change intended timestamp.
        await _journal.enqueue(dirty);
        if (_same(_pending?.record, dirty)) {
          _enqueued = true;
          await _save();
        }
      }
    }
    await _reconcile();
  }

  Future<void> setAppearance(Map<String, dynamic> next, {int? now}) =>
      _serial(() async {
        final proposed = _copy(next);
        final theme = proposed['theme'];
        if (theme is String &&
            {'light', 'dark', 'sepia', 'rose', 'slate'}.contains(theme))
          _customBase = theme;
        final at = math.max(
          await _journal.nextTimestamp(_slot, now: now),
          math.max((_dirty?.at ?? 0) + 1, (_previousRemote?.at ?? 0) + 1),
        );
        final plan = planAppearanceSync(
          proposed,
          at: at,
          customPresetId: _customId,
          previousRemote: _previousRemote,
          customBase: _customBase,
        );
        _value = proposed;
        _localOnly = plan.localOnlyFields;
        _selectionDeferred = plan.selectionDeferred;
        if (plan.record != null) {
          _dirty = plan.record;
          _enqueued = false;
          _dirtyDeferred = plan.selectionDeferred;
        }
        // The sidecar is the first durable write. If enqueue throws or the app
        // exits here, open() restores precisely this operation.
        await _save();
        final dirty = _dirty;
        if (dirty != null && !_enqueued) {
          await _journal.enqueue(dirty);
          if (_same(_pending?.record, dirty)) {
            _enqueued = true;
            await _save();
          } else {
            await _reconcile();
          }
        }
      });
  Future<void> setPdfMode(String mode) => _serial(() async {
    if (!{'automatic', 'original'}.contains(mode))
      throw const FormatException('Invalid local PDF mode');
    if (_mode == mode) return;
    _mode = mode;
    await _save();
  });

  /// Controller calls this when its verified owner journal has actually
  /// merged a fetch or acknowledgement. Never fetch or enqueue from here.
  Future<void> applyRemote() => _serial(_reconcile);
  Future<void> _reconcile() async {
    final cached = _cached, pending = _pending;
    if (cached == null || _same(pending?.record, cached)) return;
    if (_dirty != null) {
      final dirty = _dirty!;
      if (pending != null && cached.at <= dirty.at) return;
      if (cached.at < dirty.at && !(_enqueued && pending == null)) return;
      await _accept(
        cached,
        ownReceipt: _enqueued && pending == null && cached.at <= dirty.at,
      );
      return;
    }
    if (_same(cached, _previousRemote) ||
        (_previousRemote != null && cached.at < _previousRemote!.at))
      return;
    await _accept(cached, ownReceipt: false);
  }

  Future<void> _accept(
    NativeSyncRecord remote, {
    required bool ownReceipt,
  }) async {
    final incoming = remote.wire;
    final dirty = _dirty?.wire;
    // If the latest local custom selection could not be represented, the
    // previous selection echoed by OUR highlight-only/older local receipt
    // must not overwrite the user's native state. Genuine newer web edits
    // still win. A different returned selection is conflict, not own echo.
    final holdLocalSelection =
        ownReceipt &&
        _selectionDeferred &&
        dirty != null &&
        incoming['selected'] == dirty['selected'];
    _value = applyAppearanceProjection(
      _value,
      remote,
      preserveLocalFields: _localOnly.intersection(_keepLayout),
      preserveLocalSelection: holdLocalSelection,
    );
    if (!holdLocalSelection) {
      final selected = incoming['selected'];
      if (selected is String && selected.startsWith('custom-')) {
        _customId = selected;
        final preset = incoming['preset'];
        if (preset is Map && preset['base'] is String)
          _customBase = preset['base'];
      } else if (selected is String) {
        _customBase = selected;
      }
      _selectionDeferred = false;
    }
    _previousRemote = remote;
    _dirty = null;
    _enqueued = false;
    _dirtyDeferred = false;
    await _save();
  }
}
