import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../core/book.dart';
import '../core/appearance.dart';
import '../core/reader_session.dart';
import '../marks/local_marks.dart';
import '../marks/pdf_marks.dart';
import 'pdf_source_location.dart';

/// Native PDFium viewer. Uses the actual original PDF bytes and page count,
/// not a screenshot/text conversion.
class NativePdfSurface extends StatefulWidget {
  final NativeBook book;
  final ReaderAppearance appearance;
  final ReaderSession session;
  const NativePdfSurface({
    super.key,
    required this.book,
    required this.appearance,
    required this.session,
  });
  @override
  State<NativePdfSurface> createState() => _NativePdfSurfaceState();
}

class _NativePdfSurfaceState extends State<NativePdfSurface>
    implements ReaderNavigation {
  final PdfViewerController _controller = PdfViewerController();
  bool _ready = false, _turnInFlight = false;
  int? _requestedPage, _turnTarget;
  Timer? _selectionTimer;
  int _selectionGeneration = 0;

  int _markPaintRevision = -1;
  @override
  void initState() {
    super.initState();
    widget.session.marks?.addListener(_marksChanged);
  }

  void _marksChanged() {
    final marks = widget.session.marks;
    if (mounted &&
        marks != null &&
        marks.isActive &&
        marks.paintRevision != _markPaintRevision &&
        _controller.isReady) {
      _markPaintRevision = marks.paintRevision;
      _controller.invalidate();
    }
  }

  Future<bool> _revealMark(MarkTarget target) async {
    final marks = widget.session.marks, n = target.anchor['page'];
    if (!mounted ||
        !_ready ||
        !_controller.isReady ||
        marks == null ||
        !marks.isActive ||
        marks.variant != 'pdf' ||
        target.variant != 'pdf' ||
        n is! int ||
        n < 1 ||
        n > _controller.pageCount)
      return false;
    try {
      final r = (target.anchor['rects'] as List).first;
      final layout = _controller.layout.pageLayouts[n - 1];
      final rect = Rect.fromLTWH(
        layout.left + (r['x'] as double) * layout.width,
        layout.top + (r['y'] as double) * layout.height,
        (r['w'] as double) * layout.width,
        (r['h'] as double) * layout.height,
      );
      if (rect.isEmpty || !rect.isFinite) return false;
      await _controller.goToPosition(
        documentOffset: rect.topLeft,
        zoom: _controller.currentZoom,
      );
      return mounted &&
          marks.isActive &&
          _controller.isReady &&
          _controller.visibleRect.overlaps(rect);
    } catch (_) {
      return false;
    }
  }

  Future<void> _reportPage(
    int? page, {
    double? restoredOffset,
    bool restoring = false,
  }) async {
    if (!mounted || !_ready || page == null || !_controller.isReady) return;
    final count = _controller.pageCount;
    if (count < 1) return;
    final fraction = count == 1 ? 1.0 : (page - 1) / (count - 1);
    await widget.session.setPosition(
      ReaderPosition(
        page: page,
        fraction: fraction,
        pageCount: count,
        // Same source page retains the locally saved reflow anchor when the
        // user temporarily views Original. Moving to another original page
        // intentionally starts that page's reflow at its beginning.
        pageOffset:
            restoredOffset ??
            (widget.session.position.page == page
                ? widget.session.position.pageOffset
                : null),
      ),
      persist: !restoring,
    );
  }

  Duration get _pageTurnDuration =>
      MediaQuery.maybeOf(context)?.disableAnimations == true
      ? Duration.zero
      : const Duration(milliseconds: 205);

  // pdfrx cancels an active goToPage when another navigation starts. Keep
  // direct Next/Previous and jump requests serialized; rapid taps accumulate
  // against the requested page, not the stale pageNumber during animation.
  Future<void> _goToPage(int page) async {
    if (!mounted || !_ready || !_controller.isReady) return;
    _requestedPage = page.clamp(1, _controller.pageCount).toInt();
    if (_turnInFlight) return;
    _turnInFlight = true;
    try {
      while (mounted && _controller.isReady && _requestedPage != null) {
        final target = _requestedPage!;
        _requestedPage = null;
        _turnTarget = target;
        try {
          await _controller.goToPage(
            pageNumber: target,
            anchor: PdfPageAnchor.center,
            duration: _pageTurnDuration,
          );
        } catch (_) {
          // Never report the requested page as actual on cancellation.
        }
        if (!mounted || !_controller.isReady) break;
        final actual = _controller.pageNumber;
        if (actual != null &&
            actual >= 1 &&
            actual <= _controller.pageCount &&
            _controller.visibleRect.overlaps(
              _controller.layout.pageLayouts[actual - 1],
            )) {
          await _reportPage(actual);
        }
        _turnTarget = null;
      }
    } finally {
      _turnInFlight = false;
      _turnTarget = null;
      if (!mounted) _requestedPage = null;
    }
  }

  int get _turnBase =>
      _requestedPage ?? _turnTarget ?? _controller.pageNumber ?? 1;

  @override
  Future<void> previous() async {
    if (_controller.isReady) await _goToPage(_turnBase - 1);
  }

  @override
  Future<void> next() async {
    if (_controller.isReady) await _goToPage(_turnBase + 1);
  }

  @override
  Future<void> seek(double fraction) async {
    if (_controller.isReady && fraction.isFinite) {
      await _goToPage(
        (1 + fraction.clamp(0, 1) * (_controller.pageCount - 1)).round(),
      );
    }
  }

  void _selection(PdfTextSelection sel) {
    final generation = ++_selectionGeneration;
    final marks = widget.session.marks;
    marks?.select(null);
    _selectionTimer?.cancel();
    if (!sel.hasSelectedText || !sel.isCopyAllowed || sel.isSelectingAllText) {
      widget.session.setSelection('');
      return;
    }
    _selectionTimer = Timer(const Duration(milliseconds: 650), () async {
      // Use only already-loaded selected text; large/all-page extraction is not needed for word lookup.
      final text = sel.selectedTextIfLoaded;
      try {
        final target = await capturePdfMark(sel, _controller);
        if (mounted &&
            generation == _selectionGeneration &&
            marks?.isActive == true)
          marks?.select(target);
      } catch (_) {
        if (mounted && generation == _selectionGeneration) marks?.select(null);
      }
      if (mounted && generation == _selectionGeneration)
        widget.session.setSelection(
          text != null && text.length <= 128 ? text : '',
        );
    });
  }

  @override
  void dispose() {
    _selectionTimer?.cancel();
    _selectionGeneration++;
    widget.session.marks?.removeListener(_marksChanged);
    if (widget.session.marks?.reveal == _revealMark)
      widget.session.marks?.reveal = null;
    widget.session.marks?.select(null);
    widget.session.detach(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PdfViewer.file(
    widget.book.localPath,
    controller: _controller,
    initialPageNumber: widget.session.position.page ?? 1,
    params: PdfViewerParams(
      backgroundColor: widget.appearance.background,
      // Match web Original's default one fitted page, with native PDFium
      // horizontal paging. Keep native selection, zoom, pan and mark paint.
      layoutStrategy: const SequentialPagesLayout(
        scrollDirection: Axis.horizontal,
        fitMode: PdfFitMode.fit,
      ),
      paging: PdfPaging(duration: _pageTurnDuration),
      pageAnchor: PdfPageAnchor.center,
      pageAnchorEnd: PdfPageAnchor.center,
      // Preserve actual PDF artwork; non-destructive local mark overlay.
      pagePaintCallbacks: [
        (canvas, rect, page) {
          final marks = widget.session.marks;
          if (marks?.isActive == true)
            paintPdfMarks(canvas, rect, page, marks!.rows);
        },
      ],
      textSelectionParams: PdfTextSelectionParams(
        onTextSelectionChange: _selection,
      ),
      linkHandlerParams: PdfLinkHandlerParams(
        onLinkTap: (link) {},
        enableAutoLinkDetection: false,
      ),
      onViewerReady: (document, controller) async {
        if (!mounted) return;
        final saved = widget.session.position;
        final target = resolvePdfSourceLocation(
          count: controller.pageCount,
          page: saved.page,
          pageOffset: saved.pageOffset,
          fraction: saved.fraction,
        );
        if (saved.page == null && target.page != controller.pageNumber) {
          // Portable fraction from another representation is not page 1.
          try {
            await controller.goToPage(pageNumber: target.page);
          } catch (_) {}
        }
        if (!mounted) return;
        _ready = true;
        widget.session.attach(this);
        final marks = widget.session.marks;
        if (marks?.isActive == true) {
          marks!.reveal = _revealMark;
          _marksChanged();
        }
        await _reportPage(
          controller.pageNumber,
          restoring: true,
          restoredOffset: controller.pageNumber == target.page
              ? target.offset
              : null,
        );
      },
      onPageChanged: (page) {
        // Programmatic requests report the genuine settled current page once;
        // intermediate viewport callbacks must not overwrite that anchor.
        if (!_turnInFlight) unawaited(_reportPage(page));
      },
      errorBannerBuilder: (context, error, stack, ref) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted)
            widget.session.setError(
              'Unable to open this PDF. It may be damaged or password-protected.',
            );
        });
        return const Center(
          child: Text(
            'Unable to open this PDF. It may be damaged or password-protected.',
          ),
        );
      },
    ),
  );
}
