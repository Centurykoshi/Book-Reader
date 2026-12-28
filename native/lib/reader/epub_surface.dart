import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../core/appearance.dart';
import '../core/book.dart';
import '../core/pdf_progressive_edition.dart';
import '../core/reader_session.dart';
import '../core/paper_turn_style.dart';
import '../marks/local_marks.dart';
import '../platform/hosted_hybrid_reader_probe.dart';
import '../platform/hosted_reader_keyboard_probe.dart';
import '../platform/hosted_paper_reader_probe.dart';
import '../ui/luma_ui_contract.dart';
import 'epub_viewport.dart';

/// Windows InAppWebView 0.6.0 creates separate public controller wrappers
/// for onWebViewCreated and onLoadStop. Only their underlying platform
/// controller identity identifies this trusted WebView (not a reused view ID).
@visibleForTesting
bool sameNativeEpubController(
  InAppWebViewController callback,
  InAppWebViewController? registered,
) => registered != null && identical(callback.platform, registered.platform);

/// Only accept the trusted renderer's visible CSS-pixel rectangle. Convert
/// to the real platform view's logical dimensions; stale resize/aspect or
/// arbitrary out-of-viewport coordinates cannot place an app action menu.
@visibleForTesting
Rect? nativeEpubSelectionLocalRect(Object? value, Size size) {
  const keys = {
    'left', 'top', 'width', 'height', 'viewportWidth', 'viewportHeight',
  };
  if (value is! Map || value.length != keys.length ||
      !value.keys.every(keys.contains) || !size.isFinite ||
      size.width <= 0 || size.height <= 0) return null;
  double? number(String key) {
    final raw = value[key];
    return raw is num && raw.isFinite ? raw.toDouble() : null;
  }
  final left = number('left'), top = number('top'),
      width = number('width'), height = number('height'),
      vw = number('viewportWidth'), vh = number('viewportHeight');
  if (left == null || top == null || width == null || height == null ||
      vw == null || vh == null || vw < 1 || vh < 1 ||
      vw > 32768 || vh > 32768 || left < 0 || top < 0 ||
      width < .5 || height < .5 || left + width > vw + 1 ||
      top + height > vh + 1) return null;
  final sx = size.width / vw, sy = size.height / vh;
  if (!sx.isFinite || !sy.isFinite || sx < .25 || sy < .25 ||
      sx > 4 || sy > 4 || (sx / sy - 1).abs() > .05) return null;
  final rect = Rect.fromLTRB(left * sx, top * sy,
    min(vw, left + width) * sx, min(vh, top + height) * sy);
  return rect.isFinite && !rect.isEmpty ? rect : null;
}

/// A derived EPUB is a renderer input, never a second library book.
class DerivedEpubSource {
  final File file;
  final int bytes;
  final String sourceId, revision;
  // Only a verified v6 derived generation supplies these source-page bounds.
  // Ordinary EPUB and existing v3 PDF-derived EPUB retain their old behavior.
  final int? sourcePagesReady, sourcePagesTotal;
  final bool hostedV6Fixture, hostedHybridFixture;
  final bool acceptedForMarks;
  bool get sourceAnchored =>
      PdfProgressiveEdition.fromRevision(revision) != null &&
      sourcePagesReady != null &&
      sourcePagesTotal != null &&
      sourcePagesReady! >= 1 &&
      sourcePagesReady! <= sourcePagesTotal! &&
      sourcePagesTotal! <= 8000;
  const DerivedEpubSource({
    required this.file,
    required this.bytes,
    required this.sourceId,
    required this.revision,
    this.sourcePagesReady,
    this.sourcePagesTotal,
    this.hostedV6Fixture = false,
    this.hostedHybridFixture = false,
    this.acceptedForMarks = false,
  });
  bool matchesRawPdf(NativeBook book, NativeBook sessionBook) =>
      book.format == BookFormat.pdf &&
      sessionBook.format == BookFormat.pdf &&
      book.id == sessionBook.id &&
      sourceId == book.id &&
      sessionBook.bytes == book.bytes &&
      file.absolute.path != File(book.localPath).absolute.path &&
      revision.isNotEmpty &&
      bytes > 0 &&
      bytes <= 150 * 1024 * 1024;
}

/// The sink owns display updates and decides whether to persist a true user
/// relocation. Initial restore/layout/theme events have userMoved=false.
typedef EpubPositionSink = Future<void> Function(
  ReaderPosition position,
  bool userMoved,
);

/// Only the book content is a local HTML renderer. Application UI, storage and
/// navigation controls are Flutter. No loopback server or web-site URL is used.
class NativeEpubSurface extends StatelessWidget {
  final NativeBook book;
  final ReaderAppearance appearance;
  final ReaderSession session;
  final DerivedEpubSource? derivedSource;
  final ReaderPosition? initialPosition;
  final EpubPositionSink? onPosition;
  final void Function(String reason)? onFailure;
  final void Function(int page)? onUnavailableSourcePage;
  final void Function(bool canPrev, bool canNext)? onNavigationAvailability;
  final bool Function()? navigationAllowed;
  final void Function(int page, String cfi, String spreadCfi, bool historicalSource17Visible)? onHostedV6Paint;
  final void Function(int page, String cfi, String imageSha256, bool imageVisible, String? selectionCfi)? onHostedHybridPaint;

  /// Optional future annotation adapter: a genuine selected range CFI, not a
  /// page-number approximation. The normal native session receives the text.
  final void Function(String text, String? cfi)? onSelection;

  const NativeEpubSurface({
    super.key,
    required this.book,
    required this.appearance,
    required this.session,
    this.derivedSource,
    this.initialPosition,
    this.onPosition,
    this.onSelection,
    this.onFailure,
    this.onUnavailableSourcePage,
    this.onNavigationAvailability,
    this.navigationAllowed,
    this.onHostedV6Paint,
    this.onHostedHybridPaint,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final layout = NativeEpubViewport.resolve(
        available: bounds.maxWidth,
        windows: Platform.isWindows,
        verifiedDerivedReflow: derivedSource?.sourceAnchored == true,
        appearance: appearance,
      );
      final gutter = bounds.maxWidth.isFinite
          ? max(0.0, (bounds.maxWidth - layout.width) / 2)
          : 0.0;
      Widget paperGutter() => GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: () {
          if (session.selection.isNotEmpty || session.marks?.selected != null) {
            unawaited(session.dismissSelection());
          }
        },
        child: const SizedBox.expand(),
      );
      return ColoredBox(
        color: appearance.background,
        child: Stack(
          fit: StackFit.expand,
          children: [
          Align(
            alignment: Alignment.center,
            child: SizedBox(
              key: const ValueKey('luma-epub-webview-bounds'),
              width: layout.width.isFinite ? layout.width : null,
              height: bounds.hasBoundedHeight ? bounds.maxHeight : null,
              child: _EpubContent(
                key: derivedSource == null
                    ? ObjectKey(session)
                    : ValueKey((
                        session,
                        derivedSource!.sourceId,
                        derivedSource!.revision,
                        derivedSource!.file.path,
                        derivedSource!.bytes,
                      )),
                book: book,
                appearance: appearance,
                session: session,
                derivedSource: derivedSource,
                initialPosition: initialPosition,
                onPosition: onPosition,
                onSelection: onSelection,
                onFailure: onFailure,
                onUnavailableSourcePage: onUnavailableSourcePage,
                onNavigationAvailability: onNavigationAvailability,
                navigationAllowed: navigationAllowed,
                onHostedV6Paint: onHostedV6Paint,
                onHostedHybridPaint: onHostedHybridPaint,
                wideDefaultLayout: layout.wideDefault,
              ),
            ),
          ),
            // The outer Flutter paper is not WebView texture; a gutter tap may
            // dismiss a real selection, but never invents text or a page turn.
            Positioned(
              left: 0, top: 0, bottom: 0, width: gutter,
              child: paperGutter(),
            ),
            Positioned(
              right: 0, top: 0, bottom: 0, width: gutter,
              child: paperGutter(),
            ),
          ],
        ),
      );
    },
  );
}

class _EpubContent extends StatefulWidget {
  final bool wideDefaultLayout;
  final NativeBook book;
  final ReaderAppearance appearance;
  final ReaderSession session;
  final DerivedEpubSource? derivedSource;
  final ReaderPosition? initialPosition;
  final EpubPositionSink? onPosition;
  final void Function(String reason)? onFailure;
  final void Function(int page)? onUnavailableSourcePage;
  final void Function(bool canPrev, bool canNext)? onNavigationAvailability;
  final bool Function()? navigationAllowed;
  final void Function(int page, String cfi, String spreadCfi, bool historicalSource17Visible)? onHostedV6Paint;
  final void Function(int page, String cfi, String imageSha256, bool imageVisible, String? selectionCfi)? onHostedHybridPaint;
  final void Function(String, String?)? onSelection;

  const _EpubContent({
    super.key,
    required this.wideDefaultLayout,
    required this.book,
    required this.appearance,
    required this.session,
    this.derivedSource,
    this.initialPosition,
    this.onPosition,
    this.onSelection,
    this.onFailure,
    this.onUnavailableSourcePage,
    this.onNavigationAvailability,
    this.navigationAllowed,
    this.onHostedV6Paint,
    this.onHostedHybridPaint,
  });

  @override
  State<_EpubContent> createState() => _EpubContentState();
}

class _EpubContentState extends State<_EpubContent>
    implements ReaderNavigation, ReaderPagePreviewNavigation, ReaderSelectionNavigation {
  static const _asset = 'assets/epub/reader.html';
  static const _max = 150 * 1024 * 1024;
  static const _chunk = 192 * 1024;
  final String _token = List.generate(
    16,
    (_) => Random.secure().nextInt(256),
  ).map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  InAppWebViewController? _controller;
  String? _localUrl;
  bool _starting = false;
  bool _started = false;
  bool _ready = false;
  bool _failed = false;
  bool _reduceMotion = false;
  Timer? _deadline;
  String? _message;
  int _sections = 0;
  bool _fixed = false, _commandResults = false, _previewProtocol = false;
  bool? _actualPrev, _actualNext;
  ReaderPosition? _observedPosition;
  String? _publisherPage;
  int _commandId = 0, _previewId = 0;
  final _pendingCommands = <int, Completer<bool>>{};
  int? _activePreview;
  Completer<Map?>? _pendingPreview;
  bool get _navigationAllowed => widget.navigationAllowed?.call() ?? true;
  bool get _operable =>
      mounted && _ready && !_failed && _observedPosition != null &&
      _navigationAllowed && _controller != null;

  @override
  bool? get canGoPrevious => !_ready || _observedPosition == null
      ? null : _navigationAllowed ? _actualPrev : false;
  @override
  bool? get canGoNext => !_ready || _observedPosition == null
      ? null : _navigationAllowed ? _actualNext : false;

  @override
  LumaEpubLocation? get epubLocation {
    final actual = _observedPosition, derived = widget.derivedSource;
    if (!_operable || !_previewProtocol || actual == null) return null;
    final anchored = derived?.sourceAnchored == true;
    if ((anchored || _fixed) && actual.page == null) return null;
    return LumaEpubLocation(
      chapter: actual.chapter,
      publisherPage: _publisherPage,
      page: anchored || _fixed ? actual.page : null,
      total: anchored ? derived!.sourcePagesTotal : _fixed ? _sections : null,
      ready: anchored ? derived!.sourcePagesReady : _fixed ? _sections : null,
      sourcePages: anchored,
      fraction: actual.fraction,
    );
  }

  bool _validPreviewValue(int value) => epubLocation?.available(value) == true;

  void _cancelCommands() {
    for (final pending in _pendingCommands.values) {
      if (!pending.isCompleted) pending.complete(false);
    }
    _pendingCommands.clear();
  }

  void _cancelPreview() {
    final id = _activePreview, pending = _pendingPreview, c = _controller;
    _activePreview = null;
    _pendingPreview = null;
    if (pending != null && !pending.isCompleted) pending.complete(null);
    if (id != null && c != null && _started) {
      unawaited(c.evaluateJavascript(source: 'window.lumaEpub.previewCancel($id)')
          .then<void>((_) {}, onError: (Object _) {}));
    }
  }

  bool _previewCurrent(int id, InAppWebViewController c) =>
      _activePreview == id && _operable && sameNativeEpubController(c, _controller);

  String? _previewChunk(dynamic value) {
    if (value is! String || value.length > 180000) return null;
    // Platform implementations may return a JS string or JSON string.
    var encoded = value;
    if (encoded.startsWith('"')) {
      try {
        final decoded = jsonDecode(encoded);
        if (decoded is! String) return null;
        encoded = decoded;
      } catch (_) { return null; }
    }
    return RegExp(r'^[A-Za-z0-9+/]+={0,2}$').hasMatch(encoded) ? encoded : null;
  }

  bool _previewRaster(Uint8List bytes) {
    if (bytes.length < 12) return false;
    String ascii(int a, int n) => String.fromCharCodes(bytes.sublist(a, a+n));
    return bytes[0] == 137 && ascii(1,3) == 'PNG' ||
        bytes[0] == 255 && bytes[1] == 216 && bytes[2] == 255 ||
        ascii(0,6) == 'GIF87a' || ascii(0,6) == 'GIF89a' ||
        ascii(0,4) == 'RIFF' && ascii(8,4) == 'WEBP' ||
        ascii(4,4) == 'ftyp' && (ascii(8,4) == 'avif' || ascii(8,4) == 'avis');
  }

  @override
  Future<LumaPagePreview?> previewEpub(int value) async {
    final c = _controller;
    if (c == null || !_validPreviewValue(value)) return null;
    _cancelPreview();
    if (_previewId >= 0x7ffffffe) _previewId = 0;
    final id = ++_previewId, pending = Completer<Map?>();
    _activePreview = id;
    _pendingPreview = pending;
    try {
      final accepted = await c.evaluateJavascript(
        source: 'window.lumaEpub.previewStart($value,$id)',
      );
      if (!_trueResult(accepted) || !_previewCurrent(id, c)) return null;
      final result = await pending.future.timeout(
        const Duration(seconds: 5), onTimeout: () => null,
      );
      if (!_previewCurrent(id,c) || result == null || result['ok'] != true) return null;
      final title = result['title'], lead = result['lead'],
          lines = result['lines'], count = result['imageBytes'];
      if (title is! String || title.isEmpty || title.length > 180 ||
          lead is! String || lead.length > 180 ||
          lines is! List || lines.length > 5 ||
          lines.any((x) => x is! String || x.length > 920) ||
          count is! num || !count.isFinite || count != count.toInt() ||
          count < 0 || count > 8000000) return null;
      Uint8List? image;
      if (count > 0) {
        final expected = count.toInt(), builder = BytesBuilder(copy: false),
            deadline = DateTime.now().add(const Duration(seconds: 12));
        for (var at=0; at<expected;) {
          if (!_previewCurrent(id,c)) return null;
          final end = min(at+131072, expected),
              remaining = deadline.difference(DateTime.now());
          if (remaining <= Duration.zero) return null;
          final part = await c.evaluateJavascript(
            source:'window.lumaEpub.previewRead($id,$at,$end)',
          ).timeout(remaining);
          if (!_previewCurrent(id,c)) return null;
          final encoded = _previewChunk(part);
          if (encoded == null) return null;
          final bytes = base64Decode(encoded);
          if (bytes.length != end-at) return null;
          builder.add(bytes);
          at=end;
        }
        image=builder.takeBytes();
        if (image.length != expected || !_previewRaster(image)) return null;
      }
      if (!_previewCurrent(id,c)) return null;
      return LumaPagePreview(title: title, lead: lead,
        lines: List<String>.unmodifiable(lines.cast<String>()), image: image);
    } catch (_) { return null; }
    finally { if (_activePreview == id) _cancelPreview(); }
  }

  @override
  Future<bool> gotoEpub(int value) async {
    if (!_validPreviewValue(value)) return false;
    _cancelPreview();
    final derived = widget.derivedSource;
    if (derived?.sourceAnchored == true) return _command('sourcePage',value.toDouble());
    if (_fixed) return _command('fixedPage',value.toDouble());
    return _command('seek',value/100);
  }

  static const _smokeRaw =
      '375beb5f1e85e42635d905c06cc5f9892fd4237fa6dafe109176147253e06c55';
  static const _smokeRevision = 'prose-dialogue-v3';
  static const _navRaw =
      'e72eeda32d6026a81fe1b79f4a2c08785f6ffe47f9e45015496c25c52e9ef443';
  String? _navPhase;
  HostedReaderKeyboardProbe? _hostedKeys;
  HostedPaperReaderProbe? _hostedPaper;
  File? _navReceipt;
  int _navCount = 0;
  bool _v6SmokeFixture = false, _hybridSmokeFixture = false;
  bool _smokeFixture = false;
  bool _smokePosition = false;
  bool _smokePaint = false;
  bool _smokeWriting = false;
  late final Future<bool> _hostedFixtureGate;
  Future<File?>? _smokeTraceFile;
  Future<void> _traceTail = Future<void>.value();
  final _traceClock = Stopwatch()..start();
  int _traceCount = 0;

  // Only fixed stage labels are persisted, and only for the exact synthetic
  // fixture in the hosted Windows or deliberately flagged Android debug smoke.
  static const _jsTraceStages = {
    'begin-accepted',
    'zip-preflight-start',
    'zip-preflight-pass',
    'makeBook-start',
    'makeBook-pass',
    'section-loader-start',
    'section-loader-returned',
    'section-blob-fetch',
    'section-blob-read',
    'section-sanitized-blob-created',
    'actual-chapter-document-loaded',
    'chapter-document-unavailable',
    'view-open-start',
    'view-open-pass',
    'theme-applied',
    'initial-location-start',
    'initial-location-pass',
    'initial-fallback-start',
    'initial-fallback-pass',
    'ready-emitting',
    'initial-position-emitting',
  };

  void _trace(String stage) {
    final traceFile = _smokeTraceFile;
    if (traceFile == null || _traceCount >= 64) return;
    _traceCount++;
    final elapsedMs = _traceClock.elapsedMilliseconds;
    _traceTail = _traceTail
        .then((_) async {
          final file = await traceFile;
          if (file == null) return;
          await file.writeAsString(
            '${jsonEncode({'stage': stage, 'elapsedMs': elapsedMs})}\n',
            mode: FileMode.append,
            flush: true,
          );
        })
        .catchError((Object _) {
          // Smoke diagnostics must not affect the reader.
        });
  }

  void _traceJavascript(String message) {
    const prefix = 'LUMA_EPUB_TRACE ';
    if (_smokeTraceFile == null || !message.startsWith(prefix)) return;
    final phase = message.substring(prefix.length);
    if (_jsTraceStages.contains(phase)) {
      _trace('js-$phase');
    } else if (phase.startsWith('failure-after ')) {
      _trace('js-failure'); // Never record dynamic exception details.
    } else if (phase.startsWith('CSP ')) {
      _trace('js-csp-block'); // Never record URI or diagnostic text.
    }
  }

  Future<File?> _prepareHostedTrace(DerivedEpubSource source) async {
    try {
      if (!await _hostedFixtureGate) return null;
      final f = File(
        '${source.file.path.substring(0, source.file.path.length - 5)}.reader-stage.jsonl',
      );
      // Never append to or overwrite an existing trace.
      await f.create(exclusive: true);
      return f;
    } catch (_) {
      return null;
    }
  }

  int? _boundedInt(Object? x, int max) =>
      x is num && x.isFinite && x >= 1 && x <= max && x == x.roundToDouble()
      ? x.toInt()
      : null;

  @override
  void initState() {
    super.initState();
    widget.session.marks?.addListener(_paintMarks);
    final source = widget.derivedSource;
    _hostedFixtureGate = _isHostedFixture(source);
    if (source != null && _fixtureCandidate(source)) {
      _smokeTraceFile = _prepareHostedTrace(source);
      _trace('content-init');
    }
    // Includes platform-view creation as well as actual content startup.
    _deadline = Timer(const Duration(seconds: 120), () {
      if (!_ready) _setFailure('The local EPUB renderer did not become ready.');
    });
  }

  bool _fixtureCandidate(DerivedEpubSource source) {
    final hostedWindows =
        Platform.isWindows &&
        Platform.environment['GITHUB_ACTIONS'] == 'true' &&
        Platform.environment['LUMA_NATIVE_EPUB_SMOKE'] == _smokeRaw;
    final debugAndroid =
        Platform.isAndroid &&
        kDebugMode &&
        const String.fromEnvironment('LUMA_ANDROID_EPUB_SMOKE') == _smokeRaw;
    return (hostedWindows || debugAndroid) &&
        source.sourceId == _smokeRaw &&
        source.revision == _smokeRevision &&
        widget.book.id == _smokeRaw &&
        widget.book.bytes == 1042 &&
        source.matchesRawPdf(widget.book, widget.session.book) &&
        source.file.uri.path.endsWith('/$_smokeRaw-$_smokeRevision.epub');
  }

  Future<bool> _isHostedFixture(DerivedEpubSource? source) async {
    if (source == null || !_fixtureCandidate(source)) return false;
    try {
      final raw = File(widget.book.localPath);
      if (await raw.length() != 1042) return false;
      return (await sha256.bind(raw.openRead()).first).toString() == _smokeRaw;
    } catch (_) {
      return false;
    }
  }

  // Explicit synthetic-only actual navigation probe. Normal builds are inert.
  // No book text, raw CFI, metadata, path, account, or token is recorded.
  Future<void> _prepareNavigationFixture(DerivedEpubSource? source) async {
    final hostedWindows = Platform.isWindows &&
        Platform.environment['GITHUB_ACTIONS'] == 'true';
    final debugAndroid = Platform.isAndroid &&
        kDebugMode &&
        const bool.fromEnvironment('LUMA_OFFLINE_PREVIEW') &&
        const String.fromEnvironment('LUMA_ANDROID_EPUB_NAV_SMOKE') == _navRaw;
    if (source != null || !(hostedWindows || debugAndroid) ||
        widget.book.format != BookFormat.epub ||
        widget.session.book.format != BookFormat.epub ||
        widget.session.book.id != _navRaw || widget.book.id != _navRaw ||
        widget.book.bytes != 1817 || widget.session.book.bytes != 1817) {
      return;
    }
    try {
      final raw = File(widget.book.localPath);
      if (!raw.uri.path.endsWith('/$_navRaw.epub') ||
          (debugAndroid && !raw.uri.path.endsWith('/synthetic-smoke/books/$_navRaw.epub')) ||
          await raw.length() != 1817 ||
          (await sha256.bind(raw.openRead()).first).toString() != _navRaw) {
        return;
      }
      final phase = debugAndroid
          ? ((await File('${raw.parent.parent.path}/expected-cfi').exists()) ? 'reopen' : 'first')
          : Platform.environment['LUMA_NATIVE_EPUB_NAV_SMOKE'];
      if (phase != 'first' && phase != 'reopen') return;
      final receipt = File('${raw.path}.nav-$phase.jsonl');
      await receipt.create(exclusive: true);
      _navPhase = phase;
      _navReceipt = receipt;
      _hostedKeys = HostedReaderKeyboardProbe.prepare(
        widget.session, raw,
        () => mounted && !_failed && _navPhase == 'first',
        _recordNav,
      );
    } catch (_) {
      // A stale or unavailable diagnostic file cannot affect ordinary reads.
    }
  }

  String _navCfiDigest(String cfi) =>
      sha256.convert(utf8.encode(cfi)).toString();

  void _recordNav(Map<String, Object> event) {
    final receipt = _navReceipt;
    if (receipt == null || _navCount >= 32) return;
    _navCount++;
    try {
      // Bounded synthetic-only write, one small record per real event.
      receipt.writeAsStringSync(
        '${jsonEncode(event)}\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {}
  }

  Future<bool> _isHostedV6Fixture(DerivedEpubSource? source) async {
    const rawId =
        '80f57df4337640c7705e10c6bd77b570939e0064d437f31b68a141a58f60adff';
    if (source == null ||
        !source.hostedV6Fixture ||
        !source.sourceAnchored ||
        !Platform.isWindows ||
        Platform.environment['GITHUB_ACTIONS'] != 'true' ||
        Platform.environment['LUMA_NATIVE_PDF_V6_SMOKE'] != rawId ||
        !const bool.fromEnvironment('LUMA_PDF_V6_PREVIEW') ||
        source.sourceId != rawId ||
        widget.book.id != rawId ||
        widget.book.bytes != 20704 ||
        source.sourcePagesTotal != 31 ||
        (source.sourcePagesReady != 30 && source.sourcePagesReady != 31) ||
        !source.matchesRawPdf(widget.book, widget.session.book))
      return false;
    try {
      final raw = File(widget.book.localPath);
      return await raw.length() == 20704 &&
          (await sha256.bind(raw.openRead()).first).toString() == rawId;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _isHostedHybridFixture(DerivedEpubSource? source) async {
    const rawId = HostedHybridReaderProbe.rawId;
    if (source == null || !source.hostedHybridFixture ||
        !nativePdfHybrid1Enabled || !Platform.isWindows ||
        Platform.environment['GITHUB_ACTIONS'] != 'true' ||
        Platform.environment['LUMA_NATIVE_PDF_HYBRID1_SMOKE'] != rawId ||
        source.revision != PdfProgressiveEdition.hybrid1.revision ||
        source.sourceId != rawId || widget.book.id != rawId ||
        widget.book.bytes != HostedHybridReaderProbe.rawBytes ||
        source.sourcePagesReady != HostedHybridReaderProbe.pages ||
        source.sourcePagesTotal != HostedHybridReaderProbe.pages ||
        !source.matchesRawPdf(widget.book, widget.session.book)) return false;
    try {
      final raw = File(widget.book.localPath);
      return await raw.length() == HostedHybridReaderProbe.rawBytes &&
          (await sha256.bind(raw.openRead()).first).toString() == rawId;
    } catch (_) { return false; }
  }

  Future<void> _recordHostedFixtureReady() async {
    if (!_smokeFixture ||
        !_smokePaint ||
        !_smokePosition ||
        !_ready ||
        _failed ||
        !mounted ||
        _smokeWriting)
      return;
    _smokeWriting = true;
    try {
      final source = widget.derivedSource!;
      final digest = (await sha256.bind(source.file.openRead()).first)
          .toString();
      if (!mounted ||
          _failed ||
          !_ready ||
          await source.file.length() != source.bytes)
        return;
      final marker = File(
        '${source.file.path.substring(0, source.file.path.length - 5)}.reader-ready.json',
      );
      final part = File('${marker.path}.part');
      // Existing files never count as a fresh runner receipt. No book text,
      // CFI, tokens, arbitrary paths or user data are recorded.
      if (await marker.exists() || await part.exists()) return;
      await part.create(exclusive: true);
      await part.writeAsString(
        jsonEncode({
          'schema': 1,
          'sourceId': _smokeRaw,
          'revision': _smokeRevision,
          'epubBytes': source.bytes,
          'epubSha256': digest,
          'firstPosition': true,
          'fixtureTextVisible': true,
          'createdAtMs': DateTime.now().millisecondsSinceEpoch,
        }),
        flush: true,
      );
      if (!mounted || _failed || !_ready || await marker.exists()) return;
      await part.rename(marker.path);
      _trace('reader-ready-marker-written');
      debugPrint('LUMA_EPUB_STAGE Hosted fixture painted and relocated');
    } catch (_) {
      // Diagnostics never alter the reader or expose private errors.
    }
  }

  int _sentMarks = -1, _markRevealId = 0;
  bool _sendingMarks = false, _marksPaintSupported = false;
  Completer<bool>? _markRevealPending;

  bool get _marksAllowed => widget.derivedSource?.sourceAnchored != true ||
      widget.derivedSource!.acceptedForMarks;

  void _paintMarks() {
    unawaited(_flushMarks());
  }

  Future<void> _flushMarks() async {
    final marks = widget.session.marks, c = _controller;
    if (!_marksAllowed || _sendingMarks ||
        !_ready ||
        _failed ||
        !_marksPaintSupported ||
        marks == null ||
        !marks.isActive ||
        !marks.ready ||
        c == null)
      return;
    bool active() =>
        mounted &&
        _ready &&
        !_failed &&
        marks.isActive &&
        identical(widget.session.marks, marks) &&
        identical(c, _controller);
    _sendingMarks = true;
    try {
      while (active() && _sentMarks != marks.paintRevision) {
        final rev = marks.paintRevision;
        final rows = marks.rows
            .where((m) => m.target.anchor['kind'] == 'epub')
            .map((m) => m.toPaint())
            .toList();
        // Only exact CFI/color/booleans go to the trusted renderer. Chunk
        // large inventories into bounded IPC calls; don't display partial rows.
        if (!_trueResult(
              await c.evaluateJavascript(
                source: 'window.lumaEpub.marksBegin($rev,${rows.length})',
              ),
            ) ||
            !active()) {
          if (!active()) return;
          throw StateError('Mark paint transport failed.');
        }
        const batch = 32;
        for (var i = 0; i < rows.length && active(); i += batch) {
          final data = jsonEncode(rows.sublist(i, min(rows.length, i + batch)));
          if (!_trueResult(
            await c.evaluateJavascript(
              source: 'window.lumaEpub.marksAppend($rev,$i,$data)',
            ),
          )) {
            if (!active()) return;
            throw StateError('Mark paint transport failed.');
          }
        }
        if (!active()) return;
        final ok = await c.evaluateJavascript(
          source: 'window.lumaEpub.marksCommit($rev)',
        );
        if (!active()) return;
        if (!_trueResult(ok)) throw StateError('Mark paint transport failed.');
        _sentMarks = rev;
        marks.paintFailure(null);
      }
    } catch (_) {
      if (active())
        marks.paintFailure(
          'Annotations could not be displayed. Your saved notes and highlights are unchanged.',
        );
    } finally {
      _sendingMarks = false;
    }
  }

  void _cancelMarkReveal() {
    final pending = _markRevealPending;
    _markRevealPending = null;
    if (pending != null && !pending.isCompleted) pending.complete(false);
  }

  Future<bool> _revealMark(MarkTarget target) async {
    final marks = widget.session.marks, c = _controller;
    if (!_ready ||
        _failed ||
        !mounted ||
        marks == null ||
        !marks.isActive ||
        c == null ||
        target.variant != marks.variant ||
        !goodCfi(target.anchor['cfi']) ||
        _markRevealPending != null)
      return false;
    final id = ++_markRevealId, pending = Completer<bool>();
    _markRevealPending = pending;
    try {
      // Existing cross-platform evaluate+trusted token event, not a separate
      // WebView callAsync implementation or an injected reading position.
      final accepted = await c.evaluateJavascript(
        source:
            'window.lumaEpub.revealMark(${jsonEncode(target.anchor['cfi'])},$id)',
      );
      if (!mounted ||
          _failed ||
          !marks.isActive ||
          !identical(c, _controller) ||
          !_trueResult(accepted))
        return false;
      return await pending.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () => false,
      );
    } catch (_) {
      return false;
    } finally {
      if (identical(_markRevealPending, pending)) _cancelMarkReveal();
    }
  }

  bool _assetUrl(WebUri? url) {
    if (url == null) return false;
    final uri = Uri.tryParse(url.toString());
    if (uri == null ||
        uri.scheme != 'file' ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.host.isNotEmpty && uri.host != 'localhost'))
      return false;
    return uri.path.replaceAll(r'\', '/').endsWith('/flutter_assets/$_asset');
  }

  bool _trueResult(dynamic x) => x == true || x == 'true' || x == '"true"';
  String _safeCfi(dynamic x) =>
      x is String &&
          x.length <= 4096 &&
          x.startsWith('epubcfi(') &&
          x.endsWith(')') &&
          !x.contains(RegExp(r'[\x00-\x1f]'))
      ? x
      : '';

  Rect? _selectionAnchor(Object? value) {
    if (!mounted || !widget.session.isNavigationCurrent(this)) return null;
    final render = context.findRenderObject();
    if (render is! RenderBox || !render.attached || !render.hasSize) return null;
    final local = nativeEpubSelectionLocalRect(value, render.size);
    if (local == null) return null;
    final start = render.localToGlobal(local.topLeft),
        end = render.localToGlobal(local.bottomRight);
    if (!start.isFinite || !end.isFinite) return null;
    final global = Rect.fromPoints(start, end);
    return global.isFinite && !global.isEmpty ? global : null;
  }

  void _setFailure(String message) {
    if (!mounted || _failed) return;
    _trace('native-failure');
    _failed = true;
    _ready = false;
    _cancelPreview();
    _cancelCommands();
    _deadline?.cancel();
    if (widget.session.isNavigationCurrent(this)) {
      widget.session.setSelection('', source: this);
      widget.session.marks?.select(null);
    }
    widget.session.detach(this);
    _cancelMarkReveal();
    if (widget.session.marks?.reveal == _revealMark)
      widget.session.marks?.reveal = null;
    widget.session.setError(message);
    setState(() => _message = message);
    widget.onFailure?.call(message);
  }

  void _handle(List<dynamic> args) {
    if (!mounted || _failed || args.length != 1 || args.first is! Map) return;
    final e = args.first as Map;
    // Handler is installed before trusted asset load. Untrusted chapter frames
    // have scripts disabled; token additionally rejects stale/unsolicited events.
    if (e['token'] != _token || e['type'] is! String || !_started) return;
    final type = e['type'];
    switch (type) {
      case 'ready':
        final anchored = widget.derivedSource?.sourceAnchored == true;
        final sections = _boundedInt(e['sections'], anchored ? 8000 : 4096);
        if (_ready || sections == null || e['fixed'] is! bool) return;
        if (anchored && e['sourceAnchors'] != 1) {
          _setFailure(
            'This generated reading edition needs the source-page renderer.',
          );
          return;
        }
        // A renderer requiring movement-aware persistence cannot silently
        // use an older bundle that lacks the explicit relocation protocol.
        if (widget.onPosition != null && e['positionIntent'] != 1) {
          _setFailure('The EPUB reading-position renderer needs updating.');
          return;
        }
        _trace('ready-received');
        if (_navPhase != null) {
          _recordNav({'stage': 'ready', 'sections': sections});
        }
        _sections = sections;
        _fixed = e['fixed'] == true;
        _commandResults = e['commandResults'] == 1;
        _previewProtocol = e['previewProtocol'] == 1;
        _deadline?.cancel();
        _ready = true;
        widget.session.setError(null);
        widget.session.attach(this);
        _hostedPaper?.ready();
        final marks = widget.session.marks;
        _marksPaintSupported = e['markPaint'] == true;
        if (_marksAllowed && marks != null && marks.isActive) {
          marks.reveal = _revealMark;
          if (!_marksPaintSupported)
            marks.paintFailure(
              'This WebView cannot display passage annotations. Saved notes are unchanged; update the system WebView.',
            );
          else {
            marks.paintFailure(null);
            _paintMarks();
          }
        }
        setState(() {});
        break;
      case 'position':
        if (!_ready) return;
        final f = e['fraction'];
        if (f is! num || !f.isFinite || f < 0 || f > 1) return;
        final cfi = _safeCfi(e['cfi']);
        final derived = widget.derivedSource;
        final anchored = derived?.sourceAnchored == true;
        final page = anchored
            ? _boundedInt(e['sourcePage'], derived!.sourcePagesReady!)
            : _boundedInt(e['page'], _sections);
        // Never persist a proportional guess or a CFI missing its actual PDF
        // page anchor when reading a progressively generated v6 edition.
        if (anchored &&
            (page == null ||
                cfi.isEmpty ||
                e['canPrev'] is! bool ||
                e['canNext'] is! bool))
          return;
        if (e['canPrev'] is bool && e['canNext'] is bool) {
          _actualPrev = e['canPrev'] as bool;
          _actualNext = e['canNext'] as bool;
          if (anchored) widget.onNavigationAvailability?.call(_actualPrev!, _actualNext!);
        }
        final chapter = e['chapter'];
        final sink = widget.onPosition;
        if (sink != null && e['userMoved'] is! bool) return;
        final position = ReaderPosition(
          fraction: f.toDouble(),
          cfi: cfi.isEmpty ? null : cfi,
          chapter: chapter is String && chapter.length <= 512 ? chapter : null,
          page: page,
          pageCount: anchored ? derived!.sourcePagesTotal : _fixed ? _sections : null,
        );
        _observedPosition = position;
        final publisher = e['publisherPage'];
        _publisherPage = publisher is String && publisher.length <= 160 ? publisher : null;
        if (cfi.isNotEmpty && e['userMoved'] is bool && _hostedPaper?.active == true) {
          _hostedPaper?.log({'stage':'position','cfiSha256':_navCfiDigest(cfi),'moved':e['userMoved'] == true});
        }
        if (_navPhase != null && cfi.isNotEmpty && e['userMoved'] is bool) {
          _recordNav({
            'stage': 'position',
            'cfiSha256': _navCfiDigest(cfi),
            'moved': e['userMoved'] == true,
          });
        }
        if (_smokeFixture && cfi.isNotEmpty && e['userMoved'] == false) {
          _smokePosition = true;
          _trace('fixture-position-received');
          unawaited(_recordHostedFixtureReady());
        }
        unawaited(
          (sink == null
                  ? widget.session.setPosition(position)
                  : sink(position, e['userMoved'] == true))
              .catchError((Object _) {
                if (mounted) {
                  widget.session.setError(
                    'Could not save this reading position.',
                  );
                }
              }),
        );
        widget.session.navigationChanged(this);
        break;
      case 'navigationState':
        if (!_ready || e['canPrev'] is! bool || e['canNext'] is! bool) return;
        final prev = e['canPrev'] as bool, next = e['canNext'] as bool;
        if (_actualPrev == prev && _actualNext == next) return;
        _actualPrev = prev; _actualNext = next;
        if (widget.derivedSource?.sourceAnchored == true) widget.onNavigationAvailability?.call(prev,next);
        widget.session.navigationChanged(this);
        break;
      case 'commandResult':
        final id = _boundedInt(e['requestId'],0x7fffffff);
        final pending = _pendingCommands[id];
        if (pending != null && !pending.isCompleted && e['ok'] is bool) pending.complete(e['ok'] == true);
        break;
      case 'navigationError':
        if (_ready) widget.session.setError('Could not navigate this EPUB. Try again.');
        break;
      case 'previewReady':
        final id = _boundedInt(e['requestId'],0x7fffffff), pending = _pendingPreview;
        if (id == _activePreview && pending != null && !pending.isCompleted && e['ok'] is bool) pending.complete(e);
        break;
      case 'fixturePaint':
        if (_smokeFixture && e['visible'] == true) {
          _smokePaint = true;
          _trace('fixture-paint-received');
          unawaited(_recordHostedFixtureReady());
        }
        break;
      case 'fixtureV6Paint':
        final cfi = _safeCfi(e['cfi']);
        final page = _boundedInt(
          e['sourcePage'],
          widget.derivedSource?.sourcePagesReady ?? 0,
        );
        final spreadCfi = _safeCfi(e['spreadCfi']);
        final historicalSource17Visible = e['historicalSource17Visible'];
        if (_v6SmokeFixture && _ready && page != null && cfi.isNotEmpty &&
            spreadCfi.isNotEmpty && historicalSource17Visible is bool) {
          widget.onHostedV6Paint?.call(page, cfi, spreadCfi, historicalSource17Visible);
        }
        break;
      case 'fixtureHybridPaint':
        final cfi = _safeCfi(e['cfi']);
        final selection = _safeCfi(e['selectionCfi']);
        final page = _boundedInt(e['sourcePage'], HostedHybridReaderProbe.pages);
        if (_hybridSmokeFixture && _ready &&
            (page == 2 || page == 3) && cfi.isNotEmpty &&
            e['imageSha256'] == HostedHybridReaderProbe.imageSha256 &&
            e['imageVisible'] == true && e['textVisible'] == true &&
            e['semanticHeading'] == true && (page != 3 || selection.isNotEmpty)) {
          widget.onHostedHybridPaint?.call(page!, cfi,
            HostedHybridReaderProbe.imageSha256, true, selection.isEmpty ? null : selection);
        }
        break;
      case 'fixtureNavigationPaint':
        final cfi = _safeCfi(e['cfi']);
        final chapter = _boundedInt(e['chapter'], 2);
        if (_navPhase != null && _ready && cfi.isNotEmpty && chapter != null) {
          _recordNav({
            'stage': 'paint',
            'chapter': chapter,
            'cfiSha256': _navCfiDigest(cfi),
          });
          _hostedKeys?.painted(chapter, cfi);
        }
        break;
      case 'fixturePaperPaint':
        final cfi = _safeCfi(e['cfi']);
        if (_ready && _hostedPaper?.active == true && cfi.isNotEmpty) {
          _hostedPaper?.log({'stage':'paint','cfiSha256':_navCfiDigest(cfi)});
        }
        break;
      case 'fixturePaperTurnStart':
        final engine = e['engine'], started = e['startedAtMs'];
        if (_ready && _hostedPaper?.active == true &&
            (engine == 'stpageflip' || engine == 'luma-lite-paper') &&
            started is num && started.isFinite &&
            (started - DateTime.now().millisecondsSinceEpoch).abs() < 30000) {
          _hostedPaper?.log({'stage':'animation-start','engine':engine as String,'startedAtMs':started.toInt()});
        }
        break;
      case 'fixturePaperTurnEnd':
        final engine = e['engine'];
        final elapsed = e['elapsedMs'], frames = e['movingFrames'];
        final median = e['medianGapMs'], p95 = e['p95GapMs'], maxGap = e['maxGapMs'];
        bool safe(Object? n, num limit) => n is num && n.isFinite && n >= 0 && n <= limit;
        if (_ready && _hostedPaper?.active == true &&
            (engine == 'stpageflip' || engine == 'luma-lite-paper') &&
            safe(elapsed, 10000) && safe(frames, 1000) && safe(median, 10000) &&
            safe(p95, 10000) && safe(maxGap, 10000) && e['completedAnimation'] is bool) {
          _hostedPaper?.log({'stage':'animation-end','engine':engine as String,
            'elapsedMs':elapsed as num,'movingFrames':frames as num,
            'medianGapMs':median as num,'p95GapMs':p95 as num,'maxGapMs':maxGap as num,
            'completedAnimation':e['completedAnimation'] == true});
        }
        break;
      case 'fixtureTurnSound':
        if (_navPhase != null &&
            _ready &&
            e['enabled'] is bool &&
            e['started'] is bool) {
          _recordNav({
            'stage': 'sound',
            'enabled': e['enabled'] as bool,
            'started': e['started'] as bool,
          });
        }
        break;
      case 'markReveal':
        final id = _boundedInt(e['requestId'], 0x7fffffff);
        final pending = _markRevealPending;
        if (id == _markRevealId &&
            pending != null &&
            !pending.isCompleted &&
            e['ok'] is bool &&
            widget.session.marks?.isActive == true) {
          pending.complete(e['ok'] == true);
        }
        break;
      case 'selection':
        if (!_ready || !widget.session.isNavigationCurrent(this)) return;
        if (e['text'] is! String || (e['text'] as String).length > 4096) {
          widget.session.marks?.select(null);
          widget.session.setSelection('', source: this);
          widget.onSelection?.call('', null);
          return;
        }
        final text = e['text'] as String;
        final cfi = _safeCfi(e['cfi']);
        final marks = widget.session.marks;
        if (_marksAllowed && marks != null && marks.isActive) {
          try {
            marks.select(
              cfi.isNotEmpty && text.trim().isNotEmpty
                  ? MarkTarget.parse(marks.variant, {
                      'kind': 'epub',
                      'cfi': cfi,
                    }, text)
                  : null,
            );
          } catch (_) {
            marks.select(null);
          }
        }
        widget.session.setSelection(text,
          anchor: text.trim().isEmpty ? null : _selectionAnchor(e['rect']),
          source: this,
        );
        widget.onSelection?.call(text, cfi.isEmpty ? null : cfi);
        break;
      case 'error':
        _setFailure(
          'This EPUB could not be opened safely. Try a valid DRM-free EPUB.',
        );
        break;
    }
  }

  Future<void> _start(InAppWebViewController c, WebUri? url) async {
    if (_starting || _started || _failed || !mounted) return;
    if (!sameNativeEpubController(c, _controller)) {
      _trace('stale-controller-rejected');
      return;
    }
    if (!_assetUrl(url)) {
      _trace('untrusted-load-stop-rejected');
      return;
    }
    _trace('trusted-load-stop');
    _starting = true;
    _localUrl = url.toString();
    try {
      // WebView2 can load initialFile before the Dart handler is installed.
      // Navigation now occurs after handler registration. Also wait for the
      // trusted JS bridge and bundle, not merely a native navigation event.
      bool bridgeReady = false;
      for (var attempt = 0; attempt < 60 && mounted && !_failed; attempt++) {
        try {
          bridgeReady = _trueResult(
            await c.evaluateJavascript(
              source:
                  'typeof window.lumaEpub?.begin === "function" && '
                  'typeof window.flutter_inappwebview?.callHandler === "function"',
            ),
          );
        } catch (_) {}
        if (bridgeReady) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!mounted || _failed) return;
      if (!bridgeReady) {
        _trace('bridge-timeout');
        throw const FormatException('Book engine unavailable.');
      }
      _trace('bridge-ready');
      _started = true;
      debugPrint('LUMA_EPUB_STAGE Trusted local reader and bridge ready');
      final source = widget.derivedSource;
      final file = source?.file ?? File(widget.book.localPath);
      final length = await file.length();
      final correctBook = source == null
          ? widget.book.format == BookFormat.epub &&
                widget.session.book.id == widget.book.id &&
                widget.session.book.format == BookFormat.epub
          : source.matchesRawPdf(widget.book, widget.session.book) &&
                widget.onPosition != null;
      if (!correctBook ||
          length <= 0 ||
          length > _max ||
          length != (source?.bytes ?? widget.book.bytes)) {
        throw const FormatException('Invalid local book size.');
      }
      _trace('book-identity-accepted');
      _smokeFixture = await _hostedFixtureGate;
      await _prepareNavigationFixture(source);
      if (source == null) {
        _hostedPaper = await HostedPaperReaderProbe.prepare(
          widget.session, widget.book,
          () => mounted && !_failed && (!_ready || widget.session.isNavigationCurrent(this)),
          () => widget.appearance.paperTurnStyle,
        );
      }
      _v6SmokeFixture = await _isHostedV6Fixture(source);
      _hybridSmokeFixture = await _isHostedHybridFixture(source);
      if (!mounted || _failed) return;
      final began = await c.evaluateJavascript(
        source:
            'window.lumaEpub.begin(${jsonEncode(_token)},$length,'
            '${jsonEncode((widget.initialPosition ?? widget.session.position).toJson())},'
            '${jsonEncode(_appearancePayload())},$_smokeFixture,${_navPhase != null || _hostedPaper != null},'
            '${jsonEncode(source?.sourceAnchored == true ? {'ready': source!.sourcePagesReady, 'total': source.sourcePagesTotal} : null)})',
      );
      if (!_trueResult(began)) {
        _trace('begin-rejected');
        throw const FormatException('Book engine unavailable.');
      }
      _trace('begin-accepted');
      var received = 0;
      final input = await file.open(mode: FileMode.read);
      try {
        // Fixed-size, awaited chunks; no file URL or native path is sent to JS.
        while (received < length && mounted && !_failed) {
          final bytes = await input.read(min(_chunk, length - received));
          if (bytes.isEmpty) throw const FormatException('Truncated book.');
          final ok = await c.evaluateJavascript(
            source:
                'window.lumaEpub.append(${jsonEncode(base64Encode(bytes))})',
          );
          if (!_trueResult(ok))
            throw const FormatException('Book transfer failed.');
          received += bytes.length;
        }
        if (!mounted || _failed) return;
        if (received != length || await input.length() != length) {
          throw const FormatException('Local book changed.');
        }
      } finally {
        await input.close();
      }
      _trace('transfer-complete');
      debugPrint('LUMA_EPUB_STAGE Local book transfer completed');
      final ended = await c.evaluateJavascript(
        source: 'window.lumaEpub.finish()',
      );
      if (!_trueResult(ended)) {
        _trace('finish-rejected');
        throw const FormatException('Book engine unavailable.');
      }
      _trace('finish-accepted');
    } catch (_) {
      _setFailure(
        'Could not load this local EPUB. Please reopen a valid DRM-free file.',
      );
    }
  }

  Future<bool> _command(String action, [double? value]) async {
    final c = _controller;
    if (!_operable || c == null) return false;
    final data = value == null ? 'null' :
        action == 'sourcePage' || action == 'fixedPage'
        ? jsonEncode(value.toInt()) : jsonEncode(value.clamp(0, 1).toDouble());
    if (_pendingCommands.length >= 6) return false;
    if (_commandId >= 0x7ffffffe) _commandId = 0;
    final id=++_commandId, pending=Completer<bool>();
    if (_commandResults) _pendingCommands[id]=pending;
    try {
      final result=await c.evaluateJavascript(
        source:'window.lumaEpub.command(${jsonEncode(action)},$data,${_commandResults?id:'null'})',
      );
      if (!_trueResult(result) || !_operable || !sameNativeEpubController(c,_controller)) return false;
      if (!_commandResults) return true;
      final ok=await pending.future.timeout(const Duration(seconds:12),onTimeout:()=>false);
      if (ok && mounted && _operable) widget.session.setError(null);
      return ok && _operable && sameNativeEpubController(c,_controller);
    } catch (_) {
      if (mounted && _ready) widget.session.setError('Could not navigate this EPUB. Try again.');
      return false;
    } finally { _pendingCommands.remove(id); }
  }

  @override
  Future<void> clearSelection() async {
    final c = _controller;
    if (!mounted || !_ready || _failed || c == null ||
        !widget.session.isNavigationCurrent(this)) return;
    try {
      await c.evaluateJavascript(
        source: 'typeof window.lumaEpub.clearSelection === "function" && window.lumaEpub.clearSelection()',
      );
    } catch (_) {
      // The Flutter action menu has already dismissed locally. An old
      // WebView or a failed clear must not resurrect stale selected text.
    }
  }

  @override
  Future<void> previous() async { await _command('prev'); }
  @override
  Future<void> next() async { await _command('next'); }
  @override
  Future<void> seek(double fraction) async {
    if (!fraction.isFinite) return;
    final source=widget.derivedSource;
    if (source?.sourceAnchored==true) {
      final page=(fraction.clamp(0,1)*source!.sourcePagesTotal!).floor()+1;
      final bounded=page.clamp(1,source.sourcePagesTotal!).toInt();
      if (bounded>source.sourcePagesReady!) {
        widget.onUnavailableSourcePage?.call(bounded);return;
      }
      await _command('sourcePage',bounded.toDouble());
      return;
    }
    await _command('seek',fraction);
  }

  Map<String, dynamic> _appearancePayload() => {
    ...widget.appearance.toJson(),
    'reduceMotion': _reduceMotion,
    'paperTurnStyle': Platform.isWindows &&
        widget.appearance.paperTurnStyle == PaperTurnStyle.smooth
        ? 'paper-smooth' : 'classic',
    'derivedPdfDefault': widget.derivedSource != null,
    'autoWideRead': widget.wideDefaultLayout,
    'hostedV6Fixture': _v6SmokeFixture,
    'hostedHybridFixture': _hybridSmokeFixture,
    'hostedPaperFixture': _hostedPaper?.active == true,
  };
  void _sendTheme() {
    final c = _controller;
    if (!_started || _failed || c == null) return;
    unawaited(
      c
          .evaluateJavascript(
            source:
                'window.lumaEpub.theme(${jsonEncode(_appearancePayload())})',
          )
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (_reduceMotion != reduced) {
      _reduceMotion = reduced;
      _sendTheme();
    }
  }

  @override
  void didUpdateWidget(covariant _EpubContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ready && _marksAllowed && oldWidget.derivedSource?.acceptedForMarks == false &&
        widget.derivedSource?.acceptedForMarks == true) {
      widget.session.marks?.reveal = _revealMark;
      _paintMarks();
    }
    if (oldWidget.appearance.paperTurnStyle != widget.appearance.paperTurnStyle ||
        oldWidget.wideDefaultLayout != widget.wideDefaultLayout ||
        jsonEncode(oldWidget.appearance.toJson()) !=
            jsonEncode(widget.appearance.toJson()))
      _sendTheme();
  }

  @override
  void dispose() {
    _deadline?.cancel();
    _cancelPreview();
    _cancelCommands();
    _cancelMarkReveal();
    widget.session.marks?.removeListener(_paintMarks);
    if (widget.session.marks?.reveal == _revealMark)
      widget.session.marks?.reveal = null;
    if (widget.session.isNavigationCurrent(this)) {
      widget.session.setSelection('', source: this);
      widget.session.marks?.select(null);
    }
    widget.session.detach(this);
    final c = _controller;
    if (c != null && _started)
      unawaited(
        c
            .evaluateJavascript(source: 'window.lumaEpub.close()')
            .then<void>((_) {}, onError: (Object _) {}),
      );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      InAppWebView(
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true, // trusted renderer only
          javaScriptCanOpenWindowsAutomatically: false,
          supportMultipleWindows: false,
          useShouldOverrideUrlLoading: true,
          useShouldInterceptRequest: true,
          allowFileAccessFromFileURLs: false,
          allowUniversalAccessFromFileURLs: false,
          allowContentAccess: false,
          allowFileAccess: false, // apk asset URLs remain available on Android
          blockNetworkLoads: true,
          thirdPartyCookiesEnabled: false,
          cacheEnabled: false,
          incognito: true,
          // This WebView only loads the local trusted EPUB bundle. The only
          // audio source is the embedded CC0 rustle, gated by actual user
          // page navigation; authored chapter scripts/media stay blocked.
          mediaPlaybackRequiresUserGesture: false,
          useHybridComposition: true,
        ),
        onWebViewCreated: (controller) {
          _trace('controller-created');
          _controller = controller;
          controller.addJavaScriptHandler(
            handlerName: 'lumaEpubEvent',
            callback: (args) {
              _handle(args);
              return true;
            },
          );
          // Install the handler before the only trusted local navigation.
          // The same ordering is required by the working native converter.
          _trace('asset-load-requested');
          unawaited(
            controller
                .loadFile(assetFilePath: _asset)
                .then<void>((_) {
                  _trace('asset-load-dispatched');
                })
                .catchError((Object _) {
                  _trace('asset-load-failed');
                  _setFailure('Could not start the local EPUB renderer.');
                }),
          );
        },
        shouldOverrideUrlLoading: (controller, nav) async {
          final url = nav.request.url;
          if (nav.isForMainFrame == false) {
            // Child documents are only inert, sanitized srcdoc. The
            // trusted main frame alone may open the packaged asset.
            if (url.toString() == 'about:srcdoc' ||
                url.toString() == 'about:blank') {
              return NavigationActionPolicy.ALLOW;
            }
            return NavigationActionPolicy.CANCEL;
          }
          if (!_starting &&
              !_started &&
              _localUrl == null &&
              url?.toString() == 'about:blank') {
            return NavigationActionPolicy.ALLOW;
          }
          if (_localUrl != null) {
            return url.toString() == _localUrl
                ? NavigationActionPolicy.ALLOW
                : NavigationActionPolicy.CANCEL;
          }
          return _assetUrl(url)
              ? NavigationActionPolicy.ALLOW
              : NavigationActionPolicy.CANCEL;
        },
        shouldInterceptRequest: (controller, request) async {
          final url = request.url;
          // Windows WebView2 and Android: independently reject external
          // resource requests, including speculative loads during parsing.
          if (_assetUrl(url) ||
              url.scheme == 'blob' ||
              url.scheme == 'data' ||
              url.toString() == 'about:blank' ||
              url.toString() == 'about:srcdoc') {
            return null;
          }
          return WebResourceResponse(
            statusCode: 403,
            reasonPhrase: 'Blocked',
            contentType: 'text/plain',
            contentEncoding: 'utf-8',
            data: Uint8List(0),
          );
        },
        onLoadStop: (controller, url) => _start(controller, url),
        onConsoleMessage: (_, message) => _traceJavascript(message.message),
        onReceivedError: (controller, request, error) {
          if (request.isForMainFrame == true) {
            _setFailure('Could not start the local EPUB renderer.');
          }
        },
        onCreateWindow: (_, _) async => false,
      ),
      if (!_ready)
        ColoredBox(
          color: widget.appearance.background,
          child: Center(
            child: _message == null
                ? const CircularProgressIndicator()
                : Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _message!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: widget.appearance.foreground),
                    ),
                  ),
          ),
        ),
    ],
  );
}
