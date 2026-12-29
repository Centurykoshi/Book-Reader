import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'luma_appearance_sheet.dart';
import 'luma_conversion_mark.dart';
import 'luma_page_preview.dart';
import 'luma_theme.dart';
import 'luma_ui_contract.dart';

export 'luma_ui_contract.dart';
export 'luma_theme.dart';

typedef LumaReaderBuilder = Widget Function(
  BuildContext context,
  LumaUiSnapshot snapshot,
);

/// Native, adaptive book room. Only the renderer slot may contain a platform
/// PDF or EPUB content view. Library, controls, dialogs and state chrome are
/// Flutter widgets. No WebView app-shell or simulated book content.
class LumaShell extends StatefulWidget {
  const LumaShell({
    super.key,
    required this.changes,
    required this.read,
    required this.actions,
    required this.readerBuilder,
  });
  final Listenable changes;
  final LumaUiSnapshot Function() read;
  final LumaUiActions actions;
  final LumaReaderBuilder readerBuilder;
  @override
  State<LumaShell> createState() => _LumaShellState();
}

class _LumaShellState extends State<LumaShell> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _searchKey = GlobalKey();
  final _libraryScroll = ScrollController();
  final _shortLibraryScroll = ScrollController();
  final _readerKey = GlobalKey();
  final _readerKeyboardKey = GlobalKey();
  final _readerKeyboardFocus = FocusNode(debugLabel: 'Reading keyboard');
  final _previewTriggerFocus = FocusNode(debugLabel: 'Page preview trigger');
  LumaUiSnapshot? _pagePreviewFor;
  bool _sidebar = true, _mobileReader = false;
  bool _editionBusy = false;
  bool _observedPreparing = false;
  int? _pendingReadySidebarIntent;
  // The real allocated layout can differ from the window MediaQuery (for
  // example an embedded pane). Async opens use the latest actual layout.
  bool _compactLayout = false;
  int _sidebarIntent = 0;
  late Object? _observedAccount;
  late bool _observedSignedIn;
  String? _observedBook;

  // Match the web library: an empty reading room always exposes its shelf;
  // confirmed book opens hide it, and an explicit toggle remains in force
  // through progress/theme/cover notifications. Do not continuously resize
  // the embedded reader during the shelf animation.
  bool _showDesktopLibrary(LumaUiSnapshot state) =>
      state.selectedBookId == null || state.preparingReadingCopy || _sidebar;

  @override
  void initState() {
    super.initState();
    final initial = widget.read();
    _sidebar = initial.selectedBookId == null;
    _observedAccount = initial.accountScope;
    _observedSignedIn = initial.signedIn;
    _observedBook = initial.selectedBookId;
    _observedPreparing = initial.preparingReadingCopy;
    if (initial.selectedBookId != null && initial.preparingReadingCopy) {
      _pendingReadySidebarIntent = _sidebarIntent;
      _mobileReader = true;
    }
    widget.changes.addListener(_observeExternalReader);
    _searchFocus.addListener(_searchFocusChanged);
    _requestReaderKeyboard(initial);
  }

  void _searchFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant LumaShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.changes != widget.changes) {
      oldWidget.changes.removeListener(_observeExternalReader);
      final current = widget.read();
      _observedAccount = current.accountScope;
      _observedSignedIn = current.signedIn;
      _observedBook = current.selectedBookId;
      _observedPreparing = current.preparingReadingCopy;
      _pendingReadySidebarIntent = current.preparingReadingCopy
          ? _sidebarIntent
          : null;
      widget.changes.addListener(_observeExternalReader);
    }
  }

  // Windows file-open arguments enter through the controller, not _open or
  // _import. Observe a genuinely different selected book, not a replacement
  // readerScope from PDF-mode/appearance/progress activity on the same book.
  void _observeExternalReader() {
    if (!mounted) return;
    final next = widget.read();
    final previewFor = _pagePreviewFor;
    if (previewFor != null &&
        (!_sameReader(previewFor) || !_canOpenEpubPreview(next))) {
      setState(() => _pagePreviewFor = null);
    }
    final wasPreparing = _observedPreparing;
    _observedPreparing = next.preparingReadingCopy;
    if (next.accountScope != _observedAccount ||
        next.signedIn != _observedSignedIn) {
      _observedAccount = next.accountScope;
      _observedSignedIn = next.signedIn;
      _observedBook = next.selectedBookId;
      _pendingReadySidebarIntent = next.preparingReadingCopy
          ? _sidebarIntent
          : null;
      return;
    }
    if (next.loading || next.error != null) return;
    final changed = next.selectedBookId != _observedBook;
    _observedBook = next.selectedBookId;
    if (next.selectedBookId == null) {
      _pendingReadySidebarIntent = null;
      return;
    }
    if (next.preparingReadingCopy && !wasPreparing) {
      _pendingReadySidebarIntent = _sidebarIntent;
    }
    if (changed && !_opening) {
      _readerOpened(_sidebarIntent);
    } else if (wasPreparing &&
        !next.preparingReadingCopy &&
        _pendingReadySidebarIntent != null &&
        !_opening) {
      _readerOpened(_pendingReadySidebarIntent!);
    }
  }

  // Windows InAppWebView is a texture-backed Flutter Focus subtree. The
  // pinned plugin forwards pointer input but not hardware key events to its
  // WebView DOM; route these two keys through the same guarded actions as
  // the real footer buttons. Other platforms retain their DOM key path.
  bool get _windowsReaderKeys =>
      defaultTargetPlatform == TargetPlatform.windows;

  bool _focusedEditor() {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null || !focused.mounted) return false;
    bool isEditor(Widget w) => w is EditableText || w is TextField || w is Slider;
    if (isEditor(focused.widget)) return true;
    var editing = false;
    focused.visitAncestorElements((element) {
      if (isEditor(element.widget)) {
        editing = true;
        return false;
      }
      return true;
    });
    return editing;
  }

  bool _readerKeyboardAvailable(LumaUiSnapshot s) =>
      _windowsReaderKeys &&
      s.selectedBookId != null &&
      s.readerScope != null &&
      !s.loading &&
      s.error == null &&
      !s.preparingReadingCopy &&
      !_editionBusy &&
      !s.inkActive &&
      (_compactLayout ? _mobileReader : true) &&
      _pagePreviewFor == null &&
      ModalRoute.isCurrentOf(context) == true;

  void _requestReaderKeyboard(LumaUiSnapshot before) {
    if (!_windowsReaderKeys || before.selectedBookId == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_sameReader(before)) return;
      final now = widget.read();
      if (!_readerKeyboardAvailable(now) ||
          _readerKeyboardFocus.hasFocus ||
          (!_compactLayout && _sidebar) ||
          _focusedEditor()) return;
      _readerKeyboardFocus.requestFocus();
    });
  }

  KeyEventResult _readerKeyboardEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.arrowLeft &&
        key != LogicalKeyboardKey.arrowRight) return KeyEventResult.ignored;
    final now = widget.read(), keyboard = HardwareKeyboard.instance;
    if (!_readerKeyboardAvailable(now) ||
        !_readerKeyboardFocus.hasFocus ||
        now.hasReaderSelection ||
        _focusedEditor() ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) return KeyEventResult.ignored;
    // Key-up, auto-repeat and synthesized resynchronization must not queue
    // a second page turn. Each deliberate unmodified key down can turn once.
    if (event is KeyDownEvent && !event.synthesized) {
      // Match the physical order of the native Previous/Next controls,
      // including an RTL shell. Foliate itself resolves logical turns.
      final rtl = Directionality.of(context) == TextDirection.rtl;
      final previous = (key == LogicalKeyboardKey.arrowLeft) != rtl;
      if (previous && now.canPrev) {
        widget.actions.previous?.call();
      } else if (!previous && now.canNext) {
        widget.actions.next?.call();
      }
    }
    return KeyEventResult.handled;
  }

  void _readerOpened(int sidebarIntent) {
    _searchFocus.unfocus();
    setState(() {
      if (_compactLayout) _mobileReader = true;
      if (widget.read().preparingReadingCopy) {
        // Desktop preserves the shelf while the real conversion loader runs.
        // Compact mode shows that real selected reader rather than offstage
        // library; no readiness is fabricated here.
        _pendingReadySidebarIntent = sidebarIntent;
      } else {
        _pendingReadySidebarIntent = null;
        if (_sidebarIntent == sidebarIntent) _sidebar = false;
      }
    });
    _requestReaderKeyboard(widget.read());
  }

  bool _opening = false;
  String? _localError;
  @override
  void dispose() {
    widget.changes.removeListener(_observeExternalReader);
    _searchFocus.removeListener(_searchFocusChanged);
    _searchFocus.dispose();
    _previewTriggerFocus.dispose();
    _readerKeyboardFocus.dispose();
    _search.dispose();
    _libraryScroll.dispose();
    _shortLibraryScroll.dispose();
    super.dispose();
  }

  Future<void> _open(String id) async {
    final open = widget.actions.openBook;
    if (open == null || _opening) return;
    final before = widget.read();
    final sidebarIntent = _sidebarIntent;
    setState(() {
      _opening = true;
      _localError = null;
    });
    try {
      await open(id);
      if (_sameAccount(before)) {
        final result = widget.read();
        // A verified account-shelf reattachment replaces its remote row with
        // local:<raw id> and installs a new reader session.
        final reattached =
            id.startsWith('remote:') &&
            result.selectedBookId?.startsWith('local:') == true &&
            result.readerScope != null &&
            result.readerScope != before.readerScope;
        if ((result.selectedBookId == id || reattached) &&
            result.error == null &&
            !result.loading) {
          _readerOpened(sidebarIntent);
        } else if (result.error != null) {
          setState(() {
            _localError = result.error;
            _sidebar = true;
          });
        }
      }
    } catch (e) {
      if (_sameAccount(before)) {
        setState(() {
          _localError =
              widget.read().error ?? 'Could not open this book. Try again.';
          _sidebar = true;
        });
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _import(LumaUiSnapshot state) async {
    final import = widget.actions.importBook;
    if (import == null || _opening || !state.capabilities.importBook) return;
    final sidebarIntent = _sidebarIntent;
    setState(() {
      _opening = true;
      _localError = null;
    });
    try {
      await import();
      if (_sameAccount(state)) {
        final result = widget.read();
        // A canceled picker may leave a previous book selected. Do not hide
        // the library unless a different book or a new reader actually opened.
        if (result.selectedBookId != null &&
            (result.selectedBookId != state.selectedBookId ||
                result.readerScope != state.readerScope) &&
            result.error == null &&
            !result.loading) {
          _readerOpened(sidebarIntent);
        } else if (result.error != null) {
          setState(() {
            _localError = result.error;
            _sidebar = true;
          });
        }
      }
    } catch (e) {
      if (_sameAccount(state)) {
        setState(() {
          _localError =
              'Could not import the file. Try another supported book.';
          _sidebar = true;
        });
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  bool _sameAccount(LumaUiSnapshot before) {
    if (!mounted) return false;
    final now = widget.read();
    return now.accountScope == before.accountScope &&
        now.signedIn == before.signedIn;
  }

  bool _sameReader(LumaUiSnapshot before) {
    if (!_sameAccount(before)) return false;
    final now = widget.read();
    return now.readerScope == before.readerScope &&
        now.selectedBookId == before.selectedBookId &&
        now.format == before.format &&
        now.pdfMode == before.pdfMode &&
        !now.loading;
  }

  // The confirmation contains a book title. Mask it immediately if an
  // owner changes while the route is still open; never pop another route.
  Widget _scopeDialog(
    BuildContext context,
    bool Function() valid,
    Widget child,
  ) {
    final route = ModalRoute.of(context);
    return AnimatedBuilder(
      animation: widget.changes,
      builder: (_, __) {
        if (valid()) return child;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (route != null && route.isActive)
            route.navigator?.removeRoute(route);
        });
        return const SizedBox.shrink();
      },
    );
  }

  Future<void> _delete(LumaBookTile book, LumaUiSnapshot before) async {
    if (!_sameAccount(before)) return;
    final remove = widget.actions.deleteBook;
    if (remove == null || !before.capabilities.deleteBook) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => _scopeDialog(
        context,
        () => _sameAccount(before),
        AlertDialog(
          title: const Text('Remove book?'),
          scrollable: true,
          content: Text(
            'Remove “${book.title}” from this device’s library? '
            'Luma will delete its local copy and remember your page and progress if you add the same file again. '
            'Your original file and notes stay safe.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Remove'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true ||
        !_sameAccount(before) ||
        !widget.read().capabilities.deleteBook ||
        !widget.read().books.any((b) => b.id == book.id))
      return;
    try {
      await widget.actions.deleteBook?.call(book.id);
    } catch (e) {
      if (_sameAccount(before))
        setState(() => _localError = 'Could not remove the book.');
    }
  }

  Future<void> _appearance(BuildContext context, LumaUiSnapshot s) async {
    final action = widget.actions.setAppearance;
    if (action == null || !s.capabilities.appearance || !_sameAccount(s))
      return;
    final value = await showLumaAppearanceQuick(
      context,
      s.visual,
      s.capabilities,
      isCurrent: () =>
          _sameReader(s) && widget.read().capabilities.appearance,
      applyAppearance: (next) {
        if (!_sameReader(s) || !widget.read().capabilities.appearance) {
          return null;
        }
        widget.actions.setAppearance?.call(next);
        return _sameReader(s) ? widget.read().visual : null;
      },
      pdfMode: s.pdfMode,
      setPdfMode: widget.actions.setPdfMode == null
          ? null
          : (mode) {
              if (_sameReader(s) && widget.read().capabilities.pdfReflow) {
                widget.actions.setPdfMode?.call(mode);
              }
            },
      paperTurnStyle: s.paperTurnStyle,
      setPaperTurnStyle: widget.actions.setPaperTurnStyle == null
          ? null
          : (style) async {
              if (!_sameReader(s) ||
                  !widget.read().capabilities.pageTurnEffects ||
                  defaultTargetPlatform != TargetPlatform.windows) return null;
              await widget.actions.setPaperTurnStyle?.call(style);
              return _sameReader(s) ? widget.read().paperTurnStyle : null;
            },
    );
    if (value != null &&
        _sameReader(s) &&
        widget.read().capabilities.appearance) {
      widget.actions.setAppearance?.call(value);
    }
  }

  Future<void> _highlight(BuildContext context, LumaUiSnapshot s) async {
    final action = widget.actions.setHighlight;
    if (action == null || !s.capabilities.highlights || !_sameReader(s)) return;
    final choice = await showLumaHighlight(
      context,
      s.highlightColor,
      s.customHighlightColor,
    );
    if (choice != null &&
        _sameReader(s) &&
        widget.read().capabilities.highlights) {
      widget.actions.setHighlight?.call(choice.color, custom: choice.custom);
    }
  }

  Future<void> _zoom(BuildContext context, LumaUiSnapshot s) async {
    if (widget.actions.setPdfZoom == null ||
        !s.capabilities.pdfZoom ||
        !_sameReader(s))
      return;
    var value = s.pdfZoom.clamp(0.75, 2.2).toDouble();
    final result = await showDialog<double>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Page zoom'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${(value * 100).round()}%'),
              Slider(
                value: value,
                min: 0.75,
                max: 2.2,
                onChanged: (v) => setLocal(() => value = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, value),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (result != null &&
        _sameReader(s) &&
        widget.read().capabilities.pdfZoom) {
      widget.actions.setPdfZoom?.call(result);
    }
  }

  Widget _tool({
    required String label,
    required IconData icon,
    required LumaPalette palette,
    VoidCallback? onPressed,
    bool active = false,
    bool compact = false,
  }) {
    return Tooltip(
      message: onPressed == null
          ? '$label · not available for this book'
          : label,
      child: IconButton(
        visualDensity: compact ? VisualDensity.compact : VisualDensity.standard,
        style: IconButton.styleFrom(
          backgroundColor: active ? palette.chip : Colors.transparent,
          foregroundColor: palette.ink,
          minimumSize: Size(compact ? 40 : 42, 42),
          side: BorderSide(color: palette.line),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 20),
        tooltip: label,
      ),
    );
  }

  Widget _highlightButton(
    BuildContext context,
    LumaUiSnapshot s,
    LumaPalette p,
  ) {
    final available =
        s.capabilities.highlights && widget.actions.setHighlight != null;
    return Tooltip(
      message: available
          ? 'Highlight color'
          : 'Highlighting is not available for this book',
      child: TextButton(
        key: const ValueKey<String>('luma-highlight-color'),
        onPressed: available ? () => _highlight(context, s) : null,
        style: TextButton.styleFrom(
          foregroundColor: p.ink,
          minimumSize: const Size(40, 42),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: p.line),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 9),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'H',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                fontFamily: 'Georgia',
                height: 1,
              ),
            ),
            const SizedBox(height: 3),
            Container(
              width: 15,
              height: 4,
              decoration: BoxDecoration(
                color: s.highlightColor,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: p.line),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _appearanceButton(
    BuildContext context,
    LumaUiSnapshot s,
    LumaPalette p,
    bool compact,
  ) {
    final active =
        s.capabilities.appearance && widget.actions.setAppearance != null;
    return Tooltip(
      message: active ? 'Appearance' : 'Appearance is unavailable',
      child: TextButton(
        key: const ValueKey('luma-appearance-quick'),
        onPressed: active ? () => _appearance(context, s) : null,
        style: TextButton.styleFrom(
          foregroundColor: p.ink,
          minimumSize: const Size(45, 42),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: p.line),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Aa',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                fontFamily: 'Georgia',
              ),
            ),
            if (!compact) ...[
              const SizedBox(width: 6),
              const Text('Appearance'),
            ],
          ],
        ),
      ),
    );
  }

  Widget _tools(
    BuildContext context,
    LumaUiSnapshot s,
    LumaPalette p, {
    required double readerWidth,
    bool compact = false,
  }) {
    final a = widget.actions, c = s.capabilities;
    // Use the allocated reader pane width, not the surrounding window's
    // MediaQuery. The exact 14px desktop web gaps collapse only if needed.
    final dense = !compact && readerWidth < 650;
    final iconOnly = compact || dense;
    final gap = dense ? 4.0 : 14.0;
    final tools = <Widget>[
      if (iconOnly)
        _tool(
          label: 'Dictionary',
          icon: Icons.menu_book_outlined,
          palette: p,
          compact: true,
          onPressed: c.dictionary ? a.dictionary : null,
        )
      else
        OutlinedButton(
          onPressed: c.dictionary ? a.dictionary : null,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 42),
            padding: const EdgeInsets.symmetric(horizontal: 13),
          ),
          child: const Text('Dictionary'),
        ),
      _highlightButton(context, s, p),
      _tool(
        label: 'Notes & highlights',
        icon: Icons.sticky_note_2_outlined,
        palette: p,
        compact: iconOnly,
        onPressed: c.notes ? a.notes : null,
      ),
      _appearanceButton(context, s, p, iconOnly),
      if (c.pdfZoom)
        _tool(
          label: 'Page zoom',
          icon: Icons.zoom_in,
          palette: p,
          compact: iconOnly,
          onPressed: a.setPdfZoom != null ? () => _zoom(context, s) : null,
        ),
    ];
    return Row(
      key: const ValueKey('reader-toolbar'),
      mainAxisAlignment: compact
          ? MainAxisAlignment.spaceEvenly
          : MainAxisAlignment.end,
      mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
      children: compact
          ? tools
          : [
              for (var i = 0; i < tools.length; i++) ...[
                if (i > 0) SizedBox(width: gap),
                tools[i],
              ],
            ],
    );
  }

  Widget _cover(LumaBookTile b, LumaPalette p, bool chosen) {
    const jackets = [
      [Color(0xff17394b), Color(0xff254f54)],
      [Color(0xff90342b), Color(0xffa64c24)],
      [Color(0xff382c64), Color(0xff694c83)],
      [Color(0xff687033), Color(0xff3b552b)],
      [Color(0xff7f3855), Color(0xff963b69)],
      [Color(0xff435b80), Color(0xff27445d)],
      [Color(0xff7b5a25), Color(0xff855927)],
      [Color(0xff1c554a), Color(0xff33735f)],
      [Color(0xff2c4051), Color(0xff50607b)],
    ];
    var hash = 2166136261;
    for (final c in b.id.codeUnits) {
      hash = ((hash ^ c) * 16777619) & 0xffffffff;
    }
    final colors = jackets[hash % jackets.length];
    final initials = b.title
        .trim()
        .split(RegExp(r'\s+'))
        .where((x) => x.isNotEmpty)
        .take(2)
        .map((x) => x.characters.first.toUpperCase())
        .join();
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: _JacketMotif(hash % jackets.length)),
          Center(
            child: Text(
              initials.isEmpty ? 'L' : initials,
              style: const TextStyle(
                fontFamily: 'Georgia',
                fontSize: 28,
                fontWeight: FontWeight.w700,
                color: Colors.white,
                shadows: [Shadow(blurRadius: 3, color: Colors.black54)],
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0x7314212b),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                b.format.toUpperCase(),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: .6,
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return AspectRatio(
      aspectRatio: 3 / 4,
      child: Container(
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: chosen ? p.accent : p.shell.withAlpha(95),
            width: chosen ? 2 : 1,
          ),
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          boxShadow: const [
            BoxShadow(
              color: Colors.black26,
              blurRadius: 10,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: b.cover == null
              ? fallback
              : Image(
                  image: b.cover!,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => fallback,
                ),
        ),
      ),
    );
  }

  Widget _book(LumaBookTile b, LumaUiSnapshot s, LumaPalette p, bool compact) {
    final chosen = b.id == s.selectedBookId;
    final open = widget.actions.openBook == null || _opening
        ? null
        : () => _open(b.id);
    final metadata = [
      b.format.toUpperCase(),
      if (b.sizeLabel.isNotEmpty) b.sizeLabel,
      if (b.progress != null) '${(b.progress!.clamp(0, 1) * 100).round()}%',
    ];
    return Stack(
      children: [
        Semantics(
          key: ValueKey(('book-card', b.id)),
          container: true,
          button: true,
          enabled: open != null,
          selected: chosen,
          label: b.title,
          value: [if (b.author.isNotEmpty) b.author, ...metadata].join(' · '),
          onTap: open,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              // Retain InkWell's pointer/focus/keyboard behavior, but expose
              // one explicit accessibility action rather than its own tap.
              excludeFromSemantics: true,
              onTap: open,
              child: ExcludeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _cover(b, p, chosen),
                    const SizedBox(height: 7),
                    Text(
                      b.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.shellInk,
                        fontWeight: FontWeight.w600,
                        fontSize: 13.6,
                        height: 1.24,
                      ),
                    ),
                    if (b.author.isNotEmpty)
                      Text(
                        b.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.muted, fontSize: 12),
                      ),
                    const SizedBox(height: 3),
                    Text(
                      metadata.join(' · '),
                      style: TextStyle(
                        color: p.muted,
                        fontSize: 12,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (s.capabilities.deleteBook && widget.actions.deleteBook != null)
          Positioned(
            right: 1,
            top: 1,
            child: Semantics(
              container: true,
              button: true,
              label: 'Book actions for ${b.title}',
              child: Tooltip(
                message: 'Book actions for ${b.title}',
                excludeFromSemantics: true,
                child: PopupMenuButton<String>(
                  // Flutter calls the current widget.onSelected after the menu
                  // Future returns. Dispose this state on account lifetime change
                  // so an old open menu cannot call a newly scoped callback.
                  key: ValueKey((s.accountScope, s.signedIn, b.id)),
                  // The explicit parent label is the only spoken menu name.
                  tooltip: '',
                  padding: EdgeInsets.zero,
                  color: p.shell,
                  constraints: const BoxConstraints(minWidth: 100),
                  onSelected: (action) {
                    if (action == 'export') {
                      widget.actions.exportReadingCopy?.call(b.id);
                    } else if (action == 'remove') {
                      _delete(b,s);
                    }
                  },
                  itemBuilder: (_) => [
                    if (widget.actions.exportReadingCopy != null && b.format.toLowerCase() == 'pdf')
                      PopupMenuItem(value:'export', child:Text('Save PDF with reading page',style:TextStyle(color:p.shellInk))),
                    PopupMenuItem(
                      value: 'remove',
                      child: Text(
                        'Remove',
                        style: TextStyle(color: p.shellInk),
                      ),
                    ),
                  ],
                  child: Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    child: Container(
                      width: 27,
                      height: 24,
                      decoration: BoxDecoration(
                        color: const Color(0xdd15181e),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(
                        Icons.more_horiz,
                        color: Colors.white,
                        size: 19,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _shelf(
    List<LumaBookTile> books,
    LumaUiSnapshot s,
    LumaPalette p,
    bool compact,
  ) => LayoutBuilder(
    builder: (context, c) {
      final columns = compact
          ? (c.maxWidth >= 548
                ? 4
                : c.maxWidth >= 328
                ? 3
                : 2)
          : 2;
      const gap = 11.0;
      final w = (c.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: 15,
        children: [
          for (final b in books)
            SizedBox(width: w, child: _book(b, s, p, compact)),
        ],
      );
    },
  );

  Widget _account(LumaUiSnapshot s, LumaPalette p) {
    final a = widget.actions, v = s.accountView;
    final connected =
        s.signedIn ||
        v.state == LumaAccountState.linked ||
        v.state == LumaAccountState.syncing ||
        v.state == LumaAccountState.queued ||
        v.state == LumaAccountState.offline ||
        v.state == LumaAccountState.reauthRequired;
    final canOpen = connected ? a.account : (a.signIn ?? a.account);
    final label = connected
        ? (v.displayName ?? 'Account')
        : (v.state == LumaAccountState.connecting
              ? 'Connecting…'
              : 'Sign in to sync');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (canOpen != null)
          TextButton.icon(
            onPressed: v.state == LumaAccountState.connecting ? null : canOpen,
            style: TextButton.styleFrom(
              alignment: Alignment.centerLeft,
              foregroundColor: p.shellInk,
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
              minimumSize: const Size(0, 36),
            ),
            icon: Icon(Icons.cloud_outlined, size: 19, color: p.accent),
            label: Text(label),
          ),
        if (v.statusMessage.isNotEmpty || s.syncStatus.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(7, 3, 7, 4),
            child: Text(
              v.statusMessage.isNotEmpty ? v.statusMessage : s.syncStatus,
              style: TextStyle(color: p.muted, fontSize: 11),
            ),
          ),
        if (v.pendingCount > 0)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7),
            child: Text(
              '${v.pendingCount} pending',
              style: TextStyle(color: p.muted, fontSize: 11),
            ),
          ),
        if (a.retrySync != null &&
            (v.state == LumaAccountState.error ||
                v.state == LumaAccountState.reauthRequired ||
                v.state == LumaAccountState.offline))
          TextButton(
            onPressed: a.retrySync,
            style: TextButton.styleFrom(
              foregroundColor: p.shellInk,
              alignment: Alignment.centerLeft,
            ),
            child: const Text('Retry sync'),
          ),
        if (a.linkExistingLocal != null && connected)
          TextButton(
            onPressed: a.linkExistingLocal,
            style: TextButton.styleFrom(
              foregroundColor: p.shellInk,
              alignment: Alignment.centerLeft,
            ),
            child: const Text('Link local library'),
          ),
        if (a.signOut != null && connected)
          TextButton(
            onPressed: a.signOut,
            style: TextButton.styleFrom(
              foregroundColor: p.muted,
              alignment: Alignment.centerLeft,
            ),
            child: const Text('Sign out'),
          ),
      ],
    );
  }

  Widget _library(
    BuildContext context,
    LumaUiSnapshot s,
    LumaPalette p,
    bool compact,
  ) {
    final q = _search.text.trim().toLowerCase();
    final list = s.books
        .where(
          (b) => lumaShelfMatches(
            query: q,
            fileName: b.fileName,
            title: b.title,
            author: b.author,
            format: b.format,
          ),
        )
        .toList();
    final recent = list.where((b) => b.lastRead != null).toList()
      ..sort((a, b) => b.lastRead!.compareTo(a.lastRead!));
    final recentIds = recent.take(3).map((b) => b.id).toSet();
    final owned = list.where((b) => !recentIds.contains(b.id)).toList();
    final controlTheme = lumaTheme(s.visual).copyWith(
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(7),
        radius: const Radius.circular(6),
        thumbColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.dragged)
              ? p.shellHover
              : p.shellThumb,
        ),
        trackColor: WidgetStatePropertyAll(p.shellTrack),
      ),
    );
    return Theme(
      data: controlTheme,
      child: Material(
        color: p.shell,
        child: SafeArea(
          right: compact,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? 16 : 22,
              compact ? 19 : 26,
              compact ? 16 : 22,
              18,
            ),
            child: LayoutBuilder(
              builder: (context, bounds) {
                final header = <Widget>[
                  Row(
                    children: [
                      const SizedBox(
                        width: 42,
                        height: 42,
                        child: CustomPaint(painter: _LumaMark()),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Luma Book Reader',
                              style: TextStyle(
                                fontFamily: 'Georgia',
                                fontSize: 24.8,
                                color: p.shellInk,
                                height: 1.1,
                                fontWeight: FontWeight.normal,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'PERSONAL LIBRARY',
                              style: TextStyle(
                                fontSize: 11,
                                letterSpacing: 1.7,
                                color: p.muted,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: compact ? 17 : 22),
                  FilledButton.icon(
                    onPressed:
                        s.capabilities.importBook &&
                            widget.actions.importBook != null &&
                            !_opening
                        ? () => _import(s)
                        : null,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 13,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.add, size: 20),
                    label: const Text(
                      'Import books',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  SizedBox(height: compact ? 17 : 22),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Your books',
                          style: TextStyle(
                            color: p.shellInk,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        '${s.books.length}',
                        style: TextStyle(color: p.muted, fontSize: 14),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: _searchKey,
                    controller: _search,
                    focusNode: _searchFocus,
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(color: p.shellInk, fontSize: 15),
                    decoration: InputDecoration(
                      hintText: 'Find a book…',
                      hintStyle: TextStyle(color: p.muted),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 11,
                      ),
                      filled: true,
                      fillColor: Color.lerp(p.shell, p.shellInk, .06),
                      enabledBorder: OutlineInputBorder(
                        borderSide: BorderSide(color: p.muted.withAlpha(90)),
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                  ),
                  SizedBox(height: compact ? 17 : 22),
                  if (_localError != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _localError!,
                        style: TextStyle(color: p.shellInk, fontSize: 12),
                      ),
                    ),
                ];
                final shelves = <Widget>[
                  if (recentIds.isNotEmpty) ...[
                    Text(
                      'Recent',
                      style: TextStyle(
                        color: p.shellInk,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    _shelf(recent.take(3).toList(), s, p, compact),
                    const SizedBox(height: 12),
                    Divider(color: p.muted.withAlpha(65)),
                    const SizedBox(height: 8),
                  ],
                  if (list.isEmpty)
                    Text(
                      q.isEmpty
                          ? 'No books imported yet.'
                          : 'No books match your search.',
                      style: TextStyle(color: p.muted, fontSize: 13),
                    ),
                  if (owned.isNotEmpty) _shelf(owned, s, p, compact),
                ];
                final footer = <Widget>[
                  SizedBox(height: compact ? 17 : 22),
                  OutlinedButton(
                    onPressed: s.capabilities.dictionary
                        ? widget.actions.dictionary
                        : null,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.shellInk,
                      side: BorderSide(color: p.muted.withAlpha(95)),
                      alignment: Alignment.centerLeft,
                      minimumSize: const Size(0, 39),
                      padding: const EdgeInsets.all(8),
                    ),
                    child: const Text(
                      'Dictionary',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                  ),
                  SizedBox(height: compact ? 17 : 22),
                  Divider(height: 1, color: p.muted.withAlpha(65)),
                  const SizedBox(height: 10),
                  _account(s, p),
                  if (compact && s.selectedBookId != null)
                    TextButton(
                      onPressed: () => setState(() => _mobileReader = true),
                      child: Text(
                        'Return to book',
                        style: TextStyle(color: p.shellActionInk),
                      ),
                    ),
                ];
                // Keep normal web-like fixed chrome. For an inline IME or a
                // short/high-text-scale window, scroll the whole shelf instead
                // of giving its fixed header and footer an impossible height.
                final short =
                    compact && _searchFocus.hasFocus ||
                    bounds.maxHeight <
                        500 * MediaQuery.textScalerOf(context).scale(1);
                if (short)
                  return Scrollbar(
                    controller: _shortLibraryScroll,
                    child: ListView(
                      key: const ValueKey('library-short-scroll'),
                      controller: _shortLibraryScroll,
                      primary: false,
                      children: [...header, ...shelves, ...footer],
                    ),
                  );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...header,
                    Expanded(
                      child: Scrollbar(
                        controller: _libraryScroll,
                        child: ListView(
                          controller: _libraryScroll,
                          primary: false,
                          children: shelves,
                        ),
                      ),
                    ),
                    ...footer,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _empty(LumaUiSnapshot s, LumaPalette p, bool compact) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 575),
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: 24,
          vertical: compact ? 24 : 44,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 150,
              height: 99,
              child: CustomPaint(painter: _BookStack()),
            ),
            const SizedBox(height: 13),
            Text(
              'A space for your books.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Georgia',
                fontSize: compact ? 32 : 50.4,
                letterSpacing: compact ? -1.4 : -2.2,
                fontWeight: FontWeight.normal,
                color: p.ink,
                height: 1.12,
              ),
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Text(
                'Open downloaded PDF or EPUB books. Your library and reading position are saved on this device.',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.dim, fontSize: 16, height: 1.5),
              ),
            ),
            const SizedBox(height: 15),
            if (s.capabilities.importBook)
              FilledButton(
                onPressed: widget.actions.importBook != null && !_opening
                    ? () => _import(s)
                    : null,
                style: FilledButton.styleFrom(
                  backgroundColor: p.shell,
                  foregroundColor: p.shellInk,
                  minimumSize: const Size(0, 45),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 11,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: const Text(
                  'Choose a file',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            const SizedBox(height: 24),
            Divider(height: 1, color: p.line),
            const SizedBox(height: 10),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 10),
              title: Text(
                'See accepted file types',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: p.ink,
                ),
              ),
              children: [
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: [
                    for (final ext in ['PDF', 'EPUB'])
                      Chip(
                        label: Text(ext),
                        backgroundColor: p.chip,
                        side: BorderSide(color: p.line),
                      ),
                  ],
                ),
                Text(
                  'For DRM-free files.',
                  style: TextStyle(fontSize: 13, color: p.dim),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  bool _canOpenEpubPreview(LumaUiSnapshot s) {
    final location = s.epubLocation;
    return s.format.toLowerCase() == 'epub' &&
        !s.preparingReadingCopy &&
        s.selectedBookId != null &&
        !s.loading &&
        s.error == null &&
        s.capabilities.seek &&
        location != null &&
        location.validSourceReady &&
        (location.hasExactPage || location.displayFraction != null) &&
        widget.actions.previewEpub != null &&
        widget.actions.gotoEpub != null;
  }

  void _openEpubPreview(LumaUiSnapshot s) {
    if (!_sameReader(s) || !_canOpenEpubPreview(s)) return;
    setState(() => _pagePreviewFor = s);
  }

  void _closeEpubPreview() {
    final previous = _pagePreviewFor;
    if (!mounted || previous == null) return;
    setState(() => _pagePreviewFor = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _sameReader(previous) && _pagePreviewFor == null) {
        _previewTriggerFocus.requestFocus();
      }
    });
  }

  Future<void> _changeReadingCopy(
    LumaUiSnapshot before,
    Future<void> Function() action,
  ) async {
    if (_editionBusy || !_sameReader(before) || before.error != null) return;
    setState(() => _editionBusy = true);
    try {
      await action();
    } catch (_) {
      if (_sameReader(before)) {
        final palette = LumaPalette.fromAppearance(widget.read().visual);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: palette.footer,
            content: Text(
              'Could not switch reading copies. Try again.',
              style: TextStyle(color: palette.ink),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _editionBusy = false);
    }
  }

  Widget _reader(
    BuildContext context,
    LumaUiSnapshot s,
    LumaPalette p,
    bool compact,
    double readerWidth,
  ) {
    final format = s.format.isEmpty ? 'READING ROOM' : s.format.toUpperCase();
    final previewFor = _pagePreviewFor;
    final previewVisible =
        previewFor != null && _sameReader(previewFor) && _canOpenEpubPreview(s);
    final reader = KeyedSubtree(
      key: _readerKey,
      child: Material(
        color: p.work,
        child: Column(
          children: [
            Visibility(
              key: const ValueKey('luma-reading-title-visibility'),
              visible: !s.preparingReadingCopy,
              maintainState: true,
              maintainAnimation: true,
              maintainSize: true,
              child: Material(
                color: p.footer,
                child: SafeArea(
                  bottom: false,
                  left: compact,
                  right: compact,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 9 : 22,
                      vertical: compact ? 8 : 12,
                    ),
                    child: Row(
                      children: [
                        if (compact)
                          IconButton(
                            onPressed: () =>
                                setState(() => _mobileReader = false),
                            icon: const Icon(Icons.arrow_back),
                            tooltip: 'Library',
                          )
                        else if (s.selectedBookId != null && !s.loading)
                          IconButton(
                            style: IconButton.styleFrom(
                              minimumSize: const Size(36, 36),
                              padding: EdgeInsets.zero,
                              foregroundColor: p.dim,
                            ),
                            onPressed: () => setState(() {
                              _sidebarIntent++;
                              _sidebar = !_showDesktopLibrary(s);
                            }),
                            icon: Icon(
                              _sidebar
                                  ? Icons.keyboard_double_arrow_left
                                  : Icons.keyboard_double_arrow_right,
                              size: 23,
                            ),
                            tooltip: _sidebar ? 'Hide library' : 'Show library',
                          ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                format,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: p.dim,
                                  letterSpacing: 1.6,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                s.title ?? 'Your reading room',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'Georgia',
                                  fontSize: compact ? 16.2 : 20.2,
                                  color: p.ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!compact)
                          _tools(context, s, p, readerWidth: readerWidth),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Visibility(
              visible: !s.preparingReadingCopy,
              maintainState: true,
              maintainAnimation: true,
              maintainSize: true,
              child: Divider(height: 1, color: p.line),
            ),
            if (!s.preparingReadingCopy &&
                (s.readerNotice != null ||
                    (s.selectedBookId != null &&
                        !s.loading &&
                        s.error == null &&
                        ((s.canUseImprovedReadingCopy &&
                                widget.actions.useImprovedReadingCopy !=
                                    null) ||
                            (s.canOpenPreviousReadingCopy &&
                                widget.actions.openPreviousReadingCopy !=
                                    null)))))
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 2,
                  children: [
                    if (s.readerNotice != null)
                      Text(
                        s.readerNotice!,
                        style: TextStyle(color: p.noticeInk, fontSize: 12),
                        textAlign: TextAlign.center,
                      ),
                    if (!s.loading &&
                        s.error == null &&
                        s.selectedBookId != null &&
                        s.canUseImprovedReadingCopy &&
                        widget.actions.useImprovedReadingCopy != null)
                      TextButton(
                        key: const ValueKey('luma-use-improved-reading-copy'),
                        onPressed: _editionBusy
                            ? null
                            : () => _changeReadingCopy(
                                s,
                                widget.actions.useImprovedReadingCopy!,
                              ),
                        style: TextButton.styleFrom(
                          foregroundColor: p.actionInk,
                          visualDensity: VisualDensity.compact,
                          textStyle: const TextStyle(fontSize: 12),
                        ),
                        child: const Text('Use improved reading copy'),
                      ),
                    if (!s.loading &&
                        s.error == null &&
                        s.selectedBookId != null &&
                        s.canOpenPreviousReadingCopy &&
                        widget.actions.openPreviousReadingCopy != null)
                      TextButton(
                        key: const ValueKey('luma-open-previous-reading-copy'),
                        onPressed: _editionBusy
                            ? null
                            : () => _changeReadingCopy(
                                s,
                                widget.actions.openPreviousReadingCopy!,
                              ),
                        style: TextButton.styleFrom(
                          foregroundColor: p.actionInk,
                          visualDensity: VisualDensity.compact,
                          textStyle: const TextStyle(fontSize: 12),
                        ),
                        child: const Text('Open previous reading copy'),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (s.selectedBookId == null)
                    _empty(s, p, compact)
                  else
                    ColoredBox(
                      color: s.visual.paper,
                      child: KeyedSubtree(
                        key: ValueKey(s.selectedBookId),
                        child: widget.readerBuilder(context, s),
                      ),
                    ),
                  if (s.loading || _opening)
                    ColoredBox(
                      color: p.work,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            LumaConversionMark(
                              key: const ValueKey('luma-opening-book-mark'),
                              color: p.ink,
                            ),
                            const SizedBox(height: 13),
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                'Opening book…',
                                style: TextStyle(
                                  color: p.ink,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (s.error != null && !s.loading)
                    ColoredBox(
                      color: p.work,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.error_outline),
                              const SizedBox(height: 8),
                              Text(s.error!, textAlign: TextAlign.center),
                              if (widget.actions.retry != null)
                                TextButton(
                                  onPressed: () => widget.actions.retry?.call(),
                                  child: const Text('Try again'),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (s.selectedBookId != null)
              Visibility(
                key: const ValueKey('luma-reading-footer-visibility'),
                visible: !s.preparingReadingCopy,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: true,
                child: Column(
                  children: [
                    if (s.format.toLowerCase() != 'epub')
                      Divider(height: 1, color: p.line),
                    Material(
                      color: s.format.toLowerCase() == 'epub'
                          ? p.paper
                          : p.footer,
                      child: SafeArea(
                        top: false,
                        left: compact,
                        right: compact,
                        child: Column(
                          children: [
                            Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: compact ? 9 : 18,
                                vertical: 3,
                              ),
                              child: _positionBar(context, s, p, compact),
                            ),
                            if (compact) ...[
                              Divider(height: 1, color: p.line),
                              _tools(
                                context,
                                s,
                                p,
                                compact: true,
                                readerWidth: readerWidth,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
    // Keep the exact same reader subtree/viewport while the nonmodal dock is
    // open. In particular do not remount the trusted platform WebView.
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: previewVisible,
          child: IgnorePointer(
            ignoring: previewVisible,
            child: ExcludeSemantics(
              excluding: previewVisible,
              child: Focus(
                key: _readerKeyboardKey,
                focusNode: _readerKeyboardFocus,
                canRequestFocus: _windowsReaderKeys && s.selectedBookId != null,
                skipTraversal: true,
                onKeyEvent: _windowsReaderKeys ? _readerKeyboardEvent : null,
                child: reader,
              ),
            ),
          ),
        ),
        if (previewVisible)
          LumaPagePreviewDock(
            location: s.epubLocation!,
            palette: p,
            title: s.title ?? 'Book position',
            preview: widget.actions.previewEpub!,
            go: widget.actions.gotoEpub!,
            stillCurrent: () =>
                _sameReader(previewFor) && _canOpenEpubPreview(widget.read()),
            close: _closeEpubPreview,
          ),
      ],
    );
  }

  bool _hasExactOriginalPage(LumaUiSnapshot s) =>
      s.format.toLowerCase() == 'pdf' &&
      s.originalPdfPage != null &&
      s.originalPdfPageCount != null &&
      s.originalPdfPage! >= 1 &&
      s.originalPdfPage! <= s.originalPdfPageCount!;

  Future<void> _jumpOriginalPdf(BuildContext context, LumaUiSnapshot s) async {
    final total = s.originalPdfPageCount!, current = s.originalPdfPage!;
    bool valid() {
      if (!_sameReader(s)) return false;
      final now = widget.read();
      return _hasExactOriginalPage(now) &&
          now.originalPdfPageCount == total &&
          now.capabilities.seek &&
          widget.actions.seek != null;
    }

    final result = await showDialog<int>(
      context: context,
      builder: (dialog) => _scopeDialog(
        dialog,
        valid,
        _OriginalPdfPageDialog(current: current, total: total),
      ),
    );
    if (result == null || result < 1 || result > total || !valid()) return;
    // This exactly reverses PDFium's existing page seek conversion. A one-
    // page original has only the real page 1; no artificial EPUB page count.
    widget.actions.seek?.call(total == 1 ? 0 : (result - 1) / (total - 1));
  }

  Future<void> _jump(BuildContext context, LumaUiSnapshot s) async {
    if (!_sameReader(s) ||
        s.progress == null ||
        !s.capabilities.seek ||
        widget.actions.seek == null)
      return;
    if (_hasExactOriginalPage(s)) return _jumpOriginalPdf(context, s);
    var f = s.progress!.clamp(0, 1).toDouble();
    final result = await showDialog<double>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Go to position'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${(f * 100).round()}%'),
              Slider(value: f, onChanged: (v) => setLocal(() => f = v)),
              if (s.format.toLowerCase() == 'epub')
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    OutlinedButton(
                      onPressed: s.canPrev && widget.actions.previous != null
                          ? () {
                              final route = ModalRoute.of(dialog);
                              Navigator.pop(dialog);
                              route?.completed.then((_) {
                                if (_sameReader(s) && widget.read().canPrev) {
                                  widget.actions.previous?.call();
                                }
                              });
                            }
                          : null,
                      child: const Text('Previous'),
                    ),
                    OutlinedButton(
                      onPressed: s.canNext && widget.actions.next != null
                          ? () {
                              final route = ModalRoute.of(dialog);
                              Navigator.pop(dialog);
                              route?.completed.then((_) {
                                if (_sameReader(s) && widget.read().canNext) {
                                  widget.actions.next?.call();
                                }
                              });
                            }
                          : null,
                      child: const Text('Next'),
                    ),
                  ],
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, f),
              child: const Text('Go'),
            ),
          ],
        ),
      ),
    );
    if (result != null && _sameReader(s) && widget.read().capabilities.seek) {
      widget.actions.seek?.call(result);
    }
  }

  Widget _positionBar(
    BuildContext context,
    LumaUiSnapshot s,
    LumaPalette p,
    bool compact,
  ) {
    final epub = s.format.toLowerCase() == 'epub';
    final exactOriginal = _hasExactOriginalPage(s);
    final location = epub ? s.epubLocation : null;
    final label = exactOriginal
        ? 'Page ${s.originalPdfPage} / ${s.originalPdfPageCount}'
        : (location?.label ??
              (s.positionLabel.isEmpty ? 'Start' : s.positionLabel));
    final hasPreviewBridge =
        epub &&
        widget.actions.previewEpub != null &&
        widget.actions.gotoEpub != null;
    final position = TextButton(
      focusNode: _previewTriggerFocus,
      key: const ValueKey('luma-reader-position'),
      onPressed: hasPreviewBridge
          ? (_canOpenEpubPreview(s) ? () => _openEpubPreview(s) : null)
          : (s.capabilities.seek &&
                    s.progress != null &&
                    widget.actions.seek != null
                ? () => _jump(context, s)
                : null),
      style: TextButton.styleFrom(
        foregroundColor: p.dim,
        minimumSize: const Size(0, 39),
        padding: const EdgeInsets.symmetric(horizontal: 6),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: p.dim, fontSize: 12.8),
      ),
    );
    final percent =
        location?.percent ??
        (s.progress == null
            ? ''
            : '${(s.progress!.clamp(0, 1) * 100).round()}%');
    if (epub)
      return Row(
        children: [
          Expanded(
            child: Align(alignment: Alignment.centerLeft, child: position),
          ),
          TextButton(
            key: const ValueKey('luma-reader-previous'),
            onPressed: s.canPrev ? widget.actions.previous : null,
            style: TextButton.styleFrom(
              foregroundColor: p.dim,
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              textStyle: const TextStyle(fontSize: 12.8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Previous'),
          ),
          TextButton(
            key: const ValueKey('luma-reader-next'),
            onPressed: s.canNext ? widget.actions.next : null,
            style: TextButton.styleFrom(
              foregroundColor: p.dim,
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              textStyle: const TextStyle(fontSize: 12.8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Next'),
          ),
          const Spacer(),
          Text(percent, style: TextStyle(color: p.dim, fontSize: 12.8)),
        ],
      );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        OutlinedButton(
          key: const ValueKey('luma-reader-previous'),
          onPressed: s.canPrev ? widget.actions.previous : null,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 42),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          child: const Text('Previous'),
        ),
        const SizedBox(width: 8),
        Flexible(child: position),
        const SizedBox(width: 8),
        OutlinedButton(
          key: const ValueKey('luma-reader-next'),
          onPressed: s.canNext ? widget.actions.next : null,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 42),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          child: const Text('Next'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.changes,
    builder: (context, _) {
      final s = widget.read(), p = LumaPalette.fromAppearance(s.visual);
      return Theme(
        data: lumaTheme(s.visual),
        child: Builder(
          builder: (context) => Scaffold(
            // The dictionary and other modal routes already avoid the IME.
            // Do not additionally shrink the underlying offstage library and
            // reading viewport when their search field does not own focus.
            resizeToAvoidBottomInset: _searchFocus.hasFocus,
            body: LayoutBuilder(
              builder: (context, size) {
                final compact = size.maxWidth <= 760;
                _compactLayout = compact;
                final shelfVisible = !compact && _showDesktopLibrary(s);
                final readerWidth = size.maxWidth - (shelfVisible ? 310 : 0);
                final reader = _reader(context, s, p, compact, readerWidth);
                if (compact) {
                  final showReader = _mobileReader && s.selectedBookId != null;
                  final statusBackground = showReader ? p.footer : p.shell;
                  final darkStatus =
                      lumaBestText(statusBackground) == const Color(0xffffffff);
                  return AnnotatedRegion<SystemUiOverlayStyle>(
                    value: SystemUiOverlayStyle(
                      statusBarColor: Colors.transparent,
                      statusBarIconBrightness: darkStatus
                          ? Brightness.light
                          : Brightness.dark,
                      statusBarBrightness: darkStatus
                          ? Brightness.dark
                          : Brightness.light,
                    ),
                    child: PopScope<Object?>(
                      canPop: !showReader,
                      onPopInvokedWithResult: (didPop, result) {
                        if (!didPop && showReader && mounted)
                          setState(() => _mobileReader = false);
                      },
                      child: IndexedStack(
                        index: showReader ? 1 : 0,
                        children: [_library(context, s, p, true), reader],
                      ),
                    ),
                  );
                }
                return Row(
                  children: [
                    if (shelfVisible)
                      SizedBox(
                        width: 310,
                        // The web explicitly resizes the reader only once and
                        // fades in the returning shelf instead of reflowing
                        // the book at each frame of a width tween.
                        child: TweenAnimationBuilder<double>(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 120),
                          curve: Curves.easeOut,
                          tween: Tween<double>(begin: 0, end: 1),
                          builder: (context, opacity, child) => Opacity(
                            key: const ValueKey('library-reopen-opacity'),
                            opacity: opacity,
                            child: child,
                          ),
                          child: _library(context, s, p, false),
                        ),
                      ),
                    Expanded(
                      key: const ValueKey('luma-reader-pane'),
                      child: reader,
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
    },
  );
}

/// Numeric input matches the original web reader's whole-page validation.
/// No input or book state is saved until the real seek action is accepted.
class _OriginalPdfPageDialog extends StatefulWidget {
  const _OriginalPdfPageDialog({required this.current, required this.total});
  final int current, total;
  @override
  State<_OriginalPdfPageDialog> createState() => _OriginalPdfPageDialogState();
}

class _OriginalPdfPageDialogState extends State<_OriginalPdfPageDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _page;
  @override
  void initState() {
    super.initState();
    _page = TextEditingController(text: '${widget.current}');
  }

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  int? _parse(String? raw) {
    final text = raw?.trim() ?? '';
    if (!RegExp(r'^[0-9]+$').hasMatch(text)) return null;
    final value = int.tryParse(text);
    return value != null && value >= 1 && value <= widget.total ? value : null;
  }

  void _go() {
    if (_form.currentState?.validate() != true) return;
    Navigator.pop(context, _parse(_page.text));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Go to page'),
    content: Form(
      key: _form,
      child: TextFormField(
        controller: _page,
        decoration: InputDecoration(
          labelText: 'Page number',
          helperText: 'Pages 1–${widget.total}',
        ),
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.go,
        onFieldSubmitted: (_) => _go(),
        validator: (raw) => _parse(raw) == null
            ? 'Enter a whole page number from 1 to ${widget.total}.'
            : null,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _go, child: const Text('Go')),
    ],
  );
}

/// Exact curated presets from the web reader, with reusable custom color.
/// Choice is only applied through the real provider after this native dialog.
class LumaHighlightChoice {
  const LumaHighlightChoice(this.color, {this.custom});
  final Color color;
  final Color? custom;
}

const lumaHighlightSwatches = <String, Color>{
  'Pink': Color(0xfff5b8ce),
  'Purple': Color(0xffcbb9ee),
  'Blue': Color(0xffadd7f3),
  'Aqua': Color(0xffa7e4e0),
  'Green': Color(0xffbce5ac),
  'Yellow': Color(0xffe5b744),
  'Orange': Color(0xfff6c29b),
  'Brown': Color(0xffd8bb9c),
  'White': Color(0xffffffff),
};
Future<LumaHighlightChoice?> showLumaHighlight(
  BuildContext context,
  Color selected,
  Color? remembered,
) {
  var editing = false, valid = true, custom = remembered ?? selected;
  final sheet = StatefulBuilder(
    builder: (context, setLocal) {
      final scheme = Theme.of(context).colorScheme;
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Highlight color',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 18),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                  tooltip: 'Close color picker',
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final entry in lumaHighlightSwatches.entries)
                  SizedBox(
                    width: 82,
                    child: OutlinedButton(
                      key: ValueKey<String>(
                        'luma-highlight-color-${entry.key.toLowerCase()}',
                      ),
                      onPressed: () => Navigator.pop(
                        context,
                        LumaHighlightChoice(entry.value),
                      ),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.all(8),
                        side: BorderSide(
                          color: entry.value == selected
                              ? scheme.primary
                              : scheme.outline,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Stack(
                            alignment: Alignment.center,
                            children: [
                              Container(
                                width: 28,
                                height: 24,
                                decoration: BoxDecoration(
                                  color: entry.value,
                                  border: Border.all(color: scheme.outline),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                              ),
                              if (entry.value == selected)
                                Icon(
                                  Icons.check,
                                  color: lumaBestText(entry.value),
                                  size: 16,
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(entry.key, style: const TextStyle(fontSize: 12)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => setLocal(() => editing = !editing),
              icon: Container(
                width: 20,
                height: 18,
                decoration: BoxDecoration(
                  color: custom,
                  border: Border.all(color: scheme.outline),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              label: Text(editing ? 'Custom color' : 'Custom'),
            ),
            if (editing) ...[
              const SizedBox(height: 10),
              LumaColorField(
                label: 'Highlight',
                value: custom,
                onValue: (c) => setLocal(() {
                  valid = c != null;
                  if (c != null) custom = c;
                }),
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: valid
                    ? () => Navigator.pop(
                        context,
                        LumaHighlightChoice(custom, custom: custom),
                      )
                    : null,
                child: const Text('Use custom color'),
              ),
            ],
          ],
        ),
      );
    },
  );
  if (MediaQuery.sizeOf(context).width < 640)
    return showModalBottomSheet<LumaHighlightChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => SingleChildScrollView(child: sheet),
    );
  return showDialog<LumaHighlightChoice>(
    context: context,
    barrierColor: Colors.transparent,
    builder: (_) => Dialog(
      alignment: Alignment.topRight,
      insetPadding: const EdgeInsets.fromLTRB(8, 72, 142, 8),
      backgroundColor: Theme.of(context).colorScheme.surface,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: SingleChildScrollView(child: sheet),
      ),
    ),
  );
}

class _LumaMark extends CustomPainter {
  const _LumaMark();
  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(size.width / 96, size.height / 96);
    c.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 96, 96),
        const Radius.circular(24),
      ),
      Paint()..color = const Color(0xff81d4bc),
    );
    final p = Path()
      ..moveTo(19, 26)
      ..cubicTo(30, 23, 40, 26, 48, 32)
      ..cubicTo(56, 26, 66, 23, 77, 26)
      ..lineTo(77, 66)
      ..cubicTo(66, 63, 56, 66, 48, 72)
      ..cubicTo(40, 66, 30, 63, 19, 66)
      ..close();
    final pen = Paint()
      ..color = const Color(0xff16252a)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeJoin = StrokeJoin.round;
    c.drawPath(p, pen);
    c.drawLine(
      const Offset(48, 32),
      const Offset(48, 71),
      pen..strokeWidth = 4,
    );
    c.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

class _BookStack extends CustomPainter {
  const _BookStack();
  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(size.width / 150, size.height / 99);
    void book(double x, double bottom, double angle, Color fill, Color spine) {
      final y = 99 - bottom - 17;
      c.save();
      c.translate(x + 52, y + 8.5);
      c.rotate(angle * 3.141592653589793 / 180);
      final rect = RRect.fromRectAndCorners(
        const Rect.fromLTWH(-52, -8.5, 104, 17),
        topLeft: const Radius.circular(3),
        bottomLeft: const Radius.circular(3),
        topRight: const Radius.circular(8),
        bottomRight: const Radius.circular(8),
      );
      c.drawRRect(
        rect.shift(const Offset(0, 4)),
        Paint()
          ..color = const Color(0x2723352b)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      c.drawRRect(rect, Paint()..color = fill);
      c.save();
      c.clipRRect(rect);
      c.drawRect(const Rect.fromLTWH(-52, -8.5, 8, 17), Paint()..color = spine);
      c.restore();
      c.restore();
    }

    book(25, 15, -9, const Color(0xffa8c6b7), const Color(0xff43615c));
    book(22, 37, 7, const Color(0xffd5ad76), const Color(0xff936945));
    book(28, 59, -11, const Color(0xff7aadc3), const Color(0xff427088));
    c.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

class _JacketMotif extends CustomPainter {
  const _JacketMotif(this.skin);
  final int skin;
  @override
  void paint(Canvas c, Size s) {
    final pen = Paint()
      ..color = Colors.white.withAlpha(35)
      ..strokeWidth = 1;
    if (skin == 0 || skin == 4 || skin == 8) {
      for (double i = -s.height; i < s.width + s.height; i += 9) {
        c.drawLine(
          Offset(i, 0),
          Offset(
            skin == 8 ? i : i + (skin == 0 ? s.height : -s.height),
            s.height,
          ),
          pen,
        );
      }
    } else if (skin == 1 || skin == 3 || skin == 5 || skin == 7) {
      final center = Offset(
        s.width * (skin == 5 ? .18 : .79),
        s.height * (skin == 1 ? .16 : .68),
      );
      final r = s.width * .31;
      c.drawCircle(
        center,
        r,
        pen
          ..style = skin == 3 || skin == 7
              ? PaintingStyle.stroke
              : PaintingStyle.fill
          ..strokeWidth = 4,
      );
    } else {
      final path = Path()
        ..moveTo(0, s.height * .7)
        ..lineTo(s.width, s.height * .25)
        ..lineTo(s.width, s.height * .48)
        ..lineTo(0, s.height * .94)
        ..close();
      c.drawPath(path, pen);
    }
  }

  @override
  bool shouldRepaint(covariant _JacketMotif old) => old.skin != skin;
}
