import 'dart:async';

import 'package:flutter/material.dart';

import '../core/reader_session.dart';
import '../core/inline_lookup.dart';

import 'inline_selection_card.dart';

import 'mark_session.dart';
import 'local_marks.dart';

Future<void> _save(
  BuildContext ctx,
  MarkSession m,
  MarkTarget t, {
  bool? highlight,
  String? note,
  String? color,
}) async {
  try {
    await m.edit(t, highlight: highlight, note: note, color: color);
  } catch (_) {
    if (ctx.mounted)
      ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
        const SnackBar(
          content: Text('Could not save this annotation on this device.'),
        ),
      );
  }
}

// A note editor is on the navigator above the reader. Its route must also
// close if the underlying book/account is replaced, not just reject writes.
Future<T?> _scopedDialog<T>(
  MarkSession m, {
  required BuildContext context,
  required WidgetBuilder builder,
}) async {
  if (!m.isActive) return null;
  final nav = Navigator.of(context),
      route = DialogRoute<T>(context: context, builder: builder);
  void close() {
    scheduleMicrotask(() {
      if (route.isActive) nav.removeRoute(route);
    });
  }

  m.onClose(close);
  try {
    return await nav.push(route);
  } finally {
    m.removeClose(close);
  }
}

Future<void> _note(BuildContext ctx, MarkSession m, MarkTarget t) async {
  final captured = m.find(t)?.note ?? '';
  var draft = captured;
  final note = await _scopedDialog<String>(
    m,
    context: ctx,
    builder: (dialog) => AlertDialog(
      title: Text(captured.isEmpty ? 'Add note' : 'Edit note'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.excerpt, maxLines: 4, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 8),
          TextFormField(
            initialValue: captured,
            autofocus: true,
            maxLength: 4000,
            minLines: 2,
            maxLines: 5,
            onChanged: (v) => draft = v,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Cancel'),
        ),
        if (captured.isNotEmpty)
          TextButton(
            onPressed: () async {
              final yes = await _scopedDialog<bool>(
                m,
                context: dialog,
                builder: (confirm) => AlertDialog(
                  title: const Text('Delete this note?'),
                  content: const Text('Any highlight will stay.'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(confirm, false),
                      child: const Text('Cancel'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(confirm, true),
                      child: const Text('Delete note'),
                    ),
                  ],
                ),
              );
              if (yes == true && dialog.mounted && !m.isClosed)
                Navigator.pop(dialog, '');
            },
            child: const Text('Delete note'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(dialog, draft),
          child: const Text('Save note'),
        ),
      ],
    ),
  );
  if (note != null && ctx.mounted) await _save(ctx, m, t, note: note);
}

/// Actual selection action bar. Place it by the validated reader range when
/// supplied; renderers without geometry keep the previous safe bottom dock.
/// The local selection text is enough for Dictionary, but mark operations
/// still require the exact storage-validated annotation target.
class SelectionMarkTools extends StatelessWidget {
  final Widget child;
  final MarkSession? marks;
  final ReaderSession? session;
  // Optional compatibility with old standalone marker callers. The real
  // reader passes inlineLookup and never shows a second Dictionary button.
  final Future<void> Function(String selection)? onDictionary;
  final InlineLookupController? inlineLookup;
  final Color? paper;
  final Color color;
  const SelectionMarkTools({
    super.key,
    required this.marks,
    required this.color,
    required this.child,
    this.session,
    this.onDictionary,
    this.inlineLookup,
    this.paper,
  });

  @override
  Widget build(BuildContext context) {
    final m = marks;
    if (m == null) return child;
    final current = session;
    final lookup = inlineLookup;
    final changes = Listenable.merge([m, current, lookup]);
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        ListenableBuilder(
          listenable: changes,
          builder: (ctx, _) {
            if (!m.isActive) return const SizedBox.shrink();
            final t = m.selected;
            final text =
                (current?.selection.trim().isNotEmpty == true
                        ? current!.selection
                        : t?.excerpt ?? '')
                    .replaceAll(RegExp(r'\s+'), ' ')
                    .trim();
            final excerpt = text.length > 420 ? text.substring(0, 420) : text;
            final marking = m.ready && t != null && t.excerpt == excerpt;
            if (lookup != null && current != null && text.isNotEmpty) {
              final state = lookup.snapshot;
              final show = state.started && state.selection == text;
              final ink = Theme.of(ctx).colorScheme.onSurface;
              final selected = marking && m.find(t)?.highlight == true;
              TextButton action(String label, Key key, VoidCallback onPressed) =>
                  TextButton(
                    key: key,
                    style: TextButton.styleFrom(
                      foregroundColor: ink,
                      minimumSize: const Size(44, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                      textStyle: const TextStyle(fontSize: 13.3, fontWeight: FontWeight.w600),
                    ),
                    onPressed: onPressed,
                    child: Text(label),
                  );
              final markTarget = marking ? t : null;
              final marks = markTarget == null ? null : Semantics(
                key: const ValueKey('luma-selection-actions'),
                label: 'Selection actions',
                container: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (m.paintError != null)
                        Padding(
                          padding: const EdgeInsets.all(6),
                          child: Text(m.paintError!),
                        ),
                      Wrap(
                        spacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          action(selected ? 'Remove highlight' : 'Highlight',
                            const ValueKey('luma-selection-highlight'), () {
                              if (!m.isActive || m.selected?.matches(markTarget) != true) return;
                              unawaited(_save(ctx, m, markTarget, highlight: !selected,
                                color: '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}'));
                            }),
                          action(m.find(markTarget)?.note.isNotEmpty == true ? 'Edit note' : 'Note',
                            const ValueKey('luma-selection-note'), () {
                              if (m.isActive && m.selected?.matches(markTarget) == true) {
                                unawaited(current.dismissSelection());
                                unawaited(_note(ctx, m, markTarget));
                              }
                            }),
                        ],
                      ),
                    ],
                  ),
                ),
              );
              if (!show && marks == null) return const SizedBox.shrink();
              return InlineSelectionCard(
                anchor: current.selectionAnchor,
                selection: text,
                generation: state.generation,
                paper: paper ?? Theme.of(ctx).colorScheme.surface,
                markActions: marks,
                showDictionary: show,
                loading: state.loading,
                title: state.title,
                subtitle: state.subtitle ?? '',
                message: state.message ?? '',
                meanings: state.meanings,
                isSaved: lookup.contains,
                onSave: (meaning) async {
                  final saved = await lookup.save(meaning, expected: state);
                  if (!saved && lookup.snapshot.generation == state.generation) {
                    throw StateError('Could not save meaning.');
                  }
                },
                onClose: () => unawaited(current.dismissSelection()),
              );
            }
            final dictionary = lookup == null && onDictionary != null && text.isNotEmpty;
            if (!marking && !dictionary) {
              if (m.error != null)
                return Align(
                  alignment: Alignment.bottomCenter,
                  child: TextButton(onPressed: m.reload, child: Text(m.error!)),
                );
              if (m.paintError != null)
                return Align(
                  alignment: Alignment.bottomCenter,
                  child: Material(
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Text(m.paintError!),
                    ),
                  ),
                );
              return const SizedBox.shrink();
            }
            final selected = marking && m.find(t)?.highlight == true;
            return _SelectionToolbar(
              anchor: current?.selectionAnchor,
              child: Material(
                key: const ValueKey('luma-selection-actions'),
                color: Theme.of(ctx).colorScheme.surface,
                borderRadius: BorderRadius.circular(14),
                elevation: 4,
                child: Semantics(
                  label: 'Selection actions',
                  container: true,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (m.paintError != null)
                        Padding(
                          padding: const EdgeInsets.all(6),
                          child: Text(m.paintError!),
                        ),
                      Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (dictionary)
                            TextButton.icon(
                              key: const ValueKey('luma-selection-dictionary'),
                              icon: const Icon(
                                Icons.menu_book_outlined,
                                size: 17,
                              ),
                              label: const Text('Dictionary'),
                              onPressed: () {
                                if (!m.isActive ||
                                    current != null &&
                                        current.selection.trim().isNotEmpty &&
                                        current.selection
                                                .replaceAll(RegExp(r'\s+'), ' ')
                                                .trim() !=
                                            text)
                                  return;
                                unawaited(onDictionary!(text));
                              },
                            ),
                          if (marking) ...[
                            TextButton.icon(
                              key: const ValueKey('luma-selection-highlight'),
                              icon: const Icon(Icons.highlight, size: 17),
                              label: Text(
                                selected ? 'Remove highlight' : 'Highlight',
                              ),
                              onPressed: () {
                                if (!m.isActive ||
                                    m.selected?.matches(t) != true)
                                  return;
                                unawaited(
                                  _save(
                                    ctx,
                                    m,
                                    t,
                                    highlight: !selected,
                                    color:
                                        '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}',
                                  ),
                                );
                              },
                            ),
                            TextButton.icon(
                              key: const ValueKey('luma-selection-note'),
                              icon: const Icon(Icons.edit_note, size: 17),
                              label: Text(
                                m.find(t)?.note.isNotEmpty == true
                                    ? 'Edit note'
                                    : 'Note',
                              ),
                              onPressed: () {
                                if (m.isActive &&
                                    m.selected?.matches(t) == true)
                                  unawaited(_note(ctx, m, t));
                              },
                            ),
                          ],
                          IconButton(
                            key: const ValueKey('luma-selection-dismiss'),
                            tooltip: 'Dismiss selection tools',
                            icon: const Icon(Icons.close, size: 20),
                            onPressed: () {
                              if (!m.isActive) return;
                              if (current == null) {
                                m.select(null);
                              } else {
                                unawaited(current.dismissSelection());
                              }
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Global transforms (including route/fractional translations) may read
/// ancestor RenderBox sizes. Resolve them only once layout has completed,
/// never from a child layout delegate.
class _SelectionToolbar extends StatefulWidget {
  const _SelectionToolbar({required this.anchor, required this.child});
  final Rect? anchor;
  final Widget child;
  @override
  State<_SelectionToolbar> createState() => _SelectionToolbarState();
}

class _SelectionToolbarState extends State<_SelectionToolbar> {
  Rect? _measuredAnchor, _local;
  bool _scheduled = false;

  void _scheduleMeasurement() {
    if (widget.anchor == null || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final anchor = widget.anchor;
      if (anchor == null) return;
      final box = context.findRenderObject();
      Rect? local;
      if (box is RenderBox && box.attached && box.hasSize) {
        final transformed = Rect.fromPoints(
          box.globalToLocal(anchor.topLeft),
          box.globalToLocal(anchor.bottomRight),
        );
        if (transformed.isFinite && !transformed.isEmpty) local = transformed;
      }
      if (_measuredAnchor == anchor && _local == local) return;
      setState(() {
        _measuredAnchor = anchor;
        _local = local;
      });
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) {
      // A changed selection or pane constraint triggers another measurement.
      // Until then keep the safe bottom dock rather than reuse stale geometry.
      _scheduleMeasurement();
      return CustomSingleChildLayout(
        delegate: _SelectionToolbarLayout(
          widget.anchor == _measuredAnchor ? _local : null,
        ),
        child: widget.child,
      );
    },
  );
}

/// Keep the toolbar entirely inside the actual reader pane. Prefer above
/// the selected range, then below; large/multiline selection and tiny
/// screens clamp the small controls to visible space.
class _SelectionToolbarLayout extends SingleChildLayoutDelegate {
  const _SelectionToolbarLayout(this.anchor);
  final Rect? anchor;
  static const double pad = 8, gap = 8;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: (constraints.maxWidth - 2 * pad)
            .clamp(0.0, double.infinity)
            .toDouble(),
        maxHeight: (constraints.maxHeight - 2 * pad)
            .clamp(0.0, double.infinity)
            .toDouble(),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final edgeX = (size.width - childSize.width - pad)
        .clamp(pad, double.infinity)
        .toDouble();
    final edgeY = (size.height - childSize.height - pad)
        .clamp(pad, double.infinity)
        .toDouble();
    final viewport = Offset.zero & size;
    final target = anchor?.intersect(viewport);
    if (target == null || target.isEmpty)
      return Offset(
        ((size.width - childSize.width) / 2).clamp(pad, edgeX).toDouble(),
        edgeY,
      );
    final x = (target.center.dx - childSize.width / 2)
        .clamp(pad, edgeX)
        .toDouble();
    final above = target.top - childSize.height - gap;
    final below = target.bottom + gap;
    final y = above >= pad ? above : (below <= edgeY ? below : edgeY);
    return Offset(x, y.clamp(pad, edgeY).toDouble());
  }

  @override
  bool shouldRelayout(covariant _SelectionToolbarLayout oldDelegate) =>
      oldDelegate.anchor != anchor;
}

Future<void> showReadingMarks(
  BuildContext context,
  MarkSession m, {
  required bool Function() isActive,
  required Listenable scopeChanges,
  bool Function(String)? canOpenEdition,
  Future<bool> Function(MarkTarget)? openEdition,
}) async {
  final navigator = Navigator.of(context);
  late final DialogRoute<void> route;
  bool revealing = false;
  route = DialogRoute<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => AlertDialog(
        title: const Text('Notes & highlights'),
        content: SizedBox(
          width: 480,
          height: 350,
          child: ListenableBuilder(
            listenable: m,
            builder: (ctx, _) {
              if (!isActive()) return const SizedBox.shrink();
              if (m.error != null) return Text(m.error!);
              if (!m.ready)
                return const Center(child: CircularProgressIndicator());
              if (m.bookRows.isEmpty)
                return const Text(
                  'Select a passage to highlight it or add a note.',
                );
              return ListView.builder(
                itemCount: m.bookRows.length,
                itemBuilder: (ctx, i) {
                  final r = m.bookRows[i];
                  final edition = r.target.variant;
                  final sameEdition = edition == m.variant;
                  final editionLabel = edition == 'pdf'
                      ? 'Original PDF · Page ${r.target.anchor['page']}'
                      : edition == 'epub'
                      ? 'EPUB'
                      : edition == 'reflow-prose-dialogue-v3'
                      ? 'EPUB reading copy'
                      : 'Saved EPUB edition · unavailable';
                  return ListTile(
                    title: Text(
                      r.target.excerpt,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          editionLabel,
                          style: Theme.of(ctx).textTheme.labelSmall,
                        ),
                        if (r.note.isNotEmpty) Text(r.note, maxLines: 3),
                        Wrap(
                          children: [
                            TextButton(
                              onPressed:
                                  revealing ||
                                      (sameEdition
                                          ? m.reveal == null
                                          : openEdition == null ||
                                                canOpenEdition?.call(edition) !=
                                                    true)
                                  ? null
                                  : () async {
                                      if (revealing ||
                                          !route.isCurrent ||
                                          !isActive())
                                        return;
                                      final reveal = sameEdition
                                          ? m.reveal
                                          : openEdition;
                                      if (reveal == null) return;
                                      update(() => revealing = true);
                                      bool ok = false;
                                      try {
                                        ok = await reveal(r.target);
                                      } catch (_) {}
                                      if (!ctx.mounted ||
                                          !isActive() ||
                                          !route.isActive)
                                        return;
                                      update(() => revealing = false);
                                      if (ok) {
                                        if (route.isCurrent)
                                          navigator.pop();
                                        else
                                          navigator.removeRoute(route);
                                      } else {
                                        ScaffoldMessenger.maybeOf(
                                          ctx,
                                        )?.showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'This passage is unavailable.',
                                            ),
                                          ),
                                        );
                                      }
                                    },
                              child: Text(
                                sameEdition
                                    ? 'Go to passage'
                                    : 'Open edition & go to passage',
                              ),
                            ),
                            if (sameEdition)
                              TextButton(
                                onPressed: revealing
                                    ? null
                                    : () => _note(ctx, m, r.target),
                                child: Text(
                                  r.note.isEmpty ? 'Add note' : 'Edit note',
                                ),
                              )
                            else
                              const Padding(
                                padding: EdgeInsets.all(8),
                                child: Text('Open edition to edit'),
                              ),
                            if (r.highlight && sameEdition)
                              TextButton(
                                onPressed: revealing
                                    ? null
                                    : () => _save(
                                        ctx,
                                        m,
                                        r.target,
                                        highlight: false,
                                      ),
                                child: const Text('Remove highlight'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    ),
  );
  void changed() {
    if (!isActive() && route.isActive)
      scheduleMicrotask(() {
        if (route.isActive) navigator.removeRoute(route);
      });
  }

  scopeChanges.addListener(changed);
  try {
    if (isActive()) await navigator.push(route);
  } finally {
    scopeChanges.removeListener(changed);
  }
}
