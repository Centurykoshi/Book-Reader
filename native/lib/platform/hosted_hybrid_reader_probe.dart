import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../core/book.dart';
import '../core/pdf_conversion_v6_receipts.dart';
import '../core/pdf_progressive_edition.dart';
import '../core/reader_session.dart';

/// Entirely separate hosted hybrid quality proof. This raw identity is an
/// authored fixture, never an arbitrary book. Production doesn't enter it.
class HostedHybridReaderProbe {
  static const rawId =
      'b6ff3605fac0fcf4888a723f482aacf8e381cb5726c12084d796527835d83df4';
  static const rawBytes = 161869, pages = 5;
  static const imageSha256 =
      '0bb2f00ea8b154db9b84fd0e8e7ccfb31c425e020a417b286b9cbecffaa6dc49';
  final ReaderSession session;
  final Directory cache;
  final bool Function() current;
  final Future<ReaderPosition?> Function() loadSaved;
  final File trace;
  int _stage = 0;
  bool _busy = false, _page2ImageVisible = false;
  String? _firstCfi, _page2Cfi;
  HostedHybridReaderProbe._(
    this.session,
    this.cache,
    this.current,
    this.loadSaved,
    this.trace,
  );

  static Future<HostedHybridReaderProbe?> prepare({
    required NativeBook book,
    required String ownerScope,
    required PdfProgressiveEdition edition,
    required ReaderSession session,
    required Directory cache,
    required bool Function() current,
    required Future<ReaderPosition?> Function() loadSaved,
  }) async {
    if (!nativePdfHybrid1Enabled ||
        edition != PdfProgressiveEdition.hybrid1 ||
        ownerScope != 'guest' ||
        !Platform.isWindows ||
        Platform.environment['GITHUB_ACTIONS'] != 'true' ||
        Platform.environment['LUMA_NATIVE_PDF_HYBRID1_SMOKE'] != rawId ||
        book.id != rawId ||
        book.bytes != rawBytes ||
        !current())
      return null;
    try {
      final raw = File(book.localPath);
      if (await raw.length() != rawBytes ||
          (await sha256.bind(raw.openRead()).first).toString() != rawId ||
          !current())
        return null;
      final trace = File(p.join(cache.path, 'hybrid-host-stage.jsonl'));
      await trace.create(exclusive: true);
      final probe = HostedHybridReaderProbe._(
        session,
        cache,
        current,
        loadSaved,
        trace,
      );
      probe._log('hybrid-host-start');
      return probe;
    } catch (_) {
      return null;
    }
  }

  void _log(String stage) {
    if (!current()) return;
    try {
      trace.writeAsStringSync(
        '${jsonEncode({'stage': stage})}\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {}
  }

  bool _valid(PdfV6Receipt receipt) =>
      current() &&
      receipt.edition == PdfProgressiveEdition.hybrid1 &&
      receipt.isFinal &&
      receipt.rawId == rawId &&
      receipt.sourceBytes == rawBytes &&
      receipt.output.ready == pages &&
      receipt.output.total == pages;

  void accepted(PdfV6Receipt receipt, ReaderPosition actual, bool moved) {
    if (_stage != 0 ||
        !_valid(receipt) ||
        moved ||
        actual.page != 1 ||
        actual.cfi == null)
      return;
    _firstCfi = actual.cfi;
    _stage = 1;
    _log('hybrid-initial-source-1-accepted');
    unawaited(() async {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (!current() || _stage != 1) return;
      if (!await session.gotoEpub(2)) _log('hybrid-source-2-command-rejected');
    }());
  }

  Future<bool> _saved(int page, String cfi) async {
    for (var i = 0; i < 60 && current(); i++) {
      final saved = await loadSaved();
      if (saved?.page == page &&
          saved?.cfi == cfi &&
          saved?.representation == PdfProgressiveEdition.hybrid1.variant &&
          session.position.page == page &&
          session.position.cfi == cfi)
        return true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  Future<void> painted(
    PdfV6Receipt receipt,
    int page,
    String cfi,
    String imageDigest,
    bool imageVisible,
    String? selectionCfi,
  ) async {
    if (_busy ||
        !_valid(receipt) ||
        imageDigest != imageSha256 ||
        session.position.page != page ||
        session.position.cfi != cfi)
      return;
    if (_stage == 1 && page == 2 && imageVisible && cfi != _firstCfi) {
      _busy = true;
      try {
        if (!await _saved(2, cfi)) return;
        _page2Cfi = cfi;
        _page2ImageVisible = imageVisible;
        _log('hybrid-page2-text-artwork-verified');
        final signal = File(p.join(cache.path, 'hybrid-page2-captured.flag'));
        var captured = false;
        for (var i = 0; i < 300 && current(); i++) {
          try {
            if (await FileSystemEntity.type(signal.path, followLinks: false) ==
                    FileSystemEntityType.file &&
                await signal.length() == 16 &&
                await signal.readAsString() == 'preview-captured') {
              captured = true;
              break;
            }
          } on FileSystemException {
            // Bounded retry if the operating system briefly denies a read.
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        if (!captured) {
          _log('hybrid-page2-capture-signal-unavailable');
          return;
        }
        _log('hybrid-page2-capture-signal-accepted');
        if (!current() ||
            session.position.page != 2 ||
            session.position.cfi != cfi) {
          _log('hybrid-page2-origin-changed');
          return;
        }
        _stage = 2;
      } finally {
        _busy = false;
      }
      if (_stage == 2 && current() && !await session.gotoEpub(3)) {
        _log('hybrid-source-3-command-rejected');
      }
    } else if (_stage == 2 &&
        page == 3 &&
        imageVisible &&
        cfi != _page2Cfi &&
        selectionCfi != null &&
        selectionCfi.startsWith('epubcfi(')) {
      _busy = true;
      try {
        if (!await _saved(3, cfi)) return;
        var selected = false;
        for (var i = 0; i < 50 && current(); i++) {
          final target = session.marks?.selected;
          if (session.selection == 'morning' &&
              target?.variant == PdfProgressiveEdition.hybrid1.variant &&
              target?.anchor['cfi'] == selectionCfi) {
            selected = true;
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        if (!selected ||
            !current() ||
            session.position.page != 3 ||
            session.position.cfi != cfi)
          return;
        final proof = File(p.join(cache.path, 'hybrid-host-proof.json'));
        final part = File('${proof.path}.part');
        if (await proof.exists() || await part.exists()) return;
        await part.create(exclusive: true);
        await part.writeAsString(
          jsonEncode({
            'schema': 1,
            'revision': receipt.edition.revision,
            'sourceId': rawId,
            'sourceBytes': rawBytes,
            'generation': receipt.generation,
            'totalSourcePages': pages,
            'finalSha256': receipt.sha256Hex,
            'initialSourcePageAccepted': 1,
            'page2TextPainted': true,
            'page2ArtworkDecoded': true,
            'page2ArtworkVisible': _page2ImageVisible,
            'page2ActualCfiSaved': true,
            'page3TextPainted': true,
            'page3ArtworkVisible': true,
            'page3ActualCfiSaved': true,
            'artworkRgbaSha256': imageSha256,
            'selectionBridgeCfiMatched': true,
            'mode': 'programmatic-native-host-hybrid-dom-range-not-os-input',
            'createdAtMs': DateTime.now().millisecondsSinceEpoch,
          }),
          flush: true,
        );
        if (!current() || await proof.exists()) return;
        await part.rename(proof.path);
        _stage = 3;
        _log('hybrid-page3-text-artwork-selection-saved');
      } finally {
        _busy = false;
      }
    }
  }
}
