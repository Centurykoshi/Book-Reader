import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../core/book.dart';
import '../core/pdf_conversion_v6_receipts.dart';
import '../core/pdf_progressive_edition.dart';
import '../core/reader_session.dart';
import 'hosted_reader_pointer_probe.dart';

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

  static const _pink = 0xfff5b8ce;
  static const _pinkHex = '#f5b8ce';

  bool _at(int page, String cfi) =>
      current() && session.position.page == page &&
      session.position.cfi == cfi;

  bool _selected(String positionCfi, String selectionCfi) =>
      _at(3, positionCfi) && session.selection == 'morning' &&
      session.marks?.selected?.variant == PdfProgressiveEdition.hybrid1.variant &&
      session.marks?.selected?.anchor['cfi'] == selectionCfi;

  Future<bool> _tap(String key) => tapHostedReaderNavigation(
    key, book: session.book, current: current,
  );

  Future<Widget?> _control(String key, {bool Function(Widget)? accept}) =>
      findHostedReaderControl(
        key, book: session.book, current: current, accept: accept,
      );

  bool _visible(String key) => hostedHybridControlVisible(
    key, book: session.book, current: current,
  );

  static String? _text(Widget widget) {
    final child = widget is TextButton ? widget.child : widget;
    return child is Text ? child.data : null;
  }

  Future<Map<String, dynamic>?> _readGuestFile(String name) async {
    final marks = session.marks;
    if (!current() || marks == null || !marks.isActive ||
        marks.store.bookId != rawId ||
        p.basename(marks.store.file.path) != '$rawId.json' ||
        p.basename(marks.store.file.parent.path) != 'guest' ||
        p.basename(marks.store.file.parent.parent.path) != 'marks-v1') {
      return null;
    }
    final root = marks.store.file.parent.parent.parent;
    final file = File(p.join(root.path, name));
    try {
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) return null;
      final bytes = await file.length();
      if (bytes < 2 || bytes > 1048576) return null;
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      // LocalJson's atomic replacement can briefly leave the path absent.
      return null;
    }
  }

  Future<bool> _choosePink(String cfi) async {
    if (!_at(2, cfi) || !await _tap('luma-highlight-color') ||
        !await _tap('luma-highlight-color-pink')) return false;
    for (var i = 0; i < 50 && _at(2, cfi); i++) {
      final appearance = await _readGuestFile('appearance-v1.json');
      if (appearance?['highlight'] == _pink &&
          !_visible('luma-highlight-color-pink')) return true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  Future<String?> _inlineMeaning(String cfi, String selectionCfi) async {
    // No action opens Dictionary here: auto lookup must expose the actual
    // inline card after the unchanged normal bridge selection settles.
    final card = await _control('luma-inline-dictionary-card');
    final heading = await _control(
      'luma-inline-dictionary-heading',
      accept: (widget) => _text(widget)?.toLowerCase().contains('morning') == true,
    );
    final more = await _control(
      'luma-inline-dictionary-more',
      accept: (widget) => widget is TextButton && widget.onPressed != null &&
          _text(widget) == 'More',
    );
    final save = await _control(
      'luma-inline-dictionary-save',
      accept: (widget) => widget is TextButton && widget.onPressed != null &&
          _text(widget) == 'Save',
    );
    // Acquire the definition only after usable Save and More appear. A
    // previously captured loading placeholder is not a dictionary meaning.
    final meaning = await _control(
      'luma-inline-dictionary-meaning',
      accept: (widget) {
        final value = _text(widget)?.trim().toLowerCase();
        return value != null && value.isNotEmpty &&
            !value.startsWith('looking up') &&
            !value.startsWith('no offline match') &&
            !value.startsWith('could not load');
      },
    );
    return card != null && heading != null && meaning != null &&
        more != null && save != null && _selected(cfi, selectionCfi)
        ? _text(meaning) : null;
  }

  Future<bool> _waitPage3Capture(String cfi, String selectionCfi) async {
    final signal = File(p.join(cache.path, 'hybrid-page3-captured.flag'));
    for (var i = 0; i < 300 && _selected(cfi, selectionCfi); i++) {
      try {
        if (await FileSystemEntity.type(signal.path, followLinks: false) ==
             FileSystemEntityType.file &&
            await signal.length() == 16 &&
            await signal.readAsString() == 'preview-captured') {
          return _visible('luma-inline-dictionary-card');
        }
      } on FileSystemException {
        // Bounded retry while the capture process publishes its complete flag.
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  Future<bool> _savedMeaning(String firstMeaning) async {
    for (var i = 0; i < 50 && current(); i++) {
      final saved = await _readGuestFile('vocabulary-v1.json');
      final meanings = saved?['meanings'];
      if (saved?['version'] == 1 && meanings is List) {
        final morning = meanings.whereType<Map>().where(
          (row) => row['term'] == 'morning',
        ).toList();
        if (morning.length == 1) {
          final definition = morning.single['definition'];
          if (definition is String && definition.isNotEmpty &&
              morning.single['source'] == 'WordNet 3.0' &&
              firstMeaning.contains(definition)) return true;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  Future<bool> _savedMark(String selectionCfi) async {
    final marks = session.marks;
    if (marks == null || !marks.isActive) return false;
    for (var i = 0; i < 50 && current(); i++) {
      final matching = (await marks.store.listAll()).where(
        (row) => row.target.variant == PdfProgressiveEdition.hybrid1.variant &&
            row.target.anchor['cfi'] == selectionCfi,
      ).toList();
      if (matching.length == 1 && matching.single.highlight &&
          matching.single.color == _pinkHex &&
          matching.single.target.excerpt == 'morning') return true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  Future<bool> _exerciseInlineActions(
    PdfV6Receipt receipt, String cfi, String selectionCfi, String firstMeaning,
  ) async {
    if (!await _waitPage3Capture(cfi, selectionCfi) ||
        !_selected(cfi, selectionCfi)) return false;
    _log('hybrid-inline-dictionary-captured');
    if (!await _tap('luma-inline-dictionary-more') ||
        await _control('luma-inline-dictionary-more',
          accept: (widget) => _text(widget) == 'Less') == null ||
        !_selected(cfi, selectionCfi)) return false;
    if (!await _tap('luma-inline-dictionary-more') ||
        await _control('luma-inline-dictionary-more',
          accept: (widget) => _text(widget) == 'More') == null ||
        !_selected(cfi, selectionCfi)) return false;
    _log('hybrid-inline-dictionary-more-verified');
    if (!await _tap('luma-inline-dictionary-save') ||
        await _control('luma-inline-dictionary-save',
          accept: (widget) => _text(widget) == 'Saved') == null ||
        !await _savedMeaning(firstMeaning) ||
        !_selected(cfi, selectionCfi)) return false;
    _log('hybrid-inline-dictionary-saved');
    if (!await _tap('luma-selection-highlight') ||
        !await _savedMark(selectionCfi) ||
        !_selected(cfi, selectionCfi)) return false;
    _log('hybrid-inline-highlight-saved');
    if (!await _tap('luma-inline-dictionary-close')) return false;
    // Wait longer than the actual automatic lookup debounce; a stale request
    // must not re-open the dismissed card or restore its old mark target.
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    if (!_at(3, cfi) || session.selection.isNotEmpty ||
        session.marks?.selected != null ||
        _visible('luma-inline-dictionary-card') ||
        _visible('luma-selection-actions') ||
        !await _savedMeaning(firstMeaning) ||
        !await _savedMark(selectionCfi) ||
        !await _saved(3, cfi)) return false;
    final proof = File(p.join(cache.path, 'hybrid-inline-actions-proof.json'));
    final part = File('${proof.path}.part');
    if (!current() || await proof.exists() || await part.exists()) return false;
    await part.create(exclusive: true);
    await part.writeAsString(jsonEncode({
      'schema': 1,
      'sourceId': rawId,
      'revision': receipt.edition.revision,
      'generation': receipt.generation,
      'autoInlineDefinitionVisible': true,
      'moreLessHitTested': true,
      'saveHitTestedAndPersisted': true,
      'highlightHitTestedAndCfiColorPersisted': true,
      'selectedColor': _pinkHex,
      'dismissalStable': true,
      'sourcePage3CfiPreserved': true,
      'mode': 'synthetic-dom-range-real-flutter-control-hit-tests-not-os-input',
      'createdAtMs': DateTime.now().millisecondsSinceEpoch,
    }), flush: true);
    if (!current() || await proof.exists()) return false;
    await part.rename(proof.path);
    _log('hybrid-inline-actions-verified');
    return true;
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
        if (!await _choosePink(cfi)) {
          _log('hybrid-inline-actions-failed');
          return;
        }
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
        final meaning = await _inlineMeaning(cfi, selectionCfi);
        if (meaning == null) {
          _log('hybrid-inline-actions-failed');
          return;
        }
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
        try {
          if (!await _exerciseInlineActions(receipt, cfi, selectionCfi, meaning)) {
            _log('hybrid-inline-actions-failed');
          }
        } catch (_) {
          _log('hybrid-inline-actions-failed');
        }
      } finally {
        _busy = false;
      }
    }
  }
}
