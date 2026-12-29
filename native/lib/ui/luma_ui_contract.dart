import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/paper_turn_style.dart';

export '../core/paper_turn_style.dart';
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

/// Actual native renderer location. A source/fixed page is never inferred
/// from a reflow percentage. A progressive source exposes declared total and
/// only its currently displayed validated ready prefix.
@immutable
class LumaEpubLocation {
  const LumaEpubLocation({
    this.chapter,
    this.publisherPage,
    this.page,
    this.total,
    this.ready,
    this.sourcePages = false,
    this.fraction,
  });
  final String? chapter, publisherPage;
  final int? page, total, ready;
  final bool sourcePages;
  final double? fraction;

  bool get hasExactPage =>
      page != null &&
      total != null &&
      total! > 0 &&
      page! >= 1 &&
      page! <= total!;
  int get minimum => hasExactPage ? 1 : 0;
  int get maximum => hasExactPage ? total! : 100;
  double? get displayFraction => sourcePages && hasExactPage
      ? page! / total!
      : (fraction?.isFinite == true
            ? fraction!.clamp(0.0, 1.0).toDouble()
            : null);
  String get percent =>
      displayFraction == null ? '' : '${(displayFraction! * 100).round()}%';
  int get value =>
      hasExactPage ? page! : ((displayFraction ?? 0) * 100).round();
  // A source preview is usable only with a known, validated ready prefix.
  // Missing or malformed readiness must never advertise an unavailable page.
  bool get validSourceReady =>
      !sourcePages ||
      (hasExactPage &&
          ready != null &&
          ready! >= 1 &&
          ready! <= total! &&
          page! <= ready!);
  bool available(int target) =>
      validSourceReady &&
      target >= minimum &&
      target <= maximum &&
      (!hasExactPage || ready == null || target <= ready!);
  String get label {
    if (hasExactPage) return '${sourcePages ? '' : 'Page '}$page / $total';
    final publisher = publisherPage?.trim() ?? '';
    if (publisher.isNotEmpty) {
      return RegExp(r'^pages?\b', caseSensitive: false).hasMatch(publisher)
          ? publisher
          : 'Page $publisher';
    }
    final name = chapter?.trim() ?? '';
    return name.isEmpty ? 'Go to position' : name;
  }

  String targetLabel(int target) =>
      hasExactPage ? '$target / $total' : '$target%';
  String spokenTarget(int target) =>
      hasExactPage ? 'Page $target of $total' : '$target percent';
}

/// A trusted read-only EPUB preview supplied by the active renderer. Plain
/// chapter text or a bounded local raster; never remote HTML or a fake page.
@immutable
class LumaPagePreview {
  const LumaPagePreview({
    required this.title,
    this.lead,
    this.lines = const [],
    this.image,
  });
  final String title;
  final String? lead;
  final List<String> lines;
  final Uint8List? image;
  bool get hasImage =>
      image != null && image!.isNotEmpty && image!.lengthInBytes <= 8000000;
  bool get hasContent =>
      hasImage ||
      (lead?.trim().isNotEmpty ?? false) ||
      lines.any((s) => s.trim().isNotEmpty);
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
    this.epubLocation,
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
    this.hasReaderSelection = false,
    this.signedIn = false,
    this.syncStatus = '',
    this.accountView = const LumaAccountView(),
    this.pdfMode = LumaPdfMode.automatic,
    this.paperTurnStyle = PaperTurnStyle.classic,
    this.canUseImprovedReadingCopy = false,
    this.canOpenPreviousReadingCopy = false,
    this.preparingReadingCopy = false,
  });
  final List<LumaBookTile> books;
  final String? selectedBookId, title, error, readerNotice;
  final String format, positionLabel, syncStatus;
  // Exact fixed-page PDFium positions only, never inferred for EPUB/reflow.
  final int? originalPdfPage, originalPdfPageCount;
  final LumaEpubLocation? epubLocation;
  // Opaque generation identifiers from the native controller, not user IDs.
  final Object? accountScope, readerScope;
  final bool loading, canPrev, canNext, inkActive, signedIn;
  final bool hasReaderSelection;
  final double? progress;
  final double pdfZoom;
  final LumaAccountView accountView;
  final LumaPdfMode pdfMode;
  final PaperTurnStyle paperTurnStyle;
  // Existing validated editions only. Conversion eligibility and ownership
  // are supplied by the actual controller, never inferred from the file name.
  final bool canUseImprovedReadingCopy, canOpenPreviousReadingCopy;
  // Actual converter session has not yet accepted its first rendered
  // reading position. Later generation swaps do not reset this latch.
  final bool preparingReadingCopy;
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
    this.exportReadingCopy,
    this.previous,
    this.next,
    this.seek,
    this.previewEpub,
    this.gotoEpub,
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
    this.setPaperTurnStyle,
    this.useImprovedReadingCopy,
    this.openPreviousReadingCopy,
  });
  final Future<void> Function()? importBook, retry;
  final Future<void> Function()? useImprovedReadingCopy,
      openPreviousReadingCopy;
  final Future<void> Function(String id)? openBook, deleteBook, exportReadingCopy;
  final VoidCallback? previous, next, dictionary, ink, notes, account;
  final ValueChanged<double>? seek, setPdfZoom;
  // Read-only preview and explicit canonical jump. True indicates the active
  // renderer actually accepted the selected target.
  final Future<LumaPagePreview?> Function(int value)? previewEpub;
  final Future<bool> Function(int value)? gotoEpub;
  final VoidCallback? signIn, signOut, retrySync, linkExistingLocal;
  final ValueChanged<LumaPdfMode>? setPdfMode;
  final Future<void> Function(PaperTurnStyle)? setPaperTurnStyle;
  final ValueChanged<LumaAppearance>? setAppearance;
  final void Function(Color color, {Color? custom})? setHighlight;
}
