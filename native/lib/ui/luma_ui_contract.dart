import 'package:flutter/material.dart';

export 'luma_shelf_metadata.dart';

/// Native shell view models only. The actual library, renderer, storage and
/// account services supply these values; the shell never fabricates a book.
enum LumaThemeId { light, dark, sepia, rose, slate, custom }

enum LumaPdfMode { automatic, original }

enum LumaAccountState {
  localOnly,
  signedOut,
  connecting,
  linked,
  syncing,
  queued,
  offline,
  reauthRequired,
  error,
}

@immutable
class LumaAccountView {
  const LumaAccountView({
    this.state = LumaAccountState.localOnly,
    this.displayName,
    this.pendingCount = 0,
    this.statusMessage = '',
    this.lastSyncedAt,
  });
  final LumaAccountState state;
  final String? displayName;
  final int pendingCount;
  final String statusMessage;
  final DateTime? lastSyncedAt;
}

enum LumaTextAlignment { bookDefault, start, center, justify }

const Object _unsetAppearanceValue = Object();

@immutable
class LumaAppearance {
  const LumaAppearance({
    this.theme = LumaThemeId.light,
    this.paper = const Color(0xfffffef9),
    this.ink = const Color(0xff202927),
    this.accent,
    this.fontFamily = '',
    this.fontSize = 18,
    this.lineHeight = 1.65,
    this.measure = 68,
    this.margin,
    this.letterSpacing,
    this.wordSpacing,
    this.paragraphSpacing,
    this.alignment = LumaTextAlignment.bookDefault,
    this.originalPdfColors = false,
    this.pageTurnSound = true,
  });
  final LumaThemeId theme;
  final Color paper, ink;
  final Color? accent;
  final String fontFamily;
  final double fontSize, lineHeight, measure;
  final double? margin, letterSpacing, wordSpacing, paragraphSpacing;
  final LumaTextAlignment alignment;
  final bool originalPdfColors, pageTurnSound;

  static const presets = <LumaThemeId, LumaAppearance>{
    LumaThemeId.light: LumaAppearance(),
    LumaThemeId.dark: LumaAppearance(
      theme: LumaThemeId.dark,
      paper: Color(0xff20282e),
      ink: Color(0xffeaf2ef),
    ),
    LumaThemeId.sepia: LumaAppearance(
      theme: LumaThemeId.sepia,
      paper: Color(0xfff3e5c8),
      ink: Color(0xff38291d),
    ),
    LumaThemeId.rose: LumaAppearance(
      theme: LumaThemeId.rose,
      paper: Color(0xfffaeaf0),
      ink: Color(0xff3c2833),
    ),
    LumaThemeId.slate: LumaAppearance(
      theme: LumaThemeId.slate,
      paper: Color(0xffe3edf5),
      ink: Color(0xff203547),
    ),
  };

  LumaAppearance copyWith({
    LumaThemeId? theme,
    Color? paper,
    Color? ink,
    Object? accent = _unsetAppearanceValue,
    String? fontFamily,
    double? fontSize,
    double? lineHeight,
    double? measure,
    Object? margin = _unsetAppearanceValue,
    Object? letterSpacing = _unsetAppearanceValue,
    Object? wordSpacing = _unsetAppearanceValue,
    Object? paragraphSpacing = _unsetAppearanceValue,
    LumaTextAlignment? alignment,
    bool? originalPdfColors,
    bool? pageTurnSound,
  }) => LumaAppearance(
    theme: theme ?? this.theme,
    paper: paper ?? this.paper,
    ink: ink ?? this.ink,
    accent: identical(accent, _unsetAppearanceValue)
        ? this.accent
        : accent as Color?,
    fontFamily: fontFamily ?? this.fontFamily,
    fontSize: fontSize ?? this.fontSize,
    lineHeight: lineHeight ?? this.lineHeight,
    measure: measure ?? this.measure,
    margin: identical(margin, _unsetAppearanceValue)
        ? this.margin
        : (margin as num?)?.toDouble(),
    letterSpacing: identical(letterSpacing, _unsetAppearanceValue)
        ? this.letterSpacing
        : (letterSpacing as num?)?.toDouble(),
    wordSpacing: identical(wordSpacing, _unsetAppearanceValue)
        ? this.wordSpacing
        : (wordSpacing as num?)?.toDouble(),
    paragraphSpacing: identical(paragraphSpacing, _unsetAppearanceValue)
        ? this.paragraphSpacing
        : (paragraphSpacing as num?)?.toDouble(),
    alignment: alignment ?? this.alignment,
    originalPdfColors: originalPdfColors ?? this.originalPdfColors,
    pageTurnSound: pageTurnSound ?? this.pageTurnSound,
  );
}

@immutable
class LumaBookTile {
  const LumaBookTile({
    required this.id,
    required this.title,
    required this.format,
    this.author = '',
    this.fileName = '',
    this.progress,
    this.cover,
    this.lastRead,
    this.sizeLabel = '',
  });
  final String id, title, format, author, sizeLabel;

  /// Actual original display filename from the scoped native shelf row.
  final String fileName;
  final double? progress;
  final ImageProvider<Object>? cover;
  final DateTime? lastRead;
}

@immutable
class LumaUiCapabilities {
  const LumaUiCapabilities({
    this.importBook = false,
    this.deleteBook = false,
    this.dictionary = false,
    this.highlights = false,
    this.ink = false,
    this.appearance = false,
    this.typography = false,
    this.pdfOriginal = false,
    this.pdfZoom = false,
    this.pdfReflow = false,
    this.pageTurnEffects = false,
    this.seek = false,
    this.notes = false,
  });
  final bool importBook,
      deleteBook,
      dictionary,
      highlights,
      ink,
      appearance,
      typography,
      pdfOriginal,
      pdfZoom,
      pdfReflow,
      pageTurnEffects,
      seek,
      notes;
}

@immutable
class LumaUiSnapshot {
  const LumaUiSnapshot({
    this.books = const [],
    this.selectedBookId,
    this.title,
    this.format = '',
    this.loading = false,
    this.error,
    this.readerNotice,
    this.progress,
    this.positionLabel = '',
    this.originalPdfPage,
    this.originalPdfPageCount,
    this.accountScope,
    this.readerScope,
    this.canPrev = false,
    this.canNext = false,
    this.visual = const LumaAppearance(),
    this.capabilities = const LumaUiCapabilities(),
    this.highlightColor = const Color(0xffe5b744),
    this.customHighlightColor,
    this.pdfZoom = 1,
    this.inkActive = false,
    this.signedIn = false,
    this.syncStatus = '',
    this.accountView = const LumaAccountView(),
    this.pdfMode = LumaPdfMode.automatic,
  });
  final List<LumaBookTile> books;
  final String? selectedBookId, title, error, readerNotice;
  final String format, positionLabel, syncStatus;
  // Exact fixed-page PDFium positions only, never inferred for EPUB/reflow.
  final int? originalPdfPage, originalPdfPageCount;
  // Opaque generation identifiers from the native controller, not user IDs.
  final Object? accountScope, readerScope;
  final bool loading, canPrev, canNext, inkActive, signedIn;
  final double? progress;
  final double pdfZoom;
  final LumaAccountView accountView;
  final LumaPdfMode pdfMode;
  final LumaAppearance visual;
  final LumaUiCapabilities capabilities;
  final Color highlightColor;
  final Color? customHighlightColor;
}

/// Core owns async work, persistence and cancellation. An absent callback
/// or unsupported capability disables the native control; never fake action.
class LumaUiActions {
  const LumaUiActions({
    this.importBook,
    this.openBook,
    this.deleteBook,
    this.previous,
    this.next,
    this.seek,
    this.setAppearance,
    this.setHighlight,
    this.dictionary,
    this.ink,
    this.notes,
    this.setPdfZoom,
    this.retry,
    this.account,
    this.signIn,
    this.signOut,
    this.retrySync,
    this.linkExistingLocal,
    this.setPdfMode,
  });
  final Future<void> Function()? importBook, retry;
  final Future<void> Function(String id)? openBook, deleteBook;
  final VoidCallback? previous, next, dictionary, ink, notes, account;
  final ValueChanged<double>? seek, setPdfZoom;
  final VoidCallback? signIn, signOut, retrySync, linkExistingLocal;
  final ValueChanged<LumaPdfMode>? setPdfMode;
  final ValueChanged<LumaAppearance>? setAppearance;
  final void Function(Color color, {Color? custom})? setHighlight;
}
