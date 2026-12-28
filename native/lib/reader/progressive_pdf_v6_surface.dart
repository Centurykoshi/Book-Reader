import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../core/appearance.dart';
import '../core/book.dart';
import '../core/local_json.dart';
import '../core/pdf_conversion_v6_receipts.dart';
import '../core/reader_session.dart';
import '../renderers/pdf_conversion_v6_view.dart';
import '../ui/luma_conversion_loading.dart';
import '../platform/hosted_reader_pointer_probe.dart';
import 'epub_surface.dart';

const nativePdfV6Variant = 'reflow-$pdfV6Revision';
const nativePdfV6PreviewEnabled = bool.fromEnvironment('LUMA_PDF_V6_PREVIEW');

bool _validCfi(String? cfi) =>
    cfi != null &&
    cfi.length <= 4096 &&
    cfi.startsWith('epubcfi(') &&
    cfi.endsWith(')') &&
    !cfi.contains(RegExp(r'[\x00-\x1f]'));

/// An original PDF page is portable within the verified original bytes.
/// Old converted editions may provide a fraction, but never a reusable CFI,
/// EPUB page, chapter, or within-page offset. This seed is read-only intent;
/// it is not a reading-position receipt and must not reach the sidecar.
ReaderPosition? pdfV6PortableSeed(
  ReaderPosition? value, {
  required String sourceVariant,
}) {
  if (value == null) return null;
  final source = sourceVariant == 'pdf' || sourceVariant == nativePdfV6Variant;
  final page = source && value.page != null && value.page! > 0
      ? value.page
      : null;
  final total =
      page != null && value.pageCount != null && value.pageCount! >= page
      ? value.pageCount
      : null;
  final fraction = value.fraction.isFinite
      ? value.fraction.clamp(0, 1).toDouble()
      : 0.0;
  if (page == null && fraction == 0) return null;
  return ReaderPosition(
    representation: nativePdfV6Variant,
    page: page,
    pageCount: total,
    fraction: fraction,
  );
}

/// Only a validated receipt determines actual source page count. A missing
/// wire count is normal; a mismatched count must not project an exact page.
ReaderPosition? pdfV6AnchorForTotal(ReaderPosition? seed, int total) {
  if (seed == null ||
      seed.representation != nativePdfV6Variant ||
      total < 1 ||
      total > 8000)
    return null;
  final page =
      seed.page != null &&
          seed.page! >= 1 &&
          seed.page! <= total &&
          (seed.pageCount == null || seed.pageCount == total)
      ? seed.page!
      : (1 + seed.fraction.clamp(0, 1) * (total - 1)).round();
  return ReaderPosition(
    representation: nativePdfV6Variant,
    page: page,
    pageCount: total,
    fraction: total == 1 ? 1 : (page - 1) / (total - 1),
  );
}

/// Local-only, owner/source/revision-specific v6 progress. The original
/// library-v1 PDF position and any existing v3 EPUB CFI stay untouched.
class PdfV6PositionStore {
  final PdfV6ReceiptStore store;
  final bool Function() isCurrentOwner;
  Future<void> _saveTail = Future.value();
  late final LocalJson _disk = LocalJson(
    File(p.join(store.cache.path, 'reader-position-v1.json')),
  );
  PdfV6PositionStore(this.store, this.isCurrentOwner);

  ReaderPosition? _validate(Object? raw) {
    if (raw is! Map) return null;
    try {
      final pos = ReaderPosition.fromJson(Map<String, dynamic>.from(raw));
      if (pos.representation != nativePdfV6Variant ||
          !_validCfi(pos.cfi) ||
          pos.page == null ||
          pos.pageCount == null ||
          pos.page! < 1 ||
          pos.page! > pos.pageCount! ||
          pos.pageCount! > 8000)
        return null;
      return pos;
    } catch (_) {
      return null;
    }
  }

  Future<ReaderPosition?> load() async {
    if (!isCurrentOwner()) return null;
    try {
      final v = await _disk.read();
      if (!isCurrentOwner() ||
          v['schema'] != 1 ||
          v['sourceId'] != store.rawId ||
          v['sourceBytes'] != store.sourceBytes ||
          v['revision'] != pdfV6Revision ||
          v['ownerDigest'] != store.ownerDigest)
        return null;
      return _validate(v['position']);
    } catch (_) {
      return null;
    }
  }

  Future<bool> save(ReaderPosition value, PdfV6Receipt receipt) {
    final task = _saveTail.then((_) async {
      if (!isCurrentOwner() ||
          receipt.rawId != store.rawId ||
          receipt.ownerDigest != store.ownerDigest ||
          receipt.sourceBytes != store.sourceBytes ||
          _validate(value.toJson()) == null ||
          value.page! > receipt.output.ready ||
          value.pageCount != receipt.output.total)
        return false;
      // Recheck epoch inside this serial queue, just before the actual write.
      await _disk.write({
        'schema': 1,
        'sourceId': store.rawId,
        'sourceBytes': store.sourceBytes,
        'ownerDigest': store.ownerDigest,
        'revision': pdfV6Revision,
        'generation': receipt.generation,
        'position': value.toJson(),
      });
      return isCurrentOwner();
    });
    _saveTail = task.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return task;
  }
}

/// v6 only. Conversion and reading share a route but not a WebView:
/// immutable, validated EPUB checkpoints can be read during local conversion.
/// The v3 path and raw PDF library row remain independent.
class NativeProgressivePdfV6Surface extends StatefulWidget {
  final NativeBook book;
  final ReaderSession session;
  final ReaderAppearance appearance;
  final Directory cacheRoot;
  final String ownerScope;
  final bool Function() isCurrentOwner;
  final EpubPositionSink onPosition;
  final Future<void> Function(ReaderPosition)? onSavedPosition;
  final int? remoteSupersedesLocalPage;
  final void Function(int ready, int total) onDisplayed;
  final void Function(bool canPrev, bool canNext) onNavigationAvailability;
  final void Function(String reason, ReaderPosition? anchor) onOriginal;
  const NativeProgressivePdfV6Surface({
    super.key,
    required this.book,
    required this.session,
    required this.appearance,
    required this.cacheRoot,
    required this.ownerScope,
    required this.isCurrentOwner,
    required this.onPosition,
    this.onSavedPosition,
    this.remoteSupersedesLocalPage,
    required this.onDisplayed,
    required this.onNavigationAvailability,
    required this.onOriginal,
  });

  @override
  State<NativeProgressivePdfV6Surface> createState() =>
      _NativeProgressivePdfV6SurfaceState();
}

class _NativeProgressivePdfV6SurfaceState
    extends State<NativeProgressivePdfV6Surface> {
  final _token = List.generate(
    16,
    (_) => Random.secure().nextInt(256),
  ).map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  PdfV6ReceiptStore? _store;
  PdfV6PositionStore? _positions;
  PdfV6Receipt? _latest, _display, _previous;
  final _pins = <String>{};
  bool _readerFailed = false;
  ReaderPosition? _saved, _visible, _initial, _unaccepted;
  static const _hostResumePage = 17;
  static const _hostRaw =
      '80f57df4337640c7705e10c6bd77b570939e0064d437f31b68a141a58f60adff';
  bool _hostSmoke = false, _hostBusy = false;
  int _hostStage = 0;
  int _reopenEpoch = 0;
  String? _hostPage25Cfi, _hostCheckpointDigest, _lastMovedCfi;
  String? _hostInitialCfi, _hostLastPaintCfi;
  int? _hostLastPaintPage;
  bool _hostNextPointerPainted = false, _hostPreviousPointerRestored = false;
  bool _hostPreviewNoMove = false, _hostPreviewGoPainted = false;
  int? _hostPreviewTarget;
  bool _hostPreviewScreenshot = false;
  final _hostTurnTimer = Stopwatch();
  int? _hostNextPaintMs, _hostPreviousPaintMs;
  File? _hostTrace, _prepareTrace;
  int _prepareTraceCount = 0;
  static const _prepareStages = {
    'prepare-validate',
    'prepare-source-type',
    'prepare-source-hash',
    'prepare-root',
    'prepare-base',
    'prepare-cache',
    'prepare-lock-open',
    'prepare-lock-acquire',
    'prepare-source-open',
    'prepare-cleanup',
    'prepare-recover',
    'prepare-ready',
    'prepare-position',
    'prepare-host-ready',
  };
  bool _converting = false,
      _readerReady = false,
      _paused = false,
      _closing = false;
  String _status = 'Preparing your local EPUB reading copy…';

  bool get _active =>
      mounted &&
      !_closing &&
      widget.isCurrentOwner() &&
      widget.book.id == widget.session.book.id &&
      widget.book.format == BookFormat.pdf &&
      widget.session.book.format == BookFormat.pdf;

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    // This is created before any derived cache operations. It is available only
    // for the exact synthetic fixture in a disposable Windows CI guest.
    await _startPrepareTrace();
    try {
      final store = await PdfV6ReceiptStore.prepare(
        root: widget.cacheRoot,
        source: File(widget.book.localPath),
        ownerScope: widget.ownerScope,
        rawId: widget.book.id,
        sourceBytes: widget.book.bytes,
        token: _token,
        isCurrentOwner: () => _active,
        onPrepareStage: _prepareTrace == null ? null : _prepareStage,
      );
      if (!_active) {
        await store.close();
        return;
      }
      _store = store;
      _prepareStage('prepare-position');
      _positions = PdfV6PositionStore(store, () => _active);
      _saved = await _positions!.load();
      await _prepareHostSmoke(store);
      _prepareStage('prepare-host-ready');
      if (!_active) {
        await store.close();
        return;
      }
      setState(() {
        _latest = store.latest;
        _converting = store.latest?.isFinal != true;
        _status = _converting
            ? 'Converting PDF locally…'
            : 'Local EPUB reading copy is ready.';
      });
      final existing = store.latest;
      if (existing != null) _accept(existing);
      if (_hostSmoke && _display == null) {
        unawaited(() async {
          final mark = await findHostedReaderControl(
            'luma-conversion-leaf-frame',
            book: widget.book,
            current: () => _active && _hostSmoke && _display == null,
          );
          if (mark != null && _active && _display == null) {
            _hostLog('loading-widget-visible');
          }
        }());
      }
    } catch (e) {
      _prepareError(e);
      if (_active)
        widget.onOriginal(
          'The local reading copy could not be prepared. The original PDF is available.',
          _originalAnchor(),
        );
    }
  }

  ReaderPosition? _originalAnchor() {
    final position = _unaccepted != null
        ? _initial
        : (_visible ??
              (_latest == null ? _saved : _resumeCandidate(_latest!)) ??
              widget.book.position);
    final total = _latest?.output.total ?? position?.pageCount;
    if (position == null) return null;
    if (total != null &&
        position.page != null &&
        position.page! >= 1 &&
        position.page! <= total &&
        position.pageCount == total)
      return position;
    return total == null ? position : pdfV6AnchorForTotal(position, total);
  }

  Future<void> _startPrepareTrace() async {
    if (!nativePdfV6PreviewEnabled ||
        !Platform.isWindows ||
        Platform.environment['GITHUB_ACTIONS'] != 'true' ||
        Platform.environment['LUMA_NATIVE_PDF_V6_SMOKE'] != _hostRaw ||
        widget.ownerScope != 'guest' ||
        widget.book.id != _hostRaw ||
        widget.book.bytes != 20704 ||
        widget.book.position?.page != _hostResumePage ||
        widget.book.position?.cfi != null ||
        !_active)
      return;
    try {
      final raw = File(widget.book.localPath);
      if (await raw.length() != 20704 ||
          (await sha256.bind(raw.openRead()).first).toString() != _hostRaw ||
          !_active)
        return;
      final trace = File(
        p.join(widget.cacheRoot.path, 'v6-host-prepare.jsonl'),
      );
      await trace.create(exclusive: true);
      if (_active) _prepareTrace = trace;
    } catch (_) {}
  }

  void _writePrepareTrace(Map<String, Object> row) {
    final trace = _prepareTrace;
    if (trace == null || _prepareTraceCount >= 24 || !_active) return;
    _prepareTraceCount++;
    try {
      trace.writeAsStringSync(
        '${jsonEncode(row)}\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {}
  }

  void _prepareStage(String stage) {
    if (_prepareStages.contains(stage)) _writePrepareTrace({'stage': stage});
  }

  void _prepareError(Object error) {
    if (_prepareTrace == null) return;
    final code = error is FileSystemException ? error.osError?.errorCode : null;
    final category = error is FileSystemException
        ? 'filesystem'
        : error is FormatException
        ? 'format'
        : error is StateError
        ? 'state'
        : 'other';
    _writePrepareTrace({
      'stage': 'prepare-error',
      'category': category,
      'code': code != null && code >= 0 && code <= 65535 ? code : 0,
    });
  }

  Future<void> _prepareHostSmoke(PdfV6ReceiptStore store) async {
    if (!nativePdfV6PreviewEnabled ||
        !Platform.isWindows ||
        Platform.environment['GITHUB_ACTIONS'] != 'true' ||
        Platform.environment['LUMA_NATIVE_PDF_V6_SMOKE'] != _hostRaw ||
        widget.ownerScope != 'guest' ||
        widget.book.id != _hostRaw ||
        widget.book.bytes != 20704 ||
        store.rawId != _hostRaw ||
        store.latest != null)
      return;
    try {
      final raw = File(widget.book.localPath);
      if (await raw.length() != 20704 ||
          (await sha256.bind(raw.openRead()).first).toString() != _hostRaw)
        return;
      final trace = File(p.join(store.cache.path, 'v6-host-stage.jsonl'));
      final proof = File(p.join(store.cache.path, 'v6-host-proof.json'));
      if (await proof.exists()) return;
      await trace.create(exclusive: true);
      if (!_active) return;
      _hostTrace = trace;
      _hostSmoke = true;
      _hostLog('host-start');
    } catch (_) {}
  }

  void _hostLog(String stage) {
    if (!_hostSmoke || _hostTrace == null) return;
    // Only this exact synthetic fixture; fixed stage labels, no CFI/path/text.
    try {
      _hostTrace!.writeAsStringSync(
        '${jsonEncode({'stage': stage})}\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {}
  }

  void _hostTapNavigation(String key, int expectedStage) {
    unawaited(() async {
      final ok = await tapHostedReaderNavigation(
        key,
        book: widget.book,
        current: () => _active && _hostSmoke && _hostStage == expectedStage,
        onPointerUp: () => _hostTurnTimer
          ..reset()
          ..start(),
      );
      if (!ok && _active && _hostSmoke && _hostStage == expectedStage)
        _hostLog(
          key == 'luma-reader-next'
              ? 'next-widget-hit-test-unavailable'
              : 'previous-widget-hit-test-unavailable',
        );
    }());
  }

  Future<void> _hostPreviewFlow() async {
    bool current() => _active && _hostSmoke && _hostStage == 12;
    final initial = _hostInitialCfi;
    if (!current() || initial == null) return;
    if (!await tapHostedReaderNavigation(
      'luma-reader-position',
      book: widget.book,
      current: current,
    ))
      return;
    final before = await findHostedReaderControl(
      'luma-page-preview-slider',
      book: widget.book,
      current: current,
      accept: (w) => w is Slider && w.onChanged != null,
    );
    if (before is! Slider || before.value.round() != _hostResumePage) return;
    if (!await tapHostedReaderNavigation(
      'luma-page-preview-slider',
      book: widget.book,
      current: current,
    ))
      return;
    final changed = await findHostedReaderControl(
      'luma-page-preview-slider',
      book: widget.book,
      current: current,
      accept: (w) => w is Slider && w.value.round() != _hostResumePage,
    );
    if (changed is! Slider) return;
    final target = changed.value.round();
    if (target < 1 || target > 30 || !current()) return;
    final ready = await findHostedReaderControl(
      'luma-page-preview-ready',
      book: widget.book,
      current: current,
    );
    if (ready == null ||
        !current() ||
        _visible?.cfi != initial ||
        _visible?.page != _hostResumePage ||
        widget.session.position.cfi != initial ||
        !await _hostSaved(_hostResumePage, initial))
      return;
    _hostPreviewNoMove = true;
    _hostPreviewTarget = target;
    _hostLog('preview-card-ready-no-move');

    // The Windows harness captures the actual owned app window now, then
    // creates this exact bounded sentinel. No clipboard or arbitrary paths.
    final signal = File(
      p.join(_store!.cache.path, 'v6-host-preview-captured.flag'),
    );
    for (var i = 0; i < 300 && current(); i++) {
      if (await FileSystemEntity.type(signal.path, followLinks: false) ==
              FileSystemEntityType.file &&
          await signal.length() == 16 &&
          await signal.readAsString() == 'preview-captured') {
        _hostPreviewScreenshot = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!_hostPreviewScreenshot ||
        !current() ||
        _visible?.cfi != initial ||
        _visible?.page != _hostResumePage)
      return;
    _hostStage = 13;
    await tapHostedReaderNavigation(
      'luma-page-preview-go',
      book: widget.book,
      current: () => _active && _hostSmoke && _hostStage == 13,
    );
  }

  void _hostSeek(int page) {
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 150), () async {
        if (_active && _hostSmoke && widget.session.canNavigate) {
          // Normal reader session command, not injected JS or manufactured CFI.
          await widget.session.seek((page - .5) / 31);
        }
      }),
    );
  }

  Future<bool> _hostSaved(int page, String cfi) async {
    for (var i = 0; i < 50 && _active; i++) {
      final saved = await _positions?.load();
      if (saved?.page == page && saved?.cfi == cfi) return true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  void _hostAdvanceFinal() {
    final finalReceipt = _latest;
    if (!_hostSmoke ||
        _hostStage != 2 ||
        !_active ||
        !_readerReady ||
        finalReceipt == null ||
        !finalReceipt.isFinal ||
        finalReceipt.output.ready != 31)
      return;
    _hostStage = 3;
    _hostLog('normal-display-final');
    _showGeneration(finalReceipt);
  }

  Future<void> _hostWaitInitialVisible() async {
    // Opening the accepted first copy changes the shelf's width. Wait for an
    // actual settled paint in the resized reader before capturing the CFI
    // used by the Next/Previous test (never treat a layout change as a turn).
    String? stable;
    for (var i = 0; i < 24 && _active && _hostSmoke && _hostStage == 9; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (_visible?.page != _hostResumePage ||
          _hostLastPaintPage != _hostResumePage ||
          _visible?.cfi != _hostLastPaintCfi ||
          _hostLastPaintCfi == null) {
        stable = null;
        continue;
      }
      if (stable == _hostLastPaintCfi) {
        _hostInitialCfi = stable;
        _hostStage = 10;
        _hostLog('checkpoint-30-painted');
        _hostTapNavigation('luma-reader-next', 10);
        return;
      }
      stable = _hostLastPaintCfi;
    }
  }

  void _hostPaint(PdfV6Receipt receipt, int page, String cfi) {
    if (!_hostSmoke ||
        !_active ||
        _hostBusy ||
        _display?.generation != receipt.generation ||
        _visible?.page != page ||
        _visible?.cfi != cfi)
      return;
    _hostLastPaintPage = page;
    _hostLastPaintCfi = cfi;
    if (_hostStage == 3 && page == 25 && cfi != _hostPage25Cfi) {
      _hostLog('final-page-25-visible-cfi-mismatch');
    }
    if (_hostStage == 0 &&
        !receipt.isFinal &&
        receipt.output.ready == 30 &&
        page == _hostResumePage) {
      _hostStage = 9;
      _hostCheckpointDigest = receipt.sha256Hex;
      unawaited(_hostWaitInitialVisible());
    } else if (_hostStage == 10 &&
        !receipt.isFinal &&
        receipt.output.ready == 30 &&
        cfi != _hostInitialCfi &&
        _lastMovedCfi == cfi) {
      _hostTurnTimer.stop();
      _hostNextPaintMs = _hostTurnTimer.elapsedMilliseconds;
      _hostBusy = true;
      unawaited(() async {
        try {
          if (!await _hostSaved(page, cfi) || !_active) return;
          _hostNextPointerPainted = true;
          _hostStage = 11;
          _hostLog('next-widget-pointer-real-cfi-saved');
        } finally {
          _hostBusy = false;
        }
        if (_hostStage == 11 && _active)
          _hostTapNavigation('luma-reader-previous', 11);
      }());
    } else if (_hostStage == 11 &&
        !receipt.isFinal &&
        receipt.output.ready == 30 &&
        page == _hostResumePage &&
        cfi == _hostInitialCfi &&
        _lastMovedCfi == cfi) {
      _hostTurnTimer.stop();
      _hostPreviousPaintMs = _hostTurnTimer.elapsedMilliseconds;
      _hostBusy = true;
      unawaited(() async {
        try {
          if (!await _hostSaved(page, cfi) || !_active) return;
          _hostPreviousPointerRestored = true;
          _hostStage = 12;
          _hostLog('previous-widget-pointer-initial-cfi-saved');
        } finally {
          _hostBusy = false;
        }
        if (_hostStage == 12 && _active) {
          unawaited(_hostPreviewFlow());
        }
      }());
    } else if (_hostStage == 13 &&
        !receipt.isFinal &&
        receipt.output.ready == 30 &&
        page == _hostPreviewTarget &&
        cfi != _hostInitialCfi &&
        _lastMovedCfi == cfi) {
      _hostBusy = true;
      unawaited(() async {
        try {
          if (!await _hostSaved(page, cfi) || !_active) return;
          _hostPreviewGoPainted = true;
          _hostStage = 1;
          _hostLog('preview-go-pointer-real-cfi-saved');
        } finally {
          _hostBusy = false;
        }
        if (_hostStage == 1 && _active) _hostSeek(25);
      }());
    } else if (_hostStage == 1 &&
        !receipt.isFinal &&
        receipt.output.ready == 30 &&
        page == 25 &&
        _lastMovedCfi == cfi) {
      _hostBusy = true;
      unawaited(() async {
        try {
          if (!await _hostSaved(25, cfi) || !_active) return;
          _hostPage25Cfi = cfi;
          _hostStage = 2;
          _hostLog('page-25-real-cfi-saved');
          _hostAdvanceFinal();
        } finally {
          _hostBusy = false;
        }
      }());
    } else if (_hostStage == 3 &&
        receipt.isFinal &&
        page == 25 &&
        cfi == _hostPage25Cfi) {
      _hostStage = 4;
      _hostLog('final-31-same-cfi-painted');
      _hostSeek(31);
    } else if ((_hostStage == 4 || _hostStage == 5) &&
        receipt.isFinal &&
        page == 31 &&
        _lastMovedCfi == cfi) {
      _hostBusy = true;
      unawaited(() async {
        try {
          if (!await _hostSaved(31, cfi) ||
              !_active ||
              _hostCheckpointDigest == null ||
              !_hostNextPointerPainted ||
              !_hostPreviousPointerRestored ||
              !_hostPreviewNoMove ||
              !_hostPreviewGoPainted ||
              !_hostPreviewScreenshot)
            return;
          if (_hostStage == 4) {
            final saved = await _positions!.load();
            if (!_active ||
                saved == null ||
                saved.cfi != cfi ||
                saved.page != 31)
              return;
            _hostLog('page-31-saved-reopening');
            setState(() {
              _hostStage = 5;
              _initial = saved;
              _visible = null;
              _readerReady = false;
              _reopenEpoch++;
            });
            return;
          }
          final store = _store!;
          final proof = File(p.join(store.cache.path, 'v6-host-proof.json'));
          final part = File('${proof.path}.part');
          if (await proof.exists() || await part.exists()) return;
          await part.create(exclusive: true);
          await part.writeAsString(
            jsonEncode({
              'schema': 1,
              'revision': pdfV6Revision,
              'sourceId': _hostRaw,
              'checkpointReady': 30,
              'totalSourcePages': 31,
              'checkpointPainted': true,
              'historicalOriginalPagePainted': _hostResumePage,
              'previewTarget': _hostPreviewTarget,
              'previewCardDidNotMove': _hostPreviewNoMove,
              'previewGoPointerPaintedSaved': _hostPreviewGoPainted,
              'previewScreenshotCaptured': _hostPreviewScreenshot,
              'nextWidgetPointerToPaintMs': _hostNextPaintMs,
              'previousWidgetPointerToPaintMs': _hostPreviousPaintMs,
              'nextWidgetPointerActualRendered': _hostNextPointerPainted,
              'previousWidgetPointerRestoredCfi': _hostPreviousPointerRestored,
              'widgetPointerInput':
                  'programmatic-flutter-hit-test-not-os-input',
              'page25ActualMovedCfiSaved': true,
              'finalSameCfiPainted': true,
              'page31ActualMovedCfiSaved': true,
              'page31FreshSurfaceSameCfiPainted': true,
              'checkpointSha256': _hostCheckpointDigest,
              'finalSha256': receipt.sha256Hex,
              'mode': 'programmatic-native-host-lifecycle',
              'physicalKeyboardVerified': false,
              'createdAtMs': DateTime.now().millisecondsSinceEpoch,
            }),
            flush: true,
          );
          if (!_active || await proof.exists()) return;
          await part.rename(proof.path);
          _hostStage = 6;
          _hostLog('page-31-painted-and-saved');
        } catch (_) {
        } finally {
          _hostBusy = false;
        }
      }());
    }
  }

  bool _matches(PdfV6Receipt r) {
    try {
      return _active &&
          _store != null &&
          r.rawId == widget.book.id &&
          r.sourceBytes == widget.book.bytes &&
          r.ownerDigest == _store!.ownerDigest &&
          r.webId == _store!.webId &&
          r.file.existsSync() &&
          r.file.lengthSync() == r.output.bytes;
    } catch (_) {
      return false;
    }
  }

  void _reconcilePins({bool prune = false}) {
    final store = _store;
    if (store == null) return;
    final keep = {
      if (_latest != null) _latest!.generation,
      if (_display != null) _display!.generation,
      if (_previous != null) _previous!.generation,
    };
    for (final id in keep.difference(_pins)) {
      store.pin(id);
      _pins.add(id);
    }
    for (final id in _pins.difference(keep)) {
      store.unpin(id);
      _pins.remove(id);
    }
    if (prune && !store.cancelled) unawaited(store.pruneRetired());
  }

  void _readerFailure(PdfV6Receipt receipt, String reason) {
    if (!_active || _display?.generation != receipt.generation) return;
    final older = _previous;
    setState(() {
      _status = older == null
          ? 'This reading generation could not open. Your saved position is kept.'
          : 'New pages could not open. Restoring the earlier verified reading copy.';
      _readerReady = false;
      _readerFailed = older == null;
      if (older != null) {
        _display = older;
        _previous = null;
        _initial = _visible ?? _saved;
      }
    });
    _reconcilePins(prune: true);
    if (older != null)
      widget.onDisplayed(older.output.ready, older.output.total);
  }

  ReaderPosition? _resumeCandidate(PdfV6Receipt r) {
    final saved = _visible ?? _saved;
    if (_visible == null &&
        saved != null &&
        saved.page == widget.remoteSupersedesLocalPage) {
      final incoming = pdfV6AnchorForTotal(
        widget.book.position,
        r.output.total,
      );
      if (incoming != null && incoming.page != saved.page) return incoming;
    }
    return saved ?? pdfV6AnchorForTotal(widget.book.position, r.output.total);
  }

  ReaderPosition? _positionFor(PdfV6Receipt r) {
    final saved = _resumeCandidate(r);
    if (saved != null &&
        saved.representation == nativePdfV6Variant &&
        saved.page != null &&
        saved.page! <= r.output.ready &&
        saved.pageCount == r.output.total &&
        _validCfi(saved.cfi))
      return saved;
    return pdfV6AnchorForTotal(saved, r.output.total);
  }

  bool _canShowGeneration(PdfV6Receipt receipt) {
    final saved = _resumeCandidate(receipt);
    if (saved?.page != null &&
        (saved!.page! > receipt.output.ready ||
            saved.pageCount != receipt.output.total))
      return false;
    final desired = _positionFor(receipt);
    return desired?.page == null || desired!.page! <= receipt.output.ready;
  }

  void _accept(PdfV6Receipt receipt) {
    if (!_matches(receipt) ||
        (_latest != null && receipt.output.ready < _latest!.output.ready))
      return;
    setState(() {
      _latest = receipt;
      if (receipt.isFinal) {
        _converting = false;
        _status = 'All ${receipt.output.total} source pages are ready.';
      } else {
        _status =
            '${receipt.output.ready} of ${receipt.output.total} source pages ready.';
      }
    });
    _reconcilePins(prune: true);
    if (_display == null) {
      // A recovered older checkpoint must not silently overwrite a later
      // saved source location; let conversion make that page available.
      if (!_canShowGeneration(receipt)) {
        final desired = _resumeCandidate(receipt);
        setState(
          () => _status = receipt.isFinal
              ? 'Saved source location cannot match this generation. Read the original PDF.'
              : 'Preparing saved source page (${desired?.page}). ${receipt.output.ready} of ${receipt.output.total} pages ready.',
        );

        return;
      }
      _showGeneration(receipt);
    }
    _hostAdvanceFinal();
  }

  void _showGeneration(PdfV6Receipt receipt) {
    if (!_matches(receipt) ||
        !_canShowGeneration(receipt) ||
        _display?.generation == receipt.generation ||
        (_display != null && !_readerReady && !_readerFailed))
      return;
    final old = _display;
    if (old == null) _hostLog('checkpoint-reader-opened');
    if (old != null && !_readerFailed) _previous = old;
    setState(() {
      _initial = _positionFor(receipt);
      _display = receipt;
      _readerReady = false;
      _readerFailed = false;
      _unaccepted = null;
    });
    _reconcilePins();
    widget.onDisplayed(receipt.output.ready, receipt.output.total);
  }

  Future<void> _position(
    PdfV6Receipt receipt,
    ReaderPosition actual,
    bool moved,
  ) async {
    if (!_active ||
        _display?.generation != receipt.generation ||
        actual.page == null ||
        actual.page! < 1 ||
        actual.page! > receipt.output.ready ||
        actual.pageCount != receipt.output.total ||
        !_validCfi(actual.cfi))
      return;
    final value = positionForRepresentation(
      actual,
      nativePdfV6Variant,
      sourceVariant: nativePdfV6Variant,
    );
    if (!_readerReady) {
      final desired = _initial;
      // Same-generation CFI is exact; across appends the source-page anchor
      // must still agree if layout changed. Refuse a silent jump.
      // The same CFI cannot excuse an inconsistent source-page anchor.
      // Different CFIs on the same source page are valid after reflow.
      if (desired != null && value.page != desired.page) {
        final earlier = _previous;
        if (earlier != null) {
          setState(() {
            _display = earlier;
            _previous = null;
            _readerReady = false;
            _status = 'New pages are ready, but your saved location could not be restored exactly.';
          });
          _reconcilePins(prune: true);
          widget.onDisplayed(earlier.output.ready, earlier.output.total);
          return;
        }
        setState(() {
          _unaccepted = value;
          _readerReady = false;
          _readerFailed = true;
          _status = 'Saved location could not be restored exactly. Use the displayed page or read original PDF.';
        });
        return;
      } else if (_previous != null) {
        // The new reader has delivered a genuine same-revision source CFI.
        // Only now release the old generation for scoped retirement.
        _previous = null;
        _reconcilePins(prune: true);
      }
      if (_active) setState(() => _readerReady = true);
    }
    _visible = value;
    if (moved) _lastMovedCfi = value.cfi;
    await widget.onPosition(value, moved);
    if (moved && _active) {
      try {
        final saved = await _positions!.save(value, receipt);
        if (!saved || !_active || _display?.generation != receipt.generation)
          return;
        _saved = value;
        await widget.onSavedPosition?.call(value);
      } catch (_) {
        if (_active)
          setState(
            () => _status = 'Could not save this local reading position. Your book is still available.',
          );
      }
    }
  }

  void _progress(int page, int total, String phase) {
    if (!_active || _paused || !_converting) return;
    final label = switch (phase) {
      'Recognizing' => 'Recognizing text offline',
      'Preserving' => 'Preserving original pages',
      'Finishing' => 'Finishing the reading copy',
      _ => 'Preparing EPUB pages',
    };
    if (_display == null || _latest == null || _latest!.output.ready == 0) {
      setState(() => _status = '$label $page of $total…');
    } else {
      setState(
        () => _status =
            '${_latest!.output.ready} of $total pages ready · $label $page',
      );
    }
  }

  void _onPaused(String reason) {
    if (!_active) return;
    setState(() {
      _paused = true;
      _converting = false;
      _status = reason;
    });
    if (_display == null && _latest == null)
      widget.onOriginal(reason, _originalAnchor());
  }

  void _original() {
    if (!_active) return;
    final store = _store;
    if (store != null) unawaited(store.pause());
    widget.onOriginal(
      'Conversion paused. Saved EPUB pages and the original PDF are kept.',
      _originalAnchor(),
    );
  }

  @override
  void dispose() {
    _closing = true;
    final store = _store;
    if (store != null) {
      for (final id in _pins) {
        store.unpin(id);
      }
      _pins.clear();
      unawaited(store.close());
    }
    super.dispose();
  }

  void _useDisplayed() {
    final pos = _unaccepted;
    if (!_active || pos == null) return;
    setState(() {
      _unaccepted = null;
      _visible = pos;
      _readerReady = true;
      _readerFailed = false;
      _status =
          'Using displayed source page ${pos.page}. Your saved location remains until you move.';
    });
    unawaited(widget.onPosition(pos, false));
  }

  Widget _statusBar() {
    final display = _display, latest = _latest;
    final more = latest != null && display?.generation != latest.generation;
    return Material(
      color: widget.appearance.background,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: Wrap(
          spacing: 8,
          runSpacing: 3,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_converting)
              const SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            Text(
              _status,
              style: TextStyle(
                color: widget.appearance.foreground,
                fontSize: 12,
              ),
            ),
            if (more)
              TextButton(
                onPressed:
                    _canShowGeneration(latest) &&
                        (display == null || _readerReady || _readerFailed)
                    ? () => _showGeneration(latest)
                    : null,
                child: Text('Open ${latest.output.ready} ready pages'),
              ),
            if (_unaccepted != null)
              TextButton(
                onPressed: _useDisplayed,
                child: const Text('Use displayed page'),
              ),
            if (_converting ||
                _paused ||
                _readerFailed ||
                (display == null && latest != null))
              TextButton(
                onPressed: _original,
                child: const Text('Read original PDF'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = _store, display = _display;
    return Column(
      children: [
        if (display != null || (!(_converting || store == null))) _statusBar(),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (store != null && _converting && !_paused)
                Positioned(
                  width: 2,
                  height: 2,
                  left: 0,
                  top: 0,
                  child: NativePdfV6ConversionView(
                    key: ObjectKey(store),
                    store: store,
                    displayName: widget.book.name,
                    isCurrentOwner: () => _active,
                    onProgress: _progress,
                    onCheckpoint: _accept,
                    onComplete: _accept,
                    onPaused: _onPaused,
                  ),
                ),
              if (display == null)
                ColoredBox(
                  color: widget.appearance.background,
                  child: Center(
                    child: _converting || store == null
                        ? LumaConversionLoading(
                            paper: widget.appearance.background,
                            ink: widget.appearance.foreground,
                            status: _status,
                            progress: null,
                            onCancel: _original,
                          )
                        : Text(
                            _status,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: widget.appearance.foreground,
                            ),
                          ),
                  ),
                )
              else
                NativeEpubSurface(
                  key: ValueKey((display.generation, _reopenEpoch)),
                  book: widget.book,
                  session: widget.session,
                  appearance: widget.appearance,
                  derivedSource: DerivedEpubSource(
                    acceptedForMarks:
                        display.isFinal &&
                        _readerReady &&
                        !_readerFailed &&
                        _unaccepted == null,
                    file: display.file,
                    bytes: display.output.bytes,
                    sourceId: display.rawId,
                    revision: pdfV6Revision,
                    sourcePagesReady: display.output.ready,
                    sourcePagesTotal: display.output.total,
                    hostedV6Fixture: _hostSmoke,
                  ),
                  initialPosition: _initial ?? const ReaderPosition(),
                  navigationAllowed: () =>
                      _active &&
                      _display?.generation == display.generation &&
                      _readerReady &&
                      !_readerFailed &&
                      _unaccepted == null,
                  onPosition: (position, moved) =>
                      _position(display, position, moved),
                  onFailure: (reason) => _readerFailure(display, reason),
                  onHostedV6Paint: (page, cfi) =>
                      _hostPaint(display, page, cfi),
                  onNavigationAvailability: (prev, next) {
                    if (_active && _display?.generation == display.generation)
                      widget.onNavigationAvailability(prev, next);
                  },
                  onUnavailableSourcePage: (page) {
                    if (_active)
                      setState(
                        () => _status =
                            'Source page $page is not in the displayed reading copy. Wait for or open the next ready pages.',
                      );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }
}
