import 'package:flutter/foundation.dart';

import 'book.dart';
import '../marks/mark_session.dart';

abstract interface class ReaderNavigation {
  Future<void> previous();
  Future<void> next();
  Future<void> seek(double fraction);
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
  String? _error;
  String _selection = '';
  String get selection => _selection;
  void setSelection(String text) {
    if (_disposed || text == _selection) return;
    _selection = text;
    notifyListeners();
  }

  String? get error => _error;
  bool _disposed = false;
  void attach(ReaderNavigation navigation) {
    if (_disposed) return;
    _navigation = navigation;
    notifyListeners();
  }

  void detach(ReaderNavigation navigation) {
    if (_disposed || !identical(_navigation, navigation)) return;
    _navigation = null;
    notifyListeners();
  }

  void setError(String? error) {
    if (_disposed || error == _error) return;
    _error = error;
    notifyListeners();
  }

  Future<void> setPosition(ReaderPosition p, {bool persist = true}) async {
    if (_disposed) return;
    _position = p;
    notifyListeners();
    if (persist) await onPosition(p);
  }

  Future<void> previous() async => await _navigation?.previous();
  Future<void> next() async => await _navigation?.next();
  Future<void> seek(double f) async =>
      await _navigation?.seek(f.clamp(0, 1).toDouble());
  @override
  void dispose() {
    _disposed = true;
    _navigation = null;
    marks?.dispose();
    super.dispose();
  }
}
