import 'dart:async';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import 'book.dart';
import '../marks/mark_session.dart';
import '../ui/luma_ui_contract.dart' show LumaEpubLocation, LumaPagePreview;

abstract interface class ReaderNavigation {
  Future<void> previous();
  Future<void> next();
  Future<void> seek(double fraction);
}

/// Optional real renderer selection dismissal; other renderers keep their
/// existing local selection behavior.
abstract interface class ReaderSelectionNavigation implements ReaderNavigation {
  Future<void> clearSelection();
}

/// Optional capabilities supplied by the active EPUB renderer. Unlike the
/// global progress fraction, the renderer knows its real page boundaries
/// (including a two-page spread, chapter edges and progressive availability).
abstract interface class ReaderPagePreviewNavigation
    implements ReaderNavigation {
  LumaEpubLocation? get epubLocation;
  bool? get canGoPrevious;
  bool? get canGoNext;
  Future<LumaPagePreview?> previewEpub(int value);
  Future<bool> gotoEpub(int value);
}

class ReaderSession extends ChangeNotifier {
  final NativeBook book;
  final Future<void> Function(ReaderPosition) onPosition;
  final MarkSession? marks;
  ReaderSession(this.book, {required this.onPosition, this.marks})
    : _position = book.position ?? const ReaderPosition();
  ReaderPosition _position;
  ReaderPosition get position => _position;
  ReaderNavigation? _navigation;
  bool get canNavigate => _navigation != null;
  ReaderPagePreviewNavigation? get _epubNavigation {
    final active = _navigation;
    return active is ReaderPagePreviewNavigation ? active : null;
  }

  bool get hasEpubNavigation => _epubNavigation != null;
  LumaEpubLocation? get epubLocation => _epubNavigation?.epubLocation;
  bool? get canGoPrevious => _epubNavigation?.canGoPrevious;
  bool? get canGoNext => _epubNavigation?.canGoNext;
  String? _error;
  String _selection = '';
  Rect? _selectionAnchor;
  int _selectionRevision = 0;
  int get selectionRevision => _selectionRevision;
  String get selection => _selection;
  Rect? get selectionAnchor => _selectionAnchor;
  bool isNavigationCurrent(ReaderNavigation source) =>
      !_disposed && identical(_navigation, source);
  void setSelection(String text, {Rect? anchor, ReaderNavigation? source}) {
    if (_disposed || (source != null && !isNavigationCurrent(source))) return;
    final safe =
        text.trim().isEmpty || anchor?.isFinite != true || anchor!.isEmpty
        ? null
        : anchor;
    if (text == _selection && safe == _selectionAnchor) return;
    _selection = text;
    _selectionAnchor = safe;
    _selectionRevision++;
    notifyListeners();
  }

  Future<void> dismissSelection() async {
    if (_disposed) return;
    final active = _navigation;
    setSelection('');
    marks?.select(null);
    if (active is ReaderSelectionNavigation && isNavigationCurrent(active)) {
      try {
        await active.clearSelection();
      } catch (_) {
        // The local toolbar is already dismissed; actual selection events
        // remain scoped to the current renderer.
      }
    }
  }

  String? get error => _error;
  bool _disposed = false;
  void attach(ReaderNavigation navigation) {
    if (_disposed) return;
    if (!identical(_navigation, navigation)) {
      _selection = '';
      _selectionAnchor = null;
      _selectionRevision++;
      marks?.select(null);
    }
    _navigation = navigation;
    notifyListeners();
  }

  // A renderer may report a boundary or ready-generation change without
  // moving the reading position. Stale surfaces cannot refresh active UI.
  void navigationChanged(ReaderNavigation navigation) {
    if (_disposed || !identical(_navigation, navigation)) return;
    notifyListeners();
  }

  void detach(ReaderNavigation navigation) {
    if (_disposed || !identical(_navigation, navigation)) return;
    _navigation = null;
    _selection = '';
    _selectionAnchor = null;
    _selectionRevision++;
    marks?.select(null);
    notifyListeners();
  }

  void setError(String? error) {
    if (_disposed || error == _error) return;
    _error = error;
    notifyListeners();
  }

  Future<void> setPosition(ReaderPosition p, {bool persist = true}) async {
    if (_disposed) return;
    final before = _position;
    final moved = persist && (
      p.page != before.page || p.cfi != before.cfi ||
      p.chapter != before.chapter ||
      (p.page == null && p.cfi == null &&
          (p.fraction - before.fraction).abs() > 0.000001)
    );
    _position = p;
    if (moved && (_selection.isNotEmpty || marks?.selected != null)) {
      // A genuine reading move ends the old selection; passive layout and
      // preview scrubbing do not. Clear locally synchronously, and let the
      // scoped renderer dismiss its real selection without blocking turns.
      unawaited(dismissSelection());
    }
    notifyListeners();
    if (persist) await onPosition(p);
  }

  Future<void> previous() async {
    final active = _navigation;
    if (_disposed ||
        active == null ||
        active is ReaderPagePreviewNavigation && active.canGoPrevious != true)
      return;
    await active.previous();
  }

  Future<void> next() async {
    final active = _navigation;
    if (_disposed ||
        active == null ||
        active is ReaderPagePreviewNavigation && active.canGoNext != true)
      return;
    await active.next();
  }

  Future<void> seek(double f) async {
    if (_disposed || !f.isFinite) return;
    await _navigation?.seek(f.clamp(0, 1).toDouble());
  }

  // Scrubbing a preview is read-only. Only the current renderer may return
  // its data or acknowledge a committed target after an asynchronous call.
  Future<LumaPagePreview?> previewEpub(int value) async {
    final active = _epubNavigation;
    if (_disposed || active?.epubLocation?.available(value) != true)
      return null;
    try {
      final result = await active!.previewEpub(value);
      return !_disposed && identical(_navigation, active) ? result : null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> gotoEpub(int value) async {
    final active = _epubNavigation;
    if (_disposed || active?.epubLocation?.available(value) != true)
      return false;
    try {
      final ok = await active!.gotoEpub(value);
      return ok && !_disposed && identical(_navigation, active);
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _navigation = null;
    marks?.dispose();
    super.dispose();
  }
}
