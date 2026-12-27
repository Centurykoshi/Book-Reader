import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;

import 'book.dart';

/// Single-process serialized local library. Original bytes never leave the device.
class LibraryRepository {
  final Directory root;
  LibraryRepository(this.root);
  Directory get _books => Directory(p.join(root.path, 'books'));
  File get _manifest => File(p.join(root.path, 'library-v1.json'));
  File get _backup => File('${_manifest.path}.previous');
  final Map<String, NativeBook> _items = {};
  Future<void> _tail = Future.value();
  bool _loaded = false;
  List<NativeBook> get books => List.unmodifiable(
    _items.values.toList()..sort(
      (a, b) => (b.openedAt ?? b.addedAt).compareTo(a.openedAt ?? a.addedAt),
    ),
  );
  NativeBook? getBook(String id) => _items[id];
  Future<T> _serial<T>(Future<T> Function() operation) {
    final task = _tail.then((_) => operation());
    _tail = task.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return task;
  }

  Future<void> _read(File local) async {
    final value = jsonDecode(await local.readAsString());
    if (value is! Map || value['version'] != 1 || value['books'] is! List)
      throw FormatException('Invalid library metadata');
    final rows = <String, NativeBook>{};
    for (final item in value['books'] as List) {
      final book = NativeBook.fromJson(
        Map<String, dynamic>.from(item),
        _books.path,
      );
      if (rows.containsKey(book.id))
        throw FormatException('Duplicate identity');
      rows[book.id] = book;
    }
    _items
      ..clear()
      ..addAll(rows);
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

  Future<void> _save(Map<String, NativeBook> rows) async {
    final tmp = File('${_manifest.path}.new');
    await tmp.writeAsString(
      jsonEncode({
        'version': 1,
        'books': rows.values.map((b) => b.toJson()).toList(),
      }),
      flush: true,
    );
    // If interrupted between renames, initialize reads .previous instead.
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
    _items
      ..clear()
      ..addAll(rows);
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
  Future<NativeBook> importFile(XFile selected, {String? reconnectId}) =>
      _serial(() async {
        _requireLoaded();
        final tempDir = await root.createTemp('import-');
        final tmp = File(p.join(tempDir.path, 'book'));
        try {
          final sink = tmp.openWrite();
          try {
            await sink.addStream(selected.openRead());
            await sink.flush();
          } finally {
            await sink.close();
          }
          final bytes = await tmp.length();
          final format = await _format(tmp, selected.name);
          final digest = (await sha256.bind(tmp.openRead()).first).toString();
          if (reconnectId != null && reconnectId != digest)
            throw const FormatException(
              'This file is not the same book. Select the original edition.',
            );
          final prior = _items[digest];
          if (prior != null && prior.format != format)
            throw const FormatException('The original book format differs.');
          final name = p.basename(selected.name);
          final destination = File(
            p.join(_books.path, '$digest.${format.name}'),
          );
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
          if (prior != null) return prior;
          final book = NativeBook(
            id: digest,
            name: name,
            title: p.basenameWithoutExtension(name),
            localPath: destination.path,
            format: format,
            bytes: bytes,
            addedAt: DateTime.now().toUtc(),
          );
          await _save({..._items, digest: book});
          return book;
        } finally {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        }
      });
  Future<NativeBook> openBook(String id) => _serial(() async {
    _requireLoaded();
    final book = _items[id];
    if (book == null) throw StateError('Book is not in your library.');
    if (!await File(book.localPath).exists())
      throw const FileSystemException(
        'Local file missing. Reconnect the same book.',
      );
    final changed = book.copyWith(openedAt: DateTime.now().toUtc());
    await _save({..._items, id: changed});
    return changed;
  });
  Future<void> savePosition(String id, ReaderPosition pos) => _serial(() async {
    _requireLoaded();
    final book = _items[id];
    if (book != null)
      await _save({..._items, id: book.copyWith(position: pos)});
  });

  /// Removes this library entry. The UI must confirm first. Never deletes a user's picked original.
  Future<void> removeBook(String id) => _serial(() async {
    _requireLoaded();
    final book = _items[id];
    if (book == null) return;
    final rows = Map<String, NativeBook>.from(_items)..remove(id);
    await _save(rows);
    final local = File(book.localPath);
    if (await local.exists()) await local.delete();
  });
}
