import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../core/book.dart';
import '../core/appearance.dart';
import '../core/pdf_conversion_job.dart';

/// A conversion-only local WebView, never the public site. Flutter owns the
/// shell, library, consent, progress and file cache; PDF.js and the original
/// web workers produce actual derived EPUB ZIP bytes from local source ranges.
class NativePdfConversionView extends StatefulWidget {
  final NativeBook book;
  final ReaderAppearance appearance;
  final Directory cacheRoot;
  final void Function(ConvertedPdfArtifact) onConverted;
  final void Function(String) onFallback;
  const NativePdfConversionView({
    super.key,
    required this.book,
    required this.appearance,
    required this.cacheRoot,
    required this.onConverted,
    required this.onFallback,
  });
  @override
  State<NativePdfConversionView> createState() =>
      _NativePdfConversionViewState();
}

class _NativePdfConversionViewState extends State<NativePdfConversionView> {
  static const _asset = 'assets/pdf_conversion/converter.html';
  final _token = List.generate(
    16,
    (_) => Random.secure().nextInt(256),
  ).map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  PdfConversionJob? _job;
  InAppWebViewController? _controller;
  bool _started = false, _finished = false;
  Timer? _deadline;
  String _status = 'Preparing your EPUB reading copy…';
  double? _progress;
  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    try {
      final j = await PdfConversionJob.prepare(widget.book, widget.cacheRoot);
      if (!mounted || _finished) {
        await j.cancel();
        return;
      }
      _job = j;
      if (j.cached != null) {
        _finished = true;
        widget.onConverted(j.cached!);
        return;
      }
      setState(() => _status = 'Converting PDF to EPUB…');
    } on PdfConversionFallback catch (e) {
      _fallback(e.reason);
    } catch (_) {
      _fallback(
        'The PDF reading copy could not be prepared. The original is available.',
      );
    }
  }

  bool _assetUrl(WebUri? url) {
    if (url == null) return false;
    final u = Uri.tryParse(url.toString());
    return u != null &&
        u.scheme == 'file' &&
        !u.hasQuery &&
        !u.hasFragment &&
        (u.host.isEmpty || u.host == 'localhost') &&
        u.path.replaceAll(r'\', '/').endsWith('/flutter_assets/$_asset');
  }

  bool _valid(List<dynamic> args, int n) =>
      mounted &&
      !_finished &&
      _started &&
      args.length == n + 1 &&
      args.first == _token;
  void _fallback(String reason) {
    if (!mounted || _finished) return;
    _finished = true;
    _deadline?.cancel();
    final c = _controller;
    if (c != null)
      unawaited(
        c
            .evaluateJavascript(
              source: 'window.lumaNativePdfConverter?.cancel();',
            )
            .then<void>((_) {}, onError: (Object _, StackTrace __) {}),
      );
    final j = _job;
    if (j != null) unawaited(j.cancel());
    widget.onFallback(reason);
  }

  int? _integer(Object? x) =>
      x is num && x.isFinite && x == x.roundToDouble() ? x.toInt() : null;
  void _register(InAppWebViewController c) {
    _controller = c;
    c.addJavaScriptHandler(
      handlerName: 'pdfReadRange',
      callback: (args) async {
        if (!_valid(args, 2))
          throw const FormatException('Invalid range request');
        final begin = _integer(args[1]), end = _integer(args[2]);
        if (begin == null || end == null)
          throw const FormatException('Invalid range request');
        return await _job!.readRange(begin, end);
      },
    );
    c.addJavaScriptHandler(
      handlerName: 'pdfWriteChunk',
      callback: (args) async {
        if (!_valid(args, 2) || args[2] is! String) return false;
        final offset = _integer(args[1]);
        if (offset == null) return false;
        return await _job!.writeChunk(offset, args[2]);
      },
    );
    c.addJavaScriptHandler(
      handlerName: 'pdfProgress',
      callback: (args) {
        if (!_valid(args, 3) || args[3] is! String) return false;
        final page = _integer(args[1]),
            total = _integer(args[2]),
            phase = args[3] as String;
        if (page == null || total == null) return false;
        if (total < 1 ||
            total > 1200 ||
            page < 1 ||
            page > total ||
            !{'Reading', 'Preserving', 'Finishing'}.contains(phase))
          return false;
        setState(() {
          _status = phase == 'Finishing'
              ? 'Finishing your EPUB…'
              : '$phase $page of $total source pages…';
          _progress = phase == 'Reading'
              ? page / total * .7
              : phase == 'Preserving'
              ? null
              : .95;
        });
        return true;
      },
    );
    c.addJavaScriptHandler(
      handlerName: 'pdfComplete',
      callback: (args) async {
        if (!_valid(args, 1) || args[1] is! Map) return false;
        final m = args[1] as Map;
        final bytes = _integer(m['bytes']),
            pages = _integer(m['pages']),
            fixed = _integer(m['fixed']);
        if (bytes == null || pages == null || fixed == null) return false;
        try {
          final artifact = await _job!.finish(
            bytes: bytes,
            pages: pages,
            fixed: fixed,
          );
          if (!mounted || _finished) return false;
          _finished = true;
          _deadline?.cancel();
          widget.onConverted(artifact);
          return true;
        } catch (_) {
          _fallback(
            'The EPUB reading copy could not be saved. The original is available.',
          );
          return false;
        }
      },
    );
    c.addJavaScriptHandler(
      handlerName: 'pdfFailed',
      callback: (args) {
        if (!_valid(args, 1) || args[1] is! String) return false;
        final reason = args[1] as String;
        _fallback(
          reason.length <= 500 ? reason : 'The original PDF is available.',
        );
        return true;
      },
    );
    // Register all five local handlers before navigation. In WebView2 an
    // initialFile could start loading before Dart receives onWebViewCreated.
    unawaited(
      c.loadFile(assetFilePath: _asset).catchError((Object _) {
        _fallback(
          'The local EPUB converter asset could not be loaded. The original is available.',
        );
      }),
    );
    _deadline = Timer(
      const Duration(seconds: 35),
      () => _fallback(
        'The local EPUB converter did not become ready. The original is available.',
      ),
    );
  }

  Future<void> _start(InAppWebViewController c, WebUri? url) async {
    if (_started || _finished || _job == null) return;
    if (!_assetUrl(url)) {
      if (url?.toString() != 'about:blank')
        debugPrint(
          'LUMA_CONVERSION_STAGE Untrusted or unexpected asset URL (blocked)',
        );
      return;
    }
    debugPrint('LUMA_CONVERSION_STAGE Trusted local conversion asset loaded');
    _started = true;
    final name = widget.book.name.split(RegExp(r'[/\\]')).last;
    final input = jsonEncode({
      'id': _job!.webId,
      'name': name.length > 500 ? name.substring(0, 500) : name,
      'size': widget.book.bytes,
      'token': _token,
    });
    try {
      final ready = await c.evaluateJavascript(
        source: 'typeof window.lumaNativePdfConverter?.start === "function"',
      );
      if (ready != true && ready != 'true') {
        _fallback(
          'The local EPUB converter did not initialize. The original is available.',
        );
        return;
      }
      if (!mounted || _finished) return;
      _deadline?.cancel();
      _deadline = Timer(
        const Duration(minutes: 12),
        () => _fallback(
          'The PDF conversion took too long. The original is available.',
        ),
      );
      await c.evaluateJavascript(
        source: 'void window.lumaNativePdfConverter.start($input);',
      );
    } catch (_) {
      _fallback(
        'The local EPUB converter could not be started. The original is available.',
      );
    }
  }

  @override
  void dispose() {
    _deadline?.cancel();
    final j = _job;
    if (!_finished && j != null) unawaited(j.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      if (_job != null && _job!.cached == null && !_finished)
        Positioned(
          width: 2,
          height: 2,
          left: 0,
          top: 0,
          child: InAppWebView(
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
            onConsoleMessage: (controller, message) {
              const stages = {
                'LUMA_CONVERSION_STAGE Bridge active':
                    'Connecting local PDF source…',
                'LUMA_CONVERSION_STAGE PDF worker initializing':
                    'Starting local PDF worker…',
                'LUMA_CONVERSION_STAGE PDF worker ready':
                    'Loading PDF document…',
                'LUMA_CONVERSION_STAGE PDF document ready':
                    'Reading source pages…',
                'LUMA_CONVERSION_STAGE EPUB pack worker initializing':
                    'Starting EPUB packaging worker…',
                'LUMA_CONVERSION_STAGE EPUB pack worker ready':
                    'EPUB packaging worker ready…',
                'LUMA_CONVERSION_STAGE Loading source page':
                    'Loading source page…',
                'LUMA_CONVERSION_STAGE Extracting page text':
                    'Extracting page text…',
                'LUMA_CONVERSION_STAGE Page text extracted':
                    'Page text extracted…',
                'LUMA_CONVERSION_STAGE Inspecting source graphics':
                    'Inspecting source graphics…',
                'LUMA_CONVERSION_STAGE Source graphics inspected':
                    'Source graphics inspected…',
                'LUMA_CONVERSION_STAGE Laying out EPUB page':
                    'Laying out EPUB page…',
                'LUMA_CONVERSION_STAGE EPUB page laid out':
                    'EPUB page laid out…',
                'LUMA_CONVERSION_STAGE Packing EPUB': 'Packing your EPUB…',
                'LUMA_CONVERSION_STAGE Saving EPUB': 'Saving the private EPUB…',
              };
              final status = stages[message.message];
              if (status != null && mounted && !_finished) {
                debugPrint(message.message);
                setState(() => _status = status);
              }
            },
            shouldOverrideUrlLoading: (c, n) async =>
                (_assetUrl(n.request.url) ||
                    (!_started && n.request.url?.toString() == 'about:blank'))
                ? NavigationActionPolicy.ALLOW
                : NavigationActionPolicy.CANCEL,
            shouldInterceptRequest: (c, r) async {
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
            onReceivedError: (c, r, e) {
              if (r.isForMainFrame == true)
                _fallback(
                  'The local EPUB converter could not load. The original is available.',
                );
            },
          ),
        ),
      ColoredBox(
        color: widget.appearance.background,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(value: _progress),
                  const SizedBox(height: 16),
                  Text(_status, textAlign: TextAlign.center),
                  const SizedBox(height: 10),
                  TextButton(
                    onPressed: () => _fallback(
                      'Conversion cancelled. Reading original PDF.',
                    ),
                    child: const Text('Read original PDF'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ],
  );
}
