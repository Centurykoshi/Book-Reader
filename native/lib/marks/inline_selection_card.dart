import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/dictionary_meaning.dart';

/// A transient, paper-colored reader overlay, not the global dictionary dialog.
class InlineSelectionCard extends StatefulWidget {
  const InlineSelectionCard({
    super.key,
    required this.anchor,
    required this.selection,
    required this.generation,
    required this.paper,
    required this.markActions,
    required this.showDictionary,
    required this.loading,
    required this.title,
    required this.subtitle,
    required this.message,
    required this.meanings,
    required this.isSaved,
    required this.onSave,
    required this.onClose,
  });

  final Rect? anchor;
  final String selection;
  final int generation;
  final Color paper;
  final Widget? markActions;
  final bool showDictionary, loading;
  final String title, subtitle, message;
  final List<DictionaryMeaning> meanings;
  final bool Function(DictionaryMeaning) isSaved;
  final Future<void> Function(DictionaryMeaning) onSave;
  final VoidCallback onClose;

  @override
  State<InlineSelectionCard> createState() => _InlineSelectionCardState();
}

class _InlineSelectionCardState extends State<InlineSelectionCard> {
  Rect? _measured, _local;
  bool _scheduled = false;
  bool _expanded = false;
  final _saving = <String>{};
  String? _saveError;

  @override
  void didUpdateWidget(covariant InlineSelectionCard old) {
    super.didUpdateWidget(old);
    if (old.generation != widget.generation || old.selection != widget.selection) {
      _expanded = false;
      _saveError = null;
      _saving.clear();
    }
  }

  void _measureAfterLayout() {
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
        final r = Rect.fromPoints(
          box.globalToLocal(anchor.topLeft),
          box.globalToLocal(anchor.bottomRight),
        );
        if (r.isFinite && !r.isEmpty) local = r;
      }
      if (_measured == anchor && _local == local) return;
      setState(() {
        _measured = anchor;
        _local = local;
      });
    });
  }

  Future<void> _save(DictionaryMeaning meaning) async {
    if (widget.isSaved(meaning) || !_saving.add(meaning.key)) return;
    final generation = widget.generation;
    setState(() => _saveError = null);
    try {
      await widget.onSave(meaning);
    } catch (_) {
      if (mounted && widget.generation == generation) {
        setState(() => _saveError = 'Could not save this meaning.');
      }
    } finally {
      if (mounted && widget.generation == generation) {
        setState(() => _saving.remove(meaning.key));
      }
    }
  }

  TextButton _button(
    String label,
    VoidCallback? onPressed,
    Color ink, {
    Key? key,
    String? tooltip,
  }) => TextButton(
    key: key,
    style: TextButton.styleFrom(
      foregroundColor: ink,
      disabledForegroundColor: ink.withValues(alpha: .75),
      minimumSize: const Size(44, 44),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
    ),
    onPressed: onPressed,
    child: tooltip == null ? Text(label) : Tooltip(message: tooltip, child: Text(label)),
  );

  Widget _saveButton(DictionaryMeaning meaning, Color ink, {bool primary = false}) {
    final saved = widget.isSaved(meaning);
    return _button(
      saved ? 'Saved' : _saving.contains(meaning.key) ? 'Saving…' : 'Save',
      saved || _saving.contains(meaning.key)
          ? null
          : () => unawaited(_save(meaning)),
      ink,
      key: primary ? const ValueKey('luma-inline-dictionary-save') : null,
    );
  }

  Widget _details(List<DictionaryMeaning> meanings, Color ink, Color line) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < meanings.length; i++) ...[
          if (i != 0) Divider(color: line),
          if (i != 0 && meanings[i].term != meanings[i - 1].term)
            Text(meanings[i].term, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (meanings[i].pos.isNotEmpty)
            Text(meanings[i].pos, style: TextStyle(fontSize: 12, color: ink)),
          Text(
            meanings[i].definition,
            style: TextStyle(fontFamily: 'Georgia', fontFamilyFallback: const ['Times New Roman', 'serif'], fontSize: 16, height: 1.43, color: ink),
          ),
          if (meanings[i].synonyms.isNotEmpty)
            Text('Synonyms: ${meanings[i].synonyms.join(', ')}'),
          if (meanings[i].hindi.isNotEmpty)
            Text('Hindi: ${meanings[i].hindi.join(' · ')}'),
          if (i != 0) _saveButton(meanings[i], ink),
        ],
        const SizedBox(height: 8),
        Text(
          meanings.map((m) => m.source).toSet().join(' · '),
          style: TextStyle(fontSize: 11, color: ink.withValues(alpha: .8)),
        ),
      ],
    );
  }

  Widget _card(BuildContext context, Widget? embedded) {
    final scheme = Theme.of(context).colorScheme;
    final ink = scheme.onSurface, line = scheme.outline;
    final first = widget.meanings.isEmpty ? null : widget.meanings.first;
    final title = widget.title.isNotEmpty ? widget.title : widget.selection;
    final header = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                key: const ValueKey('luma-inline-dictionary-heading'),
                maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontFamily: 'Georgia', fontFamilyFallback: const ['Times New Roman', 'serif'], fontSize: 21.6, fontWeight: FontWeight.w600, height: 1.05, color: ink),
              ),
              if (widget.subtitle.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(widget.subtitle, style: TextStyle(fontSize: 12.5, height: 1.25, color: ink.withValues(alpha: .85))),
                ),
            ],
          ),
        ),
        _button('×', widget.onClose, ink,
          key: const ValueKey('luma-inline-dictionary-close'), tooltip: 'Close dictionary'),
      ],
    );
    final actions = first == null ? null : Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(height: 1, color: line),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _saveButton(first, ink, primary: true),
            _button(_expanded ? 'Less' : 'More',
              () => setState(() => _expanded = !_expanded), ink,
              key: const ValueKey('luma-inline-dictionary-more')),
          ],
        ),
      ],
    );
    final meaning = Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 12),
      child: Text(
        widget.loading ? 'Looking up this selection…'
          : (first?.definition ?? (widget.message.isNotEmpty ? widget.message : 'No English entry for this selection.')),
        key: const ValueKey('luma-inline-dictionary-meaning'),
        maxLines: 3, overflow: TextOverflow.ellipsis,
        style: TextStyle(fontFamily: 'Georgia', fontFamilyFallback: const ['Times New Roman', 'serif'], fontSize: 16.6, height: 1.38, color: ink),
      ),
    );
    final details = first == null ? const SizedBox.shrink()
      : _details(widget.meanings, ink, line);
    return Material(
      key: const ValueKey('luma-inline-dictionary-card'),
      color: widget.paper, surfaceTintColor: Colors.transparent,
      elevation: 5, shadowColor: Colors.black38,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(13),
        side: BorderSide(color: line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        container: true, label: 'Inline dictionary',
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 9, 15, 1),
          child: LayoutBuilder(builder: (context, constraints) {
            final fixed = <Widget>[
              if (embedded != null) ...[embedded, Divider(height: 1, color: line)],
              header,
              if (_saveError != null) Text(_saveError!, style: TextStyle(color: ink, fontSize: 12)),
            ];
            if (_expanded && actions != null && constraints.maxHeight >= 230) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...fixed,
                  actions,
                  Divider(height: 1, color: line),
                  Flexible(child: SingleChildScrollView(child: details)),
                ],
              );
            }
            // Very short viewports retain all real controls in one scrollport.
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ...fixed,
                  if (!_expanded || first == null) meaning,
                  if (actions != null) actions,
                  if (_expanded && first != null) details,
                ],
              ),
            );
          }),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, constraints) {
    _measureAfterLayout();
    final size = constraints.biggest;
    final local = widget.anchor == _measured ? _local : null;
    final intersection = local?.intersect(Offset.zero & size);
    final anchor = intersection != null && !intersection.isEmpty ? intersection : null;
    final mark = widget.markActions;
    final embedded = widget.showDictionary && mark != null &&
      (anchor == null || size.width < 220 ||
       anchor.top < 60 || size.height - anchor.bottom < 60);
    final line = Theme.of(context).colorScheme.outline;
    return CustomMultiChildLayout(
      delegate: _InlineSelectionLayout(anchor, _expanded, widget.showDictionary),
      children: [
        if (widget.showDictionary) ...[
          LayoutId(
            id: 'caret',
            child: Transform.rotate(
              angle: math.pi / 4,
              child: DecoratedBox(decoration: BoxDecoration(
                color: widget.paper, border: Border.all(color: line),
              )),
            ),
          ),
          LayoutId(id: 'card', child: _card(context, embedded ? mark : null)),
        ],
        if (mark != null && !embedded)
          LayoutId(
            id: 'marks',
            child: Material(
              color: widget.paper, surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
                side: BorderSide(color: line),
              ),
              elevation: 3, shadowColor: Colors.black26,
              child: mark,
            ),
          ),
      ],
    );
  });
}

/// Uses only the child sizes and cached local selection rectangle. No
/// RenderBox transforms during layout, no underlying book reflow/navigation.
class _InlineSelectionLayout extends MultiChildLayoutDelegate {
  _InlineSelectionLayout(this.anchor, this.expanded, this.dictionary);
  final Rect? anchor;
  final bool expanded, dictionary;
  static const double pad = 8, gap = 8;
  double _fit(double value, double extent, double child) =>
      value.clamp(pad, math.max(pad, extent - child - pad)).toDouble();

  @override
  void performLayout(Size size) {
    final maxW = math.max(0.0, size.width - 2 * pad);
    final maxH = math.max(0.0, size.height - 2 * pad);
    final target = anchor;
    final above = target == null ? maxH : math.max(0.0, target.top - pad - gap);
    final below = target == null ? 0.0 : math.max(0.0, size.height - target.bottom - pad - gap);
    final markSize = hasChild('marks')
      ? layoutChild('marks', BoxConstraints(maxWidth: maxW, maxHeight: maxH))
      : Size.zero;
    bool cardAbove = true;
    Rect? card;
    if (hasChild('card')) {
      final width = math.min(expanded ? 344.0 : 292.0, maxW);
      final limit = math.min(maxH, expanded
        ? math.min(430.0, math.max(size.height * .58, 180.0))
        : math.min(225.0, size.height / 3));
      final available = math.max(above, below);
      final cap = math.min(limit, available >= 58 ? available : limit);
      final cs = layoutChild('card', BoxConstraints(
        minWidth: width, maxWidth: width, maxHeight: math.max(0.0, cap)));
      cardAbove = target == null || above >= cs.height ||
        (below < cs.height && above >= below);
      final top = target == null ? size.height - cs.height - pad
        : cardAbove ? target.top - gap - cs.height : target.bottom + gap;
      final left = _fit(target?.left ?? (size.width - cs.width) / 2, size.width, cs.width);
      card = Offset(left, _fit(top, size.height, cs.height)) & cs;
      positionChild('card', card.topLeft);
      final selectionEdge = target == null ? -1000.0 : (cardAbove ? target.top : target.bottom);
      final cardEdge = cardAbove ? card.bottom : card.top;
      final separation = (selectionEdge - cardEdge).abs();
      if (hasChild('caret')) {
        final show = target != null && separation >= 7 && separation <= 14 && cs.width >= 80;
        layoutChild('caret', BoxConstraints.tight(show ? const Size(9, 9) : Size.zero));
        final x = show && target != null
          ? target.center.dx.clamp(card.left + 17, card.right - 17).toDouble() : 0.0;
        positionChild('caret', show ? Offset(x - 4.5, cardEdge - 4.5) : Offset.zero);
      }
    }
    if (hasChild('marks')) {
      final left = _fit(target?.left ?? (size.width - markSize.width) / 2, size.width, markSize.width);
      var top = size.height - markSize.height - pad;
      if (target != null) {
        final yAbove = target.top - gap - markSize.height;
        final yBelow = target.bottom + gap;
        final existingCard = card;
        bool fits(double y) => y >= pad && y + markSize.height <= size.height - pad &&
          (existingCard == null || !(Offset(left, y) & markSize).overlaps(existingCard));
        final candidates = dictionary && !cardAbove ? [yAbove, yBelow] : [yBelow, yAbove];
        final valid = candidates.where(fits);
        top = valid.isNotEmpty ? valid.first : pad;
      }
      positionChild('marks', Offset(left, _fit(top, size.height, markSize.height)));
    }
  }

  @override
  bool shouldRelayout(covariant _InlineSelectionLayout oldDelegate) =>
    oldDelegate.anchor != anchor || oldDelegate.expanded != expanded ||
    oldDelegate.dictionary != dictionary;
}
