import 'package:flutter/material.dart';

import 'paper_turn_style.dart';

/// Shared native appearance. Nullable advanced values preserve book CSS defaults.
class ReaderAppearance {
  final String theme, fontFamily, alignment;
  final double fontSize, lineHeight, measure, pdfZoom;
  final double? margin, letterSpacing, wordSpacing, paragraphSpacing;
  final Color background, foreground, selection, highlight, customHighlight;
  final Color? primary;
  final bool originalPdf, pageTurnSound;
  // Render-only. Never serialized into synchronized appearance.
  final PaperTurnStyle paperTurnStyle;
  double get contentWidth => measure * fontSize * .55;
  const ReaderAppearance({
    this.theme = 'light',
    this.fontFamily = '',
    this.alignment = 'bookDefault',
    this.fontSize = 18,
    this.lineHeight = 1.65,
    this.measure = 68,
    this.margin,
    this.letterSpacing,
    this.wordSpacing,
    this.paragraphSpacing,
    this.pdfZoom = 1,
    this.background = const Color(0xfffffef9),
    this.foreground = const Color(0xff202927),
    this.primary,
    this.selection = const Color(0xffe5c97f),
    this.highlight = const Color(0xffe5b744),
    this.customHighlight = const Color(0xffd8b6ee),
    this.originalPdf = true,
    this.pageTurnSound = true,
    this.paperTurnStyle = PaperTurnStyle.classic,
  });
  ReaderAppearance forPaperTurn(PaperTurnStyle style) => ReaderAppearance(
    theme: theme,
    fontFamily: fontFamily,
    alignment: alignment,
    fontSize: fontSize,
    lineHeight: lineHeight,
    measure: measure,
    margin: margin,
    letterSpacing: letterSpacing,
    wordSpacing: wordSpacing,
    paragraphSpacing: paragraphSpacing,
    pdfZoom: pdfZoom,
    background: background,
    foreground: foreground,
    primary: primary,
    selection: selection,
    highlight: highlight,
    customHighlight: customHighlight,
    originalPdf: originalPdf,
    pageTurnSound: pageTurnSound,
    paperTurnStyle: style,
  );

  Map<String, dynamic> toJson() => {
    'theme': theme,
    'fontFamily': fontFamily,
    'alignment': alignment,
    'fontSize': fontSize,
    'lineHeight': lineHeight,
    'measure': measure,
    'margin': margin,
    'letterSpacing': letterSpacing,
    'wordSpacing': wordSpacing,
    'paragraphSpacing': paragraphSpacing,
    'pdfZoom': pdfZoom,
    'background': background.toARGB32(),
    'foreground': foreground.toARGB32(),
    'primary': primary?.toARGB32(),
    'selection': selection.toARGB32(),
    'highlight': highlight.toARGB32(),
    'customHighlight': customHighlight.toARGB32(),
    'originalPdf': originalPdf,
    'pageTurnSound': pageTurnSound,
  };
  factory ReaderAppearance.fromJson(Map<String, dynamic> x) {
    const d = ReaderAppearance();
    double? opt(String k, double a, double b) =>
        x[k] is num && (x[k] as num).isFinite
        ? (x[k] as num).clamp(a, b).toDouble()
        : null;
    Color? col(String k) =>
        x[k] is int && (x[k] as int) >= 0 && (x[k] as int) <= 0xffffffff
        ? Color(x[k] as int)
        : null;
    String str(String k, String fallback) =>
        x[k] is String && (x[k] as String).length < 150
        ? x[k] as String
        : fallback;
    return ReaderAppearance(
      theme: str('theme', d.theme),
      fontFamily: str('fontFamily', d.fontFamily),
      alignment: str('alignment', d.alignment),
      fontSize: opt('fontSize', 10, 48) ?? d.fontSize,
      lineHeight: opt('lineHeight', 1, 3) ?? d.lineHeight,
      measure: opt('measure', 30, 120) ?? d.measure,
      margin: opt('margin', 0, 100),
      letterSpacing: opt('letterSpacing', -.1, .5),
      wordSpacing: opt('wordSpacing', 0, 1),
      paragraphSpacing: opt('paragraphSpacing', 0, 4),
      pdfZoom: opt('pdfZoom', .5, 4) ?? d.pdfZoom,
      background: col('background') ?? d.background,
      foreground: col('foreground') ?? d.foreground,
      primary: col('primary'),
      selection: col('selection') ?? d.selection,
      highlight: col('highlight') ?? d.highlight,
      customHighlight: col('customHighlight') ?? d.customHighlight,
      originalPdf: x['originalPdf'] is bool
          ? x['originalPdf'] as bool
          : d.originalPdf,
      pageTurnSound: x['pageTurnSound'] is bool
          ? x['pageTurnSound'] as bool
          : d.pageTurnSound,
    );
  }
  ReaderAppearance copyWith({
    Color? highlight,
    Color? customHighlight,
    bool? pageTurnSound,
  }) => ReaderAppearance.fromJson({
    ...toJson(),
    if (highlight != null) 'highlight': highlight.toARGB32(),
    if (pageTurnSound != null) 'pageTurnSound': pageTurnSound,
    if (customHighlight != null) 'customHighlight': customHighlight.toARGB32(),
  });
}
