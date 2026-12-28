import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'luma_ui_contract.dart';
import 'luma_theme.dart';

const lumaThemeNames = <LumaThemeId, String>{
  LumaThemeId.light: 'Light',
  LumaThemeId.dark: 'Dark',
  LumaThemeId.sepia: 'Sepia',
  LumaThemeId.rose: 'Rose',
  LumaThemeId.slate: 'Slate',
  LumaThemeId.custom: 'Custom',
};
const lumaFontFamilies = <String>[
  'Arial',
  'Arial Nova',
  'Arial Rounded MT Bold',
  'Aptos',
  'Aptos Display',
  'Aptos Narrow',
  'Bahnschrift',
  'Baskerville',
  'Book Antiqua',
  'Bookman Old Style',
  'Calibri',
  'Cambria',
  'Candara',
  'Century Gothic',
  'Charter',
  'Comic Sans MS',
  'Consolas',
  'Constantia',
  'Corbel',
  'Courier New',
  'DejaVu Sans',
  'DejaVu Serif',
  'Didot',
  'Franklin Gothic Medium',
  'Garamond',
  'Geneva',
  'Georgia',
  'Gill Sans',
  'Helvetica',
  'Helvetica Neue',
  'Hoefler Text',
  'IBM Plex Mono',
  'IBM Plex Serif',
  'Inter',
  'Lucida Bright',
  'Lucida Console',
  'Lucida Grande',
  'Lucida Sans Unicode',
  'Menlo',
  'Microsoft Sans Serif',
  'Nirmala UI',
  'Noto Sans',
  'Noto Serif',
  'Palatino',
  'Palatino Linotype',
  'Roboto',
  'Roboto Slab',
  'Segoe UI',
  'Sitka Text',
  'Tahoma',
  'Times New Roman',
  'Trebuchet MS',
  'Verdana',
];

Color? lumaParseHex(String raw) {
  var s = raw.trim();
  if (s.startsWith('#')) s = s.substring(1);
  if (RegExp(r'^[a-fA-F0-9]{3}$').hasMatch(s)) {
    s = s.split('').map((c) => c + c).join();
  }
  if (!RegExp(r'^[a-fA-F0-9]{6}$').hasMatch(s)) return null;
  return Color(0xff000000 | int.parse(s, radix: 16));
}

String lumaHex(Color c) =>
    '#' + (c.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0');

/// Match the web appearance profile's safe Unicode font-name grammar.
/// An empty value remains book-default and is not a named font.
bool lumaValidFontName(String s) {
  final value = s.trim();
  return value.isEmpty ||
      (value.length <= 80 &&
          RegExp(r'^[\p{L}\p{M}\p{N} ._-]+$', unicode: true).hasMatch(value));
}

/// Same prefix-first ordering as the original web combobox. This is a
/// suggestion list, not a claim that every font is installed locally.
List<String> lumaMatchingFontFamilies(String query) {
  final q = query.trim().toLowerCase();
  return [
    ...lumaFontFamilies.where((name) => name.toLowerCase().startsWith(q)),
    ...lumaFontFamilies.where(
      (name) =>
          !name.toLowerCase().startsWith(q) && name.toLowerCase().contains(q),
    ),
  ];
}

/// Draft remains local until Apply. Renderer/owner persistence is delegated
/// to the supplied action; the miniature is expressly a theme preview.
Future<LumaAppearance?> showLumaAppearance(
  BuildContext context,
  LumaAppearance initial,
  LumaUiCapabilities capabilities,
) {
  final reduced = MediaQuery.disableAnimationsOf(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final inherited = InheritedTheme.capture(
    from: context,
    to: navigator.context,
  );
  final editor = LumaAppearanceEditor(
    initial: initial,
    capabilities: capabilities,
  );
  return navigator.push<LumaAppearance>(
    _LumaAppearanceMotionRoute(
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      transitionDuration: reduced
          ? Duration.zero
          : const Duration(milliseconds: 160),
      pageBuilder: (context, _, _) => inherited.wrap(
        SafeArea(
          child: LayoutBuilder(
            builder: (context, viewport) {
              final narrow = viewport.maxWidth < 640;
              return Dialog(
                alignment: narrow ? Alignment.bottomCenter : Alignment.center,
                insetPadding: narrow
                    ? EdgeInsets.zero
                    : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: narrow
                      ? const BorderRadius.vertical(top: Radius.circular(16))
                      : BorderRadius.circular(16),
                ),
                // Keep the existing full mobile editor and its own internal scroll;
                // Dialog automatically avoids the keyboard before sizing its content.
                child: narrow
                    ? FractionallySizedBox(
                        widthFactor: 1,
                        heightFactor: .93,
                        child: editor,
                      )
                    : ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: 860,
                          maxHeight: 740,
                        ),
                        child: editor,
                      ),
              );
            },
          ),
        ),
      ),
      transitionBuilder: (context, animation, _, child) => AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (_, child) {
          // Web appearance-enter: opacity 0→1, translateY(3px)→0,
          // 160ms ease-out. With reduced motion it is immediately complete.
          final progress = reduced
              ? 1.0
              : Curves.easeOut.transform(animation.value);
          return Opacity(
            key: const ValueKey('appearance-enter-opacity'),
            opacity: progress,
            child: Transform.translate(
              key: const ValueKey('appearance-enter-offset'),
              offset: Offset(0, 3 * (1 - progress)),
              child: child,
            ),
          );
        },
      ),
    ),
  );
}

/// The web entrance runs only while the dialog opens; close is immediate.
class _LumaAppearanceMotionRoute extends RawDialogRoute<LumaAppearance> {
  _LumaAppearanceMotionRoute({
    required super.pageBuilder,
    required super.barrierLabel,
    required super.transitionDuration,
    required super.transitionBuilder,
  }) : super(
         barrierDismissible: true,
         barrierColor: const Color(0x6e111f28),
         traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
       );
  @override
  Duration get reverseTransitionDuration => Duration.zero;
}

/// Native counterpart of the website's compact Appearance popover. Presets
/// apply immediately; Custom/typography open the existing reversible editor.
Future<LumaAppearance?> showLumaAppearanceQuick(
  BuildContext context,
  LumaAppearance initial,
  LumaUiCapabilities capabilities, {
  LumaPdfMode pdfMode = LumaPdfMode.automatic,
  ValueChanged<LumaPdfMode>? setPdfMode,
  PaperTurnStyle paperTurnStyle = PaperTurnStyle.classic,
  Future<PaperTurnStyle?> Function(PaperTurnStyle)? setPaperTurnStyle,
  LumaAppearance? Function(LumaAppearance)? applyAppearance,
  bool Function()? isCurrent,
}) async {
  final compact = MediaQuery.sizeOf(context).width <= 760;
  var current = initial;
  var currentStyle = paperTurnStyle;
  var styleBusy = false;
  final selection = await showDialog<Object>(
    context: context,
    barrierColor: Colors.transparent,
    builder: (dialog) => StatefulBuilder(
      builder: (dialog, update) {
        final p = LumaPalette.fromAppearance(current);
        bool ownRoute() => dialog.mounted &&
            ModalRoute.of(dialog)?.isCurrent == true;
        bool active() {
          if (!ownRoute()) return false;
          if (isCurrent?.call() != false) return true;
          Navigator.pop(dialog);
          return false;
        }
        void changeAppearance(LumaAppearance value) {
          if (!active()) return;
          if (applyAppearance == null) {
            Navigator.pop(dialog, value);
            return;
          }
          final applied = applyAppearance(value);
          if (!ownRoute()) return;
          if (applied == null) {
            Navigator.pop(dialog);
            return;
          }
          update(() => current = applied);
        }
        Future<void> changeStyle(PaperTurnStyle style) async {
          if (styleBusy || style == currentStyle || !active() ||
              setPaperTurnStyle == null) return;
          update(() => styleBusy = true);
          try {
            final applied = await setPaperTurnStyle(style);
            if (!active()) return;
            if (applied == null) {
              Navigator.pop(dialog);
              return;
            }
            update(() {
              currentStyle = applied;
              styleBusy = false;
            });
          } catch (_) {
            if (active()) update(() => styleBusy = false);
          }
        }
        return Theme(
          data: lumaTheme(current),
          child: Dialog(
      alignment: compact ? Alignment.bottomCenter : Alignment.topRight,
      insetPadding: EdgeInsets.fromLTRB(
        8,
        compact ? 8 : 72,
        8,
        compact ? 62 : 8,
      ),
      backgroundColor: p.footer,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: p.line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 365, maxHeight: 510),
        child: SingleChildScrollView(
          key: const PageStorageKey('luma-appearance-quick-scroll'),
          padding: const EdgeInsets.all(13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Active appearance',
                          style: TextStyle(color: p.dim, fontSize: 11.5)),
                        Text(lumaThemeNames[current.theme]!,
                          key: const ValueKey('luma-appearance-active-theme'),
                          style: TextStyle(color: p.ink, fontSize: 16,
                            fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('luma-appearance-quick-close'),
                    tooltip: 'Close appearance',
                    icon: const Icon(Icons.close, size: 19),
                    onPressed: () => Navigator.pop(dialog),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Themes',
                style: TextStyle(
                  color: p.dim,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 7),
              LayoutBuilder(
                builder: (context, c) {
                  final width = (c.maxWidth - 12) / 3;
                  return Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final id in LumaThemeId.values)
                        SizedBox(
                          width: width,
                          child: OutlinedButton(
                            key: ValueKey('luma-appearance-theme-${id.name}'),
                            onPressed: () {
                              if (!active()) return;
                              if (id == LumaThemeId.custom) {
                                Navigator.pop(dialog, id);
                              } else if (current.theme != id) {
                                final preset = LumaAppearance.presets[id]!;
                                changeAppearance(current.copyWith(
                                  theme: id, paper: preset.paper,
                                  ink: preset.ink, accent: null,
                                ));
                              }
                            },
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 3,
                                vertical: 6,
                              ),
                              minimumSize: const Size(0, 62),
                              side: BorderSide(
                                color: current.theme == id ? p.focus : p.line,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            child: Stack(
                              children: [
                                Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 42,
                                        height: 27,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color:
                                              (LumaAppearance.presets[id] ??
                                                      current)
                                                  .paper,
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                          border: Border.all(color: p.line),
                                        ),
                                        child: Text(
                                          id == LumaThemeId.custom
                                              ? 'Cu'
                                              : 'Aa',
                                          style: TextStyle(
                                            fontFamily: 'Georgia',
                                            fontSize: 17,
                                            color:
                                                (LumaAppearance.presets[id] ??
                                                        current)
                                                    .ink,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        lumaThemeNames[id]!,
                                        style: TextStyle(
                                          color: p.ink,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (current.theme == id)
                                  Positioned(
                                    top: 0,
                                    right: 0,
                                    child: Icon(
                                      Icons.check,
                                      size: 12,
                                      color: p.focus,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
              if (capabilities.typography) ...[
                const SizedBox(height: 8),
                Divider(color: p.line),
                TextButton(
                  onPressed: () {
                    if (active()) Navigator.pop(dialog, 'typography');
                  },
                  style: TextButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    foregroundColor: p.ink,
                  ),
                  child: const Text('Typography & layout'),
                ),
              ],
              if (capabilities.pageTurnEffects) ...[
                Divider(color: p.line),
                SwitchListTile(
                  key: const ValueKey('luma-appearance-page-turn-sound'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    'Page-turn sound',
                    style: TextStyle(
                      color: p.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    'Play a paper rustle when you turn an EPUB page.',
                    style: TextStyle(color: p.dim, fontSize: 11.5),
                  ),
                  value: current.pageTurnSound,
                  onChanged: (v) =>
                      changeAppearance(current.copyWith(pageTurnSound: v)),
                ),
              ],
              if (defaultTargetPlatform == TargetPlatform.windows &&
                  capabilities.pageTurnEffects &&
                  setPaperTurnStyle != null) ...[
                const SizedBox(height: 5),
                Text(
                  'Paper animation',
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 5),
                SegmentedButton<PaperTurnStyle>(
                  segments: const [
                    ButtonSegment(
                      value: PaperTurnStyle.classic,
                      label: Text(
                        'Classic',
                        key: ValueKey('luma-paper-turn-classic'),
                      ),
                    ),
                    ButtonSegment(
                      value: PaperTurnStyle.smooth,
                      label: Text(
                        'Smooth',
                        key: ValueKey('luma-paper-turn-smooth'),
                      ),
                    ),
                  ],
                  selected: {currentStyle},
                  onSelectionChanged: styleBusy ? null : (v) async {
                    await changeStyle(v.first);
                  },
                ),
                const SizedBox(height: 5),
                Text(
                  'Smooth uses a gentler paper bend.',
                  style: TextStyle(color: p.dim, fontSize: 11.5),
                ),
              ],
              if (capabilities.pdfReflow && setPdfMode != null) ...[
                Divider(color: p.line),
                Text(
                  'PDF view',
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SegmentedButton<LumaPdfMode>(
                  segments: const [
                    ButtonSegment(
                      value: LumaPdfMode.automatic,
                      label: Text('Reading'),
                    ),
                    ButtonSegment(
                      value: LumaPdfMode.original,
                      label: Text('Original'),
                    ),
                  ],
                  selected: {pdfMode},
                  onSelectionChanged: (v) {
                    if (!active()) return;
                    setPdfMode(v.first);
                    Navigator.pop(dialog);
                  },
                ),
                const SizedBox(height: 5),
                Text(
                  'Reading View wraps usable text. Original pages remain available.',
                  style: TextStyle(color: p.dim, fontSize: 11.5),
                ),
              ],
              if (capabilities.pdfOriginal || capabilities.pdfZoom) ...[
                TextButton(
                  onPressed: () {
                    if (active()) Navigator.pop(dialog, 'typography');
                  },
                  style: TextButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    foregroundColor: p.ink,
                  ),
                  child: const Text('PDF appearance'),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
        );
      },
    ),
  );
  if (!context.mounted || selection == null || isCurrent?.call() == false) return null;
  if (selection is LumaAppearance) return selection;
  if (selection == 'typography')
    return showLumaAppearance(context, current, capabilities);
  if (selection == LumaThemeId.custom)
    return showLumaAppearance(
      context,
      current.copyWith(theme: LumaThemeId.custom),
      capabilities,
    );

  return null;
}

class LumaAppearanceEditor extends StatefulWidget {
  const LumaAppearanceEditor({
    super.key,
    required this.initial,
    required this.capabilities,
  });
  final LumaAppearance initial;
  final LumaUiCapabilities capabilities;
  @override
  State<LumaAppearanceEditor> createState() => _LumaAppearanceEditorState();
}

class _LumaAppearanceEditorState extends State<LumaAppearanceEditor> {
  late LumaAppearance draft = widget.initial;
  bool paperValid = true, inkValid = true, fontValid = true;
  final _controlsScroll = ScrollController();
  final _previewScroll = ScrollController();
  int _fontReset = 0;
  @override
  void dispose() {
    _controlsScroll.dispose();
    _previewScroll.dispose();
    super.dispose();
  }

  bool get valid => paperValid && inkValid && fontValid;
  void edit(LumaAppearance v) => setState(() => draft = v);
  void preset(LumaThemeId id) {
    FocusManager.instance.primaryFocus?.unfocus();
    final a = LumaAppearance.presets[id];
    setState(() {
      if (a == null) {
        draft = draft.copyWith(theme: id);
      } else {
        draft = draft.copyWith(
          theme: id,
          paper: a.paper,
          ink: a.ink,
          accent: null,
        );
      }
      paperValid = inkValid = true;
    });
  }

  Widget section(String label, Widget child) => Padding(
    key: ValueKey('luma-appearance-section-$label'),
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 1,
            color: LumaPalette.fromAppearance(draft).dim,
          ),
        ),
        const SizedBox(height: 8),
        child,
      ],
    ),
  );
  Widget slider(
    String label,
    double value,
    double min,
    double max,
    int divisions,
    ValueChanged<double> set, {
    String? output,
  }) {
    final p = LumaPalette.fromAppearance(draft);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label)),
            Text(
              output ?? value.toStringAsFixed(1),
              style: TextStyle(color: p.dim, fontSize: 12),
            ),
          ],
        ),
        Slider(
          key: ValueKey('luma-appearance-slider-$label'),
          value: value.clamp(min, max).toDouble(),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: set,
          activeColor: p.focus,
          semanticFormatterCallback: (n) => n.toStringAsFixed(2),
        ),
      ],
    );
  }

  Widget controls() {
    final p = LumaPalette.fromAppearance(draft);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        section(
          'THEME',
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final id in LumaThemeId.values)
                ChoiceChip(
                  label: Text(lumaThemeNames[id]!),
                  selected: draft.theme == id,
                  avatar: CircleAvatar(
                    radius: 9,
                    backgroundColor:
                        (LumaAppearance.presets[id] ?? draft).paper,
                  ),
                  onSelected: (_) => preset(id),
                  showCheckmark: true,
                ),
            ],
          ),
        ),
        if (draft.theme == LumaThemeId.custom)
          section(
            'COLORS',
            Column(
              children: [
                LumaColorField(
                  label: 'Paper',
                  value: draft.paper,
                  onValue: (c) {
                    setState(() {
                      paperValid = c != null;
                      if (c != null) draft = draft.copyWith(paper: c);
                    });
                  },
                ),
                const SizedBox(height: 8),
                LumaColorField(
                  label: 'Text',
                  value: draft.ink,
                  onValue: (c) {
                    setState(() {
                      inkValid = c != null;
                      if (c != null) draft = draft.copyWith(ink: c);
                    });
                  },
                ),
                if (lumaContrast(draft.paper, draft.ink) < 4.5)
                  TextButton(
                    onPressed: () {
                      edit(draft.copyWith(ink: lumaBestText(draft.paper)));
                    },
                    child: const Text(
                      'Low text contrast · improve readability',
                    ),
                  ),
              ],
            ),
          ),
        section(
          'TYPOGRAPHY',
          widget.capabilities.typography
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LumaFontField(
                      key: ValueKey(_fontReset),
                      value: draft.fontFamily,
                      onChanged: (s) {
                        setState(() {
                          fontValid = lumaValidFontName(s);
                          if (fontValid)
                            draft = draft.copyWith(fontFamily: s.trim());
                        });
                      },
                    ),
                    const SizedBox(height: 8),
                    slider(
                      'Text size',
                      draft.fontSize,
                      14,
                      32,
                      18,
                      (v) => edit(draft.copyWith(fontSize: v)),
                      output: '${draft.fontSize.round()} px',
                    ),
                    ExpansionTile(
                      title: const Text(
                        'Advanced reading layout',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: EdgeInsets.zero,
                      children: [
                        slider(
                          'Line height',
                          draft.lineHeight,
                          1.3,
                          2.4,
                          22,
                          (v) => edit(draft.copyWith(lineHeight: v)),
                          output: draft.lineHeight.toStringAsFixed(2),
                        ),
                        slider(
                          'Text width',
                          draft.measure,
                          38,
                          90,
                          52,
                          (v) => edit(draft.copyWith(measure: v)),
                          output: '${draft.measure.round()} characters',
                        ),
                        slider(
                          'Side margins',
                          draft.margin ?? 0,
                          0,
                          48,
                          48,
                          (v) => edit(draft.copyWith(margin: v)),
                          output: draft.margin == null
                              ? 'Book default'
                              : '${draft.margin!.round()} px',
                        ),
                        slider(
                          'Letter spacing',
                          draft.letterSpacing ?? 0,
                          -0.03,
                          0.16,
                          19,
                          (v) => edit(draft.copyWith(letterSpacing: v)),
                          output: draft.letterSpacing == null
                              ? 'Book default'
                              : '${draft.letterSpacing!.toStringAsFixed(2)} em',
                        ),
                        slider(
                          'Word spacing',
                          draft.wordSpacing ?? 0,
                          0,
                          0.4,
                          40,
                          (v) => edit(draft.copyWith(wordSpacing: v)),
                          output: draft.wordSpacing == null
                              ? 'Book default'
                              : '${draft.wordSpacing!.toStringAsFixed(2)} em',
                        ),
                        slider(
                          'Paragraph spacing',
                          draft.paragraphSpacing ?? 0.65,
                          0,
                          2,
                          20,
                          (v) => edit(draft.copyWith(paragraphSpacing: v)),
                          output: draft.paragraphSpacing == null
                              ? 'Book default'
                              : '${draft.paragraphSpacing!.toStringAsFixed(1)} em',
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () => edit(
                              draft.copyWith(
                                margin: null,
                                letterSpacing: null,
                                wordSpacing: null,
                                paragraphSpacing: null,
                                alignment: LumaTextAlignment.bookDefault,
                              ),
                            ),
                            child: const Text('Use book layout defaults'),
                          ),
                        ),
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Text('Alignment'),
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 5,
                          children: [
                            for (final id in LumaTextAlignment.values)
                              ChoiceChip(
                                label: Text(switch (id) {
                                  LumaTextAlignment.bookDefault =>
                                    'Book default',
                                  LumaTextAlignment.start => 'Start',
                                  LumaTextAlignment.center => 'Center',
                                  LumaTextAlignment.justify => 'Justify',
                                }),
                                selected: draft.alignment == id,
                                onSelected: (_) =>
                                    edit(draft.copyWith(alignment: id)),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ],
                )
              : Text(
                  'Text layout is available in supported reflowable books.',
                  style: TextStyle(color: p.dim, fontSize: 13),
                ),
        ),
        if (widget.capabilities.pdfOriginal)
          section(
            'PDF',
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Original PDF colors'),
              subtitle: const Text('Keep the original artwork and page color.'),
              value: draft.originalPdfColors,
              onChanged: (v) => edit(draft.copyWith(originalPdfColors: v)),
            ),
          ),
      ],
    );
  }

  Widget _paneScroll(
    ScrollController controller,
    EdgeInsets padding,
    Widget child,
  ) => ScrollConfiguration(
    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
    child: Scrollbar(
      controller: controller,
      child: SingleChildScrollView(
        controller: controller,
        primary: false,
        padding: padding,
        child: child,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final p = LumaPalette.fromAppearance(draft);
    return Theme(
      data: lumaTheme(draft),
      child: Material(
        color: p.footer,
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Appearance',
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(
                                  color: p.ink,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                          Text(
                            'Make the room and page feel like yours.',
                            style: TextStyle(color: p.dim, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: 'Close appearance',
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: p.line),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 640;
                    final preview = LumaThemePreview(draft: draft);
                    if (wide)
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Flexible(
                            flex: 9,
                            child: _paneScroll(
                              _previewScroll,
                              const EdgeInsets.all(18),
                              preview,
                            ),
                          ),
                          Flexible(
                            flex: 11,
                            child: _paneScroll(
                              _controlsScroll,
                              const EdgeInsets.all(18),
                              controls(),
                            ),
                          ),
                        ],
                      );
                    return _paneScroll(
                      _controlsScroll,
                      const EdgeInsets.all(15),
                      Column(
                        children: [
                          preview,
                          const SizedBox(height: 18),
                          controls(),
                        ],
                      ),
                    );
                  },
                ),
              ),
              Divider(height: 1, color: p.line),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                child: Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      onPressed: () {
                        FocusManager.instance.primaryFocus?.unfocus();
                        setState(() {
                          draft = widget.initial;
                          _fontReset++;
                          paperValid = inkValid = fontValid = true;
                        });
                      },
                      child: const Text('Reset draft'),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 5),
                    FilledButton(
                      onPressed: valid
                          ? () => Navigator.pop(context, draft)
                          : null,
                      child: const Text('Apply'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class LumaThemePreview extends StatelessWidget {
  const LumaThemePreview({super.key, required this.draft});
  final LumaAppearance draft;
  @override
  Widget build(BuildContext context) {
    final p = LumaPalette.fromAppearance(draft);
    final align = switch (draft.alignment) {
      LumaTextAlignment.center => TextAlign.center,
      LumaTextAlignment.justify => TextAlign.justify,
      _ => TextAlign.start,
    };
    final style = TextStyle(
      color: draft.ink,
      fontFamily: switch (draft.fontFamily) {
        '' => 'Georgia',
        'System' || 'Sans Serif' || 'sans-serif' => null,
        'Monospace' => 'Consolas',
        _ => draft.fontFamily,
      },
      fontFamilyFallback: draft.fontFamily == 'Monospace'
          ? const ['Courier New', 'monospace']
          : (draft.fontFamily.isEmpty || draft.fontFamily == 'Georgia'
                ? const ['Times New Roman', 'serif']
                : null),
      fontSize: draft.fontSize.clamp(14, 26).toDouble(),
      height: draft.lineHeight,
      letterSpacing: (draft.letterSpacing ?? 0) * draft.fontSize,
      wordSpacing: (draft.wordSpacing ?? 0) * draft.fontSize,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'LIVE PREVIEW',
          style: TextStyle(
            color: p.dim,
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: p.work,
            border: Border.all(color: p.line),
            borderRadius: BorderRadius.circular(11),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ColoredBox(
                color: p.footer,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      Icon(Icons.book_outlined, color: p.focus, size: 16),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Luma Reader',
                          style: TextStyle(color: p.ink, fontSize: 12),
                        ),
                      ),
                      Text(
                        'Aa',
                        style: TextStyle(
                          color: p.ink,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 32,
                    height: 148,
                    color: p.shell,
                    padding: const EdgeInsets.all(6),
                    child: Column(
                      children: [
                        Container(
                          height: 31,
                          decoration: BoxDecoration(
                            color: p.accent,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        const SizedBox(height: 7),
                        Container(height: 32, color: p.muted),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Container(
                      margin: const EdgeInsets.all(8),
                      padding: EdgeInsets.symmetric(
                        horizontal: (draft.margin ?? 12)
                            .clamp(8, 24)
                            .toDouble(),
                        vertical: 12,
                      ),
                      color: draft.paper,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 145),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'CHAPTER ONE',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.2,
                                color: draft.ink,
                              ),
                            ),
                            const SizedBox(height: 7),
                            Text(
                              'A quieter morning',
                              style: style.copyWith(
                                fontSize: style.fontSize! + 2,
                                fontWeight: FontWeight.w600,
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Sunlight crept across the windowsill. She opened the book again and found her place.',
                              style: style,
                              textAlign: align,
                              maxLines: 5,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              ColoredBox(
                color: p.footer,
                child: Padding(
                  padding: const EdgeInsets.all(9),
                  child: Row(
                    children: [
                      Text(
                        'Page 1',
                        style: TextStyle(color: p.dim, fontSize: 11),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: LinearProgressIndicator(
                          value: 0.12,
                          color: p.focus,
                          backgroundColor: p.line,
                          minHeight: 3,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text('12%', style: TextStyle(color: p.dim, fontSize: 11)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class LumaColorField extends StatefulWidget {
  const LumaColorField({
    super.key,
    required this.label,
    required this.value,
    required this.onValue,
  });
  final String label;
  final Color value;
  final ValueChanged<Color?> onValue;
  @override
  State<LumaColorField> createState() => _LumaColorFieldState();
}

class _LumaColorFieldState extends State<LumaColorField> {
  late final control = TextEditingController(text: lumaHex(widget.value));
  final focus = FocusNode();
  @override
  void didUpdateWidget(covariant LumaColorField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !focus.hasFocus)
      control.text = lumaHex(widget.value);
  }

  @override
  void dispose() {
    control.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(widget.label)),
      const SizedBox(width: 8),
      Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: widget.value,
          border: Border.all(color: Theme.of(context).dividerColor),
          borderRadius: BorderRadius.circular(5),
        ),
      ),
      const SizedBox(width: 7),
      SizedBox(
        width: 112,
        child: TextField(
          controller: control,
          focusNode: focus,
          decoration: InputDecoration(
            labelText: '${widget.label} hex',
            counterText: '',
            errorText: lumaParseHex(control.text) == null
                ? 'Invalid hex'
                : null,
          ),
          maxLength: 7,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (s) {
            setState(() {});
            widget.onValue(lumaParseHex(s));
          },
        ),
      ),
    ],
  );
}

/// Native Flutter search list. It never opens a browser/OS font data-list.
/// Font availability still depends on the actual device and renderer.
class LumaFontField extends StatefulWidget {
  const LumaFontField({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final String value;
  final ValueChanged<String> onChanged;
  @override
  State<LumaFontField> createState() => _LumaFontFieldState();
}

class _LumaFontFieldState extends State<LumaFontField> {
  static const _rowHeight = 44.0;
  static const _quick = {
    'Default': '',
    'Georgia': 'Georgia',
    'Sans': 'System',
    'Mono': 'Monospace',
  };
  late final control = TextEditingController(text: widget.value);
  final focus = FocusNode();
  final _scroll = ScrollController(keepScrollOffset: false);
  final _tapGroup = Object();
  bool opened = false;
  String query = '';
  int active = -1;

  // Preserve the input value while clearing the filter on a fresh open, just
  // as the web combobox does. Choosing with arrows never changes the draft
  // until Enter. Ordinary typing remains an immediate draft-only preview.
  List<String> get rows {
    final matches = lumaMatchingFontFamilies(query);
    final q = query.trim();
    return [
      if (q.isEmpty) '',
      ...matches,
      if (q.isNotEmpty &&
          lumaValidFontName(q) &&
          !matches.any((s) => s.toLowerCase() == q.toLowerCase()))
        q,
    ];
  }

  @override
  void initState() {
    super.initState();
    focus.addListener(_focusChanged);
  }

  void _focusChanged() {
    if (!mounted) return;
    if (focus.hasFocus) {
      if (!opened) _open();
    } else {
      _close();
    }
  }

  @override
  void didUpdateWidget(covariant LumaFontField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !focus.hasFocus) {
      control.text = widget.value;
    }
  }

  @override
  void dispose() {
    focus.removeListener(_focusChanged);
    _scroll.dispose();
    control.dispose();
    focus.dispose();
    super.dispose();
  }

  void _open() {
    if (opened) return;
    setState(() {
      opened = true;
      query = '';
      active = -1;
    });
  }

  void _close() {
    if (!opened) return;
    setState(() {
      opened = false;
      active = -1;
    });
  }

  void _input(String value) {
    setState(() {
      query = value;
      opened = true;
      active = -1;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    widget.onChanged(value);
  }

  void choose(String value, {bool unfocus = false}) {
    control.text = value;
    _close();
    widget.onChanged(value);
    if (unfocus) focus.unfocus();
  }

  void _move(int delta, {bool endpoint = false}) {
    _open();
    final count = rows.length;
    if (count == 0) return;
    setState(() {
      active = endpoint
          ? (delta < 0 ? 0 : count - 1)
          : (active < 0
                ? (delta > 0 ? 0 : count - 1)
                : (active + delta + count) % count);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !opened || !_scroll.hasClients || active < 0) return;
      final p = _scroll.position;
      final top = active * _rowHeight, bottom = top + _rowHeight;
      final target = top < p.pixels
          ? top
          : bottom > p.pixels + p.viewportDimension
          ? bottom - p.viewportDimension
          : p.pixels;
      _scroll.jumpTo(
        target.clamp(p.minScrollExtent, p.maxScrollExtent).toDouble(),
      );
    });
  }

  void _enter() {
    final list = rows;
    if (opened && active >= 0 && active < list.length) {
      choose(list[active]);
    } else if (lumaValidFontName(control.text)) {
      choose(control.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    final matches = rows;
    final theme = Theme.of(context);
    return TextFieldTapRegion(
      groupId: _tapGroup,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Font', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 5),
          Wrap(
            spacing: 5,
            runSpacing: 4,
            children: [
              for (final entry in _quick.entries)
                ChoiceChip(
                  label: Text(entry.key),
                  selected: widget.value == entry.value,
                  onSelected: (_) => choose(entry.value, unfocus: true),
                ),
            ],
          ),
          const SizedBox(height: 5),
          CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                  _move(1),
              const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                  _move(-1),
              if (opened && active >= 0) ...{
                const SingleActivator(LogicalKeyboardKey.home): () =>
                    _move(-1, endpoint: true),
                const SingleActivator(LogicalKeyboardKey.end): () =>
                    _move(1, endpoint: true),
              },
              if (opened) ...{
                const SingleActivator(LogicalKeyboardKey.enter): _enter,
                const SingleActivator(LogicalKeyboardKey.escape): _close,
              },
            },
            child: TextField(
              groupId: _tapGroup,
              controller: control,
              focusNode: focus,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 80,
              decoration: InputDecoration(
                hintText: 'Book default or search font',
                counterText: '',
                errorText: lumaValidFontName(control.text)
                    ? null
                    : 'Enter a valid font name',
                suffixIcon: ExcludeFocus(
                  child: IconButton(
                    icon: AnimatedRotation(
                      key: const ValueKey('appearance-font-chevron'),
                      turns: opened ? .5 : 0,
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 150),
                      curve: Curves.ease,
                      child: const Icon(Icons.expand_more),
                    ),
                    tooltip: opened
                        ? 'Hide font families'
                        : 'Show font families',
                    onPressed: () {
                      if (opened) {
                        _close();
                      } else {
                        focus.requestFocus();
                        _open();
                      }
                    },
                  ),
                ),
              ),
              onTap: _open,
              onTapOutside: (_) {
                _close();
                focus.unfocus();
              },
              onChanged: _input,
              onSubmitted: (_) => _enter(),
            ),
          ),
          if (opened)
            Container(
              margin: const EdgeInsets.only(top: 4),
              constraints: const BoxConstraints(maxHeight: 210),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: theme.dividerColor),
              ),
              child: matches.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(10),
                      child: Text(
                        'No matching fonts. Enter a valid font name.',
                      ),
                    )
                  : ExcludeFocus(
                      child: ScrollConfiguration(
                        behavior: ScrollConfiguration.of(context)
                            .copyWith(scrollbars: false),
                        child: Scrollbar(
                          controller: _scroll,
                          thumbVisibility: true,
                          child: ListView.builder(
                            key: const ValueKey('appearance-font-list'),
                            controller: _scroll,
                            primary: false,
                            shrinkWrap: true,
                            padding: const EdgeInsets.only(right: 9),
                            itemExtent: _rowHeight,
                            itemCount: matches.length,
                            itemBuilder: (context, i) {
                              final name = matches[i];
                              final custom =
                                  name.isNotEmpty &&
                                  !lumaFontFamilies.contains(name);
                              final selected =
                                  widget.value.toLowerCase() ==
                                  name.toLowerCase();
                              return Semantics(
                                selected: selected,
                                button: true,
                                child: InkWell(
                                  key: ValueKey('font-option-$name'),
                                  onTap: () => choose(name),
                                  child: Ink(
                                    color: active == i
                                        ? theme
                                              .colorScheme
                                              .surfaceContainerHighest
                                        : null,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            name.isEmpty
                                                ? 'Book default'
                                                : (custom
                                                      ? 'Use “$name”'
                                                      : name),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontFamily: custom || name.isEmpty
                                                  ? null
                                                  : name,
                                            ),
                                          ),
                                        ),
                                        if (custom)
                                          const Text(
                                            'Custom',
                                            style: TextStyle(fontSize: 11),
                                          )
                                        else if (selected)
                                          const Icon(Icons.check, size: 17),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
            ),
          Text(
            'Installed fonts depend on your device.',
            style: TextStyle(
              fontSize: 11,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
