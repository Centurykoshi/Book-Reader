import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;

import 'book.dart';

class _DigestResult implements Sink<Digest> {
  late final Digest value;
  @override
  void add(Digest digest) {
    value = digest;
  }

  @override
  void close() {}
}

/// Single-process serialized local library. Original bytes never leave the device.
class LibraryRepository {
  final Directory root;
  LibraryRepository(this.root);
  Directory get _books => Directory(p.join(root.path, 'books'));
  File get _manifest => File(p.join(root.path, 'library-v1.json'));
  File get _backup => File('${_manifest.path}.previous');
  // Guest scope and verified account scopes share content-addressed bytes,
  // but never membership or per-scope title/position metadata.
  static const _guest = 'guest';
  final Map<String, Map<String, NativeBook>> _scopes = {};
  // Removed books have no inventory row. Scope and exact source digest
  // identify a bookmark even if the original is renamed before reimport.
  Map<String, ReaderPosition> _resume = {};
  Set<String> _hidden = {};
  final _sorted = <String, List<NativeBook>>{};
  bool hasMembership(String id) =>
      _scopes.values.any((rows) => rows.containsKey(id));
  bool Function(String) hiddenRemoteFor(String ownerId) {
    final scope = _scope(ownerId);
    return (key) => _hidden.contains('$scope/$key');
  }

  Future<void> _tail = Future.value();
  bool _loaded = false;

  static String _scope(String? ownerId) {
    if (ownerId == null) return _guest;
    if (ownerId.isEmpty ||
        ownerId.length > 512 ||
        ownerId.runes.any((c) => c < 32)) {
      throw const FormatException('Invalid verified library owner');
    }
    return sha256.convert(utf8.encode(ownerId)).toString();
  }

  static bool _validScope(String key) =>
      key == _guest || RegExp(r'^[0-9a-f]{64}$').hasMatch(key);
  Map<String, NativeBook> _rows(String scope) =>
      _scopes[scope] ?? const <String, NativeBook>{};
  Map<String, Map<String, NativeBook>> _replace(
    String scope,
    Map<String, NativeBook> rows,
  ) => {..._scopes, scope: rows};

  List<NativeBook> booksForOwner(String? ownerId) {
    final scope = _scope(ownerId);
    return _sorted.putIfAbsent(
      scope,
      () => List.unmodifiable(
        _rows(scope).values.toList()..sort(
          (a, b) =>
              (b.openedAt ?? b.addedAt).compareTo(a.openedAt ?? a.addedAt),
        ),
      ),
    );
  }

  List<NativeBook> get guestBooks => booksForOwner(null);

  /// The original unscoped API remains guest-only (never a shared inventory).
  List<NativeBook> get books => guestBooks;
  NativeBook? getBookForOwner(String id, String? ownerId) =>
      _rows(_scope(ownerId))[id];
  NativeBook? getBook(String id) => getBookForOwner(id, null);
  Future<T> _serial<T>(Future<T> Function() operation) {
    final task = _tail.then((_) => operation());
    _tail = task.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return task;
  }

  Future<void> _read(File local) async {
    final value = jsonDecode(await local.readAsString());
    if (value is! Map) throw const FormatException('Invalid library metadata');
    final scopes = <String, Map<String, NativeBook>>{};
    final identities = <String, NativeBook>{};
    void addScope(String scope, Object? books) {
      if (!_validScope(scope) || scopes.containsKey(scope) || books is! List)
        throw const FormatException('Invalid library scope');
      final rows = <String, NativeBook>{};
      for (final item in books) {
        final book = NativeBook.fromJson(
          Map<String, dynamic>.from(item),
          _books.path,
        );
        if (rows.containsKey(book.id))
          throw const FormatException('Duplicate identity in library scope');
        final existing = identities[book.id];
        if (existing != null &&
            (existing.format != book.format || existing.bytes != book.bytes))
          throw const FormatException('Conflicting shared content identity');
        identities[book.id] = book;
        rows[book.id] = book;
      }
      scopes[scope] = rows;
    }

    if (value['version'] == 1) {
      // Existing offline-only releases had no account membership. Preserve
      // every row/byte as guest, without assigning it to any signed-in owner.
      addScope(_guest, value['books']);
    } else if (value['version'] == 2 && value['scopes'] is List) {
      for (final entry in value['scopes'] as List) {
        if (entry is! Map ||
            entry['scope'] is! String ||
            entry.keys.any((k) => k != 'scope' && k != 'books'))
          throw const FormatException('Invalid library scope');
        addScope(entry['scope'] as String, entry['books']);
      }
    } else {
      throw const FormatException('Invalid library metadata');
    }
    final resume = <String, ReaderPosition>{};
    final saved = value['resume'];
    if (saved is Map) {
      for (final entry in saved.entries) {
        if (entry.value is! Map ||
            !RegExp(r'^(guest|[a-f0-9]{64})/[a-f0-9]{64}$').hasMatch(entry.key))
          continue;
        resume[entry.key] = ReaderPosition.fromJson(
          Map<String, dynamic>.from(entry.value),
        );
      }
    }
    _resume = resume;
    _hidden =
        (value['hidden'] is List
                ? (value['hidden'] as List).whereType<String>()
                : const <String>[])
            .toSet();
    _sorted.clear();
    _scopes
      ..clear()
      ..addAll(scopes);
  }

  Future<void> initialize() => _serial(() async {
    if (_loaded) return;
    await _books.create(recursive: true);
    if (await _manifest.exists()) {
      try {
        await _read(_manifest);
      } catch (_) {
        if (!await _backup.exists()) rethrow;
        await _read(_backup);
        await _manifest.rename(
          '${_manifest.path}.corrupt-${DateTime.now().microsecondsSinceEpoch}',
        );
        await _backup.copy(_manifest.path);
      }
    } else if (await _backup.exists()) {
      await _read(_backup);
    }
    _loaded = true;
  });
  void _requireLoaded() {
    if (!_loaded) throw StateError('Library is not initialized');
  }

  Future<void> _save(
    Map<String, Map<String, NativeBook>> scopes, {
    Map<String, ReaderPosition>? resume,
    Set<String>? hidden,
  }) async {
    final tmp = File('${_manifest.path}.new');
    await tmp.writeAsString(
      jsonEncode({
        'version': 2,
        if ((resume ?? _resume).isNotEmpty)
          'resume': (resume ?? _resume).map(
            (k, v) => MapEntry(k, v.toJson()..remove('chapter')),
          ),
        if ((hidden ?? _hidden).isNotEmpty)
          'hidden': (hidden ?? _hidden).toList(),
        'scopes': [
          for (final e in scopes.entries)
            {
              'scope': e.key,
              'books': e.value.values.map((b) => b.toJson()).toList(),
            },
        ],
      }),
      flush: true,
    );
    // One atomic manifest records both the membership and that scope's
    // metadata. Existing backup/rename recovery remains unchanged.
    if (await _manifest.exists()) {
      if (await _backup.exists()) await _backup.delete();
      await _manifest.rename(_backup.path);
    }
    try {
      await tmp.rename(_manifest.path);
    } catch (_) {
      if (!await _manifest.exists() && await _backup.exists())
        await _backup.copy(_manifest.path);
      rethrow;
    }
    _resume = resume ?? _resume;
    _hidden = hidden ?? _hidden;
    _sorted.removeWhere((key, _) => !identical(scopes[key], _scopes[key]));
    _scopes
      ..clear()
      ..addAll(scopes);
  }

  static const categories = [
    XTypeGroup(
      label: 'Books',
      extensions: ['pdf', 'epub'],
      mimeTypes: ['application/pdf', 'application/epub+zip'],
    ),
  ];
  Future<XFile?> pick() => openFile(acceptedTypeGroups: categories);
  Future<BookFormat> _format(File f, String name) async {
    final ext = p.extension(name).toLowerCase();
    final a = await f.open();
    try {
      final head = await a.read(8);
      if (ext == '.pdf' &&
          head.length >= 5 &&
          ascii.decode(head.take(5).toList(), allowInvalid: true) == '%PDF-') {
        final length = await a.length();
        if (length < 64)
          throw const FormatException('This PDF appears incomplete.');
        final n = length < 65536 ? length : 65536;
        await a.setPosition(length - n);
        final tail = latin1.decode(await a.read(n));
        if (!tail.contains('%%EOF'))
          throw const FormatException('This PDF appears incomplete.');
        return BookFormat.pdf;
      }
      if (ext == '.epub' &&
          head.length >= 4 &&
          head[0] == 0x50 &&
          head[1] == 0x4b &&
          head[2] == 3 &&
          head[3] == 4) {
        await _validateEpub(a);
        return BookFormat.epub;
      }
      throw const FormatException('Select a valid PDF or EPUB file.');
    } finally {
      await a.close();
    }
  }

  /// Standards-compliant EPUB container preflight; bounded reads, no archive extraction.
  static Future<void> _validateEpub(RandomAccessFile a) async {
    const bad = FormatException(
      'This file is not a standard unencrypted EPUB container.',
    );
    await a.setPosition(0);
    final first = await a.read(30);
    if (first.length != 30) throw bad;
    final h = ByteData.sublistView(first);
    final flags = h.getUint16(6, Endian.little),
        method = h.getUint16(8, Endian.little);
    final size = h.getUint32(18, Endian.little),
        nameLength = h.getUint16(26, Endian.little),
        extraLength = h.getUint16(28, Endian.little);
    if ((flags & 9) != 0 ||
        method != 0 ||
        size != 20 ||
        nameLength != 8 ||
        extraLength != 0)
      throw bad;
    final name = await a.read(8), mime = await a.read(20);
    if (ascii.decode(name, allowInvalid: true) != 'mimetype' ||
        ascii.decode(mime, allowInvalid: true) != 'application/epub+zip')
      throw bad;
    final len = await a.length();
    final tailLength = len < 65557 ? len : 65557;
    await a.setPosition(len - tailLength);
    final tail = await a.read(tailLength);
    int e = -1;
    final bytes = ByteData.sublistView(tail);
    for (int i = tail.length - 22; i >= 0; i--) {
      if (bytes.getUint32(i, Endian.little) == 0x06054b50 &&
          i + 22 + bytes.getUint16(i + 20, Endian.little) == tail.length) {
        e = i;
        break;
      }
    }
    if (e < 0 ||
        bytes.getUint16(e + 4, Endian.little) != 0 ||
        bytes.getUint16(e + 6, Endian.little) != 0)
      throw bad;
    final count = bytes.getUint16(e + 10, Endian.little),
        directorySize = bytes.getUint32(e + 12, Endian.little),
        offset = bytes.getUint32(e + 16, Endian.little);
    if (count == 0 ||
        count == 0xffff ||
        directorySize > 8 * 1024 * 1024 ||
        offset + directorySize > len - tailLength + e)
      throw bad;
    await a.setPosition(offset);
    final central = await a.read(directorySize);
    if (central.length != directorySize) throw bad;
    final c = ByteData.sublistView(central);
    int j = 0;
    bool container = false;
    for (int index = 0; index < count; index++) {
      if (j + 46 > central.length ||
          c.getUint32(j, Endian.little) != 0x02014b50)
        throw bad;
      if ((c.getUint16(j + 8, Endian.little) & 1) != 0) throw bad;
      final n = c.getUint16(j + 28, Endian.little),
          ex = c.getUint16(j + 30, Endian.little),
          comment = c.getUint16(j + 32, Endian.little);
      final end = j + 46 + n + ex + comment;
      if (end > central.length) throw bad;
      final entry = utf8.decode(
        central.sublist(j + 46, j + 46 + n),
        allowMalformed: true,
      );
      if (entry == 'META-INF/container.xml') container = true;
      j = end;
    }
    if (!container) throw bad;
  }

  /// Returns the original library identity on rename or matching re-import.
  Future<NativeBook> importFile(
    XFile selected, {
    String? reconnectId,
    String? ownerId,
  }) => _serial(() async {
    _requireLoaded();
    final scope = _scope(ownerId);
    final rows = _rows(scope);
    final tempDir = await root.createTemp('import-');
    final tmp = File(p.join(tempDir.path, 'book'));
    try {
      // Hash during the backpressured copy instead of rereading the whole
      // temporary file. Still verify any existing destination independently.
      final result = _DigestResult();
      final hash = sha256.startChunkedConversion(result);
      var copied = 0;
      final sink = tmp.openWrite();
      try {
        await sink.addStream(
          selected.openRead().map((chunk) {
            hash.add(chunk);
            copied += chunk.length;
            return chunk;
          }),
        );
        hash.close();
        await sink.flush();
      } finally {
        await sink.close();
      }
      final bytes = await tmp.length();
      final format = await _format(tmp, selected.name);
      if (bytes != copied) throw const FileSystemException('Incomplete import');
      final digest = result.value.toString();
      if (reconnectId != null && reconnectId != digest)
        throw const FormatException(
          'This file is not the same book. Select the original edition.',
        );
      final prior = rows[digest];
      for (final member in _scopes.values) {
        final other = member[digest];
        if (other != null && (other.format != format || other.bytes != bytes))
          throw const FormatException('Conflicting shared book identity.');
      }
      if (prior != null && prior.format != format)
        throw const FormatException('The original book format differs.');
      final name = p.basename(selected.name);
      final destination = File(p.join(_books.path, '$digest.${format.name}'));
      if (await destination.exists()) {
        final existing = (await sha256.bind(destination.openRead()).first)
            .toString();
        if (existing != digest)
          throw StateError(
            'The saved book file is damaged. No existing files were overwritten.',
          );
      } else {
        await tmp.rename(destination.path);
      }
      final marker = RegExp(r'\.luma-p([1-9][0-9]{0,3})-of-([0-9]{1,4})-([a-f0-9]{12})\.pdf$').firstMatch(name);
      ReaderPosition? portable;
      if (format == BookFormat.pdf && marker != null && digest.startsWith(marker[3]!)) {
        final page=int.parse(marker[1]!), total=int.parse(marker[2]!);
        if (page<=8000 && (total==0 || page<=total && total<=8000)) {
          portable=ReaderPosition(representation:'pdf',page:page,pageCount:total==0?null:total,
              fraction:total==0?0:total==1?1:(page-1)/(total-1));
        }
      }
      if (prior != null) {
        if (portable == null) return prior;
        final updated=prior.copyWith(position:portable);
        await _save(_replace(scope,{...rows,digest:updated}));
        return updated;
      }
      final book = NativeBook(
        id: digest,
        name: name,
        title: portable == null ? p.basenameWithoutExtension(name) : name.substring(0,marker!.start),
        localPath: destination.path,
        format: format,
        bytes: bytes,
        addedAt: DateTime.now().toUtc(),
        position: portable ?? _resume['$scope/$digest'],
      );
      await _save(
        _replace(scope, {...rows, digest: book}),
        resume: {..._resume}..remove('$scope/$digest'),
      );
      return book;
    } finally {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    }
  });

  /// Explicitly link a guest book after the user chose it. Its metadata is
  /// copied only into the specified verified owner; reading position stays
  /// independent. Existing owner data is never overwritten.
  Future<NativeBook> linkGuestBookToOwner(String id, String ownerId) => _serial(
    () async {
      _requireLoaded();
      final scope = _scope(ownerId);
      final rows = _rows(scope);
      final guest = _rows(_guest)[id];
      if (guest == null) throw StateError('Book is not in the guest library.');
      final local = File(guest.localPath);
      if (!await local.exists() ||
          await local.length() != guest.bytes ||
          (await sha256.bind(local.openRead()).first).toString() != guest.id)
        throw const FileSystemException('Guest book missing or damaged.');
      final existing = rows[id];
      if (existing != null) return existing;
      final linked = NativeBook(
        id: guest.id,
        name: guest.name,
        title: guest.title,
        localPath: guest.localPath,
        format: guest.format,
        bytes: guest.bytes,
        addedAt: DateTime.now().toUtc(),
        position: _resume['$scope/$id'],
      );
      await _save(
        _replace(scope, {...rows, id: linked}),
        resume: {..._resume}..remove('$scope/$id'),
      );
      return linked;
    },
  );

  Future<NativeBook> openBook(String id, {String? ownerId}) =>
      _serial(() async {
        _requireLoaded();
        final scope = _scope(ownerId), rows = _rows(scope);
        final book = rows[id];
        if (book == null) throw StateError('Book is not in your library.');
        if (!await File(book.localPath).exists())
          throw const FileSystemException(
            'Local file missing. Reconnect the same book.',
          );
        final changed = book.copyWith(openedAt: DateTime.now().toUtc());
        await _save(_replace(scope, {...rows, id: changed}));
        return changed;
      });
  Future<void> savePosition(String id, ReaderPosition pos, {String? ownerId}) =>
      _serial(() async {
        _requireLoaded();
        final scope = _scope(ownerId), rows = _rows(scope);
        final book = rows[id];
        if (book != null)
          await _save(
            _replace(scope, {...rows, id: book.copyWith(position: pos)}),
          );
      });

  /// Remove only this caller's confirmed membership. Content bytes remain
  /// until the last guest/owner membership is gone; selected originals are
  /// never deleted.
  Future<void> removeBook(
    String id, {
    String? ownerId,
    String? remoteKey,
    ReaderPosition? lastPosition,
  }) => _serial(() async {
    _requireLoaded();
    final scope = _scope(ownerId), rows = _rows(scope);
    final book = rows[id];
    if (book == null && (ownerId == null || remoteKey == null)) return;
    final remaining = Map<String, NativeBook>.from(rows)..remove(id);
    final resume = {..._resume};
    final hidden = {..._hidden};
    if (ownerId != null && remoteKey != null) hidden.add('$scope/$remoteKey');
    final pos = lastPosition ?? book?.position;
    if (book != null && pos != null) resume['$scope/$id'] = pos;
    await _save(_replace(scope, remaining), resume: resume, hidden: hidden);
    // Recovery must not resurrect a removed title or its previous filename.
    if (await _backup.exists()) await _backup.delete();
    await _manifest.copy(_backup.path);
    if (book == null || hasMembership(id)) return;
    final local = File(book.localPath);
    if (await local.exists()) await local.delete();
  });
}
