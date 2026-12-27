import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../core/book.dart';
import '../core/appearance.dart';
import '../core/reader_session.dart';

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
  bool _ready = false;
  Timer? _selectionTimer;
  int _selectionGeneration = 0;

  Future<void> _reportPage(int? page) async {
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
        pageOffset: widget.session.position.page == page
            ? widget.session.position.pageOffset
            : null,
      ),
    );
  }

  @override
  Future<void> previous() async {
    if (_controller.isReady)
      await _controller.goToPage(
        pageNumber: ((_controller.pageNumber ?? 1) - 1)
            .clamp(1, _controller.pageCount)
            .toInt(),
      );
  }

  @override
  Future<void> next() async {
    if (_controller.isReady)
      await _controller.goToPage(
        pageNumber: ((_controller.pageNumber ?? 1) + 1)
            .clamp(1, _controller.pageCount)
            .toInt(),
      );
  }

  @override
  Future<void> seek(double fraction) async {
    if (_controller.isReady)
      await _controller.goToPage(
        pageNumber: (1 + fraction.clamp(0, 1) * (_controller.pageCount - 1))
            .round(),
      );
  }

  void _selection(PdfTextSelection sel) {
    final generation = ++_selectionGeneration;
    _selectionTimer?.cancel();
    if (!sel.hasSelectedText || !sel.isCopyAllowed || sel.isSelectingAllText) {
      widget.session.setSelection('');
      return;
    }
    _selectionTimer = Timer(const Duration(milliseconds: 650), () async {
      // Use only already-loaded selected text; large/all-page extraction is not needed for word lookup.
      final text = sel.selectedTextIfLoaded;
      if (mounted && generation == _selectionGeneration)
        widget.session.setSelection(
          text != null && text.length <= 128 ? text : '',
        );
    });
  }

  @override
  void dispose() {
    _selectionTimer?.cancel();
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
      // Preserve actual PDF artwork; custom page recoloring is not yet enabled.
      textSelectionParams: PdfTextSelectionParams(
        onTextSelectionChange: _selection,
      ),
      linkHandlerParams: PdfLinkHandlerParams(
        onLinkTap: (link) {},
        enableAutoLinkDetection: false,
      ),
      onViewerReady: (document, controller) {
        if (!mounted) return;
        _ready = true;
        widget.session.attach(this);
        unawaited(_reportPage(controller.pageNumber ?? 1));
      },
      onPageChanged: (page) => unawaited(_reportPage(page)),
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
