import 'dart:async';

import 'package:flutter/material.dart';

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

/// Appears only after a real selection; the permanent H button remains a color picker.
class SelectionMarkTools extends StatelessWidget {
  final Widget child;
  final MarkSession? marks;
  final Color color;
  const SelectionMarkTools({
    super.key,
    required this.marks,
    required this.color,
    required this.child,
  });
  @override
  Widget build(BuildContext context) {
    final m = marks;
    if (m == null) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        ListenableBuilder(
          listenable: m,
          builder: (ctx, _) {
            if (!m.isActive) return const SizedBox.shrink();
            final t = m.selected;
            if (m.error != null)
              return Align(
                alignment: Alignment.bottomCenter,
                child: TextButton(onPressed: m.reload, child: Text(m.error!)),
              );
            if (m.paintError != null && (!m.ready || t == null))
              return Align(
                alignment: Alignment.bottomCenter,
                child: Material(
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Text(m.paintError!),
                  ),
                ),
              );
            if (!m.ready || t == null) return const SizedBox.shrink();
            final selected = m.find(t)?.highlight == true;
            return Align(
              alignment: Alignment.bottomCenter,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Material(
                    elevation: 4,
                    borderRadius: BorderRadius.circular(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (m.paintError != null)
                          Padding(
                            padding: const EdgeInsets.all(6),
                            child: Text(m.paintError!),
                          ),
                        Wrap(
                          children: [
                            TextButton.icon(
                              icon: const Icon(Icons.highlight),
                              label: Text(
                                selected ? 'Remove highlight' : 'Highlight',
                              ),
                              onPressed: () => _save(
                                ctx,
                                m,
                                t,
                                highlight: !selected,
                                color:
                                    '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}',
                              ),
                            ),
                            TextButton.icon(
                              icon: const Icon(Icons.edit_note),
                              label: Text(
                                m.find(t)?.note.isNotEmpty == true
                                    ? 'Edit note'
                                    : 'Note',
                              ),
                              onPressed: () => _note(ctx, m, t),
                            ),
                            IconButton(
                              tooltip: 'Dismiss selection tools',
                              icon: const Icon(Icons.close),
                              onPressed: () => m.select(null),
                            ),
                          ],
                        ),
                      ],
                    ),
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
