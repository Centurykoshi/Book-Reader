import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../platform/android_book_picker.dart';
import '../platform/native_auth.dart';
import '../ui/luma_ui_contract.dart';
import 'appearance.dart';
import 'paper_turn_style.dart';
import 'book.dart';
import 'pdf_conversion_job.dart';
import 'pdf_conversion_v6_receipts.dart';
import '../reader/converted_pdf_surface.dart';
import '../marks/local_marks.dart';
import '../marks/mark_session.dart';
import '../reader/progressive_pdf_v6_surface.dart';
import 'library_repository.dart';
import 'local_json.dart';
import 'local_covers.dart';
import 'reader_session.dart';
import 'inline_lookup.dart';
import 'vocabulary.dart';
import 'sync/account.dart';
import 'sync/engine.dart';
import 'sync/shelf_binding.dart';

class NativeReaderController extends ChangeNotifier {
  final LibraryRepository repository;
  final LocalJson preferences;
  final PaperTurnStylePreference paperTurnPreference;
  final NativeDictionary dictionary;
  final LocalCoverProvider coverProvider;
  final Map<String, ImageProvider<Object>> _covers = {};
  final Set<String> _coverRequests = {};
  bool _disposed = false;
  bool _restorationStarted = false;
  late final NativeAccountSync account;
  String? _activeScope, _recoveryScope;
  // UI confirmation tokens are opaque, rotate with the account generation,
  // and are never persisted or exposed as a raw account identifier.
  String? _uiScopeState;
  Object _uiScopeToken = Object();
  Object get _uiAccountScope {
    final state = account.scope;
    if (_uiScopeState != state) {
      _uiScopeState = state;
      _uiScopeToken = Object();
    }
    return _uiScopeToken;
  }

  String? _selectedRow;
  final Directory root;
  final bool enableAccount;
  NativeReaderController(
    this.root, {
    NativeAuthClient? auth,
    this.enableAccount = true,
  }) : repository = LibraryRepository(root),
       preferences = LocalJson(File(p.join(root.path, 'appearance-v1.json'))),
       paperTurnPreference = PaperTurnStylePreference(
         File(p.join(root.path, 'paper-turn-style-v1.json')),
       ),
       coverProvider = LocalCoverProvider(root),
       dictionary = NativeDictionary(
         LocalJson(File(p.join(root.path, 'vocabulary-v1.json'))),
       ) {
    account = NativeAccountSync(root, dictionary, auth: auth);
    _activeScope = account.scope;
    account.addListener(_accountChanged);
  }
  ReaderAppearance appearance = const ReaderAppearance();
  PaperTurnStyle _paperTurnStyle = PaperTurnStyle.classic;
  int _paperTurnWrite = 0;
  ReaderAppearance get readerAppearance => Platform.isWindows
      ? appearance.forPaperTurn(_paperTurnStyle)
      : appearance;
  ReaderAppearance _guestAppearance = const ReaderAppearance();
  LumaPdfMode _guestPdfMode = LumaPdfMode.automatic;
  int _appearancePending = 0;
  String? activeVariant;
  ConvertedPdfArtifact? convertedPdf;
  int _v6DisplayedReady = 0;
  int _v6DisplayedTotal = 0;
  bool _v6CanPrev = false, _v6CanNext = false;
  int? v6RemoteSupersedesLocalPage;
  bool _previousCopyAvailable = false;
  String? _previousReadingVariant;
  bool _readingCopyReady = false;
  ReaderPosition? _lastUserPosition;
  bool _activeLocalOnly = false;
  String? _conversionFallback;
  LumaPdfMode pdfMode = LumaPdfMode.automatic;
  LumaPdfMode? _markViewOverride;
  ReaderSession? session;
  InlineLookupController? inlineLookup;
  bool loading = true,
      initialized = false,
      dictionaryReady = false,
      appearanceReady = false;
  String? error;
  NativeBook? get book => session?.book;
  String? get _owner => account.session?.ownerId;
  Directory get conversionCacheRoot {
    final owner = _owner;
    return owner == null
        ? Directory(p.join(root.path, 'guest-conversion'))
        : Directory(
            p.join(
              root.path,
              'owners-v1',
              sha256.convert(utf8.encode(owner)).toString(),
              'conversion',
            ),
          );
  }

  Future<void> initialize() async {
    try {
      await repository.initialize();
      initialized = true;
      error = null;
      try {
        final saved = await preferences.read();
        appearance = ReaderAppearance.fromJson(saved);
        pdfMode = LumaPdfMode.automatic;
        _guestPdfMode = pdfMode;
        appearanceReady = true;
      } catch (_) {
        error = 'Saved appearance could not be read; the previous settings have been kept.';
      }
      if (Platform.isWindows) {
        _paperTurnStyle = await paperTurnPreference.read();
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
      if (initialized && enableAccount && !_restorationStarted) {
        _restorationStarted = true;
        unawaited(account.initialize());
      }
    }
  }

  void _accountChanged() {
    if (_disposed) return;
    if (_activeScope != account.scope) {
      _activeScope = account.scope;
      _appearancePending = 0;
      _closeReader();
      _covers.clear();
      _coverRequests.clear();
      appearance = account.signedIn
          ? (account.appearance?.value ?? const ReaderAppearance())
          : (account.transitioning || account.blocked)
          ? const ReaderAppearance()
          : _guestAppearance;
      pdfMode = LumaPdfMode.automatic;
    } else if (account.signedIn &&
        account.appearance != null &&
        _appearancePending == 0) {
      appearance = account.appearance!.value;
      pdfMode = LumaPdfMode.automatic;
    }
    if (account.signedIn &&
        !account.transitioning &&
        _recoveryScope != account.scope) {
      _recoveryScope = account.scope;
      unawaited(_recoverOwnerInventory(account.scope));
    }
    notifyListeners();
    _scheduleCovers();
  }

  void _closeReader() {
    inlineLookup?.dispose();
    inlineLookup = null;
    session?.removeListener(notifyListeners);
    session?.dispose();
    session = null;
    _selectedRow = null;
    activeVariant = null;
    _markViewOverride = null;
    convertedPdf = null;
    _v6DisplayedReady = 0;
    _v6DisplayedTotal = 0;
    _v6CanPrev = false;
    _v6CanNext = false;
    _lastUserPosition = null;
    v6RemoteSupersedesLocalPage = null;
    _previousCopyAvailable = false;
    _previousReadingVariant = null;
    _readingCopyReady = false;
    _conversionFallback = null;
  }

  List<OwnerShelfRow> get _ownerRows {
    final j = account.journal, shelf = account.shelf;
    if (j == null || shelf == null) return const [];
    final hidden = repository.hiddenRemoteFor(j.ownerId);
    return shelf
        .rows(
          repository.booksForOwner(j.ownerId),
          j,
          includeExplicitOwnerInventory: true,
        )
        .where(
          (r) =>
              r.localBook != null ||
              !hidden(r.remote!.key),
        )
        .toList(growable: false);
  }

  bool _scopeCurrent(String scope) =>
      !_disposed &&
      account.scope == scope &&
      !account.transitioning &&
      !account.blocked;
  String _variantFor(BookFormat format) => format == BookFormat.epub
      ? 'epub'
      : nativePdfEpubVariant;

  String get v6OwnerScope => _owner == null
      ? 'guest'
      : sha256.convert(utf8.encode(_owner!)).toString();

  /// An existing validated owner-local v3 edition is kept intact. A saved
  /// original PDF page or remote history is not a local converter edition.
  FutureOr<String> _variantForBook(NativeBook raw) {
    final cache = conversionCacheRoot, ownerScope = v6OwnerScope;
    return selectNativePdfVariantWithImproved(
      book: raw,
      ownerCacheRoot: cache,
      progressiveEnabled: nativePdfV6PreviewEnabled,
      improvedEnabled: nativePdfHybrid1Enabled,
      requestedVariant: _variantFor(raw.format),
      legacyVariant: nativePdfEpubVariant,
      progressiveVariant: nativePdfV6Variant,
      improvedVariant: PdfProgressiveEdition.hybrid1.variant,
      existingProgressive: () => hasValidatedPdfV6Edition(
        root: root,
        source: File(raw.localPath),
        ownerScope: ownerScope,
        rawId: raw.id,
        sourceBytes: raw.bytes,
      ),
    );
  }

  void _applyPdfModeToCurrent(LumaPdfMode mode) {
    final source = session, current = source?.book, scope = account.scope;
    if (current?.format != BookFormat.pdf) return;
    void apply(String target) {
      // A legacy-cache validation can yield to a book change, account switch,
      // explicit mark view or another mode selection. Do not reopen a stale
      // book or switch to a now-unwanted representation.
      if (!_scopeCurrent(scope) ||
          !identical(session, source) ||
          pdfMode != mode ||
          _markViewOverride != null)
        return;
      if (activeVariant != target) {
        _switchVariant(target);
        notifyListeners();
      }
    }

    final result = _variantForBook(current!);
    if (result is String) {
      apply(result);
    } else {
      unawaited(result.then(apply));
    }
  }

  bool v6SessionCurrent(ReaderSession source, String scope) =>
      _scopeCurrent(scope) &&
      identical(session, source) &&
      enabledPdfProgressiveEdition(activeVariant) != null;

  void reportV6Displayed(
    ReaderSession source,
    String scope,
    int ready,
    int total,
  ) {
    if (!v6SessionCurrent(source, scope) ||
        ready < 1 ||
        ready > total ||
        total > 8000)
      return;
    if (_v6DisplayedReady == ready && _v6DisplayedTotal == total) return;
    _v6DisplayedReady = ready;
    _v6DisplayedTotal = total;
    _v6CanPrev = false;
    _v6CanNext = false;
    notifyListeners();
  }

  void reportV6Navigation(
    ReaderSession source,
    String scope,
    bool prev,
    bool next,
  ) {
    if (!v6SessionCurrent(source, scope) ||
        (_v6CanPrev == prev && _v6CanNext == next))
      return;
    _v6CanPrev = prev;
    _v6CanNext = next;
    notifyListeners();
  }

  Future<void> reportV6Position(
    ReaderSession source,
    String scope,
    ReaderPosition pos,
    bool moved,
  ) async {
    if (!v6SessionCurrent(source, scope) ||
        pos.representation != activeVariant ||
        pos.page == null ||
        pos.page! < 1 ||
        pos.page! > _v6DisplayedReady ||
        pos.pageCount != _v6DisplayedTotal ||
        pos.cfi == null)
      return;
    // The exact progressive edition sidecar owns local progress. Do not
    // overwrite raw/older-edition positions or sync an unverified CFI.
    _readingCopyReady = true;
    if (moved) _lastUserPosition = pos;
    await source.setPosition(pos, persist: false);
  }

  /// Called only after the exact moved V6 CFI has been saved locally.
  /// Cloud metadata carries a source PDF page and fraction, never that CFI.
  Future<void> reportV6SavedPosition(
    ReaderSession source,
    String scope,
    ReaderPosition pos,
  ) async {
    if (!v6SessionCurrent(source, scope) ||
        pos.representation != activeVariant ||
        pos.page == null ||
        pos.page! < 1 ||
        pos.page! > _v6DisplayedReady ||
        pos.pageCount != _v6DisplayedTotal ||
        pos.cfi == null)
      return;
    final journal = account.journal, shelf = account.shelf;
    if (journal == null ||
        shelf == null ||
        _activeLocalOnly ||
        !shelf.hasBinding(source.book))
      return;
    final portable = ReaderPosition(
      representation: nativePdfSourcePageVariant,
      page: pos.page,
      pageCount: pos.pageCount,
      fraction: pos.pageCount == 1 ? 1 : (pos.page! - 1) / (pos.pageCount! - 1),
    );
    try {
      await shelf.recordPosition(
        source.book,
        portable,
        variant: nativePdfSourcePageVariant,
        journal: journal,
      );
      if (v6SessionCurrent(source, scope)) account.engine?.changed();
    } catch (_) {
      if (v6SessionCurrent(source, scope)) {
        error = 'Reading position saved locally; could not update account progress.';
        notifyListeners();
      }
    }
  }

  void v6Fallback(
    ReaderSession source,
    String scope,
    String reason,
    ReaderPosition? preservedAnchor,
  ) {
    if (!v6SessionCurrent(source, scope)) return;
    if (preservedAnchor?.representation == activeVariant &&
        preservedAnchor!.page != null &&
        preservedAnchor.pageCount != null &&
        preservedAnchor.page! <= preservedAnchor.pageCount!) {
      unawaited(source.setPosition(preservedAnchor, persist: false));
    }
    _closeReader();
    error = reason.startsWith('Conversion paused')
        ? 'Conversion paused. Reopen the book to continue.'
        : 'Could not prepare this EPUB. Your saved position is safe. Reopen the book to retry.';
    notifyListeners();
  }

  Future<void> _registerOwnerBook(NativeBook book, String scope) async {
    final j = account.journal, shelf = account.shelf;
    if (j == null || shelf == null || !_scopeCurrent(scope)) return;
    // Explicit user import identifies content only, does not automatically
    // publish guest reading history or unrelated library files.
    if (!shelf.hasBinding(book)) await shelf.linkLocal(book);
    if (!_scopeCurrent(scope)) return;
    await shelf.register(book, j);
    if (_scopeCurrent(scope)) account.engine?.changed();
  }

  Future<void> _recoverOwnerInventory(String scope) async {
    final j = account.journal, shelf = account.shelf;
    if (j == null || shelf == null) return;
    for (final item in repository.booksForOwner(j.ownerId)) {
      if (!_scopeCurrent(scope)) return;
      if (!item.hasLocalFile) continue;
      try {
        await _registerOwnerBook(item, scope);
      } catch (_) {}
    }
    if (_scopeCurrent(scope)) notifyListeners();
  }

  Future<int> linkLocalBooks() async {
    final scope = account.scope;
    if (!account.signedIn || account.transitioning)
      throw StateError('Sign in first');
    int count = 0;
    for (final item in repository.guestBooks) {
      if (!_scopeCurrent(scope)) break;
      if (!item.hasLocalFile) continue;
      final owner = _owner;
      if (owner == null) break;
      final linked = await repository.linkGuestBookToOwner(item.id, owner);
      if (!_scopeCurrent(scope)) break;
      await _registerOwnerBook(linked, scope);
      count++;
    }
    if (_scopeCurrent(scope)) notifyListeners();
    return count;
  }

  LumaAccountView get _accountView {
    if (!enableAccount) {
      return const LumaAccountView(
        state: LumaAccountState.localOnly,
        statusMessage: 'Offline preview · Saved on this device',
      );
    }
    final session = account.session, engine = account.engine;
    if (account.blocked)
      return LumaAccountView(
        state: LumaAccountState.error,
        displayName: account.auth.session?.email,
        statusMessage:
            account.error ?? 'Account data unavailable. Retry or sign out.',
      );
    if (account.transitioning)
      return const LumaAccountView(
        state: LumaAccountState.connecting,
        statusMessage: 'Checking account…',
      );
    if (session == null)
      return LumaAccountView(
        state: account.error == null
            ? LumaAccountState.signedOut
            : LumaAccountState.error,
        statusMessage: account.error ?? 'On this device · Sign in to sync',
      );
    final state = switch (engine?.status) {
      SyncEngineStatus.syncing => LumaAccountState.syncing,
      SyncEngineStatus.queued => LumaAccountState.queued,
      SyncEngineStatus.offline => LumaAccountState.offline,
      SyncEngineStatus.reauthRequired => LumaAccountState.reauthRequired,
      SyncEngineStatus.error => LumaAccountState.error,
      _ => LumaAccountState.linked,
    };
    final text = switch (state) {
      LumaAccountState.syncing => 'Syncing saved words, shelf and appearance…',
      LumaAccountState.queued => 'Local data saved · Waiting to sync',
      LumaAccountState.offline => 'Offline · Changes kept; retrying online',
      LumaAccountState.reauthRequired => 'Sign in again to finish syncing',
      LumaAccountState.error =>
        'Some changes could not synchronize · Local copies kept',
      _ =>
        engine?.lastSynced == null
            ? 'Account linked · Checking data'
            : 'Account data synchronized',
    };
    return LumaAccountView(
      state: state,
      displayName: session.displayName ?? session.email,
      pendingCount: engine?.pendingCount ?? 0,
      statusMessage: account.error ?? text,
      lastSyncedAt: engine?.lastSynced,
    );
  }

  void _scheduleCovers() {
    if (_disposed) return;
    if (account.transitioning || account.blocked) return;
    final scope = account.scope, owner = _owner;
    for (final item in repository.booksForOwner(owner).take(150)) {
      if (_covers.containsKey(item.id) || !_coverRequests.add(item.id))
        continue;
      unawaited(
        coverProvider
            .coverFor(item)
            .then((image) {
              if (!_scopeCurrent(scope) ||
                  repository.getBookForOwner(item.id, owner) == null)
                return;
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
    if (loading || !initialized || account.transitioning || account.blocked)
      return;
    final scope = account.scope, owner = _owner;
    XFile? chosen;
    try {
      chosen = await _pick();
      if (chosen == null || !_scopeCurrent(scope)) return;
      loading = true;
      error = null;
      notifyListeners();
      final added = await repository.importFile(chosen, ownerId: owner);
      if (!_scopeCurrent(scope)) return;
      await _registerOwnerBook(added, scope);
      if (_scopeCurrent(scope)) await _open(added.id);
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
    if (!await account.waitForLocalScope()) {
      if (!_disposed) {
        error =
            'Account is still checking. Open the local file from Import books.';
        notifyListeners();
      }
      return;
    }
    if (_disposed || account.transitioning || account.blocked) return;
    final scope = account.scope, owner = _owner;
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
          final imported = await repository.importFile(
            XFile(path),
            ownerId: owner,
          );
          if (!_scopeCurrent(scope)) return;
          await _registerOwnerBook(imported, scope);
          first ??= imported;
        } on FormatException catch (e) {
          error = e.message;
        }
      }
      if (first != null && _scopeCurrent(scope)) await _open(first.id);
    } catch (_) {
      error = 'Could not open the selected local file.';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> setPaperTurnStyle(PaperTurnStyle style) async {
    if (!Platform.isWindows || !appearanceReady || account.transitioning ||
        account.blocked || _disposed) return;
    if (style == _paperTurnStyle) return;
    final previous = _paperTurnStyle;
    final request = ++_paperTurnWrite;
    _paperTurnStyle = style;
    notifyListeners();
    try {
      await paperTurnPreference.write(style);
    } catch (_) {
      if (!_disposed && _paperTurnWrite == request && _paperTurnStyle == style) {
        _paperTurnStyle = previous;
        error = 'Unable to save the page-turn style.';
        notifyListeners();
      }
    }
  }

  void setPdfMode(LumaPdfMode mode) {
    if (mode != LumaPdfMode.automatic) return;
    if (account.transitioning || account.blocked) return;
    final hadMarkOverride = _markViewOverride != null;
    _markViewOverride = null;
    if (mode == pdfMode) {
      _applyPdfModeToCurrent(mode);
      if (hadMarkOverride) notifyListeners();
      return;
    }
    pdfMode = mode;
    _applyPdfModeToCurrent(mode);
    notifyListeners();
    final owner = account.appearance, scope = account.scope;
    if (owner != null && account.signedIn) {
      _appearancePending++;
      unawaited(
        owner
            .setPdfMode(mode.name)
            .then((_) {})
            .catchError((Object _) {
              if (_scopeCurrent(scope))
                error = 'Unable to save PDF reading mode.';
            })
            .whenComplete(() {
              if (_scopeCurrent(scope)) {
                _appearancePending--;
                _accountChanged();
              }
            }),
      );
      return;
    }
    _guestPdfMode = mode;
    if (appearanceReady)
      unawaited(
        preferences
            .write({..._guestAppearance.toJson(), 'pdfMode': mode.name})
            .catchError((Object _) {
              if (_scopeCurrent(scope)) {
                error = 'Unable to save PDF reading mode.';
                notifyListeners();
              }
            }),
      );
  }

  Future<void> openBook(String id) async {
    if (loading || !initialized || account.transitioning || account.blocked)
      return;
    final scope = account.scope;
    final ownerJournal = account.journal, shelf = account.shelf;
    final owner = _owner;
    OwnerShelfRow? row;
    if (ownerJournal != null && shelf != null) {
      for (final item in _ownerRows) {
        if (item.rowId == id) {
          row = item;
          break;
        }
      }
      if (row == null) return;
    }
    final chosen =
        row?.localBook ??
        (ownerJournal == null ? repository.getBook(id) : null);
    if (chosen == null && row?.remote == null) return;
    error = null;
    XFile? replacement;
    try {
      String? rawId = chosen?.id;
      if (chosen == null || !chosen.hasLocalFile) {
        error = 'Local file missing. Select the same book to reconnect it.';
        notifyListeners();
        replacement = await _pick();
        if (replacement == null || !_scopeCurrent(scope)) return;
        if (row?.remote != null && ownerJournal != null && shelf != null) {
          final receipt = await shelf.verifyAttachment(
            row!.remote!,
            replacement.openRead(),
            bytes: await replacement.length(),
            format: row.format,
            journal: ownerJournal,
          );
          if (!_scopeCurrent(scope)) return;
          final restored = await repository.importFile(
            replacement,
            reconnectId: receipt.rawId,
            ownerId: owner,
          );
          if (!_scopeCurrent(scope)) return;
          await shelf.bindImported(restored, receipt);
          rawId = restored.id;
        } else {
          if (rawId == null) return;
          await repository.importFile(
            replacement,
            reconnectId: rawId,
            ownerId: owner,
          );
        }
      }
      if (rawId == null || !_scopeCurrent(scope)) return;
      loading = true;
      notifyListeners();
      await _open(rawId);
    } on FormatException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Could not open this local book. Try another file.';
    } finally {
      await _release(replacement);
      loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _open(String id) async {
    final scope = account.scope, owner = _owner;
    if (!_scopeCurrent(scope)) return;
    final j = account.journal, shelf = account.shelf;
    final local = repository.getBookForOwner(id, owner);
    if (local == null || !local.hasLocalFile)
      throw const FormatException('Reconnect your local book first.');
    if (j != null && shelf != null && !shelf.hasBinding(local)) {
      await _registerOwnerBook(local, scope);
      if (!_scopeCurrent(scope)) return;
    }
    final next = await repository.openBook(id, ownerId: owner);
    if (!_scopeCurrent(scope)) return;
    // Legacy-cache validation may yield while the user changes PDF mode.
    // Honor the newest explicit selection and never reopen a stale scope.
    var selectionMode = pdfMode;
    var target = await _variantForBook(next);
    if (!_scopeCurrent(scope)) return;
    if (selectionMode != pdfMode) {
      selectionMode = pdfMode;
      target = await _variantForBook(next);
      if (!_scopeCurrent(scope) || selectionMode != pdfMode) return;
    }
    final targetEdition = enabledPdfProgressiveEdition(target);
    ReaderPosition? initial;
    bool localOnly = false;
    int? remoteSupersedesPage;
    if (j != null && shelf != null) {
      OwnerShelfRow? row;
      for (final item in _ownerRows) {
        if (item.localBook?.id == id) {
          row = item;
          break;
        }
      }
      if (row == null)
        throw const FormatException('The account book is not available.');
      // A verified owner binding maps an Original page exactly; historical
      // positions from any other representation expose only their fraction.
      initial = targetEdition != null
          ? pdfV6PortableSeed(
              row.pdfSourcePosition,
              sourceVariant: 'pdf',
              edition: targetEdition,
            )
          : row.positionFor(target);
      if (initial == null && next.position != null)
        initial = positionForRepresentation(next.position, target);
      if (targetEdition != null) {
        remoteSupersedesPage = row.pdfRemoteSupersedesLocalPage;
      }
      localOnly = row.localOnly;
    } else {
      final old = next.position;
      initial = targetEdition != null
          ? pdfV6PortableSeed(
              old,
              sourceVariant: old?.representation ?? 'pdf',
              edition: targetEdition,
            )
          : positionForRepresentation(
              old,
              target,
              sourceVariant:
                  old?.representation ??
                  (next.format == BookFormat.epub ? 'epub' : 'pdf'),
            );
    }
    _closeReader();
    v6RemoteSupersedesLocalPage = remoteSupersedesPage;
    _selectedRow = j == null ? id : 'local:$id';
    _lastUserPosition = initial == null
        ? null
        : positionForRepresentation(initial, target, sourceVariant: target);
    _activeLocalOnly = localOnly;
    _installSession(next, target, initial, scope, owner, localOnly);
    error = null;
    _scheduleCovers();
  }

  void _installSession(
    NativeBook raw,
    String variant,
    ReaderPosition? initial,
    String scope,
    String? owner,
    bool localOnly,
  ) {
    inlineLookup?.dispose();
    inlineLookup = null;
    session?.removeListener(notifyListeners);
    session?.dispose();
    activeVariant = variant;
    _previousCopyAvailable = false;
    _previousReadingVariant = null;
    _readingCopyReady = false;
    convertedPdf = null;
    _v6DisplayedReady = 0;
    _v6DisplayedTotal = 0;
    _v6CanPrev = false;
    _v6CanNext = false;
    final j = account.journal, shelf = account.shelf;
    final start = positionForRepresentation(
      initial,
      variant,
      sourceVariant: variant,
    );
    final next = NativeBook(
      id: raw.id,
      name: raw.name,
      title: raw.title,
      localPath: raw.localPath,
      format: raw.format,
      bytes: raw.bytes,
      addedAt: raw.addedAt,
      openedAt: raw.openedAt,
      position: start,
    );
    ReaderPosition? observed;
    late ReaderSession installed;
    final marks = MarkSession(
      LocalMarks(root, owner, raw.id),
      variant,
      isCurrentOwner: () => _scopeCurrent(scope),
    );
    installed = ReaderSession(
      next,
      marks: marks,
      onPosition: (p) async {
        if (!_scopeCurrent(scope) || !identical(session, installed)) return;
        final pos = positionForRepresentation(
          p,
          variant,
          sourceVariant: variant,
        );
        final prior = observed;
        observed = pos;
        _lastUserPosition = pos;
        if (prior != null &&
            prior.page == pos.page &&
            prior.cfi == pos.cfi &&
            prior.pageOffset == pos.pageOffset &&
            (prior.fraction - pos.fraction).abs() < .00001)
          return;
        try {
          if (j == null) {
            await repository.savePosition(next.id, pos, ownerId: owner);
            return;
          }
          if (localOnly) {
            await shelf!.recordLocalOnlyPosition(
              next,
              pos,
              variant: variant,
              journal: j,
            );
          } else {
            await shelf!.recordPosition(
              next,
              pos,
              variant: variant,
              journal: j,
            );
            if (_scopeCurrent(scope)) account.engine?.changed();
          }
        } catch (_) {
          if (_scopeCurrent(scope)) {
            error = 'Unable to save reading position.';
            notifyListeners();
          }
        }
      },
    );
    session = installed;
    installed.addListener(notifyListeners);
    inlineLookup = InlineLookupController(
      session: installed,
      lookup: dictionary.lookup,
      lookupPhrase: (term) => dictionary.lookup(term, exact: true),
      contains: account.contains,
      saveMeaning: account.save,
      current: () => dictionaryReady && _scopeCurrent(scope) &&
          identical(session, installed) && marks.isActive,
      scopeChanges: account,
    );
    unawaited(marks.reload());
    if (enabledPdfProgressiveEdition(variant) != null) {
      unawaited(_probePreviousReadingCopy(installed, scope));
    }
  }

  void _switchVariant(String variant) {
    final raw = book;
    if (raw == null) return;
    final scope = account.scope, owner = _owner;
    if (!_scopeCurrent(scope)) return;
    _markViewOverride = null;
    final last = _lastUserPosition;
    final currentPosition = enabledPdfProgressiveEdition(activeVariant) != null
        ? session?.position
        : last ?? session?.position;
    // Leaving v6 for the original can use the actual source page marker,
    // rather than guessing from partial EPUB length. Within-page CFI is
    // preserved independently in the v6 sidecar.
    final targetEdition = enabledPdfProgressiveEdition(variant);
    final initial = targetEdition != null
        ? pdfV6PortableSeed(
            currentPosition,
            sourceVariant:
                currentPosition?.representation ?? activeVariant ?? '',
            edition: targetEdition,
          )
        : variant == 'pdf' &&
              enabledPdfProgressiveEdition(activeVariant) != null &&
              currentPosition?.page != null
        ? ReaderPosition(
            representation: 'pdf',
            page: currentPosition!.page,
            pageCount: currentPosition.pageCount,
            fraction: currentPosition.fraction,
          )
        : positionForRepresentation(
            currentPosition,
            variant,
            sourceVariant: last?.representation ?? activeVariant,
          );
    _conversionFallback = null;
    v6RemoteSupersedesLocalPage = null;
    _installSession(raw, variant, initial, scope, owner, _activeLocalOnly);
  }

  Future<ConvertedPdfArtifact?> _validatePreviousReadingCopy(
    NativeBook raw,
    Directory cache,
  ) async {
    final stem = p.join(
      cache.path,
      'derived-pdf-v1',
      '${raw.id}-$nativePdfEpubRevision',
    );
    if (!File('$stem.json').existsSync() || !File('$stem.epub').existsSync()) {
      return null;
    }
    try {
      final job = await PdfConversionJob.prepare(
        raw,
        cache,
        existingOnly: true,
      );
      try {
        return job.cached;
      } finally {
        await job.cancel();
      }
    } catch (_) {
      return null;
    }
  }

  Future<bool> _validateProgressiveReadingCopy(
    NativeBook raw,
    PdfProgressiveEdition edition,
  ) => hasValidatedPdfV6Edition(
    root: root,
    source: File(raw.localPath),
    ownerScope: v6OwnerScope,
    rawId: raw.id,
    sourceBytes: raw.bytes,
    edition: edition,
  );

  bool _previousProbeCurrent(ReaderSession source, String scope) =>
      _scopeCurrent(scope) &&
      identical(session, source) &&
      (enabledPdfProgressiveEdition(activeVariant) != null ||
          activeVariant == 'pdf' && _conversionFallback != null);

  Future<void> _probePreviousReadingCopy(
    ReaderSession source,
    String scope, {
    PdfProgressiveEdition? failedEdition,
  }) async {
    if (!_previousProbeCurrent(source, scope)) return;
    final currentEdition =
        failedEdition ?? enabledPdfProgressiveEdition(activeVariant);
    final cache = conversionCacheRoot;
    String? previous;
    if (currentEdition == PdfProgressiveEdition.hybrid1 &&
        await _validateProgressiveReadingCopy(
          source.book,
          PdfProgressiveEdition.v6,
        )) {
      previous = PdfProgressiveEdition.v6.variant;
    }
    if (!_previousProbeCurrent(source, scope)) return;
    if (previous == null &&
        await _validatePreviousReadingCopy(source.book, cache) != null) {
      previous = nativePdfEpubVariant;
    }
    if (!_previousProbeCurrent(source, scope)) return;
    if (_previousReadingVariant == previous &&
        _previousCopyAvailable == (previous != null))
      return;
    _previousReadingVariant = previous;
    _previousCopyAvailable = previous != null;
    notifyListeners();
  }

  String? get _improvedVariant {
    if (!nativePdfV6PreviewEnabled ||
        pdfMode != LumaPdfMode.automatic ||
        _markViewOverride != null)
      return null;
    if (activeVariant == nativePdfEpubVariant && convertedPdf != null) {
      return nativePdfHybrid1Enabled
          ? PdfProgressiveEdition.hybrid1.variant
          : nativePdfV6Variant;
    }
    if (nativePdfHybrid1Enabled &&
        activeVariant == PdfProgressiveEdition.v6.variant &&
        _readingCopyReady) {
      return PdfProgressiveEdition.hybrid1.variant;
    }
    return null;
  }

  Future<void> useImprovedReadingCopy() async {
    final source = session, scope = account.scope, improved = _improvedVariant;
    if (source == null || improved == null || !_scopeCurrent(scope)) return;
    final cache = conversionCacheRoot;
    try {
      await requestCurrentPdfConversion(source.book, cache, improved);
      if (!_scopeCurrent(scope) ||
          !identical(session, source) ||
          _improvedVariant != improved)
        return;
      _switchVariant(improved);
      notifyListeners();
    } catch (_) {
      if (_scopeCurrent(scope) && identical(session, source)) {
        error = 'Could not prepare a separate improved reading copy. Your previous copy is unchanged.';
        notifyListeners();
      }
    }
  }

  Future<void> openPreviousReadingCopy() async {
    final source = session, scope = account.scope, owner = _owner;
    final previous = _previousReadingVariant;
    if (source == null ||
        previous == null ||
        !_previousCopyAvailable ||
        !_previousProbeCurrent(source, scope))
      return;
    final edition = enabledPdfProgressiveEdition(previous);
    if (edition != null) {
      final valid = await _validateProgressiveReadingCopy(source.book, edition);
      if (!_previousProbeCurrent(source, scope) ||
          _previousReadingVariant != previous)
        return;
      if (!valid) {
        _previousCopyAvailable = false;
        _previousReadingVariant = null;
        error = 'Previous reading copy is no longer available. Your saved notes have not been removed.';
        notifyListeners();
        return;
      }
      // Exact prior edition has its own immutable position store and marks.
      // Switch view only; don't change the explicit improved-copy preference.
      _switchVariant(previous);
      notifyListeners();
      return;
    }
    if (previous != nativePdfEpubVariant) return;
    final artifact = await _validatePreviousReadingCopy(
      source.book,
      conversionCacheRoot,
    );
    if (!_previousProbeCurrent(source, scope) ||
        _previousReadingVariant != previous)
      return;
    if (artifact == null) {
      _previousCopyAvailable = false;
      _previousReadingVariant = null;
      error = 'Previous reading copy is no longer available. Your saved notes have not been removed.';
      notifyListeners();
      return;
    }
    final raw = repository.getBookForOwner(source.book.id, owner);
    if (raw == null) return;
    ReaderPosition? initial;
    if (owner == null) {
      initial = positionForRepresentation(
        raw.position,
        nativePdfEpubVariant,
        sourceVariant: raw.position?.representation ?? 'pdf',
      );
    } else {
      for (final row in _ownerRows) {
        if (row.localBook?.id != raw.id) continue;
        initial =
            row.localEditionPosition(nativePdfEpubVariant) ??
            row.positionFor(nativePdfEpubVariant);
        break;
      }
    }
    if (initial == null) {
      initial = positionForRepresentation(
        source.position,
        nativePdfEpubVariant,
        sourceVariant: activeVariant ?? 'pdf',
      );
    }
    _lastUserPosition = initial;
    v6RemoteSupersedesLocalPage = null;
    _conversionFallback = null;
    _markViewOverride = null;
    _installSession(
      raw,
      nativePdfEpubVariant,
      initial,
      scope,
      owner,
      _activeLocalOnly,
    );
    acceptConverted(session!, artifact);
  }

  void acceptConverted(ReaderSession source, ConvertedPdfArtifact artifact) {
    if (_disposed ||
        !identical(session, source) ||
        activeVariant != nativePdfEpubVariant ||
        artifact.sourceId != source.book.id ||
        artifact.revision != nativePdfEpubRevision ||
        !artifact.file.existsSync() ||
        artifact.bytes < 1)
      return;
    convertedPdf = artifact;
    _conversionFallback = null;
    source.setError(null);
    notifyListeners();
  }

  void conversionFallback(ReaderSession source, String reason) {
    if (_disposed ||
        !identical(session, source) ||
        activeVariant != nativePdfEpubVariant)
      return;
    _closeReader();
    error = 'EPUB conversion stopped. Reopen the book to retry.';
    notifyListeners();
  }

  Future<void> reportRendererPosition(
    ReaderSession source,
    String variant,
    ReaderPosition p,
    bool moved,
  ) async {
    if (_disposed || !identical(session, source) || activeVariant != variant)
      return;
    if (variant == nativePdfEpubVariant &&
        convertedPdf != null &&
        p.cfi?.startsWith('epubcfi(') == true) {
      _readingCopyReady = true;
    }
    await source.setPosition(
      positionForRepresentation(p, variant, sourceVariant: variant),
      persist: moved,
    );
  }

  Future<void> exportReadingCopy(String id) async {
    if (!Platform.isWindows || account.transitioning || account.blocked || loading) return;
    final scope = account.scope, owner = _owner, ownerScope = v6OwnerScope;
    try {
      NativeBook? local;
      ReaderPosition? remote;
      if (owner == null) {
        local = repository.getBookForOwner(id, null);
      } else {
        for (final row in _ownerRows) {
          if (row.rowId != id) continue;
          local = row.localBook;
          remote = row.pdfSourcePosition;
          break;
        }
      }
      final raw = local;
      if (raw == null || raw.format != BookFormat.pdf) throw StateError('Download the original first.');
      var position = remote ?? raw.position;
      final edition = enabledPdfProgressiveEdition(await _variantForBook(raw));
      if (edition != null && _scopeCurrent(scope)) {
        final dir = pdfV6CacheDirectory(root:root, ownerScope:ownerScope,rawId:raw.id,edition:edition);
        final v = await LocalJson(File(p.join(dir.path,'reader-position-v1.json'))).read();
        if (v['sourceId']==raw.id && v['sourceBytes']==raw.bytes &&
            v['ownerDigest']==sha256.convert(utf8.encode(ownerScope)).toString() &&
            v['revision']==edition.revision && v['position'] is Map<String,dynamic>) {
          position = ReaderPosition.fromJson(v['position']);
        }
      }
      if (!_scopeCurrent(scope)) return;
      if (book?.id==raw.id && session?.position.page!=null) position=session!.position;
      final page=position?.page??1;
      final total=position?.pageCount??0;
      final suffix='.luma-p$page-of-$total-${raw.id.substring(0,12)}.pdf';
      final dest=await getSaveLocation(suggestedName:'${p.basenameWithoutExtension(raw.name)}$suffix');
      if (dest==null || !_scopeCurrent(scope)) return;
      if (!dest.path.endsWith(suffix)) throw StateError('Keep the page suffix in the file name.');
      final file=File(dest.path);
      await file.create(exclusive:true);
      try {
        await File(raw.localPath).openRead().pipe(file.openWrite());
      } catch (_) {
        await file.delete();
        rethrow;
      }
    } catch (_) {
      if (_scopeCurrent(scope)) {
        error='Could not export. Download the PDF first and save with the suggested filename in an empty location.';
        notifyListeners();
      }
    }
  }

  Future<void> deleteBook(String id) async {
    if (account.transitioning || account.blocked || loading) return;
    final scope = account.scope, owner = _owner;
    final cache = conversionCacheRoot, ownerScope = v6OwnerScope;
    String? remoteKey;
    String? raw = id;
    if (owner != null) {
      raw = null;
      for (final row in _ownerRows) {
        if (row.rowId == id) {
          raw = row.localBook?.id;
          remoteKey = row.remote?.key ?? row.binding?.key;
          break;
        }
      }
      if (raw == null && remoteKey == null) return;
    }
    final local = raw == null ? null : repository.getBookForOwner(raw, owner);
    if (local == null && remoteKey == null) return;
    loading = true;
    try {
      ReaderPosition? last;
      if (local != null && book?.id == local.id) {
        last = _lastUserPosition;
        _closeReader();
        notifyListeners();
        // Detach PDF readers before trying to unlink their open Windows files.
        await WidgetsBinding.instance.endOfFrame;
      }
      if (!_scopeCurrent(scope)) return;
      await repository.removeBook(
        raw ?? id,
        ownerId: owner,
        remoteKey: remoteKey,
        lastPosition: last,
      );
      if (_scopeCurrent(scope)) {
        _covers.remove(raw);
        _coverRequests.remove(raw);
        error = null;
        notifyListeners();
      }
      if (local == null) return;
      if (!repository.hasMembership(local.id))
        await coverProvider.forget(local.id);
      if (local.format == BookFormat.pdf) {
        await PdfV6ReceiptStore.forgetCopies(root, ownerScope, local.id);
        final stem = p.join(
          cache.path,
          'derived-pdf-v1',
          '${local.id}-$nativePdfEpubRevision',
        );
        for (final ext in ['epub', 'json']) {
          final f = File('$stem.$ext');
          if (await f.exists()) await f.delete();
        }
      }
    } catch (_) {
      if (_scopeCurrent(scope))
        error =
            local != null && repository.getBookForOwner(local.id, owner) == null
            ? 'Removed from the library, but some local files could not be cleared.'
            : 'Could not remove this book.';
    } finally {
      loading = false;
      if (!_disposed) notifyListeners();
    }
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
      pageTurnSound: a.pageTurnSound,
    );
  }

  void setAppearance(LumaAppearance v) {
    if (!appearanceReady || account.transitioning || account.blocked) return;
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
      pageTurnSound: v.pageTurnSound,
      pdfZoom: appearance.pdfZoom,
    );
    _persistAppearance();
  }

  void setHighlight(Color chosen, {Color? custom}) {
    if (!appearanceReady || account.transitioning || account.blocked) return;
    appearance = appearance.copyWith(
      highlight: chosen.withAlpha(255),
      customHighlight: custom?.withAlpha(255),
    );
    _persistAppearance();
  }

  void _persistAppearance() {
    notifyListeners();
    final next = appearance, owner = account.appearance, scope = account.scope;
    if (owner != null && account.signedIn) {
      _appearancePending++;
      unawaited(
        owner
            .setAppearance(next)
            .then((_) {
              if (_scopeCurrent(scope)) account.engine?.changed();
            })
            .catchError((Object _) {
              if (_scopeCurrent(scope))
                error = 'Unable to save account appearance; try again.';
            })
            .whenComplete(() {
              if (_scopeCurrent(scope)) {
                _appearancePending--;
                _accountChanged();
              }
            }),
      );
      return;
    }
    _guestAppearance = next;
    unawaited(
      preferences
          .write({...next.toJson(), 'pdfMode': _guestPdfMode.name})
          .catchError((Object _) {
            if (_scopeCurrent(scope)) {
              error = 'Unable to save appearance.';
              notifyListeners();
            }
          }),
    );
  }

  /// Explicit passage action may switch a PDF representation. Never move a
  /// saved CFI onto Original or a PDF rectangle into a reflowed edition.
  bool canOpenMarkEdition(ReaderSession source, String scope, String variant) {
    return _scopeCurrent(scope) &&
        identical(session, source) &&
        source.marks?.isActive == true &&
        source.book.format == BookFormat.pdf &&
        variant != activeVariant &&
        (variant == nativePdfEpubVariant ||
            enabledPdfProgressiveEdition(variant) != null);
  }

  Future<bool> openMarkEdition(
    ReaderSession source,
    String scope,
    MarkTarget target,
  ) async {
    if (!canOpenMarkEdition(source, scope, target.variant) ||
        source.marks?.bookRows.any((m) => m.target.matches(target)) != true)
      return false;
    final raw = source.book;
    ConvertedPdfArtifact? cached;
    try {
      if (target.variant == nativePdfEpubVariant) {
        // Validate the existing exact edition, but never silently regenerate it
        // when the historical mark's EPUB bytes are missing or corrupt.
        final job = await PdfConversionJob.prepare(
          raw,
          conversionCacheRoot,
          existingOnly: true,
        );
        cached = job.cached;
        await job.cancel();
        if (cached == null) return false;
      } else {
        final edition = enabledPdfProgressiveEdition(target.variant);
        if (edition != null) {
          if (!await _validateProgressiveReadingCopy(raw, edition))
            return false;
        } else {
          await nativePdfConversionId(File(raw.localPath), raw.id, raw.bytes);
        }
      }
    } catch (_) {
      return false;
    }
    if (!canOpenMarkEdition(source, scope, target.variant)) return false;
    _switchVariant(target.variant);
    final opened = session;
    if (opened == null ||
        identical(opened, source) ||
        opened.book.id != raw.id ||
        activeVariant != target.variant)
      return false;
    // Passage navigation changes only this view, not the owner's/guest's
    // preference for later books. Only the explicit appearance control writes
    // the default to its existing preference store.
    _markViewOverride = target.variant == 'pdf'
        ? LumaPdfMode.original
        : LumaPdfMode.automatic;
    if (cached != null)
      acceptConverted(opened, cached);
    else
      notifyListeners();
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    bool current() =>
        _scopeCurrent(scope) &&
        identical(session, opened) &&
        activeVariant == target.variant &&
        opened.marks?.isActive == true;
    while (DateTime.now().isBefore(deadline) && current()) {
      final marks = opened.marks!;
      if (opened.error != null || marks.error != null) break;
      final reveal = marks.reveal;
      if (marks.ready && opened.canNavigate && reveal != null) {
        bool ok = false;
        try {
          if (marks.rows.any((m) => m.target.matches(target)))
            ok = await reveal(target);
        } catch (_) {}
        if (!current()) return false;
        if (ok) return true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    if (current()) {
      error = 'This saved passage could not be opened. The annotation remains saved.';
      notifyListeners();
    }
    return false;
  }

  bool _canGoPrevious(ReaderSession? s) {
    if (s == null || !s.canNavigate) return false;
    if (s.hasEpubNavigation) return s.canGoPrevious == true;
    final pos = s.position;
    if (enabledPdfProgressiveEdition(activeVariant) != null) return _v6CanPrev;
    if (activeVariant == 'pdf' && pos.page != null && pos.pageCount != null)
      return pos.page! > 1;
    return pos.fraction > 0;
  }

  bool _canGoNext(ReaderSession? s) {
    if (s == null || !s.canNavigate) return false;
    if (s.hasEpubNavigation) return s.canGoNext == true;
    final pos = s.position;
    if (enabledPdfProgressiveEdition(activeVariant) != null) return _v6CanNext;
    if (activeVariant == 'pdf' && pos.page != null && pos.pageCount != null)
      return pos.page! < pos.pageCount!;
    return pos.fraction < 1;
  }

  Future<void> previous() async {
    final s = session, scope = account.scope;
    if (!_scopeCurrent(scope) || !_canGoPrevious(s)) return;
    await s!.previous();
  }

  Future<void> next() async {
    final s = session, scope = account.scope;
    if (!_scopeCurrent(scope) || !_canGoNext(s)) return;
    await s!.next();
  }

  Future<void> seek(double f) async {
    if (!_scopeCurrent(account.scope) || !f.isFinite) return;
    await session?.seek(f);
  }

  Future<LumaPagePreview?> previewEpub(int value) async {
    final s = session, scope = account.scope;
    if (s == null || !_scopeCurrent(scope)) return null;
    final preview = await s.previewEpub(value);
    return _scopeCurrent(scope) && identical(session, s) ? preview : null;
  }

  Future<bool> gotoEpub(int value) async {
    final s = session, scope = account.scope;
    if (s == null || !_scopeCurrent(scope)) return false;
    final accepted = await s.gotoEpub(value);
    return accepted && _scopeCurrent(scope) && identical(session, s);
  }

  LumaUiSnapshot snapshot() {
    final s = session, b = book, pos = s?.position;
    final pdf = b?.format == BookFormat.pdf,
        epub = b?.format == BookFormat.epub;
    final nav = s?.canNavigate == true;
    final originalPdf = nav && pdf && activeVariant == 'pdf';
    return LumaUiSnapshot(
      paperTurnStyle: _paperTurnStyle,
      preparingReadingCopy:
          pdf &&
          s != null &&
          !_readingCopyReady &&
          (enabledPdfProgressiveEdition(activeVariant) != null ||
              activeVariant == nativePdfEpubVariant),
      canUseImprovedReadingCopy:
          _scopeCurrent(account.scope) && _improvedVariant != null,
      canOpenPreviousReadingCopy:
          (enabledPdfProgressiveEdition(activeVariant) != null ||
              activeVariant == 'pdf' && _conversionFallback != null) &&
          _previousCopyAvailable,
      books: (account.transitioning || account.blocked) && !account.signedIn
          ? const []
          : account.signedIn
          ? _ownerRows.map((row) {
              final local = row.localBook,
                  pos = row.positionFor(_variantFor(row.format));
              return LumaBookTile(
                id: row.rowId,
                title: local?.title ?? p.basenameWithoutExtension(row.name),
                fileName: row.name,
                format: row.format.name,
                cover: local == null ? null : _covers[local.id],
                progress: pos?.fraction,
                lastRead: row.lastPositionAt == 0
                    ? null
                    : DateTime.fromMillisecondsSinceEpoch(row.lastPositionAt),
                sizeLabel: row.hasLocalFile
                    ? '${lumaShortBookBytes(row.bytes)}${row.localOnly ? ' · Local only' : ''}'
                    : 'Add file on this device',
              );
            }).toList()
          : repository.books
                .map(
                  (item) => LumaBookTile(
                    id: item.id,
                    title: item.title,
                    fileName: item.name,
                    format: item.format.name,
                    cover: _covers[item.id],
                    progress: item.position?.fraction,
                    lastRead: item.openedAt,
                    sizeLabel: lumaShortBookBytes(item.bytes),
                  ),
                )
                .toList(),
      selectedBookId: _selectedRow,
      accountScope: _uiAccountScope,
      readerScope: s,
      title: b?.title,
      format:
          (convertedPdf != null && activeVariant == nativePdfEpubVariant) ||
              (enabledPdfProgressiveEdition(activeVariant) != null &&
                  _v6DisplayedReady > 0)
          ? 'epub'
          : b?.format.name ?? '',
      loading: loading,
      error: error ?? s?.error,
      readerNotice: _conversionFallback,
      progress: nav ? pos?.fraction : null,
      epubLocation: nav ? s?.epubLocation : null,
      originalPdfPage: originalPdf ? pos?.page : null,
      originalPdfPageCount: originalPdf ? pos?.pageCount : null,
      positionLabel:
          enabledPdfProgressiveEdition(activeVariant) != null &&
              pos?.page != null
          ? 'Source page ${pos!.page} / ${pos.pageCount ?? _v6DisplayedTotal}'
          : pdf && activeVariant == 'pdf' && pos?.page != null
          ? 'Page ${pos!.page}${pos.pageCount != null ? ' / ${pos.pageCount}' : ''}'
          : (pos?.chapter ??
                (nav ? '${((pos?.fraction ?? 0) * 100).round()}%' : '')),
      hasReaderSelection: s?.selection.trim().isNotEmpty == true,
      canPrev: _canGoPrevious(s),
      canNext: _canGoNext(s),
      visual: visual,
      highlightColor: appearance.highlight,
      customHighlightColor: appearance.customHighlight,
      pdfZoom: appearance.pdfZoom,
      capabilities: LumaUiCapabilities(
        importBook: initialized && !account.transitioning && !account.blocked,
        deleteBook: initialized && !account.transitioning && !account.blocked,
        dictionary:
            dictionaryReady && !account.transitioning && !account.blocked,
        appearance:
            appearanceReady && !account.transitioning && !account.blocked,
        typography:
            epub ||
            (pdf &&
                (activeVariant == nativePdfEpubVariant &&
                        convertedPdf != null ||
                    enabledPdfProgressiveEdition(activeVariant) != null &&
                        _v6DisplayedReady > 0)),
        pdfReflow: false,
        pageTurnEffects:
            epub ||
            (pdf &&
                (activeVariant == nativePdfEpubVariant &&
                        convertedPdf != null ||
                    enabledPdfProgressiveEdition(activeVariant) != null &&
                        _v6DisplayedReady > 0)),
        seek: nav,
        pdfOriginal: false,
        pdfZoom: false,
        highlights:
            appearanceReady &&
            !account.transitioning &&
            !account.blocked &&
            s?.marks != null,
        ink: false,
        notes:
            nav &&
            s?.marks != null &&
            !account.transitioning &&
            !account.blocked,
      ),
      pdfMode: _markViewOverride ?? pdfMode,
      accountView: _accountView,
      signedIn: account.auth.session != null,
      syncStatus: _accountView.statusMessage,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    inlineLookup?.dispose();
    inlineLookup = null;
    account.removeListener(_accountChanged);
    account.dispose();
    session?.removeListener(notifyListeners);
    session?.dispose();
    super.dispose();
  }
}
