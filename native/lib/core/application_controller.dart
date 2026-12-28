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
import 'vocabulary.dart';
import 'sync/account.dart';
import 'sync/engine.dart';
import 'sync/shelf_binding.dart';

class NativeReaderController extends ChangeNotifier {
  final LibraryRepository repository;
  final LocalJson preferences;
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
       coverProvider = LocalCoverProvider(root),
       dictionary = NativeDictionary(
         LocalJson(File(p.join(root.path, 'vocabulary-v1.json'))),
       ) {
    account = NativeAccountSync(root, dictionary, auth: auth);
    _activeScope = account.scope;
    account.addListener(_accountChanged);
  }
  ReaderAppearance appearance = const ReaderAppearance();
  ReaderAppearance _guestAppearance = const ReaderAppearance();
  LumaPdfMode _guestPdfMode = LumaPdfMode.automatic;
  int _appearancePending = 0;
  String? activeVariant;
  ConvertedPdfArtifact? convertedPdf;
  int _v6DisplayedReady = 0;
  int _v6DisplayedTotal = 0;
  bool _v6CanPrev = false, _v6CanNext = false;
  ReaderPosition? _lastUserPosition;
  bool _activeLocalOnly = false;
  String? _conversionFallback;
  LumaPdfMode pdfMode = LumaPdfMode.automatic;
  LumaPdfMode? _markViewOverride;
  ReaderSession? session;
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
        pdfMode = saved['pdfMode'] == 'original'
            ? LumaPdfMode.original
            : LumaPdfMode.automatic;
        _guestAppearance = appearance;
        _guestPdfMode = pdfMode;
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
      pdfMode = account.signedIn
          ? (account.appearance?.mode == 'original'
                ? LumaPdfMode.original
                : LumaPdfMode.automatic)
          : (account.transitioning || account.blocked)
          ? LumaPdfMode.automatic
          : _guestPdfMode;
    } else if (account.signedIn &&
        account.appearance != null &&
        _appearancePending == 0) {
      appearance = account.appearance!.value;
      pdfMode = account.appearance!.mode == 'original'
          ? LumaPdfMode.original
          : LumaPdfMode.automatic;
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
    _conversionFallback = null;
  }

  List<OwnerShelfRow> get _ownerRows {
    final j = account.journal, shelf = account.shelf;
    if (j == null || shelf == null) return const [];
    return shelf.rows(
      repository.booksForOwner(j.ownerId),
      j,
      includeExplicitOwnerInventory: true,
    );
  }

  bool _scopeCurrent(String scope) =>
      !_disposed &&
      account.scope == scope &&
      !account.transitioning &&
      !account.blocked;
  String _variantFor(BookFormat format) => format == BookFormat.epub
      ? 'epub'
      : pdfMode == LumaPdfMode.original
      ? 'pdf'
      : nativePdfEpubVariant;

  String get v6OwnerScope => _owner == null
      ? 'guest'
      : sha256.convert(utf8.encode(_owner!)).toString();

  /// In the isolated preview only, automatic conversion selects v6 for a
  /// fresh supported PDF or a previously created v6 cache. Keep every
  /// existing v3 edition/position untouched. No silent re-conversion.
  String _variantForBook(NativeBook raw, {bool hasOwnerHistory = false}) {
    final legacy = _variantFor(raw.format);
    if (!nativePdfV6PreviewEnabled || legacy != nativePdfEpubVariant)
      return legacy;
    final cache = conversionCacheRoot;
    final oldStem = p.join(
      cache.path,
      'derived-pdf-v1',
      '${raw.id}-$nativePdfEpubRevision',
    );
    if (File('$oldStem.json').existsSync() ||
        File('$oldStem.epub').existsSync() ||
        raw.position?.representation == nativePdfEpubVariant)
      return legacy;
    final existingV6 = pdfV6CacheDirectory(
      root: root,
      ownerScope: v6OwnerScope,
      rawId: raw.id,
    ).existsSync();
    return existingV6 || (raw.position == null && !hasOwnerHistory)
        ? nativePdfV6Variant
        : legacy;
  }

  bool v6SessionCurrent(ReaderSession source, String scope) =>
      _scopeCurrent(scope) &&
      identical(session, source) &&
      activeVariant == nativePdfV6Variant;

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
        pos.representation != nativePdfV6Variant ||
        pos.page == null ||
        pos.page! < 1 ||
        pos.page! > _v6DisplayedReady ||
        pos.pageCount != _v6DisplayedTotal ||
        pos.cfi == null)
      return;
    // The separate v6 position sidecar owns progress during this unshipped
    // preview. Do not overwrite raw/v3 positions or sync an unverified variant.
    if (moved) _lastUserPosition = pos;
    await source.setPosition(pos, persist: false);
  }

  void v6Fallback(
    ReaderSession source,
    String scope,
    String reason,
    ReaderPosition? preservedAnchor,
  ) {
    if (!v6SessionCurrent(source, scope)) return;
    if (preservedAnchor?.representation == nativePdfV6Variant &&
        preservedAnchor!.page != null &&
        preservedAnchor.pageCount != null &&
        preservedAnchor.page! <= preservedAnchor.pageCount!) {
      unawaited(source.setPosition(preservedAnchor, persist: false));
    }
    _switchVariant('pdf');
    error = null;
    _conversionFallback = reason;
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

  void setPdfMode(LumaPdfMode mode) {
    if (account.transitioning || account.blocked) return;
    final hadMarkOverride = _markViewOverride != null;
    _markViewOverride = null;
    if (mode == pdfMode) {
      final current = book;
      if (current?.format == BookFormat.pdf &&
          activeVariant != _variantForBook(current!)) {
        _switchVariant(_variantForBook(current));
        notifyListeners();
      } else if (hadMarkOverride) {
        notifyListeners();
      }
      return;
    }
    pdfMode = mode;
    final current = book;
    if (current?.format == BookFormat.pdf) {
      final target = _variantForBook(current!);
      if (activeVariant != target) _switchVariant(target);
    }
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
    var target = _variantForBook(next);
    ReaderPosition? initial;
    bool localOnly = false;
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
      // A remote or local owner position is historical even if a
      // cross-variant lookup exposes only its portable fraction.
      final history =
          row.positionFor(nativePdfEpubVariant) ?? row.positionFor('pdf');
      target = _variantForBook(next, hasOwnerHistory: history != null);
      initial = target == nativePdfV6Variant ? null : row.positionFor(target);
      localOnly = row.localOnly;
    } else {
      final old = next.position;
      initial = target == nativePdfV6Variant
          ? null
          : positionForRepresentation(
              old,
              target,
              sourceVariant:
                  old?.representation ??
                  (next.format == BookFormat.epub ? 'epub' : 'pdf'),
            );
    }
    _closeReader();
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
    session?.removeListener(notifyListeners);
    session?.dispose();
    activeVariant = variant;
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
    unawaited(marks.reload());
  }

  void _switchVariant(String variant) {
    final raw = book;
    if (raw == null) return;
    final scope = account.scope, owner = _owner;
    if (!_scopeCurrent(scope)) return;
    _markViewOverride = null;
    final last = _lastUserPosition;
    final currentPosition = activeVariant == nativePdfV6Variant
        ? session?.position
        : last ?? session?.position;
    // Leaving v6 for the original can use the actual source page marker,
    // rather than guessing from partial EPUB length. Within-page CFI is
    // preserved independently in the v6 sidecar.
    final initial = variant == nativePdfV6Variant
        ? null
        : variant == 'pdf' &&
              activeVariant == nativePdfV6Variant &&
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
    _installSession(raw, variant, initial, scope, owner, _activeLocalOnly);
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
    _switchVariant('pdf');
    error = null;
    _conversionFallback = reason;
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
    await source.setPosition(
      positionForRepresentation(p, variant, sourceVariant: variant),
      persist: moved,
    );
  }

  Future<void> deleteBook(String id) async {
    if (account.transitioning || account.blocked) return;
    final scope = account.scope, owner = _owner;
    String? raw = id;
    if (owner != null) {
      raw = null;
      for (final row in _ownerRows) {
        if (row.rowId == id) {
          raw = row.localBook?.id;
          break;
        }
      }
      if (raw == null) {
        error = 'This synced title has no local copy to remove.';
        notifyListeners();
        return;
      }
    }
    try {
      if (book?.id == raw) _closeReader();
      await repository.removeBook(raw, ownerId: owner);
      if (!_scopeCurrent(scope)) return;
      _covers.remove(raw);
      _coverRequests.remove(raw);
      error = null;
    } catch (_) {
      if (_scopeCurrent(scope)) error = 'Could not remove this book.';
    }
    if (_scopeCurrent(scope)) notifyListeners();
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
        (variant == 'pdf' || variant == nativePdfEpubVariant);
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
        await nativePdfConversionId(File(raw.localPath), raw.id, raw.bytes);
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

  Future<void> previous() async => await session?.previous();
  Future<void> next() async => await session?.next();
  Future<void> seek(double f) async => await session?.seek(f);
  LumaUiSnapshot snapshot() {
    final s = session, b = book, pos = s?.position;
    final pdf = b?.format == BookFormat.pdf,
        epub = b?.format == BookFormat.epub;
    final nav = s?.canNavigate == true;
    final originalPdf = nav && pdf && activeVariant == 'pdf';
    return LumaUiSnapshot(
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
              (activeVariant == nativePdfV6Variant && _v6DisplayedReady > 0)
          ? 'epub'
          : b?.format.name ?? '',
      loading: loading,
      error: error ?? s?.error,
      readerNotice: _conversionFallback,
      progress: nav ? pos?.fraction : null,
      originalPdfPage: originalPdf ? pos?.page : null,
      originalPdfPageCount: originalPdf ? pos?.pageCount : null,
      positionLabel: activeVariant == nativePdfV6Variant && pos?.page != null
          ? 'Source page ${pos!.page} / ${pos.pageCount ?? _v6DisplayedTotal}'
          : pdf && activeVariant == 'pdf' && pos?.page != null
          ? 'Page ${pos!.page}${pos.pageCount != null ? ' / ${pos.pageCount}' : ''}'
          : (pos?.chapter ??
                (nav ? '${((pos?.fraction ?? 0) * 100).round()}%' : '')),
      canPrev:
          nav &&
          (activeVariant == nativePdfV6Variant
              ? _v6CanPrev
              : activeVariant == 'pdf' &&
                    pos?.page != null &&
                    pos?.pageCount != null
              ? pos!.page! > 1
              : (pos?.fraction ?? 0) > 0),
      canNext:
          nav &&
          (activeVariant == nativePdfV6Variant
              ? _v6CanNext
              : activeVariant == 'pdf' &&
                    pos?.page != null &&
                    pos?.pageCount != null
              ? pos!.page! < pos.pageCount!
              : (pos?.fraction ?? 0) < 1),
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
                    activeVariant == nativePdfV6Variant &&
                        _v6DisplayedReady > 0)),
        pdfReflow: pdf,
        pageTurnEffects:
            epub ||
            (pdf &&
                (activeVariant == nativePdfEpubVariant &&
                        convertedPdf != null ||
                    activeVariant == nativePdfV6Variant &&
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
    account.removeListener(_accountChanged);
    account.dispose();
    session?.removeListener(notifyListeners);
    session?.dispose();
    super.dispose();
  }
}
