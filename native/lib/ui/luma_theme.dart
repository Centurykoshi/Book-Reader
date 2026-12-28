import 'package:flutter/material.dart';

import 'luma_ui_contract.dart';

Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;
double lumaContrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return ((x > y ? x : y) + 0.05) / ((x < y ? x : y) + 0.05);
}

const _black = Color(0xff000000), _white = Color(0xffffffff);
Color lumaBestText(Color bg) =>
    lumaContrast(bg, _black) >= lumaContrast(bg, _white) ? _black : _white;
Color _readable(
  Color candidate,
  List<Color> backgrounds, [
  double target = 4.5,
]) {
  double ratio(Color c) => backgrounds
      .map((b) => lumaContrast(c, b))
      .reduce((a, b) => a < b ? a : b);
  if (ratio(candidate) >= target) return candidate;
  final end = ratio(_black) >= ratio(_white) ? _black : _white;
  for (var i = 1; i <= 100; i++) {
    final c = _mix(candidate, end, i / 100);
    if (ratio(c) >= target) return c;
  }
  return end;
}

@immutable
class LumaPalette {
  const LumaPalette({
    required this.paper,
    required this.ink,
    required this.work,
    required this.footer,
    required this.line,
    required this.chip,
    required this.dim,
    required this.shell,
    required this.shellInk,
    required this.muted,
    required this.accent,
    required this.accentInk,
    required this.focus,
    required this.fold,
    required this.dark,
  });
  final Color paper,
      ink,
      work,
      footer,
      line,
      chip,
      dim,
      shell,
      shellInk,
      muted,
      accent,
      accentInk,
      focus,
      fold;
  final bool dark;

  /// Accents used for dark shelf backgrounds are not necessarily legible
  /// as normal-size text on a light paper dialog. Give unfilled actions an
  /// independent accessible foreground rather than changing book ink/accent.
  Color get actionInk => _readable(focus, [footer, work, chip, paper]);
  Color get noticeInk => _readable(dim, [work]);
  Color get shellActionInk => _readable(accent, [shell]);
  Color get scrollTrack => footer;
  Color get scrollThumb => _mix(footer, ink, 0.36);
  Color get scrollHover => _mix(footer, ink, 0.59);
  Color get shellTrack => shell;
  Color get shellThumb => _mix(shell, shellInk, 0.37);
  Color get shellHover => _mix(shell, shellInk, 0.61);

  factory LumaPalette.fromAppearance(LumaAppearance a) {
    const presets = <LumaThemeId, List<Color>>{
      LumaThemeId.light: [
        Color(0xffedf0eb),
        Color(0xfff8faf6),
        Color(0xffd9e1da),
        Color(0xffe6ede8),
        Color(0xff586762),
        Color(0xff192129),
        Color(0xffeff8f4),
        Color(0xffaabbb8),
        Color(0xff86d6bd),
        Color(0xff112822),
        Color(0xff247354),
        Color(0xff34463c),
      ],
      LumaThemeId.dark: [
        Color(0xff161d22),
        Color(0xff202a31),
        Color(0xff54645e),
        Color(0xff32443e),
        Color(0xffbccbc6),
        Color(0xff131b21),
        Color(0xffeff8f4),
        Color(0xffaabbb8),
        Color(0xff86d6bd),
        Color(0xff112822),
        Color(0xffa8e8ce),
        Color(0xff010407),
      ],
      LumaThemeId.sepia: [
        Color(0xffe7d7b7),
        Color(0xfff5e8ce),
        Color(0xffc1a88c),
        Color(0xffe8d4b4),
        Color(0xff694e38),
        Color(0xff392a20),
        Color(0xfffff0d9),
        Color(0xffd8bfa3),
        Color(0xffeac192),
        Color(0xff2d2017),
        Color(0xff885625),
        Color(0xff67452b),
      ],
      LumaThemeId.rose: [
        Color(0xffefdce7),
        Color(0xfffff5f8),
        Color(0xffc6a4b6),
        Color(0xffeed9e6),
        Color(0xff6e485a),
        Color(0xff442c3b),
        Color(0xfffff0f7),
        Color(0xffe2bed1),
        Color(0xfff3bfd6),
        Color(0xff3c2431),
        Color(0xff9b3b6d),
        Color(0xff733f58),
      ],
      LumaThemeId.slate: [
        Color(0xffcfdfed),
        Color(0xffeff6fc),
        Color(0xffa9bdca),
        Color(0xffd7e6f1),
        Color(0xff475e70),
        Color(0xff253747),
        Color(0xffedf8ff),
        Color(0xffbfd0df),
        Color(0xffbbdff1),
        Color(0xff1e3647),
        Color(0xff28628a),
        Color(0xff344d61),
      ],
    };
    final p = presets[a.theme];
    if (p != null) {
      final accent = a.accent ?? p[8];
      return LumaPalette(
        paper: a.paper,
        ink: a.ink,
        work: p[0],
        footer: p[1],
        line: p[2],
        chip: p[3],
        dim: p[4],
        shell: p[5],
        shellInk: p[6],
        muted: p[7],
        accent: accent,
        accentInk: a.accent == null ? p[9] : lumaBestText(accent),
        focus: p[10],
        fold: p[11],
        dark: a.theme == LumaThemeId.dark,
      );
    }
    final paper = a.paper,
        desired = a.ink,
        dark = lumaBestText(paper) == _white;
    final extreme = dark ? _white : _black, shade = dark ? _black : _white;
    Color tone(double v) {
      final c = dark ? _mix(paper, _white, v * 0.45) : _mix(paper, _black, v);
      return lumaContrast(c, extreme) >= 4.65 ? c : _mix(paper, shade, v);
    }

    final work = tone(dark ? 0.11 : 0.07),
        footer = dark ? tone(0.18) : _mix(paper, _white, 0.08);
    final shell = tone(dark ? 0.07 : 0.13),
        chip = tone(dark ? 0.24 : 0.11),
        bg = [paper, work, footer, chip];
    final ink = _readable(desired, bg), shellInk = _readable(desired, [shell]);
    final accent = _readable(a.accent ?? _mix(paper, extreme, 0.72), [
      shell,
    ], 3);
    return LumaPalette(
      paper: paper,
      ink: ink,
      work: work,
      footer: footer,
      line: _mix(footer, ink, 0.22),
      chip: chip,
      dim: _readable(_mix(ink, footer, 0.28), bg),
      shell: shell,
      shellInk: shellInk,
      muted: _readable(_mix(shellInk, shell, 0.24), [shell]),
      accent: accent,
      accentInk: lumaBestText(accent),
      focus: _readable(_mix(desired, extreme, 0.28), [...bg, shell], 3),
      fold: _mix(paper, _black, 0.62),
      dark: dark,
    );
  }
}

/// Semantic, native Flutter UI chrome. The selected book's renderer gets
/// the exact paper/ink and layout separately through LumaAppearance.
ThemeData lumaTheme(LumaAppearance appearance) {
  final p = LumaPalette.fromAppearance(appearance),
      brightness = p.dark ? Brightness.dark : Brightness.light;
  final colorScheme =
      ColorScheme.fromSeed(
        seedColor: p.accent,
        brightness: brightness,
      ).copyWith(
        primary: p.accent,
        onPrimary: p.accentInk,
        surface: p.footer,
        onSurface: p.ink,
        secondary: p.focus,
        onSecondary: lumaBestText(p.focus),
        outline: p.line,
        surfaceContainerHighest: p.chip,
      );
  final textTheme = ThemeData(brightness: brightness).textTheme
      .apply(bodyColor: p.ink, displayColor: p.ink);
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: p.work,
    canvasColor: p.work,
    dividerColor: p.line,
    textTheme: textTheme,
    // Use the same real paper palette for sync/account, link confirmations,
    // and other native dialogs. Material's default primary is a shelf accent,
    // which is nearly invisible against light surfaces in several presets.
    dialogTheme: DialogThemeData(
      backgroundColor: p.footer,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: textTheme.titleLarge,
      contentTextStyle: textTheme.bodyMedium,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.footer,
      surfaceTintColor: Colors.transparent,
      textStyle: textTheme.bodyMedium,
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: p.actionInk),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(7),
      radius: const Radius.circular(6),
      thumbColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.hovered) ||
                states.contains(WidgetState.dragged)
            ? p.scrollHover
            : p.scrollThumb,
      ),
      trackColor: WidgetStatePropertyAll(p.scrollTrack),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.focus,
      selectionColor: p.chip,
      selectionHandleColor: p.focus,
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: p.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: p.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: p.focus, width: 1.6),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.accent,
        foregroundColor: p.accentInk,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.ink,
        side: BorderSide(color: p.line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
  );
}
