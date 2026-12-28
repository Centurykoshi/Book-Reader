import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../core/book.dart';
import '../core/reader_session.dart';
import '../core/paper_turn_style.dart';
import 'hosted_reader_pointer_probe.dart';

/// Exact authored synthetic EPUB and disposable hosted guest only. Every
/// action uses a visible production widget hit-test, never a direct callback.
class HostedPaperReaderProbe {
  static const rawId = 'fa04cd2114ce18af17e7d8741ee9d32d6914cc6176abfb0052a2b20abf0decee';
  static const rawBytes = 49904;

  final ReaderSession session;
  final File raw;
  final bool Function() current;
  final PaperTurnStyle Function() style;
  final File receipt;
  int _count = 0;
  bool _watchStarted = false;

  HostedPaperReaderProbe._(this.session, this.raw, this.current, this.style, this.receipt);

  static bool allowedBook(NativeBook book) =>
      Platform.isWindows &&
      Platform.environment['GITHUB_ACTIONS'] == 'true' &&
      Platform.environment['LUMA_NATIVE_PAPER_SMOKE'] == rawId &&
      book.id == rawId && book.bytes == rawBytes &&
      book.format == BookFormat.epub;

  static bool _guest(ReaderSession session) =>
      session.marks?.isActive == true &&
      session.marks?.store.file.uri.path.endsWith('/marks-v1/guest/$rawId.json') == true;

  static Future<HostedPaperReaderProbe?> prepare(
    ReaderSession session,
    NativeBook book,
    bool Function() current,
    PaperTurnStyle Function() style,
  ) async {
    if (!allowedBook(book) || !allowedBook(session.book) || !_guest(session) || !current()) return null;
    try {
      final phase = Platform.environment['LUMA_NATIVE_PAPER_PHASE'];
      if (!const {'first','reopen','chrome','chrome-reopen'}.contains(phase)) return null;
      final raw = File(book.localPath);
      if (!raw.uri.path.endsWith('/books/$rawId.epub') ||
          await raw.length() != rawBytes ||
          (await sha256.bind(raw.openRead()).first).toString() != rawId ||
          !_guest(session) || !current()) return null;
      final receipt = File('${raw.path}.paper-$phase.jsonl');
      await receipt.create(exclusive: true);
      return HostedPaperReaderProbe._(session, raw, current, style, receipt);
    } catch (_) {
      return null;
    }
  }

  bool get active => current() && _guest(session);

  void log(Map<String, Object> event) {
    if (!active || _count >= 160) return;
    _count++;
    try {
      receipt.writeAsStringSync('${jsonEncode(event)}\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  void ready() {
    if (!active || _watchStarted) return;
    _watchStarted = true;
    log({'stage':'ready','style':style().name});
    unawaited(_watch());
  }

  Future<void> _watch() async {
    final phase = Platform.environment['LUMA_NATIVE_PAPER_PHASE'];
    final commands = switch (phase) {
      'first' => const ['right', 'left', 'smooth', 'right', 'left', 'right', 'left'],
      'reopen' => const ['right', 'left', 'classic', 'right', 'left'],
      'chrome' => const ['dark', 'light', 'close'],
      _ => const <String>[],
    };
    for (var i = 0; i < commands.length && active; i++) {
      final command = commands[i];
      final file = File('${receipt.path}.${i+1}.flag');
      var accepted = false;
      var osAcknowledgement = false;
      for (var wait = 0; wait < 300 && active; wait++) {
        try {
          if (await FileSystemEntity.type(file.path, followLinks: false) ==
                  FileSystemEntityType.file &&
              await file.length() <= 8) {
            final payload = await file.readAsString();
            if (!active) return;
            osAcknowledgement = (command == 'right' || command == 'left') &&
                payload == 'os-$command';
            if (payload == command || osAcknowledgement) {
              accepted = true;
              break;
            }
          }
        } on FileSystemException {
          // Temporary Windows sharing violation: wait for atomic publication.
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!accepted || !active) return;
      if (osAcknowledgement) {
        // Only the harness acknowledges an already verified actual OS turn.
        // No pointer or key event is generated for this step.
        log({'stage':'os-ack','step':i+1,'action':command});
        continue;
      }
      bool live() => active;
      Future<bool> tap(String key) => tapHostedReaderNavigation(
        key, book: session.book, current: live,
      );
      var ok = false;
      if (command == 'classic' || command == 'smooth') {
        ok = await tap('luma-appearance-quick') &&
            await tap('luma-paper-turn-$command');
        for (var wait = 0; wait < 40 && active && style().name != command; wait++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        ok = ok && active && style().name == command &&
            await tap('luma-appearance-quick-close');
      } else if (phase == 'chrome') {
        if (command == 'dark') {
          ok = await tap('luma-appearance-quick') && await tap('luma-appearance-theme-dark');
        } else if (command == 'light') {
          // The live Quick Appearance popup stays open after the first preset.
          ok = await tap('luma-appearance-theme-light');
        } else if (command == 'close') {
          ok = await tap('luma-appearance-quick-close');
        }
      } else {
        ok = await tap(command == 'right' ? 'luma-reader-next' : 'luma-reader-previous');
      }
      log({'stage':'control','step':i+1,'action':command,'hitTested':ok,'style':style().name});
      if (!ok) return;
    }
  }
}
