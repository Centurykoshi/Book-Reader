import 'package:flutter/foundation.dart';

import 'local_marks.dart';

class MarkSession extends ChangeNotifier {
  final LocalMarks store;
  final String variant;
  final bool Function()? _isCurrentOwner;
  bool get isActive => !_closed && (_isCurrentOwner?.call() ?? true);
  bool _closed = false, ready = false;
  final _closeListeners = <VoidCallback>{};
  bool get isClosed => _closed;
  void onClose(VoidCallback f) {
    if (!_closed) _closeListeners.add(f);
  }

  void removeClose(VoidCallback f) => _closeListeners.remove(f);
  int _generation = 0;
  String? error, paintError;
  Future<bool> Function(MarkTarget)? reveal;
  void paintFailure(String? message) {
    if (!isActive || paintError == message) return;
    paintError = message;
    notifyListeners();
  }

  List<LocalMark> rows = const [];
  List<LocalMark>? _bookRows;
  List<LocalMark> get bookRows => _bookRows ?? rows;
  int paintRevision = 0;
  MarkTarget? selected;
  MarkSession(this.store, this.variant, {bool Function()? isCurrentOwner})
    : _isCurrentOwner = isCurrentOwner;
  Future<void> reload() async {
    final gen = ++_generation;
    try {
      final found = await store.listAll();
      if (!isActive || gen != _generation) return;
      _bookRows = List.unmodifiable(found);
      rows = List.unmodifiable(found.where((r) => r.target.variant == variant));
      ready = true;
      error = null;
      paintRevision++;
    } catch (_) {
      if (!isActive || gen != _generation) return;
      ready = false;
      error = 'Could not read saved annotations. Your file was not replaced.';
    }
    notifyListeners();
  }

  void select(MarkTarget? target) {
    if (!isActive || (target != null && target.variant != variant)) return;
    if (selected == null && target == null ||
        selected != null && target != null && selected!.matches(target))
      return;
    selected = target;
    notifyListeners();
  }

  LocalMark? find(MarkTarget t) {
    for (final e in rows) {
      if (e.target.matches(t)) return e;
    }
    return null;
  }

  Future<void> edit(
    MarkTarget target, {
    bool? highlight,
    String? note,
    String? color,
  }) async {
    if (!isActive || !ready || target.variant != variant)
      throw StateError('This book is no longer active.');
    await store.edit(
      target,
      highlight: highlight,
      note: note,
      selectedColor: color,
      isCurrent: () => isActive && ready && target.variant == variant,
    );
    if (isActive) await reload();
  }

  @override
  void dispose() {
    _closed = true;
    reveal = null;
    for (final callback in _closeListeners.toList()) callback();
    _closeListeners.clear();
    rows = const [];
    _bookRows = null;
    selected = null;
    _generation++;
    super.dispose();
  }
}
