import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../book.dart';
import '../local_json.dart';
import 'owner_store.dart';
import 'wire.dart';

const _maxShelfBytes = 150 * 1024 * 1024;
const _chunkBytes = 4 * 1024 * 1024;
final _rawId = RegExp(r'^[0-9a-f]{64}$');

class _DigestSink implements Sink<Digest> {
  Digest? digest;
  @override
  void add(Digest value) {
    digest = value;
  }

  @override
  void close() {}
}

/// Two identifiers for the exact same stream: raw native ID and existing
/// web shelf content key. Saving only these and size/format cannot upload a PDF.
class VerifiedShelfIdentity {
  final String rawId, key;
  final BookFormat format;
  final int bytes;
  final String? _verifiedOwner;
  const VerifiedShelfIdentity._(
    this.rawId,
    this.key,
    this.format,
    this.bytes, [
    this._verifiedOwner,
  ]);
  bool get localOnly => key.startsWith('local:');
  Map<String, dynamic> _json() => {
    'rawId': rawId,
    'key': key,
    'ext': format.name,
    'bytes': bytes,
  };
  static VerifiedShelfIdentity _fromJson(Object? raw) {
    if (raw is! Map ||
        raw.keys.any((k) => !{'rawId', 'key', 'ext', 'bytes'}.contains(k)) ||
        raw['rawId'] is! String ||
        !_rawId.hasMatch(raw['rawId']) ||
        raw['key'] is! String ||
        raw['bytes'] is! int ||
        raw['bytes'] < 1 ||
        (raw['ext'] != 'pdf' && raw['ext'] != 'epub'))
      throw const FormatException('Malformed shelf binding');
    final format = BookFormat.values.byName(raw['ext']);
    final key = raw['key'] as String, id = raw['rawId'] as String;
    if (raw['bytes'] > _maxShelfBytes
        ? key != 'local:$id'
        : format == BookFormat.epub
        ? key != 'file:$id'
        : !RegExp(r'^pdf:[0-9a-f]{64}$').hasMatch(key)) {
      throw const FormatException('Shelf binding identity mismatch');
    }
    return VerifiedShelfIdentity._(id, key, format, raw['bytes']);
  }

  bool matches(ShelfWire remote) {
    final m = remote.json;
    return remote.key == key && m['ext'] == format.name && m['size'] == bytes;
  }
}

/// Exact EPUB SHA-256 identity, or existing web PDF 4MiB chunk-digest key.
/// One streaming pass computes both raw and web keys together to prevent
/// race-induced mismatches. Only chunk digest accumulators are held in memory.
Future<VerifiedShelfIdentity> identifyShelfStream(
  Stream<List<int>> stream, {
  required BookFormat format,
  required int bytes,
}) async {
  if (bytes < 1 || bytes > _maxShelfBytes)
    throw const FormatException('Unsupported shelf source size');
  final rawOut = _DigestSink(), rawSink = sha256.startChunkedConversion(rawOut);
  final header = ByteData(8)..setUint64(0, bytes, Endian.big);
  final pdfInput = BytesBuilder(copy: false)..add(header.buffer.asUint8List());
  _DigestSink chunkOut = _DigestSink();
  ByteConversionSink chunkSink = sha256.startChunkedConversion(chunkOut);
  int received = 0, chunkUsed = 0;
  void finishChunk() {
    chunkSink.close();
    pdfInput.add(chunkOut.digest!.bytes);
    chunkOut = _DigestSink();
    chunkSink = sha256.startChunkedConversion(chunkOut);
    chunkUsed = 0;
  }

  await for (final data in stream) {
    received += data.length;
    if (received > bytes)
      throw const FormatException('Selected file changed size');
    rawSink.add(data);
    if (format == BookFormat.pdf) {
      var i = 0;
      while (i < data.length) {
        final room = _chunkBytes - chunkUsed;
        final take = (data.length - i) < room ? data.length - i : room;
        chunkSink.addSlice(data, i, i + take, false);
        i += take;
        chunkUsed += take;
        if (chunkUsed == _chunkBytes) finishChunk();
      }
    }
  }
  if (received != bytes)
    throw const FormatException('Selected file changed size');
  rawSink.close();
  final raw = rawOut.digest!.toString();
  if (format == BookFormat.pdf && chunkUsed > 0) finishChunk();
  chunkSink.close();
  final key = format == BookFormat.epub
      ? 'file:$raw'
      : 'pdf:${sha256.convert(pdfInput.takeBytes())}';
  return VerifiedShelfIdentity._(raw, key, format, bytes);
}

class _OwnerPosition {
  final String key, variant;
  final int at;
  final ReaderPosition position;
  final Map<String, dynamic> portable;
  _OwnerPosition(this.key, this.variant, this.at, this.position, this.portable);
  String get slot => '$key|$variant';
  Map<String, dynamic> json() => {
    'key': key,
    'variant': variant,
    'at': at,
    'position': position.toJson(),
    'portable': portable,
  };
  static _OwnerPosition fromJson(Object? input) {
    if (input is! Map ||
        input.keys.any(
          (k) => !{'key', 'variant', 'at', 'position', 'portable'}.contains(k),
        ) ||
        input['key'] is! String ||
        !RegExp(r'^(pdf|file|local):[0-9a-f]{64}$').hasMatch(input['key']) ||
        input['variant'] is! String ||
        !RegExp(r'^[a-z0-9-]{1,60}$').hasMatch(input['variant']) ||
        input['at'] is! int ||
        input['at'] < 1 ||
        input['at'] > 9007199254740991 ||
        input['position'] is! Map ||
        input['portable'] is! Map)
      throw const FormatException('Invalid local owner position');
    final portable = Map<String, dynamic>.from(input['portable']);
    if (portable['at'] != input['at'] ||
        portable['variant'] != input['variant'] ||
        portable.keys.any(
          (k) => !{'at', 'variant', 'page', 'fraction', 'cfi'}.contains(k),
        ))
      throw const FormatException('Invalid portable position');
    return _OwnerPosition(
      input['key'],
      input['variant'],
      input['at'],
      ReaderPosition.fromJson(Map<String, dynamic>.from(input['position'])),
      portable,
    );
  }

  bool canUse(ShelfWire? remote) {
    if (remote == null || remote.at < at) return true;
    if (remote.at != at) return false;
    final other = remote.json['progress'];
    return other is Map &&
        other.length == portable.length &&
        portable.entries.every((e) => other[e.key] == e.value);
  }
}

/// Portable source-page position for generated PDF reading copies.
const nativePdfSourcePageVariant = 'pdf-source-page-v1';

class OwnerShelfRow {
  final NativeBook? localBook;
  final ShelfWire? remote;
  final VerifiedShelfIdentity? binding;
  final Map<String, _OwnerPosition> _localPositions;
  const OwnerShelfRow._({
    this.localBook,
    this.remote,
    this.binding,
    Map<String, _OwnerPosition> localPositions = const {},
  }) : _localPositions = localPositions;
  String get rowId =>
      localBook != null ? 'local:${localBook!.id}' : 'remote:${remote!.key}';
  String get name => localBook?.name ?? remote!.json['name'] as String;
  BookFormat get format =>
      localBook?.format ??
      BookFormat.values.byName(remote!.json['ext'] as String);
  int get bytes => localBook?.bytes ?? remote!.json['size'] as int;
  bool get hasLocalFile => localBook?.hasLocalFile ?? false;
  bool get localOnly => binding?.localOnly ?? false;
  int get lastPositionAt {
    int at = remote?.at ?? 0;
    for (final x in _localPositions.values) {
      if (x.at > at) at = x.at;
    }
    return at;
  }

  /// Exact generated source page and original PDF page share source bytes;
  /// unrelated EPUB representations contribute only a portable fraction.
  ReaderPosition? get pdfSourcePosition {
    final local = _localPositions[nativePdfSourcePageVariant];
    if (local != null && local.canUse(remote)) return local.position;
    final progress = remote?.json['progress'];
    if (progress is Map && progress['variant'] == nativePdfSourcePageVariant) {
      return remote!.positionForVariant(nativePdfSourcePageVariant);
    }
    return positionFor('pdf');
  }

  /// A local exact sidecar can be superseded only when we know its previously
  /// synced source page and a newer compatible remote receipt exists. An
  /// unmatched or pre-upgrade local sidecar remains authoritative.
  int? get pdfRemoteSupersedesLocalPage {
    final local = _localPositions[nativePdfSourcePageVariant];
    if (local == null || remote == null || remote!.at <= local.at) return null;
    final progress = remote!.json['progress'];
    if (progress is! Map ||
        !{nativePdfSourcePageVariant, 'pdf'}.contains(progress['variant']) ||
        progress['page'] is! int ||
        progress['page'] < 1)
      return null;
    return local.position.page;
  }

  /// An explicit visit to a saved previous reading edition can restore its
  /// own exact local CFI even when newer portable source progress exists.
  ReaderPosition? localEditionPosition(String variant) =>
      _localPositions[variant]?.position;

  /// Owner projection only. Never write this into the shared guest book.
  ReaderPosition? positionFor(String variant) {
    final local = _localPositions[variant];
    if (local != null && local.canUse(remote)) return local.position;
    if (remote != null) return remote!.positionForVariant(variant);
    _OwnerPosition? newest;
    for (final x in _localPositions.values) {
      if (newest == null || x.at > newest.at) newest = x;
    }
    return newest == null
        ? null
        : ReaderPosition(fraction: newest.position.fraction);
  }
}

/// Bindings are local and owner-scoped. Signed-in shelf shows remote
/// metadata plus files explicitly linked/imported while signed in, never
/// enumerates or uploads unlinked guest books. No remote delete operation.
class OwnerShelfProjection {
  final String ownerId;
  final LocalJson _disk;
  final Map<String, VerifiedShelfIdentity> _links;
  final Map<String, _OwnerPosition> _positions;
  Future<void> _tail = Future.value();
  OwnerShelfProjection._(
    this.ownerId,
    this._disk,
    this._links,
    this._positions,
  );
  static Future<OwnerShelfProjection> open(
    Directory root,
    String verifiedOwnerId,
  ) async {
    if (verifiedOwnerId.isEmpty ||
        verifiedOwnerId.length > 512 ||
        verifiedOwnerId.runes.any((c) => c < 32))
      throw const FormatException('Invalid verified owner');
    final ownerKey = sha256.convert(utf8.encode(verifiedOwnerId)).toString();
    final disk = LocalJson(
      File(p.join(root.path, 'owners-v1', ownerKey, 'shelf-bindings.json')),
    );
    final saved = await disk.read(), links = <String, VerifiedShelfIdentity>{};
    if (saved.isNotEmpty) {
      if (saved['version'] != 1 ||
          saved['ownerKey'] != ownerKey ||
          saved['bindings'] is! List)
        throw const FormatException('Invalid owner shelf bindings');
      for (final raw in saved['bindings'] as List) {
        final id = VerifiedShelfIdentity._fromJson(raw);
        if (links.containsKey(id.rawId))
          throw const FormatException('Duplicate shelf binding');
        links[id.rawId] = id;
      }
    }
    final positions = <String, _OwnerPosition>{};
    final rawPositions = saved['positions'];
    if (rawPositions != null) {
      if (rawPositions is! List)
        throw const FormatException('Invalid owner positions');
      for (final raw in rawPositions) {
        final value = _OwnerPosition.fromJson(raw);
        positions[value.slot] = value;
      }
    }
    return OwnerShelfProjection._(verifiedOwnerId, disk, links, positions);
  }

  void _owner(OwnerSyncStore store) {
    if (store.ownerId != ownerId)
      throw const FormatException('Shelf owner mismatch');
  }

  List<OwnerShelfRow> rows(
    Iterable<NativeBook> inventory,
    OwnerSyncStore journal, {
    bool includeExplicitOwnerInventory = false,
  }) {
    _owner(journal);
    final remote = <String, ShelfWire>{
      for (final r in journal.records.where((r) => r.kind == SyncKind.shelf))
        r.key: ShelfWire.fromJson(r.wire),
    };
    // Group positions once per snapshot instead of scanning the entire
    // journal for every single shelf row.
    final grouped = <String, Map<String, _OwnerPosition>>{};
    for (final value in _positions.values) {
      (grouped[value.key] ??= {})[value.variant] = value;
    }
    Map<String, _OwnerPosition> localPositions(String key) =>
        Map.unmodifiable(grouped[key] ?? const <String, _OwnerPosition>{});
    final rows = <OwnerShelfRow>[];
    for (final book in inventory) {
      final link = _links[book.id];
      if (link == null ||
          link.format != book.format ||
          link.bytes != book.bytes) {
        // Only callers passing an atomically owner-scoped inventory may
        // show a membership whose sync binding was interrupted.
        if (includeExplicitOwnerInventory && link == null)
          rows.add(OwnerShelfRow._(localBook: book));
        continue;
      }
      final r = remote[link.key];
      if (r != null && link.matches(r)) {
        rows.add(
          OwnerShelfRow._(
            localBook: book,
            remote: r,
            binding: link,
            localPositions: localPositions(link.key),
          ),
        );
        remote.remove(link.key);
      } else {
        rows.add(
          OwnerShelfRow._(
            localBook: book,
            binding: link,
            localPositions: localPositions(link.key),
          ),
        );
      }
    }
    rows.addAll(
      remote.values.map(
        (r) =>
            OwnerShelfRow._(remote: r, localPositions: localPositions(r.key)),
      ),
    );
    return List.unmodifiable(rows);
  }

  Future<void> _commit(
    Map<String, VerifiedShelfIdentity> links,
    Map<String, _OwnerPosition> positions,
  ) async {
    final ownerKey = sha256.convert(utf8.encode(ownerId)).toString();
    await _disk.write({
      'version': 1,
      'ownerKey': ownerKey,
      'bindings': links.values.map((b) => b._json()).toList(),
      'positions': positions.values.map((v) => v.json()).toList(),
    });
    _links
      ..clear()
      ..addAll(links);
    _positions
      ..clear()
      ..addAll(positions);
  }

  Future<VerifiedShelfIdentity> _saveLink(VerifiedShelfIdentity identity) {
    final result = _tail.then((_) async {
      final old = _links[identity.rawId];
      if (old != null && old.key != identity.key)
        throw const FormatException('Shelf identity changed');
      final merged = {..._links, identity.rawId: identity};
      await _commit(merged, {..._positions});
      return identity;
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  /// Only call for an explicit owner import/link. Never link on sign-in.
  bool hasBinding(NativeBook book) {
    final link = _links[book.id];
    return link != null &&
        link.format == book.format &&
        link.bytes == book.bytes;
  }

  Future<VerifiedShelfIdentity> linkLocal(NativeBook book) async {
    final file = File(book.localPath);
    final VerifiedShelfIdentity identity;
    if (book.bytes > _maxShelfBytes) {
      if (await file.length() != book.bytes)
        throw const FormatException('Local book size changed');
      final actual = (await sha256.bind(file.openRead()).first).toString();
      identity = VerifiedShelfIdentity._(
        actual,
        'local:$actual',
        book.format,
        book.bytes,
      );
    } else {
      identity = await identifyShelfStream(
        file.openRead(),
        format: book.format,
        bytes: book.bytes,
      );
    }
    if (identity.rawId != book.id)
      throw const FormatException('Local book content changed');
    return _saveLink(identity);
  }

  /// User chose Reconnect on a particular owner metadata row. Check before
  /// calling LibraryRepository.importFile; its reconnectId must equal returned
  /// rawId, so a subsequent source mutation cannot import the wrong edition.
  Future<VerifiedShelfIdentity> verifyAttachment(
    ShelfWire expected,
    Stream<List<int>> selected, {
    required int bytes,
    required BookFormat format,
    required OwnerSyncStore journal,
  }) async {
    _owner(journal);
    final known = journal.getRecord('shelf:${expected.key}');
    if (known == null || known.kind != SyncKind.shelf)
      throw const FormatException('Owner book no longer available');
    final actual = ShelfWire.fromJson(known.wire);
    if (bytes != actual.json['size'] || format.name != actual.json['ext'])
      throw const FormatException('Choose the original book file');
    final identity = await identifyShelfStream(
      selected,
      format: format,
      bytes: bytes,
    );
    if (!identity.matches(actual) || !identity.matches(expected))
      throw const FormatException('This is not the same book');
    return VerifiedShelfIdentity._(
      identity.rawId,
      identity.key,
      identity.format,
      identity.bytes,
      ownerId,
    );
  }

  /// Bind after repository.importFile(..., reconnectId: identity.rawId).
  /// The repository has recomputed raw bytes; only then expose as linked.
  Future<VerifiedShelfIdentity> bindImported(
    NativeBook imported,
    VerifiedShelfIdentity identity,
  ) async {
    if (identity._verifiedOwner != ownerId ||
        imported.id != identity.rawId ||
        imported.format != identity.format ||
        imported.bytes != identity.bytes ||
        !imported.hasLocalFile)
      throw const FormatException('Imported book verification mismatch');
    return _saveLink(identity);
  }

  ShelfWire _wire(
    NativeBook book,
    VerifiedShelfIdentity link,
    ReaderPosition? position,
    String variant,
    int at,
  ) {
    final cfi = position?.cfi;
    return ShelfWire.fromJson({
      'key': link.key,
      'name': safeShelfName(book.name, book.format.name),
      'ext': book.format.name,
      'size': book.bytes,
      'progress': position == null
          ? null
          : {
              'variant': variant,
              'at': at,
              if (position.page != null) 'page': position.page,
              'fraction': position.fraction,
              if (cfi != null &&
                  cfi.length <= 1800 &&
                  RegExp(r'^epubcfi\([^\r\n]+\)$').hasMatch(cfi))
                'cfi': cfi,
            },
    });
  }

  VerifiedShelfIdentity _linkFor(NativeBook book) {
    final link = _links[book.id];
    if (link == null ||
        link.format != book.format ||
        link.bytes != book.bytes ||
        !book.hasLocalFile)
      throw const FormatException('Book is not linked to this account');
    return link;
  }

  /// Register explicitly linked source metadata only if not known already.
  Future<void> register(NativeBook book, OwnerSyncStore journal) async {
    _owner(journal);
    final link = _linkFor(book);
    if (!link.localOnly && journal.getRecord('shelf:${link.key}') == null)
      await journal.enqueue(
        NativeSyncRecord.shelf(_wire(book, link, null, book.format.name, 0)),
      );
  }

  /// Oversized sources remain readable locally under their owner. Their
  /// local position is never inserted into the cloud journal.
  Future<void> recordLocalOnlyPosition(
    NativeBook book,
    ReaderPosition position, {
    required String variant,
    required OwnerSyncStore journal,
    int? now,
  }) async {
    _owner(journal);
    final link = _linkFor(book);
    if (!link.localOnly || !RegExp(r'^[a-z0-9-]{1,60}$').hasMatch(variant))
      throw const FormatException('Invalid local-only shelf position');
    final update = _tail.then((_) async {
      final slot = '${link.key}|$variant';
      final old = _positions[slot];
      var at = now ?? DateTime.now().millisecondsSinceEpoch;
      if (old != null && at <= old.at) at = old.at + 1;
      final local = _OwnerPosition(link.key, variant, at, position, {
        'at': at,
        'variant': variant,
        'fraction': position.fraction,
        if (position.page != null) 'page': position.page,
        if (position.cfi != null) 'cfi': position.cfi,
      });
      await _commit({..._links}, {..._positions, slot: local});
    });
    _tail = update.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    await update;
  }

  /// Only owner reading events call this. A fresh user action gets monotonic
  /// timestamp from the owner journal. Guest position/annotations/book bytes
  /// never enter this payload. LibraryRepository is never modified here.
  Future<NativeSyncRecord> recordPosition(
    NativeBook book,
    ReaderPosition position, {
    required String variant,
    required OwnerSyncStore journal,
    int? now,
  }) async {
    _owner(journal);
    final link = _linkFor(book);
    if (link.localOnly)
      throw const FormatException('This book progress remains local');
    final record = await journal.mutate(
      'shelf:${link.key}',
      (at) => NativeSyncRecord.shelf(_wire(book, link, position, variant, at)),
      now: now,
    );
    final local = _OwnerPosition(
      link.key,
      variant,
      record.at,
      position,
      Map<String, dynamic>.from(record.wire['progress'] as Map),
    );
    // Local-only finer position survives relaunch; the journal remains wire
    // authority. If interrupted between commits, portable progress is safe.
    final update = _tail.then((_) async {
      final old = _positions[local.slot];
      if (old != null && old.at > local.at) return;
      final next = {..._positions, local.slot: local};
      await _commit({..._links}, next);
    });
    _tail = update.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    await update;
    return record;
  }
}
