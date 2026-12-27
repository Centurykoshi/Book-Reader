import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../core/appearance.dart';
import '../core/book.dart';
import '../core/reader_session.dart';

/// A derived EPUB is a renderer input, never a second library book.
class DerivedEpubSource {
  final File file;
  final int bytes;
  final String sourceId, revision;
  const DerivedEpubSource({
    required this.file,
    required this.bytes,
    required this.sourceId,
    required this.revision,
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
  });

  @override
  Widget build(BuildContext context) => _EpubContent(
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
  );
}

class _EpubContent extends StatefulWidget {
  final NativeBook book;
  final ReaderAppearance appearance;
  final ReaderSession session;
  final DerivedEpubSource? derivedSource;
  final ReaderPosition? initialPosition;
  final EpubPositionSink? onPosition;
  final void Function(String, String?)? onSelection;

  const _EpubContent({
    super.key,
    required this.book,
    required this.appearance,
    required this.session,
    this.derivedSource,
    this.initialPosition,
    this.onPosition,
    this.onSelection,
  });

  @override
  State<_EpubContent> createState() => _EpubContentState();
}

class _EpubContentState extends State<_EpubContent>
    implements ReaderNavigation {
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
  static const _smokeRaw =
      '375beb5f1e85e42635d905c06cc5f9892fd4237fa6dafe109176147253e06c55';
  static const _smokeRevision = 'prose-dialogue-v3';
  bool _smokeFixture = false;
  bool _smokePosition = false;
  bool _smokePaint = false;
  bool _smokeWriting = false;

  int? _boundedInt(Object? x, int max) =>
      x is num && x.isFinite && x >= 1 && x <= max && x == x.roundToDouble()
      ? x.toInt()
      : null;

  @override
  void initState() {
    super.initState();
    // Includes platform-view creation as well as actual content startup.
    _deadline = Timer(const Duration(seconds: 120), () {
      if (!_ready) _setFailure('The local EPUB renderer did not become ready.');
    });
  }

  Future<bool> _isHostedFixture(DerivedEpubSource? source) async {
    if (!Platform.isWindows ||
        Platform.environment['GITHUB_ACTIONS'] != 'true' ||
        Platform.environment['LUMA_NATIVE_EPUB_SMOKE'] != _smokeRaw ||
        source == null ||
        source.sourceId != _smokeRaw ||
        source.revision != _smokeRevision ||
        widget.book.id != _smokeRaw ||
        widget.book.bytes != 1042 ||
        !source.file.uri.path.endsWith('/$_smokeRaw-$_smokeRevision.epub'))
      return false;
    final raw = File(widget.book.localPath);
    if (await raw.length() != 1042) return false;
    return (await sha256.bind(raw.openRead()).first).toString() == _smokeRaw;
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
      debugPrint('LUMA_EPUB_STAGE Hosted fixture painted and relocated');
    } catch (_) {
      // Diagnostics never alter the reader or expose private errors.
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

  void _setFailure(String message) {
    if (!mounted || _failed) return;
    _failed = true;
    _ready = false;
    _deadline?.cancel();
    widget.session.detach(this);
    widget.session.setSelection('');
    widget.session.setError(message);
    setState(() => _message = message);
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
        final sections = _boundedInt(e['sections'], 4096);
        if (_ready || sections == null || e['fixed'] is! bool) return;
        // A renderer requiring movement-aware persistence cannot silently
        // use an older bundle that lacks the explicit relocation protocol.
        if (widget.onPosition != null && e['positionIntent'] != 1) {
          _setFailure('The EPUB reading-position renderer needs updating.');
          return;
        }
        _sections = sections;
        _deadline?.cancel();
        _ready = true;
        widget.session.setError(null);
        widget.session.attach(this);
        setState(() {});
        break;
      case 'position':
        if (!_ready) return;
        final f = e['fraction'];
        if (f is! num || !f.isFinite || f < 0 || f > 1) return;
        final cfi = _safeCfi(e['cfi']);
        final page = _boundedInt(e['page'], _sections);
        final chapter = e['chapter'];
        final sink = widget.onPosition;
        if (sink != null && e['userMoved'] is! bool) return;
        final position = ReaderPosition(
          fraction: f.toDouble(),
          cfi: cfi.isEmpty ? null : cfi,
          chapter: chapter is String && chapter.length <= 512 ? chapter : null,
          page: page,
        );
        if (_smokeFixture && cfi.isNotEmpty && e['userMoved'] == false) {
          _smokePosition = true;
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
        break;
      case 'fixturePaint':
        if (_smokeFixture && e['visible'] == true) {
          _smokePaint = true;
          unawaited(_recordHostedFixtureReady());
        }
        break;
      case 'selection':
        if (!_ready ||
            e['text'] is! String ||
            (e['text'] as String).length > 4096)
          return;
        final text = e['text'] as String;
        final cfi = _safeCfi(e['cfi']);
        widget.session.setSelection(text);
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
    if (_starting ||
        _started ||
        _failed ||
        !mounted ||
        c != _controller ||
        !_assetUrl(url))
      return;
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
      if (!bridgeReady) throw const FormatException('Book engine unavailable.');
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
      _smokeFixture = await _isHostedFixture(source);
      if (!mounted || _failed) return;
      final began = await c.evaluateJavascript(
        source:
            'window.lumaEpub.begin(${jsonEncode(_token)},$length,'
            '${jsonEncode((widget.initialPosition ?? widget.session.position).toJson())},'
            '${jsonEncode(_appearancePayload())},$_smokeFixture)',
      );
      if (!_trueResult(began))
        throw const FormatException('Book engine unavailable.');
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
      debugPrint('LUMA_EPUB_STAGE Local book transfer completed');
      final ended = await c.evaluateJavascript(
        source: 'window.lumaEpub.finish()',
      );
      if (!_trueResult(ended))
        throw const FormatException('Book engine unavailable.');
    } catch (_) {
      _setFailure(
        'Could not load this local EPUB. Please reopen a valid DRM-free file.',
      );
    }
  }

  Future<void> _command(String action, [double? value]) async {
    final c = _controller;
    if (!_ready || _failed || !mounted || c == null) return;
    final data = value == null
        ? 'null'
        : jsonEncode(value.clamp(0, 1).toDouble());
    try {
      await c.evaluateJavascript(
        source: 'window.lumaEpub.command(${jsonEncode(action)},$data)',
      );
    } catch (_) {
      if (mounted) widget.session.setError('Could not navigate this EPUB.');
    }
  }

  @override
  Future<void> previous() => _command('prev');
  @override
  Future<void> next() => _command('next');
  @override
  Future<void> seek(double fraction) =>
      fraction.isFinite ? _command('seek', fraction) : Future.value();

  Map<String, dynamic> _appearancePayload() => {
    ...widget.appearance.toJson(),
    'reduceMotion': _reduceMotion,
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
    if (jsonEncode(oldWidget.appearance.toJson()) !=
        jsonEncode(widget.appearance.toJson()))
      _sendTheme();
  }

  @override
  void dispose() {
    _deadline?.cancel();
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
          unawaited(
            controller.loadFile(assetFilePath: _asset).catchError((Object _) {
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
