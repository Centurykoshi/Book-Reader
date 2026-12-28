import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'luma_theme.dart';
import 'luma_ui_contract.dart';

const lumaPagePreviewDebounce = Duration(milliseconds: 64);
const lumaPagePreviewTimeout = Duration(milliseconds: 1400);

/// The web's footer-anchored preview dock, rather than a navigation modal.
/// Its draft is disposable: scrubbing reads a detached renderer preview and
/// never moves the real chapter, changes bookmarks or persists a location.
class LumaPagePreviewDock extends StatefulWidget {
  const LumaPagePreviewDock({
    super.key,
    required this.location,
    required this.palette,
    required this.title,
    required this.preview,
    required this.go,
    required this.stillCurrent,
    required this.close,
  });
  final LumaEpubLocation location;
  final LumaPalette palette;
  final String title;
  final Future<LumaPagePreview?> Function(int value) preview;
  final Future<bool> Function(int value) go;
  final bool Function() stillCurrent;
  final VoidCallback close;

  @override
  State<LumaPagePreviewDock> createState() => _LumaPagePreviewDockState();
}

class _LumaPagePreviewDockState extends State<LumaPagePreviewDock> {
  final _sliderFocus = FocusNode(debugLabel: 'Page preview slider');
  final _dockFocus = FocusNode(debugLabel: 'Page preview dock');
  Timer? _debounce, _timeout;
  int _serial = 0;
  late int _draft;
  bool _busy = false, _committing = false;
  bool _closed = false;
  String? _status;
  LumaPagePreview? _content;

  @override
  void initState() {
    super.initState();
    _draft = widget.location.value;
    _update(_draft, repaint: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_closed && widget.stillCurrent()) {
        (widget.location.minimum == widget.location.maximum
                ? _dockFocus
                : _sliderFocus)
            .requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(LumaPagePreviewDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A progressive generation can expose more of the same source book.
    // Recheck availability; do not reset the reader's draft to live progress.
    final before = oldWidget.location, now = widget.location;
    if (before.minimum != now.minimum ||
        before.maximum != now.maximum ||
        before.ready != now.ready ||
        before.sourcePages != now.sourcePages) {
      _update(_draft.clamp(now.minimum, now.maximum).toInt());
    }
  }

  bool _valid(int serial) =>
      mounted && !_closed && serial == _serial && widget.stillCurrent();

  void _invalidate() {
    _serial++;
    _debounce?.cancel();
    _timeout?.cancel();
    _debounce = null;
    _timeout = null;
  }

  void _set(VoidCallback update, {bool repaint = true}) {
    if (repaint) {
      setState(update);
    } else {
      update();
    }
  }

  void _update(int target, {bool repaint = true}) {
    if (_closed || _committing) return;
    _invalidate();
    final allowed = widget.location.available(target);
    _set(() {
      _draft = target;
      _busy = allowed;
      _status = allowed ? null : 'Page $target is not yet ready.';
      if (!allowed) _content = null;
    }, repaint: repaint);
    if (!allowed) return;
    final serial = _serial;
    _debounce = Timer(lumaPagePreviewDebounce, () async {
      if (!_valid(serial)) return;
      _timeout = Timer(lumaPagePreviewTimeout, () {
        if (!_valid(serial)) return;
        _invalidate(); // late responses cannot appear on another page
        setState(() {
          _busy = false;
          _content = null;
          _status = 'Preview unavailable';
        });
      });
      LumaPagePreview? result;
      try {
        result = await widget.preview(target);
      } catch (_) {
        // Navigation is still available for a genuinely ready target.
      }
      if (!_valid(serial)) return;
      _timeout?.cancel();
      _timeout = null;
      setState(() {
        _busy = false;
        _content = result?.hasContent == true ? result : null;
        _status = _content == null ? 'Preview unavailable' : null;
      });
    });
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    _invalidate();
    widget.close();
  }

  Future<void> _choose() async {
    if (_closed || _committing || !widget.stillCurrent()) return;
    final target = _draft;
    if (!widget.location.available(target)) {
      _update(target);
      return;
    }
    if (target == widget.location.value) {
      _close();
      return;
    }
    _invalidate();
    setState(() {
      _committing = true;
      _busy = false;
    });
    bool accepted = false;
    try {
      accepted = await widget.go(target);
    } catch (_) {
      // The real navigation bridge decides acceptance.
    }
    if (!mounted || _closed || !widget.stillCurrent()) return;
    if (accepted) {
      _close();
      return;
    }
    setState(() {
      _committing = false;
      _content = null;
      _status = 'Could not open this position. Try again.';
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _close();
      return KeyEventResult.handled;
    }
    if (_sliderFocus.hasFocus && event.logicalKey == LogicalKeyboardKey.enter) {
      unawaited(_choose());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored; // ordinary slider and button keys
  }

  @override
  void dispose() {
    _closed = true;
    _invalidate();
    _sliderFocus.dispose();
    _dockFocus.dispose();
    super.dispose();
  }

  Widget _message(String text) => Center(
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(color: widget.palette.dim, fontSize: 13.8),
    ),
  );

  Widget _previewContent() {
    final p = widget.palette, content = _content;
    if (content == null) return _message(_status ?? 'Loading preview…');
    if (content.hasImage) {
      return LayoutBuilder(
        builder: (context, bounds) {
          final dpr = MediaQuery.devicePixelRatioOf(context);
          // Decode only a card-sized thumbnail, preserving the raster's
          // aspect ratio and the original embedded bytes.
          final width = (bounds.maxWidth * dpr).ceil().clamp(1, 1024).toInt();
          final height = (bounds.maxHeight * dpr).ceil().clamp(1, 1024).toInt();
          return Center(
            child: Image(
              image: ResizeImage(
                MemoryImage(content.image!),
                width: width,
                height: height,
                policy: ResizeImagePolicy.fit,
              ),
              fit: BoxFit.contain,
              gaplessPlayback: false,
              semanticLabel: 'Original page artwork',
              errorBuilder: (_, __, ___) => _message('Preview unavailable'),
            ),
          );
        },
      );
    }
    // The web clips a five-paragraph excerpt, softly fading the last 15 px.
    // This is actual detached text, not an invented mini-page screenshot.
    return ClipRect(
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: const [Colors.white, Colors.white, Colors.transparent],
          stops: [
            0.0,
            math.max(0.0, 1 - 15 / math.max(1.0, bounds.height)),
            1.0,
          ],
        ).createShader(bounds),
        child: SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (content.lead?.trim().isNotEmpty == true)
                Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: 11),
                  child: Text(
                    content.lead!,
                    style: TextStyle(
                      fontFamily: 'Georgia',
                      fontFamilyFallback: const [
                        'Times New Roman',
                        'Noto Serif',
                        'serif',
                      ],
                      color: p.ink,
                      fontSize: 18.24,
                      height: 1.15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              for (final line in content.lines.take(5))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    line,
                    style: TextStyle(
                      fontFamily: 'Georgia',
                      color: p.ink,
                      fontSize: 16,
                      height: 1.42,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card(double width, double height, double bodyPadding) {
    final p = widget.palette;
    final canPreviewJump =
        !_busy &&
        !_committing &&
        widget.location.available(_draft) &&
        (_content?.hasContent ?? false);
    return SizedBox(
      key: const ValueKey('luma-page-preview-card'),
      width: width,
      height: height,
      child: Material(
        clipBehavior: Clip.antiAlias,
        color: p.paper,
        elevation: 12,
        shadowColor: const Color(0x6b171e20),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(color: p.line),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(bodyPadding, 34, bodyPadding, 11),
              child: Column(
                children: [
                  Expanded(
                    child: Opacity(
                      opacity: _busy ? .47 : 1,
                      child: KeyedSubtree(
                        key: ValueKey(
                          _busy
                              ? 'luma-page-preview-loading'
                              : (_content?.hasContent == true
                                    ? 'luma-page-preview-ready'
                                    : 'luma-page-preview-unavailable'),
                        ),
                        child: _previewContent(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  ExcludeSemantics(
                    child: Text(
                      widget.location.targetLabel(_draft),
                      key: const ValueKey('luma-page-preview-fraction'),
                      style: TextStyle(
                        fontSize: 13.1,
                        color: p.ink,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Positioned.fill(
              child: Semantics(
                label:
                    'Go to previewed ' +
                    widget.location.spokenTarget(_draft).toLowerCase(),
                button: true,
                enabled: canPreviewJump,
                child: InkWell(
                  key: const ValueKey('luma-page-preview-jump'),
                  onTap: canPreviewJump ? () => unawaited(_choose()) : null,
                  borderRadius: BorderRadius.circular(13),
                  mouseCursor: canPreviewJump
                      ? SystemMouseCursors.click
                      : SystemMouseCursors.basic,
                ),
              ),
            ),
            PositionedDirectional(
              top: 2,
              end: 4,
              child: IconButton(
                key: const ValueKey('luma-page-preview-close'),
                onPressed: _close,
                tooltip: 'Close page preview',
                color: p.ink,
                icon: const Icon(Icons.close, size: 21),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 39,
                  height: 35,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dock(double width) {
    final p = widget.palette, location = widget.location;
    final label = _content?.title.trim().isNotEmpty == true
        ? _content!.title
        : (location.chapter?.trim().isNotEmpty == true
              ? location.chapter!
              : widget.title);
    final canGo = !_committing && location.available(_draft);
    return Material(
      key: const ValueKey('luma-page-preview-dock'),
      color: p.footer,
      elevation: 3,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: p.line)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              (width * .036).clamp(9.0, 19.0).toDouble(),
              4,
              (width * .036).clamp(9.0, 19.0).toDouble(),
              4,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.dim, fontSize: 13.3),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      key: const ValueKey('luma-page-preview-go'),
                      onPressed: canGo ? () => unawaited(_choose()) : null,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: p.ink,
                        side: BorderSide(color: p.line),
                        minimumSize: const Size(0, 35),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        textStyle: const TextStyle(fontSize: 12.8),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        location.hasExactPage ? 'Go to page' : 'Go to position',
                      ),
                    ),
                  ],
                ),
                SizedBox(
                  height: 42,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 5,
                      activeTrackColor: p.focus,
                      inactiveTrackColor: p.line,
                      thumbColor: p.focus,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 10,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 16,
                      ),
                      showValueIndicator: ShowValueIndicator.never,
                    ),
                    child: Semantics(
                      label: location.hasExactPage
                          ? 'Preview book page'
                          : 'Preview reading progress',
                      child: Slider(
                        key: const ValueKey('luma-page-preview-slider'),
                        focusNode: _sliderFocus,
                        min: location.minimum.toDouble(),
                        max: location.maximum.toDouble(),
                        divisions: location.maximum > location.minimum
                            ? location.maximum - location.minimum
                            : null,
                        value: _draft.toDouble(),
                        semanticFormatterCallback: (v) =>
                            location.spokenTarget(v.round()),
                        onChanged:
                            _committing || location.maximum == location.minimum
                            ? null
                            : (v) => _update(v.round()),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final width = bounds.maxWidth, height = bounds.maxHeight;
      final bottom = MediaQuery.paddingOf(context).bottom;
      final gap = height < 440 ? 5.0 : 11.0;
      // Match web width min(80%, 340px), height min(59dvh, 410px).
      // Keep the dock reachable on short phone/keyboard layouts rather than
      // forcing the web's 118px card minimum to overflow the native surface.
      final cardHeight = math.min(
        math.min(height * (height < 440 ? .48 : .59), 410.0),
        math.max(0.0, height - bottom - 88 - gap),
      );
      return Stack(
        fit: StackFit.expand,
        children: [
          // Consume the first outside tap while closing, so a click at the
          // book edge cannot accidentally turn the underlying page.
          GestureDetector(
            key: const ValueKey('luma-page-preview-outside'),
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: _close,
            child: const SizedBox.expand(),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: FocusTraversalGroup(
              child: Focus(
                focusNode: _dockFocus,
                onKeyEvent: _onKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (cardHeight >= 76) ...[
                      _card(
                        math.min(width * .8, 340.0),
                        cardHeight,
                        (width * .04).clamp(12.0, 22.0).toDouble(),
                      ),
                      SizedBox(height: gap),
                    ],
                    _dock(width),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}
