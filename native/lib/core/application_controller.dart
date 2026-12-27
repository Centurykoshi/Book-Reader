import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../platform/android_book_picker.dart';
import '../ui/luma_ui_contract.dart';
import 'appearance.dart';
import 'book.dart';
import 'library_repository.dart';
import 'local_json.dart';
import 'local_covers.dart';
import 'reader_session.dart';
import 'vocabulary.dart';

class NativeReaderController extends ChangeNotifier {
  final LibraryRepository repository;
  final LocalJson preferences;
  final NativeDictionary dictionary;
  final LocalCoverProvider coverProvider;
  final Map<String, ImageProvider<Object>> _covers = {};
  final Set<String> _coverRequests = {};
  bool _disposed = false;
  NativeReaderController(Directory root)
    : repository = LibraryRepository(root),
      preferences = LocalJson(File(p.join(root.path, 'appearance-v1.json'))),
      coverProvider = LocalCoverProvider(root),
      dictionary = NativeDictionary(
        LocalJson(File(p.join(root.path, 'vocabulary-v1.json'))),
      );
  ReaderAppearance appearance = const ReaderAppearance();
  LumaPdfMode pdfMode = LumaPdfMode.automatic;
  ReaderSession? session;
  bool loading = true,
      initialized = false,
      dictionaryReady = false,
      appearanceReady = false;
  String? error;
  NativeBook? get book => session?.book;
  Future<void> initialize() async {
    try {
      await repository.initialize();
      initialized = true;
      error = null;
      try {
        final saved = await preferences.read();
        appearance = ReaderAppearance.fromJson(saved);
        pdfMode = saved['pdfMode'] == 'original'
            ? LumaPdfMode.original
            : LumaPdfMode.automatic;
        appearanceReady = true;
      } catch (_) {
        error = 'Saved appearance could not be read; the previous settings have been kept.';
      }
      try {
        await dictionary.initialize();
        dictionaryReady = true;
      } catch (_) {
        error = 'Saved vocabulary could not be read; your books and saved words have been kept.';
      }
    } catch (_) {
      error = 'Unable to open your local library. Your saved files have not been changed.';
    } finally {
      loading = false;
      notifyListeners();
      _scheduleCovers();
    }
  }

  void _scheduleCovers() {
    if (_disposed) return;
    for (final item in repository.books.take(150)) {
      if (_covers.containsKey(item.id) || !_coverRequests.add(item.id))
        continue;
      unawaited(
        coverProvider
            .coverFor(item)
            .then((image) {
              if (_disposed || repository.getBook(item.id) == null) return;
              if (image != null) {
                _covers[item.id] = image;
                notifyListeners();
              }
            })
            .catchError((Object _) {}),
      );
    }
  }

  Future<XFile?> _pick() =>
      Platform.isAndroid ? selectAndroidBook() : repository.pick();
  Future<void> _release(XFile? f) async {
    if (f != null && Platform.isAndroid) await releaseAndroidPick(f);
  }

  Future<void> importBook() async {
    if (loading || !initialized) return;
    XFile? chosen;
    try {
      chosen = await _pick();
      if (chosen == null) return;
      loading = true;
      error = null;
      notifyListeners();
      final added = await repository.importFile(chosen);
      await _open(added.id);
    } on FormatException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Could not import this book. Existing files have not been overwritten.';
    } finally {
      await _release(chosen);
      loading = false;
      notifyListeners();
    }
  }

  /// Native Windows file-open arguments use normal local imports, not a
  /// special fixture or debug path. Never upload or overwrite original files.
  Future<void> importArguments(List<String> arguments) async {
    if (!Platform.isWindows || !initialized || loading || arguments.isEmpty)
      return;
    loading = true;
    error = null;
    notifyListeners();
    NativeBook? first;
    try {
      for (final path in arguments.take(12)) {
        final ext = p.extension(path).toLowerCase();
        if ((ext != '.pdf' && ext != '.epub') || !await File(path).exists())
          continue;
        try {
          final imported = await repository.importFile(XFile(path));
          first ??= imported;
        } on FormatException catch (e) {
          error = e.message;
        }
      }
      if (first != null) await _open(first.id);
    } catch (_) {
      error = 'Could not open the selected local file.';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  void setPdfMode(LumaPdfMode mode) {
    if (mode == pdfMode) return;
    pdfMode = mode;
    notifyListeners();
    if (appearanceReady)
      unawaited(
        preferences
            .write({...appearance.toJson(), 'pdfMode': pdfMode.name})
            .catchError((Object _) {
              error = 'Unable to save PDF reading mode.';
              notifyListeners();
            }),
      );
  }

  Future<void> openBook(String id) async {
    if (loading || !initialized) return;
    final chosen = repository.getBook(id);
    if (chosen == null) return;
    error = null;
    XFile? replacement;
    try {
      if (!chosen.hasLocalFile) {
        error = 'Local file missing. Select the same book to reconnect it.';
        notifyListeners();
        replacement = await _pick();
        if (replacement == null) return;
        await repository.importFile(replacement, reconnectId: id);
      }
      loading = true;
      notifyListeners();
      await _open(id);
    } on FormatException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Could not open this local book. Try another file.';
    } finally {
      await _release(replacement);
      loading = false;
      notifyListeners();
    }
  }

  Future<void> _open(String id) async {
    final next = await repository.openBook(id);
    session?.removeListener(notifyListeners);
    session?.dispose();
    session = ReaderSession(
      next,
      onPosition: (pos) => repository.savePosition(id, pos),
    );
    session!.addListener(notifyListeners);
    error = null;
    _scheduleCovers();
  }

  Future<void> deleteBook(String id) async {
    try {
      if (book?.id == id) {
        session?.removeListener(notifyListeners);
        session?.dispose();
        session = null;
      }
      await repository.removeBook(id);
      _covers.remove(id);
      _coverRequests.remove(id);
      unawaited(coverProvider.forget(id).catchError((Object _) {}));
      error = null;
    } catch (_) {
      error = 'Could not remove this book.';
    }
    notifyListeners();
  }

  LumaAppearance get visual {
    final a = appearance;
    final theme = LumaThemeId.values.firstWhere(
      (e) => e.name == a.theme,
      orElse: () => LumaThemeId.light,
    );
    final alignment = LumaTextAlignment.values.firstWhere(
      (e) => e.name == a.alignment,
      orElse: () => LumaTextAlignment.bookDefault,
    );
    return LumaAppearance(
      theme: theme,
      paper: a.background,
      ink: a.foreground,
      accent: a.primary,
      fontFamily: a.fontFamily,
      fontSize: a.fontSize,
      lineHeight: a.lineHeight,
      measure: a.measure,
      margin: a.margin,
      letterSpacing: a.letterSpacing,
      wordSpacing: a.wordSpacing,
      paragraphSpacing: a.paragraphSpacing,
      alignment: alignment,
      originalPdfColors: true,
    );
  }

  void setAppearance(LumaAppearance v) {
    if (!appearanceReady) return;
    appearance = ReaderAppearance(
      theme: v.theme.name,
      fontFamily: v.fontFamily,
      alignment: v.alignment.name,
      fontSize: v.fontSize,
      lineHeight: v.lineHeight,
      measure: v.measure,
      margin: v.margin,
      letterSpacing: v.letterSpacing,
      wordSpacing: v.wordSpacing,
      paragraphSpacing: v.paragraphSpacing,
      background: v.paper,
      foreground: v.ink,
      primary: v.accent,
      selection: appearance.selection,
      highlight: appearance.highlight,
      customHighlight: appearance.customHighlight,
      originalPdf: true,
      pdfZoom: appearance.pdfZoom,
    );
    notifyListeners();
    unawaited(
      preferences
          .write({...appearance.toJson(), 'pdfMode': pdfMode.name})
          .catchError((Object _) {
            error = 'Unable to save appearance.';
            notifyListeners();
          }),
    );
  }

  Future<void> previous() async => await session?.previous();
  Future<void> next() async => await session?.next();
  Future<void> seek(double f) async => await session?.seek(f);
  LumaUiSnapshot snapshot() {
    final s = session, b = book, pos = s?.position;
    final pdf = b?.format == BookFormat.pdf,
        epub = b?.format == BookFormat.epub;
    final nav = s?.canNavigate == true;
    return LumaUiSnapshot(
      books: repository.books
          .map(
            (item) => LumaBookTile(
              id: item.id,
              title: item.title,
              format: item.format.name,
              cover: _covers[item.id],
              progress: item.position?.fraction,
              lastRead: item.openedAt,
              sizeLabel:
                  '${(item.bytes / (1024 * 1024)).toStringAsFixed(1)} MB',
            ),
          )
          .toList(),
      selectedBookId: b?.id,
      title: b?.title,
      format: b?.format.name ?? '',
      loading: loading,
      error: error ?? s?.error,
      progress: nav ? pos?.fraction : null,
      positionLabel: pdf && pos?.page != null
          ? 'Page ${pos!.page}${pos.pageCount != null ? ' / ${pos.pageCount}' : ''}'
          : (pos?.chapter ??
                (nav ? '${((pos?.fraction ?? 0) * 100).round()}%' : '')),
      canPrev: nav && (pos?.fraction ?? 0) > 0,
      canNext: nav && (pos?.fraction ?? 0) < 1,
      visual: visual,
      highlightColor: appearance.highlight,
      customHighlightColor: appearance.customHighlight,
      pdfZoom: appearance.pdfZoom,
      capabilities: LumaUiCapabilities(
        importBook: initialized,
        deleteBook: initialized,
        dictionary: dictionaryReady,
        appearance: appearanceReady,
        typography: epub || (pdf && pdfMode == LumaPdfMode.automatic),
        pdfReflow: pdf,
        seek: nav,
        pdfOriginal: false,
        pdfZoom: false,
        highlights: false,
        ink: false,
        notes: false,
      ),
      pdfMode: pdfMode,
      accountView: const LumaAccountView(
        state: LumaAccountState.localOnly,
        statusMessage: 'Account sync is not yet enabled in this preview.',
      ),
      syncStatus:
          'On this device · Account sync not available in native preview',
    );
  }

  @override
  void dispose() {
    _disposed = true;
    session?.removeListener(notifyListeners);
    session?.dispose();
    super.dispose();
  }
}
