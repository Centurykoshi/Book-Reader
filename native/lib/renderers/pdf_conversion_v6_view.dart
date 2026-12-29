import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../core/pdf_conversion_v6_receipts.dart';

const nativePdfV6Asset = useScanV7
    ? 'assets/pdf_conversion_v7/converter-v7.html'
    : 'assets/pdf_conversion_v6/converter-v6.html';

/// Only the four exact offline Tesseract runtime assets bundled from the
/// current web revision. No generic file/URL reader and no network fallback.
class PdfV6OcrAssetReader {
  static const _root = 'assets/pdf_conversion_v6/ocr-v1/';
  static const manifest = <String, (int, String)>{
    'worker.min.js': (
      111162,
      '38645599043239c0eb6db08a6504a92dcdc292200535f3e9339cd77c4443b842',
    ),
    'tesseract-core-lstm.wasm.js': (
      3954181,
      '775a35df6f2ae100e02609443e6bd5cafcd07983dd6175454ca4a432a7730687',
    ),
    'tesseract-core-simd-lstm.wasm.js': (
      3954569,
      '9d7c43fb206dc9f48475228b46bf35f888fa9e6259da2e67d5a75c77049f2dc7',
    ),
    'eng.traineddata.gz': (
      2952873,
      '45b4cb346724ac1774f1c36f42f182b887bcdb28ebe63e6fff90ac41f3fcff91',
    ),
  };
  final Future<ByteData> Function(String) _load;
  final Map<String, Future<Uint8List>> _assets = {};
  bool _closed = false;

  PdfV6OcrAssetReader({Future<ByteData> Function(String)? load})
    : _load = load ?? rootBundle.load;

  Future<Uint8List> _verified(String name, (int, String) expected) async {
    final data = await _load('$_root$name');
    final bytes = Uint8List.sublistView(data);
    if (_closed ||
        bytes.length != expected.$1 ||
        sha256.convert(bytes).toString() != expected.$2) {
      throw const FormatException('Invalid packaged OCR resource.');
    }
    return bytes;
  }

  Future<String> read(String name, int begin, int end) async {
    final expected = manifest[name];
    if (_closed ||
        expected == null ||
        begin < 0 ||
        end <= begin ||
        end > expected.$1 ||
        end - begin > pdfV6Chunk) {
      throw const FormatException('Invalid OCR resource request.');
    }
    final asset = await _assets.putIfAbsent(
      name,
      () => _verified(name, expected),
    );
    if (_closed) throw const FormatException('OCR resource closed.');
    return base64Encode(Uint8List.sublistView(asset, begin, end));
  }

  void close() {
    _closed = true;
    _assets.clear();
  }
}

int? _bridgeInt(Object? value, int min, int max) =>
    value is num &&
        value.isFinite &&
        value == value.roundToDouble() &&
        value >= min &&
        value <= max
    ? value.toInt()
    : null;

bool _exactKeys(Map value, Set<String> keys) =>
    value.length == keys.length && value.keys.every(keys.contains);

Map<String, Object>? _normalizeStats(Object? value) {
  if (value is! Map || !_exactKeys(value, {'recognized', 'fixed', 'textChars'}))
    return null;
  final r = _bridgeInt(value['recognized'], 0, 8000);
  final f = _bridgeInt(value['fixed'], 0, 8000);
  final c = _bridgeInt(value['textChars'], 0, 7500001);
  if (r == null || f == null || c == null) return null;
  return {'recognized': r, 'fixed': f, 'textChars': c};
}

/// WebView2 can decode a JS integer as a Dart double. Normalize only these
/// exact schema fields, never coerce a string/fraction or pass extra keys.
@visibleForTesting
Map<String, Object>? normalizeV6Output(Object? value, {PdfProgressiveEdition edition = defaultPdfProgressiveEdition}) {
  if (value is! Map ||
      (edition.requiresRevisionEnvelope && value['revision'] != edition.revision) ||
      !_exactKeys(value, {if (edition.requiresRevisionEnvelope) 'revision', 'kind', 'ready', 'total', 'bytes', 'stats'}))
    return null;
  final kind = value['kind'];
  final ready = _bridgeInt(value['ready'], 1, 8000);
  final total = _bridgeInt(value['total'], 1, 8000);
  final bytes = _bridgeInt(value['bytes'], 80, 128 * 1024 * 1024);
  final stats = _normalizeStats(value['stats']);
  if ((kind != 'checkpoint' && kind != 'final') ||
      ready == null ||
      total == null ||
      bytes == null ||
      stats == null)
    return null;
  final result = <String, Object>{
    'kind': kind as String,
    'ready': ready,
    'total': total,
    'bytes': bytes,
    'stats': stats,
  };
  try {
    PdfV6Output.fromJson(result);
    return result;
  } catch (_) {
    return null;
  }
}

@visibleForTesting
bool validV6Completion(Object? value, PdfV6Receipt? receipt, int resumed) {
  final edition = receipt?.edition ?? defaultPdfProgressiveEdition;
  if (receipt == null ||
      !receipt.isFinal ||
      value is! Map ||
      (edition.requiresRevisionEnvelope && value['revision'] != edition.revision) ||
      !_exactKeys(value, {
        if (edition.requiresRevisionEnvelope) 'revision',
        'bytes',
        'pages',
        'fixed',
        'recognized',
        'stats',
        'resumed',
      }))
    return false;
  final output = receipt.output;
  final stats = _normalizeStats(value['stats']);
  if (stats == null) return false;
  try {
    return _bridgeInt(value['bytes'], 80, 128 * 1024 * 1024) == output.bytes &&
        _bridgeInt(value['pages'], 1, 8000) == output.total &&
        _bridgeInt(value['fixed'], 0, 8000) == output.stats.fixed &&
        _bridgeInt(value['recognized'], 0, 8000) == output.stats.recognized &&
        _bridgeInt(value['resumed'], 0, 8000) == resumed &&
        PdfV6Stats.fromJson(stats, output.ready).same(output.stats);
  } catch (_) {
    return false;
  }
}

/// Hidden conversion-only WebView. Its receipt store is owned by the outer
/// progressive reader so a displayed immutable generation stays pinned even
/// when conversion finishes, fails, or is paused. Never load the web app.
class NativePdfV6ConversionView extends StatefulWidget {
  final PdfV6ReceiptStore store;
  final String displayName;
  final int targetPage;
  final bool Function() isCurrentOwner;
  final void Function(int page, int total, String phase) onProgress;
  final void Function(PdfV6Receipt receipt) onCheckpoint, onComplete;
  final void Function(String reason) onPaused;
  const NativePdfV6ConversionView({
    super.key,
    required this.store,
    required this.displayName,
    this.targetPage = 1,
    required this.isCurrentOwner,
    required this.onProgress,
    required this.onCheckpoint,
    required this.onComplete,
    required this.onPaused,
  });
  @override
  State<NativePdfV6ConversionView> createState() =>
      _NativePdfV6ConversionViewState();
}

class _NativePdfV6ConversionViewState extends State<NativePdfV6ConversionView> {
  InAppWebViewController? _controller;
  final _ocr = PdfV6OcrAssetReader();
  bool _starting = false, _started = false, _finished = false;
  Timer? _timeout;
  late final int _resumed = widget.store.resume?.output.ready ?? 0;

  bool get _active =>
      mounted &&
      !_finished &&
      !widget.store.cancelled &&
      widget.isCurrentOwner();
  bool _valid(List<dynamic> args, int count) =>
      _active &&
      _started &&
      args.length == count + 1 &&
      args.first == widget.store.token;
  bool _assetUrl(WebUri? url) {
    if (url == null) return false;
    final u = Uri.tryParse(url.toString());
    return u != null &&
        u.scheme == 'file' &&
        !u.hasQuery &&
        !u.hasFragment &&
        (u.host.isEmpty || u.host == 'localhost') &&
        u.path
            .replaceAll(r'\', '/')
            .endsWith('/flutter_assets/${widget.store.edition.asset}');
  }

  bool _true(dynamic value) =>
      value == true || value == 'true' || value == '"true"';
  void _touch([Duration wait = const Duration(minutes: 4)]) {
    _timeout?.cancel();
    if (_active)
      _timeout = Timer(
        wait,
        () => _pause(
          'Local conversion stopped responding. Saved reading pages are kept.',
        ),
      );
  }

  void _cancelJs() {
    final c = _controller;
    if (c != null) {
      unawaited(
        c
            .evaluateJavascript(
              source: 'window.lumaNativePdfConverter?.cancel()',
            )
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
  }

  void _pause(String reason) {
    if (_finished) return;
    _finished = true;
    _timeout?.cancel();
    _cancelJs();
    _ocr.close();
    unawaited(
      widget.store.pause().whenComplete(() {
        if (mounted && widget.isCurrentOwner()) widget.onPaused(reason);
      }),
    );
  }

  void _register(InAppWebViewController c) {
    if (!_active) return;
    _controller = c;
    c.addJavaScriptHandler(
      handlerName: 'pdfReadRange',
      callback: (args) async {
        if (!_valid(args, 2)) throw const FormatException('Invalid PDF range.');
        final begin = _bridgeInt(args[1], 0, widget.store.sourceBytes);
        final end = _bridgeInt(args[2], 1, widget.store.sourceBytes);
        if (begin == null || end == null)
          throw const FormatException('Invalid PDF range.');
        final result = await widget.store.readSource(
          widget.store.token,
          begin,
          end,
        );
        if (!_valid(args, 2)) throw const FormatException('PDF source closed.');
        _touch();
        return result;
      },
    );
    c.addJavaScriptHandler(
      handlerName: 'pdfReadOcrAsset',
      callback: (args) async {
        if (!_valid(args, 3) || args[1] is! String)
          throw const FormatException('Invalid OCR range.');
        final begin = _bridgeInt(args[2], 0, 4000000),
            end = _bridgeInt(args[3], 1, 4000000);
        if (begin == null || end == null)
          throw const FormatException('Invalid OCR range.');
        final result = await _ocr.read(args[1] as String, begin, end);
        if (!_valid(args, 3))
          throw const FormatException('OCR resource closed.');
        _touch();
        return result;
      },
    );
    c.addJavaScriptHandler(
      handlerName: 'pdfReadCheckpoint',
      callback: (args) async {
        if (!_valid(args, 2))
          throw const FormatException('Invalid checkpoint range.');
        final begin = _bridgeInt(args[1], 0, 128 * 1024 * 1024);
        final end = _bridgeInt(args[2], 1, 128 * 1024 * 1024);
        if (begin == null || end == null)
          throw const FormatException('Invalid checkpoint range.');
        final result = await widget.store.readCheckpoint(
          widget.store.token,
          begin,
          end,
        );
        if (!_valid(args, 2)) throw const FormatException('Checkpoint closed.');
        _touch();
        return result;
      },
    );
    c.addJavaScriptHandler(
      handlerName: 'pdfOutputStart',
      callback: (args) async {
        if (!_valid(args, 1)) return false;
        final value = normalizeV6Output(args[1], edition: widget.store.edition);
        if (value == null) return false;
        final result = await widget.store.start(widget.store.token, value);
        if (result && _valid(args, 1)) {
          _touch();
          return true;
        }
        return false;
      },
    );
    c.addJavaScriptHandler(
      handlerName: 'pdfWriteChunk',
      callback: (args) async {
        if (!_valid(args, 2) || args[2] is! String) return false;
        final offset = _bridgeInt(args[1], 0, 128 * 1024 * 1024);
        if (offset == null) return false;
        final result = await widget.store.write(
          widget.store.token,
          offset,
          args[2] as String,
        );
        if (result && _valid(args, 2)) {
          _touch();
          return true;
        }
        return false;
      },
    );
    c.addJavaScriptHandler(
      handlerName: 'pdfOutputCommit',
      callback: (args) async {
        if (!_valid(args, 1)) return false;
        final value = normalizeV6Output(args[1], edition: widget.store.edition);
        if (value == null) return false;
        final receipt = await widget.store.commit(widget.store.token, value);
        if (receipt == null || !_valid(args, 1)) return false;
        _touch();
        if (!receipt.isFinal) {
          // Release the WebView callback before mounting a second platform view.
          unawaited(
            Future<void>.delayed(Duration.zero, () {
              if (_active) widget.onCheckpoint(receipt);
            }),
          );
        }
        return true;
      },
    );
    c.addJavaScriptHandler(
      handlerName: 'pdfProgress',
      callback: (args) {
        if (!_valid(args, 3)) return false;
        final page = _bridgeInt(args[1], 1, 8000),
            total = _bridgeInt(args[2], 1, 8000),
            phase = args[3];
        if (page == null ||
            total == null ||
            page > total ||
            phase is! String ||
            !{
              'Converted',
              'Reading',
              'Recognizing',
              'Preserving',
              'Finishing',
            }.contains(phase) ||
            (widget.store.latest != null &&
                widget.store.latest!.output.total != total))
          return false;
        _touch();
        widget.onProgress(page, total, phase);
        return true;
      },
    );
    c.addJavaScriptHandler(
      handlerName: 'pdfComplete',
      callback: (args) {
        if (!_valid(args, 1)) return false;
        if (!validV6Completion(args[1], widget.store.latest, _resumed)) {
          _pause(
            'The final reading edition could not be verified. Saved reading pages are kept.',
          );
          return false;
        }
        final receipt = widget.store.latest!;
        _finished = true;
        _timeout?.cancel();
        _ocr.close();
        unawaited(
          Future<void>.delayed(Duration.zero, () {
            if (mounted && widget.isCurrentOwner() && !widget.store.cancelled)
              widget.onComplete(receipt);
          }),
        );
        return true;
      },
    );
    c.addJavaScriptHandler(
      handlerName: 'pdfFailed',
      callback: (args) {
        if (!_valid(args, 1) || args[1] is! String) return false;
        // Do not expose arbitrary PDF/JS-origin text, paths, or exception details.
        _pause(
          'Local conversion paused. Saved reading pages are kept, and the original PDF is available.',
        );
        return true;
      },
    );
    _touch(const Duration(seconds: 60));
    unawaited(
      c.loadFile(assetFilePath: widget.store.edition.asset).catchError((Object _) {
        _pause('Could not load the local conversion engine.');
      }),
    );
  }

  Future<void> _start(InAppWebViewController c, WebUri? url) async {
    if (!_active ||
        _starting ||
        _started ||
        !_assetUrl(url) ||
        !identical(c.platform, _controller?.platform))
      return;
    _starting = true;
    try {
      bool ready = false;
      for (var attempt = 0; attempt < 100 && _active; attempt++) {
        try {
          ready = _true(
            await c.evaluateJavascript(
              source: '${widget.store.edition.requiresRevisionEnvelope ? "window.lumaNativePdfConverter?.revision === ${jsonEncode(widget.store.edition.revision)} && " : ""}typeof window.lumaNativePdfConverter?.start === "function" && typeof window.flutter_inappwebview?.callHandler === "function"',
            ),
          );
        } catch (_) {}
        if (ready) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!_active) return;
      if (!ready) {
        _pause('The local conversion engine did not become ready.');
        return;
      }
      final name = widget.displayName.split(RegExp(r'[/\\]')).last;
      widget.store.targetPage = widget.targetPage;
      final input = jsonEncode({
        'targetPage': widget.targetPage,
        if (widget.store.edition.requiresRevisionEnvelope) 'revision': widget.store.edition.revision,
        'id': widget.store.webId,
        'name': name.length > 500 ? name.substring(0, 500) : name,
        'size': widget.store.sourceBytes,
        'token': widget.store.token,
        'progressive': true,
        if (widget.store.resume != null) 'resume': widget.store.resume!.resume,
      });
      _started = true;
      _touch();
      await c.evaluateJavascript(
        source: 'void window.lumaNativePdfConverter.start($input);',
      );
    } catch (_) {
      _pause('The local conversion engine could not start.');
    }
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _ocr.close();
    if (!_finished) _cancelJs();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => InAppWebView(
    initialSettings: InAppWebViewSettings(
      javaScriptEnabled: true,
      javaScriptCanOpenWindowsAutomatically: false,
      supportMultipleWindows: false,
      useShouldOverrideUrlLoading: true,
      useShouldInterceptRequest: true,
      allowFileAccessFromFileURLs: false,
      allowUniversalAccessFromFileURLs: false,
      allowContentAccess: false,
      allowFileAccess: false,
      blockNetworkLoads: true,
      thirdPartyCookiesEnabled: false,
      cacheEnabled: false,
      incognito: true,
      mediaPlaybackRequiresUserGesture: true,
      useHybridComposition: true,
    ),
    onWebViewCreated: _register,
    onLoadStop: _start,
    shouldOverrideUrlLoading: (_, n) async =>
        (_assetUrl(n.request.url) ||
            (!_started && n.request.url?.toString() == 'about:blank'))
        ? NavigationActionPolicy.ALLOW
        : NavigationActionPolicy.CANCEL,
    shouldInterceptRequest: (_, r) async {
      if (_assetUrl(r.url) ||
          r.url.scheme == 'blob' ||
          r.url.scheme == 'data' ||
          (!_started && r.url.toString() == 'about:blank'))
        return null;
      return WebResourceResponse(
        statusCode: 403,
        reasonPhrase: 'Blocked',
        contentType: 'text/plain',
        data: Uint8List(0),
      );
    },
    onReceivedError: (_, r, __) {
      if (r.isForMainFrame == true)
        _pause('Could not load the local conversion engine.');
    },
    onCreateWindow: (_, __) async => false,
  );
}
