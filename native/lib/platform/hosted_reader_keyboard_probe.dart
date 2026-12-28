import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/reader_session.dart';

/// Only the exact self-authored direct EPUB in the disposable Windows GHA
/// guest profile. The caller has already verified its SHA-256 and exact bytes.
/// A bounded test signal uses Flutter's ordinary HardwareKeyboard dispatch,
/// never a direct navigation callback or a fabricated renderer position.
class HostedReaderKeyboardProbe {
  static const rawId =
      'e72eeda32d6026a81fe1b79f4a2c08785f6ffe47f9e45015496c25c52e9ef443';
  final ReaderSession session;
  final File raw;
  final bool Function() current;
  final void Function(Map<String, Object>) log;
  int? _chapter;
  String? _cfi;
  final _watched = <int>{};

  HostedReaderKeyboardProbe._(this.session, this.raw, this.current, this.log);

  static HostedReaderKeyboardProbe? prepare(
    ReaderSession session,
    File raw,
    bool Function() current,
    void Function(Map<String, Object>) log,
  ) {
    if (!Platform.isWindows ||
        Platform.environment['GITHUB_ACTIONS'] != 'true' ||
        Platform.environment['LUMA_NATIVE_EPUB_FOCUS_SMOKE'] != rawId ||
        session.book.id != rawId ||
        session.book.bytes != 1817 ||
        !raw.uri.path.endsWith('/books/$rawId.epub') ||
        !current() ||
        !_guest(session)) return null;
    return HostedReaderKeyboardProbe._(session, raw, current, log);
  }

  static bool _guest(ReaderSession session) =>
      session.marks?.isActive == true &&
      session.marks?.store.file.uri.path.endsWith('/marks-v1/guest/$rawId.json') == true;

  void painted(int chapter, String cfi) {
    if (!current() || !_guest(session) || ![1, 2].contains(chapter)) return;
    _chapter = chapter;
    _cfi = cfi;
    if (!_watched.add(chapter)) return;
    unawaited(_watch(chapter));
  }

  Future<void> _watch(int chapter) async {
    final right = chapter == 1;
    final direction = right ? 'right' : 'left';
    final expected = 'dispatch-arrow-$direction';
    final file = File('${raw.path}.host-key-$direction.flag');
    bool valid() =>
        current() && _guest(session) && _chapter == chapter;
    for (var i = 0; i < 450 && valid(); i++) {
      try {
        if (await FileSystemEntity.type(file.path, followLinks: false) ==
                FileSystemEntityType.file &&
            await file.length() == expected.length &&
            await file.readAsString() == expected &&
            valid() &&
            session.position.cfi == _cfi) {
          final focus = FocusManager.instance.primaryFocus;
          final keyboard = HardwareKeyboard.instance;
          final eligible = focus != null &&
              (focus.debugLabel == 'Reading keyboard' ||
                  focus.ancestors.any((node) => node.debugLabel == 'Reading keyboard')) &&
              keyboard.logicalKeysPressed.isEmpty;
          if (!eligible) {
            log({'stage': 'flutter-key', 'direction': direction, 'handled': false});
            return;
          }
          final physical = right
              ? PhysicalKeyboardKey.arrowRight : PhysicalKeyboardKey.arrowLeft;
          final logical = right
              ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft;
          final timestamp = Duration(milliseconds: DateTime.now().millisecondsSinceEpoch);
          // Pinned Flutter 3.50 still registers FocusManager in the
          // existing global key-message bridge, not HardwareKeyboard's
          // handlers alone. Dispatch the same focused KeyMessage after
          // updating regular pressed-key state. This synthetic fallback is
          // not a Windows platform event and never invokes a node/action.
          // ignore: deprecated_member_use
          final dispatch = ServicesBinding.instance.keyEventManager.keyMessageHandler;
          if (dispatch == null) {
            log({'stage': 'flutter-key', 'direction': direction, 'handled': false});
            return;
          }
          final down = KeyDownEvent(
            physicalKey: physical, logicalKey: logical, timeStamp: timestamp,
          );
          final up = KeyUpEvent(
            physicalKey: physical, logicalKey: logical,
            timeStamp: timestamp + const Duration(milliseconds: 1),
          );
          var handled = false;
          keyboard.handleKeyEvent(down);
          try {
            // ignore: deprecated_member_use
            handled = dispatch(KeyMessage([down], null));
          } finally {
            keyboard.handleKeyEvent(up);
            // ignore: deprecated_member_use
            dispatch(KeyMessage([up], null));
          }
          log({'stage': 'flutter-key', 'direction': direction, 'handled': handled});
          return;
        }
      } on FileSystemException {
        // A transient sharing error is not a dispatch or a successful proof.
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}
