import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../core/appearance.dart';
import '../core/book.dart';
import '../core/pdf_reflow.dart';
import '../core/reader_session.dart';
import 'pdf_surface.dart';
import 'pdf_source_location.dart';

enum PdfReadingMode { auto, original }

/// Keep one library identity and original source page anchors. Automatic
/// Reading view is extracted locally, page-by-page (not an exported EPUB).
/// The original PDF mode remains the existing full-featured native viewer.
class NativePdfReadingSurface extends StatelessWidget {
  final NativeBook book;
  final ReaderAppearance appearance;
  final ReaderSession session;
  final PdfReadingMode readingMode;
  const NativePdfReadingSurface({
    super.key,
    required this.book,
    required this.appearance,
    required this.session,
    this.readingMode = PdfReadingMode.auto,
  });
  @override
  Widget build(BuildContext context) {
    if (readingMode == PdfReadingMode.original) {
      return NativePdfSurface(
        key: ObjectKey(session),
        book: book,
        appearance: appearance,
        session: session,
      );
    }
    return PdfDocumentViewBuilder.file(
      book.localPath,
      key: ObjectKey(session),
      loadingBuilder: (_) => const Center(child: CircularProgressIndicator()),
      errorBuilder: (context, error, stack) => NativePdfSurface(
        book: book,
        appearance: appearance,
        session: session,
      ),
      builder: (context, document) {
        if (document == null)
          return const Center(child: CircularProgressIndicator());
        if (document.permissions?.allowsCopying == false ||
            document.pages.isEmpty ||
            document.pages.length > 1200) {
          return Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Reading view unavailable for this PDF. Showing original.',
                ),
              ),
              Expanded(
                child: NativePdfSurface(
                  book: book,
                  appearance: appearance,
                  session: session,
                ),
              ),
            ],
          );
        }
        return _LocalReflow(
          key: ObjectKey(document),
          book: book,
          appearance: appearance,
          session: session,
          document: document,
        );
      },
    );
  }
}

class _LocalReflow extends StatefulWidget {
  final NativeBook book;
  final ReaderAppearance appearance;
  final ReaderSession session;
  final PdfDocument document;
  const _LocalReflow({
    super.key,
    required this.book,
    required this.appearance,
    required this.session,
    required this.document,
  });
  @override
  State<_LocalReflow> createState() => _LocalReflowState();
}

class _LocalReflowState extends State<_LocalReflow>
    implements ReaderNavigation {
  final _scroll = ScrollController(), _viewport = GlobalKey();
  final _cache = LinkedHashMap<int, ReflowPage>();
  final _pending = LinkedHashMap<int, Completer<ReflowPage?>>();
  final _cells = <int, BuildContext>{};
  Timer? _debounce;
  bool _extracting = false, _jumping = true;
  int? _processing;
  int _anchor = 1, _page = 1, _epoch = 0;
  double _targetOffset = 0;
  Key _centerKey = const ValueKey('pdf-reflow-center-0');
  int get _count => widget.document.pages.length;
  @override
  void initState() {
    super.initState();
    final pos = widget.session.position;
    final location = resolvePdfSourceLocation(
      count: _count,
      page: pos.page,
      pageOffset: pos.pageOffset,
      fraction: pos.fraction,
    );
    _anchor = _page = location.page;
    _targetOffset = location.offset;
    _scroll.addListener(_scheduleReport);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.session.attach(this);
        _restore();
      }
    });
  }

  // Sequential extraction only; canceled offscreen queued cells must not
  // accumulate work. Cache holds at most four actual source pages of prose.
  Future<ReflowPage?> _request(int page) {
    final cached = _cache.remove(page);
    if (cached != null) {
      _cache[page] = cached;
      return Future.value(cached);
    }
    final old = _pending[page];
    if (old != null) return old.future;
    final c = Completer<ReflowPage?>();
    _pending[page] = c;
    unawaited(_drain());
    return c.future;
  }

  Future<void> _drain() async {
    if (_extracting) return;
    _extracting = true;
    try {
      while (mounted && _pending.isNotEmpty) {
        // Prioritize anchor/visible vicinity rather than stale traversal order.
        final wanted = _pending.keys.reduce(
          (a, b) => (a - _page).abs() <= (b - _page).abs() ? a : b,
        );
        final completer = _pending[wanted]!;
        _processing = wanted;
        final p = await extractReflowPage(widget.document.pages[wanted - 1]);
        if (!mounted) {
          if (!completer.isCompleted) completer.complete(null);
          return;
        }
        _cache[wanted] = p;
        while (_cache.length > 4) _cache.remove(_cache.keys.first);
        _pending.remove(wanted);
        _processing = null;
        if (!completer.isCompleted) completer.complete(p);
      }
    } finally {
      _processing = null;
      _extracting = false;
    }
  }

  void _register(int n, BuildContext context) {
    if (mounted) _cells[n] = context;
  }

  void _unregister(int n, BuildContext context) {
    if (identical(_cells[n], context)) _cells.remove(n);
    if (n != _processing && !_cells.containsKey(n)) {
      final c = _pending.remove(n);
      if (c != null && !c.isCompleted) c.complete(null);
    }
  }

  void _ready(int n, int epoch) {
    if (!mounted || epoch != _epoch) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || epoch != _epoch) return;
      if (n == _anchor && _jumping)
        _restore();
      else
        _scheduleReport();
    });
  }

  (double, double)? _bounds(int n) {
    final viewport = _viewport.currentContext?.findRenderObject();
    final object = _cells[n]?.findRenderObject();
    if (viewport is! RenderBox ||
        object is! RenderBox ||
        !viewport.attached ||
        !object.attached ||
        !object.hasSize)
      return null;
    final top = object.localToGlobal(Offset.zero, ancestor: viewport).dy;
    return (top, object.size.height);
  }

  void _restore() {
    if (!mounted || !_scroll.hasClients || !_cache.containsKey(_anchor)) return;
    final b = _bounds(_anchor);
    if (b == null) return;
    // SliverList uses a center anchor; preceding pages can be reached by
    // scrolling upward. Their insertion does not shift the current anchor.
    final desired = (_scroll.offset + b.$1 + b.$2 * _targetOffset)
        .clamp(
          _scroll.position.minScrollExtent,
          _scroll.position.maxScrollExtent,
        )
        .toDouble();
    if ((_scroll.offset - desired).abs() > 1) _scroll.jumpTo(desired);
    _jumping = false;
    _scheduleReport();
  }

  void _scheduleReport() {
    if (!mounted || _jumping) return;
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 220),
      () => unawaited(_report()),
    );
  }

  Future<void> _report() async {
    if (!mounted || _jumping) return;
    int? n;
    double local = 0, best = double.infinity;
    for (final k in _cells.keys.toList()) {
      final b = _bounds(k);
      if (b == null || b.$2 <= 0) continue;
      // The page that contains the viewport's top reading line is the stable
      // source anchor even when several short pages are visible simultaneously.
      const guide = 0.0;
      final distance = guide < b.$1
          ? b.$1 - guide
          : guide > b.$1 + b.$2
          ? guide - (b.$1 + b.$2)
          : 0.0;
      if (distance < best) {
        best = distance;
        n = k;
        local = ((guide - b.$1) / b.$2).clamp(0, 1).toDouble();
      }
    }
    if (n == null) return;
    _page = n;

    final fraction = ((n - 1 + local) / _count).clamp(0, 1).toDouble();
    try {
      await widget.session.setPosition(
        ReaderPosition(
          page: n,
          pageCount: _count,
          fraction: fraction,
          pageOffset: local,
        ),
      );
    } catch (_) {
      if (mounted)
        widget.session.setError('Could not save your reading position.');
    }
  }

  Future<void> _jump(int n, {double offset = 0}) async {
    if (!mounted) return;
    final page = n.clamp(1, _count).toInt();
    _debounce?.cancel();
    widget.session.setSelection('');
    setState(() {
      _anchor = _page = page;
      _targetOffset = offset;

      _jumping = true;
      _epoch++;
      _centerKey = ValueKey('pdf-reflow-center-$_epoch');
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      _restore();
    });
  }

  @override
  Future<void> previous() => _jump(_page - 1);
  @override
  Future<void> next() => _jump(_page + 1);
  @override
  Future<void> seek(double f) {
    final location = resolvePdfSourceLocation(count: _count, fraction: f);
    return _jump(location.page, offset: location.offset);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.dispose();
    widget.session.detach(this);
    for (final c in _pending.values) {
      if (!c.isCompleted) c.complete(null);
    }
    _pending.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.appearance;
    Widget pageCell(int n) => _ReflowCell(
      key: ValueKey('$_epoch-$n'),
      page: n,
      epoch: _epoch,
      document: widget.document,
      appearance: a,
      request: _request,
      register: _register,
      unregister: _unregister,
      onReady: _ready,
    );
    return ColoredBox(
      color: a.background,
      child: SelectionArea(
        onSelectionChanged: (selection) {
          final text = selection?.plainText.trim() ?? '';
          widget.session.setSelection(text.length <= 128 ? text : '');
        },
        child: Scrollbar(
          controller: _scroll,
          child: CustomScrollView(
            key: _viewport,
            controller: _scroll,
            center: _centerKey,
            // Bound offscreen builder work: only current viewport and a few
            // adjacent rows. No complete book conversion or raster cache.
            cacheExtent: 300,
            slivers: [
              if (_anchor > 1)
                SliverList.builder(
                  itemCount: _anchor - 1,
                  itemBuilder: (_, i) => pageCell(_anchor - 1 - i),
                ),
              SliverList.builder(
                key: _centerKey,
                itemCount: _count - _anchor + 1,
                itemBuilder: (_, i) => pageCell(_anchor + i),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReflowCell extends StatefulWidget {
  final int page, epoch;
  final PdfDocument document;
  final ReaderAppearance appearance;
  final Future<ReflowPage?> Function(int) request;
  final void Function(int, BuildContext) register, unregister;
  final void Function(int, int) onReady;
  const _ReflowCell({
    super.key,
    required this.page,
    required this.epoch,
    required this.document,
    required this.appearance,
    required this.request,
    required this.register,
    required this.unregister,
    required this.onReady,
  });
  @override
  State<_ReflowCell> createState() => _ReflowCellState();
}

class _ReflowCellState extends State<_ReflowCell> {
  ReflowPage? _loaded;
  @override
  void initState() {
    super.initState();
    widget.register(widget.page, context);
    widget.request(widget.page).then((value) {
      if (!mounted || value == null) return;
      setState(() => _loaded = value);
      widget.onReady(widget.page, widget.epoch);
    });
  }

  @override
  void dispose() {
    widget.unregister(widget.page, context);
    super.dispose();
  }

  TextAlign _align(ReaderAppearance a) => switch (a.alignment) {
    'justify' => TextAlign.justify,
    'center' => TextAlign.center,
    'right' => TextAlign.right,
    _ => TextAlign.start,
  };
  @override
  Widget build(BuildContext context) {
    final p = _loaded, a = widget.appearance;
    if (p == null)
      return SizedBox(
        height: math.max(300, MediaQuery.sizeOf(context).height * .7),
        child: Center(child: Text('Preparing source page ${widget.page}…')),
      );
    final margin = (a.margin ?? 24)
        .clamp(0, math.min(100, MediaQuery.sizeOf(context).width * .24))
        .toDouble();
    final style = TextStyle(
      // Match the approved web PDF prose default: Georgia/serif. Use only
      // installed system families, so the Android package stays small.
      fontFamily: a.fontFamily.isEmpty ? 'Georgia' : a.fontFamily,
      fontFamilyFallback: a.fontFamily.isEmpty
          ? const ['Times New Roman', 'Noto Serif', 'serif']
          : null,
      fontSize: a.fontSize,
      height: a.lineHeight,
      color: a.foreground,
      letterSpacing: (a.letterSpacing ?? 0) * a.fontSize,
      wordSpacing: (a.wordSpacing ?? 0) * a.fontSize,
    );
    final page = widget.document.pages[widget.page - 1];
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: margin, vertical: 10),
      child: LayoutBuilder(
        builder: (context, box) {
          final available = math.max(80.0, box.maxWidth);
          final width = math.min(available, math.max(80.0, a.contentWidth));
          return Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: p.supported ? width : available,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!p.supported) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        p.originalReason ?? 'Original page preserved.',
                        style: style.copyWith(fontSize: 12, height: 1.4),
                      ),
                    ),
                    SizedBox(
                      height: math.min(
                        available * page.height / math.max(page.width, 1),
                        3600,
                      ),
                      child: PdfPageView(
                        document: widget.document,
                        pageNumber: widget.page,
                        maximumDpi: 150,
                      ),
                    ),
                  ] else ...[
                    for (final block in p.blocks)
                      Padding(
                        padding: EdgeInsets.only(
                          bottom: (a.paragraphSpacing ?? .75) * a.fontSize,
                          left: block.quote || block.list
                              ? math.min(
                                      3,
                                      block.indentEm + (block.quote ? 1 : 0),
                                    ) *
                                    a.fontSize
                              : 0,
                          right: block.quote ? a.fontSize : 0,
                        ),
                        child: Text.rich(
                          TextSpan(
                            children: [
                              if (!block.heading &&
                                  !block.quote &&
                                  !block.list &&
                                  !block.caption &&
                                  block.indentEm >= .65)
                                // Visual source first-line indent; no fabricated word.
                                WidgetSpan(
                                  child: SizedBox(
                                    width: block.indentEm * a.fontSize,
                                  ),
                                ),
                              TextSpan(text: block.text),
                            ],
                          ),
                          textAlign: block.centered
                              ? TextAlign.center
                              : block.heading || block.list
                              ? TextAlign.start
                              : _align(a),
                          style: block.heading
                              ? style.copyWith(
                                  fontSize: a.fontSize * 1.35,
                                  fontWeight: FontWeight.w600,
                                )
                              : block.caption
                              ? style.copyWith(fontSize: a.fontSize * .85)
                              : style,
                        ),
                      ),
                  ],
                  Text(
                    'Source page ${widget.page}',
                    textAlign: TextAlign.center,
                    style: style.copyWith(
                      fontSize: 11,
                      height: 1.2,
                      color: a.foreground.withValues(alpha: .65),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
