import 'package:flutter/material.dart';

import 'luma_appearance_sheet.dart';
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
  final _libraryScroll = ScrollController();
  final _readerKey = GlobalKey();
  bool _sidebar = true, _mobileReader = false;
  double? _seekDraft;
  bool _opening = false;
  String? _localError;
  @override
  void dispose() {
    _search.dispose();
    _libraryScroll.dispose();
    super.dispose();
  }

  Future<void> _open(String id, bool compact) async {
    final open = widget.actions.openBook;
    if (open == null || _opening) return;
    setState(() {
      _opening = true;
      _localError = null;
    });
    try {
      await open(id);
      if (mounted && compact) {
        final result = widget.read();
        if (result.selectedBookId == id)
          setState(() => _mobileReader = true);
        else if (result.error != null)
          setState(() => _localError = result.error);
      }
    } catch (e) {
      if (mounted)
        setState(
          () => _localError =
              widget.read().error ?? 'Could not open this book. Try again.',
        );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _import(LumaUiSnapshot state, bool compact) async {
    final import = widget.actions.importBook;
    if (import == null || _opening || !state.capabilities.importBook) return;
    setState(() {
      _opening = true;
      _localError = null;
    });
    try {
      await import();
      if (mounted && compact) {
        final result = widget.read();
        if (result.selectedBookId != null &&
            result.selectedBookId != state.selectedBookId)
          setState(() => _mobileReader = true);
        else if (result.error != null)
          setState(() => _localError = result.error);
      }
    } catch (e) {
      if (mounted)
        setState(
          () => _localError =
              'Could not import the file. Try another supported book.',
        );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _delete(LumaBookTile book) async {
    final remove = widget.actions.deleteBook;
    if (remove == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove book?'),
        content: Text('Remove “${book.title}” from this library?'),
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
    );
    if (confirmed != true || !mounted) return;
    try {
      await remove(book.id);
    } catch (e) {
      if (mounted) setState(() => _localError = 'Could not remove the book.');
    }
  }

  Future<void> _appearance(BuildContext context, LumaUiSnapshot s) async {
    final action = widget.actions.setAppearance;
    if (action == null || !s.capabilities.appearance) return;
    final value = await showLumaAppearance(context, s.visual, s.capabilities);
    if (value != null && mounted) action(value);
  }

  Future<void> _highlight(BuildContext context, LumaUiSnapshot s) async {
    final action = widget.actions.setHighlight;
    if (action == null || !s.capabilities.highlights) return;
    final choice = await showLumaHighlight(
      context,
      s.highlightColor,
      s.customHighlightColor,
    );
    if (choice != null && mounted) action(choice.color, custom: choice.custom);
  }

  Future<void> _zoom(BuildContext context, LumaUiSnapshot s) async {
    if (widget.actions.setPdfZoom == null || !s.capabilities.pdfZoom) return;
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
    if (result != null && mounted) widget.actions.setPdfZoom?.call(result);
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
          minimumSize: Size(compact ? 42 : 44, 44),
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
        onPressed: available ? () => _highlight(context, s) : null,
        style: TextButton.styleFrom(
          foregroundColor: p.ink,
          minimumSize: const Size(42, 44),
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
        onPressed: active ? () => _appearance(context, s) : null,
        style: TextButton.styleFrom(
          foregroundColor: p.ink,
          minimumSize: const Size(45, 44),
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
    bool compact = false,
  }) {
    final a = widget.actions, c = s.capabilities;
    return Row(
      mainAxisAlignment: compact
          ? MainAxisAlignment.spaceEvenly
          : MainAxisAlignment.end,
      mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
      children: [
        if (compact)
          _tool(
            label: 'Dictionary',
            icon: Icons.menu_book_outlined,
            palette: p,
            compact: true,
            onPressed: c.dictionary ? a.dictionary : null,
          )
        else
          TextButton(
            onPressed: c.dictionary ? a.dictionary : null,
            child: const Text('Dictionary'),
          ),
        _highlightButton(context, s, p),
        _appearanceButton(context, s, p, compact),
        _tool(
          label: 'Notes & highlights',
          icon: Icons.sticky_note_2_outlined,
          palette: p,
          compact: compact,
          onPressed: c.notes ? a.notes : null,
        ),
        _tool(
          label: 'Pen / ink',
          icon: Icons.draw_outlined,
          palette: p,
          compact: compact,
          active: s.inkActive,
          onPressed: c.ink ? a.ink : null,
        ),
        if (c.pdfZoom)
          _tool(
            label: 'Page zoom',
            icon: Icons.zoom_in,
            palette: p,
            compact: compact,
            onPressed: a.setPdfZoom != null ? () => _zoom(context, s) : null,
          ),
      ],
    );
  }

  Widget _cover(LumaBookTile b, LumaPalette p) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(5),
      child: SizedBox(
        width: 43,
        height: 58,
        child: b.cover == null
            ? ColoredBox(
                color: p.accent,
                child: Center(
                  child: Text(
                    b.format.toUpperCase(),
                    style: TextStyle(
                      color: p.accentInk,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              )
            : Image(
                image: b.cover!,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => ColoredBox(
                  color: p.accent,
                  child: Center(
                    child: Icon(
                      Icons.book_outlined,
                      color: p.accentInk,
                      size: 22,
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _book(LumaBookTile b, LumaUiSnapshot s, LumaPalette p, bool compact) {
    final chosen = b.id == s.selectedBookId;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        color: chosen
            ? Color.lerp(p.shell, p.shellInk, 0.14)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: widget.actions.openBook == null || _opening
              ? null
              : () => _open(b.id, compact),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                _cover(b, p),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        b.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.shellInk,
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                      if (b.author.isNotEmpty)
                        Text(
                          b.author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.muted, fontSize: 12),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          b.format.toUpperCase(),
                          if (b.sizeLabel.isNotEmpty) b.sizeLabel,
                          if (b.progress != null)
                            '${(b.progress!.clamp(0, 1) * 100).round()}%',
                        ].join(' · '),
                        style: TextStyle(color: p.muted, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                if (s.capabilities.deleteBook &&
                    widget.actions.deleteBook != null)
                  IconButton(
                    onPressed: () => _delete(b),
                    icon: Icon(Icons.more_horiz, color: p.muted),
                    tooltip: 'Remove book',
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ),
        ),
      ),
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
          (b) =>
              q.isEmpty || '${b.title} ${b.author}'.toLowerCase().contains(q),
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
              compact ? 18 : 17,
              18,
              compact ? 18 : 15,
              12,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.auto_stories_outlined,
                      color: p.accent,
                      size: 27,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Luma Reader',
                            style: TextStyle(
                              fontFamily: 'Georgia',
                              fontSize: 24,
                              color: p.shellInk,
                              letterSpacing: -0.6,
                            ),
                          ),
                          Text(
                            'YOUR READING ROOM',
                            style: TextStyle(
                              fontSize: 10,
                              letterSpacing: 1.5,
                              color: p.muted,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!compact)
                      IconButton(
                        onPressed: () => setState(() => _sidebar = false),
                        icon: Icon(Icons.chevron_left, color: p.shellInk),
                        tooltip: 'Hide library',
                      ),
                  ],
                ),
                const SizedBox(height: 22),
                FilledButton.icon(
                  onPressed:
                      s.capabilities.importBook &&
                          widget.actions.importBook != null &&
                          !_opening
                      ? () => _import(s, compact)
                      : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                  ),
                  icon: const Icon(Icons.add),
                  label: const Text('Import books'),
                ),
                const SizedBox(height: 13),
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  style: TextStyle(color: p.shellInk),
                  decoration: InputDecoration(
                    prefixIcon: Icon(Icons.search, color: p.muted),
                    hintText: 'Search library',
                    hintStyle: TextStyle(color: p.muted),
                    filled: true,
                    fillColor: Color.lerp(p.shell, p.shellInk, 0.06),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: p.muted.withAlpha(90)),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
                const SizedBox(height: 15),
                if (_localError != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      _localError!,
                      style: TextStyle(color: p.shellInk, fontSize: 12),
                    ),
                  ),
                Expanded(
                  child: Scrollbar(
                    controller: _libraryScroll,
                    child: ListView(
                      controller: _libraryScroll,
                      children: [
                        if (recentIds.isNotEmpty) ...[
                          Text(
                            'RECENT',
                            style: TextStyle(
                              color: p.muted,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1,
                            ),
                          ),
                          const SizedBox(height: 4),
                          for (final b in recent.take(3))
                            _book(b, s, p, compact),
                          const SizedBox(height: 13),
                          Divider(color: p.muted.withAlpha(65)),
                        ],
                        Text(
                          'YOUR BOOKS',
                          style: TextStyle(
                            color: p.muted,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1,
                          ),
                        ),
                        if (list.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 20),
                            child: Text(
                              q.isEmpty
                                  ? 'No books imported yet. Add a PDF or EPUB to get started.'
                                  : 'No books match your search.',
                              style: TextStyle(color: p.muted, fontSize: 13),
                            ),
                          ),
                        for (final b in owned) _book(b, s, p, compact),
                      ],
                    ),
                  ),
                ),
                if (s.syncStatus.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      s.syncStatus,
                      style: TextStyle(color: p.muted, fontSize: 11),
                    ),
                  ),
                if (widget.actions.account != null)
                  TextButton.icon(
                    onPressed: widget.actions.account,
                    icon: Icon(Icons.person_outline, color: p.shellInk),
                    label: Text(
                      s.signedIn ? 'Account' : 'Sign in',
                      style: TextStyle(color: p.shellInk),
                    ),
                  ),
                if (compact && s.selectedBookId != null)
                  TextButton(
                    onPressed: () => setState(() => _mobileReader = true),
                    child: Text(
                      'Return to book',
                      style: TextStyle(color: p.accent),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _empty(LumaUiSnapshot s, LumaPalette p, bool compact) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.auto_stories_outlined, size: 64, color: p.dim),
              const SizedBox(height: 14),
              Text(
                'Your reading room',
                style: TextStyle(
                  fontFamily: 'Georgia',
                  fontSize: 32,
                  color: p.ink,
                  letterSpacing: -0.8,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                'Choose a book from your library, or import a supported PDF or EPUB.',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.dim, fontSize: 15, height: 1.5),
              ),
              const SizedBox(height: 16),
              if (s.capabilities.importBook)
                FilledButton.icon(
                  onPressed: widget.actions.importBook != null && !_opening
                      ? () => _import(s, compact)
                      : null,
                  icon: const Icon(Icons.add),
                  label: const Text('Import a book'),
                ),
              if (!s.capabilities.importBook)
                Text(
                  'Book import is not connected yet.',
                  style: TextStyle(color: p.dim, fontSize: 12),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _reader(
    BuildContext context,
    LumaUiSnapshot s,
    LumaPalette p,
    bool compact,
  ) {
    final format = s.format.isEmpty ? 'READING ROOM' : s.format.toUpperCase();
    return KeyedSubtree(
      key: _readerKey,
      child: Material(
        color: p.work,
        child: Column(
          children: [
            Material(
              color: p.footer,
              child: SafeArea(
                bottom: false,
                left: compact,
                right: compact,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 8 : 15,
                    vertical: 7,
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
                      else if (!_sidebar)
                        IconButton(
                          onPressed: () => setState(() => _sidebar = true),
                          icon: const Icon(Icons.menu_open),
                          tooltip: 'Show library',
                        ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              format,
                              style: TextStyle(
                                fontSize: 10,
                                color: p.dim,
                                letterSpacing: 1.1,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              s.title ?? 'Your reading room',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'Georgia',
                                fontSize: compact ? 18 : 22,
                                color: p.ink,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!compact) _tools(context, s, p),
                    ],
                  ),
                ),
              ),
            ),
            Divider(height: 1, color: p.line),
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
                      color: p.work.withAlpha(225),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(color: p.focus),
                            const SizedBox(height: 12),
                            Text(
                              'Opening book…',
                              style: TextStyle(color: p.ink),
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
            Divider(height: 1, color: p.line),
            Material(
              color: p.footer,
              child: SafeArea(
                top: false,
                left: compact,
                right: compact,
                child: Column(
                  children: [
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 11 : 14,
                        vertical: 3,
                      ),
                      child: Row(
                        children: [
                          if (!compact)
                            IconButton(
                              onPressed: s.canPrev
                                  ? widget.actions.previous
                                  : null,
                              icon: const Icon(Icons.chevron_left),
                              tooltip: 'Previous page',
                            ),
                          Expanded(
                            child: Text(
                              s.positionLabel.isEmpty
                                  ? 'No reading position'
                                  : s.positionLabel,
                              style: TextStyle(fontSize: 12, color: p.dim),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (s.progress != null &&
                              s.capabilities.seek &&
                              widget.actions.seek != null)
                            Expanded(
                              flex: 3,
                              child: Slider(
                                min: 0,
                                max: 1,
                                value: (_seekDraft ?? s.progress!)
                                    .clamp(0, 1)
                                    .toDouble(),
                                activeColor: p.focus,
                                onChanged: (v) =>
                                    setState(() => _seekDraft = v),
                                onChangeEnd: (v) {
                                  setState(() => _seekDraft = null);
                                  widget.actions.seek?.call(v);
                                },
                              ),
                            ),
                          if (s.progress != null)
                            Text(
                              '${(s.progress!.clamp(0, 1) * 100).round()}%',
                              style: TextStyle(color: p.dim, fontSize: 12),
                            ),
                          if (!compact)
                            IconButton(
                              onPressed: s.canNext ? widget.actions.next : null,
                              icon: const Icon(Icons.chevron_right),
                              tooltip: 'Next page',
                            ),
                        ],
                      ),
                    ),
                    if (compact) ...[
                      Divider(height: 1, color: p.line),
                      _tools(context, s, p, compact: true),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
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
            resizeToAvoidBottomInset: true,
            body: LayoutBuilder(
              builder: (context, size) {
                final compact = size.maxWidth < 840;
                final reader = _reader(context, s, p, compact);
                if (compact) {
                  return PopScope<Object?>(
                    canPop: !_mobileReader,
                    onPopInvokedWithResult: (didPop, result) {
                      if (!didPop && _mobileReader && mounted)
                        setState(() => _mobileReader = false);
                    },
                    child: IndexedStack(
                      index: _mobileReader ? 1 : 0,
                      children: [_library(context, s, p, true), reader],
                    ),
                  );
                }
                return Row(
                  children: [
                    if (_sidebar)
                      SizedBox(
                        width: 292,
                        child: _library(context, s, p, false),
                      ),
                    Expanded(child: reader),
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
    builder: (_) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 330),
        child: SingleChildScrollView(child: sheet),
      ),
    ),
  );
}
