import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'book.dart';
import 'local_json.dart';

const pdfConversionRevision = 'prose-dialogue-v3';
const _maxSource = 200 * 1024 * 1024, _maxOutput = 128 * 1024 * 1024;
const pdfConversionChunk = 128 * 1024;
final _hash = RegExp(r'^[0-9a-f]{64}$');

class PdfConversionFallback implements Exception {
  final String reason;
  const PdfConversionFallback(this.reason);
  @override
  String toString() => reason;
}

class ConvertedPdfArtifact {
  final File file;
  final String sourceId, webId, revision;
  final int bytes, pages, fixed;
  const ConvertedPdfArtifact({
    required this.file,
    required this.sourceId,
    required this.webId,
    this.revision = pdfConversionRevision,
    required this.bytes,
    required this.pages,
    required this.fixed,
  });
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest x) => value = x;
  @override
  void close() {}
}

/// Source key identical to web importedPdfId. Verify native raw identity and
/// hash exact 4MiB pieces in one bounded pass; no cloud file transfer.
Future<String> nativePdfConversionId(
  File source,
  String rawId,
  int bytes,
) async {
  if (!_hash.hasMatch(rawId) || bytes <= 0 || bytes > _maxSource)
    throw const PdfConversionFallback(
      'This PDF exceeds the 200 MB local conversion budget. The original is available.',
    );
  final out = _DigestSink(), raw = sha256.startChunkedConversion(out);
  final header = ByteData(8)..setUint64(0, bytes, Endian.big);
  final chunks = BytesBuilder(copy: false)..add(header.buffer.asUint8List());
  final f = await source.open();
  try {
    if (await f.length() != bytes)
      throw const PdfConversionFallback(
        'The saved PDF has changed. Reconnect the original file.',
      );
    const step = 4 * 1024 * 1024;
    for (int left = bytes; left > 0;) {
      final expected = left < step ? left : step;
      final b = await f.read(expected);
      if (b.length != expected)
        throw const PdfConversionFallback('The saved PDF could not be read.');
      raw.add(b);
      chunks.add(sha256.convert(b).bytes);
      left -= b.length;
    }
    raw.close();
    if (out.value.toString() != rawId || await f.length() != bytes)
      throw const PdfConversionFallback(
        'The saved PDF has changed. Reconnect the original file.',
      );
  } finally {
    await f.close();
  }
  return 'pdf-epub-v1:${sha256.convert(chunks.takeBytes())}';
}

/// Validate complete ordinary EPUB ZIP before commit. Bounded central
/// directory reads, no extraction of paths or arbitrary executable content.
Future<void> validateDerivedPdfEpub(File file, int expected) async {
  const bad = PdfConversionFallback(
    'The EPUB reading copy was incomplete. The original is available.',
  );
  if (expected < 80 || expected > _maxOutput || await file.length() != expected)
    throw bad;
  final f = await file.open();
  try {
    final first = await f.read(30);
    if (first.length != 30) throw bad;
    final h = ByteData.sublistView(first);
    if (h.getUint32(0, Endian.little) != 0x04034b50 ||
        (h.getUint16(6, Endian.little) & 9) != 0 ||
        h.getUint16(8, Endian.little) != 0 ||
        h.getUint32(18, Endian.little) != 20 ||
        h.getUint16(26, Endian.little) != 8 ||
        h.getUint16(28, Endian.little) != 0)
      throw bad;
    if (ascii.decode(await f.read(8), allowInvalid: true) != 'mimetype' ||
        ascii.decode(await f.read(20), allowInvalid: true) !=
            'application/epub+zip')
      throw bad;
    final n = expected < 65557 ? expected : 65557;
    await f.setPosition(expected - n);
    final tail = await f.read(n);
    final t = ByteData.sublistView(tail);
    int e = -1;
    for (int i = tail.length - 22; i >= 0; i--) {
      if (t.getUint32(i, Endian.little) == 0x06054b50 &&
          i + 22 + t.getUint16(i + 20, Endian.little) == tail.length) {
        e = i;
        break;
      }
    }
    if (e < 0 ||
        t.getUint16(e + 4, Endian.little) != 0 ||
        t.getUint16(e + 6, Endian.little) != 0)
      throw bad;
    final count = t.getUint16(e + 10, Endian.little),
        size = t.getUint32(e + 12, Endian.little),
        offset = t.getUint32(e + 16, Endian.little);
    if (count == 0 ||
        count == 0xffff ||
        size > 8 * 1024 * 1024 ||
        offset + size > expected - n + e)
      throw bad;
    await f.setPosition(offset);
    final central = await f.read(size);
    if (central.length != size) throw bad;
    final c = ByteData.sublistView(central);
    int j = 0;
    bool container = false;
    for (int i = 0; i < count; i++) {
      if (j + 46 > central.length ||
          c.getUint32(j, Endian.little) != 0x02014b50 ||
          (c.getUint16(j + 8, Endian.little) & 1) != 0)
        throw bad;
      final nameLen = c.getUint16(j + 28, Endian.little),
          extra = c.getUint16(j + 30, Endian.little),
          comment = c.getUint16(j + 32, Endian.little);
      final end = j + 46 + nameLen + extra + comment;
      if (end > central.length) throw bad;
      final name = utf8.decode(
        central.sublist(j + 46, j + 46 + nameLen),
        allowMalformed: true,
      );
      if (name.startsWith('/') ||
          name.contains('\\') ||
          name.split('/').contains('..'))
        throw bad;
      if (name == 'META-INF/container.xml') container = true;
      j = end;
    }
    if (!container) throw bad;
  } finally {
    await f.close();
  }
}

File _currentPdfChoice(NativeBook book, Directory root) {
  if (!_hash.hasMatch(book.id) || book.bytes <= 0 || book.bytes > _maxSource)
    throw const FormatException('Invalid PDF identity');
  return File(p.join(root.path, 'current-pdf-v1', '${book.id}.json'));
}

/// Explicit owner-local opt-in, independent of archived legacy editions.
/// A modern choice is bound to the exact source and converter revision.
/// A valid current marker is authoritative even if a previous backup names
/// a different edition. Backup is only a recovery path for corrupt/missing
/// current JSON, never a second concurrent preference.
String? currentPdfConversionChoice(NativeBook book, Directory ownerCacheRoot) {
  try {
    final file = _currentPdfChoice(book, ownerCacheRoot);
    for (final candidate in [file, File('${file.path}.previous')]) {
      if (FileSystemEntity.typeSync(candidate.path, followLinks: false) !=
              FileSystemEntityType.file ||
          candidate.lengthSync() > 1024)
        continue;
      try {
        final x = jsonDecode(candidate.readAsStringSync());
        if (x is Map &&
            x.length == 4 &&
            x['schema'] == 1 &&
            x['sourceId'] == book.id &&
            x['sourceBytes'] == book.bytes &&
            x['variant'] is String &&
            RegExp(r'^[a-z0-9-]{1,60}$').hasMatch(x['variant']))
          return x['variant'] as String;
      } catch (_) {}
    }
  } catch (_) {}
  return null;
}

bool prefersCurrentPdfConversion(
  NativeBook book,
  Directory ownerCacheRoot,
  String progressiveVariant,
) => currentPdfConversionChoice(book, ownerCacheRoot) == progressiveVariant;

Future<void> requestCurrentPdfConversion(
  NativeBook book,
  Directory ownerCacheRoot,
  String progressiveVariant,
) => LocalJson(_currentPdfChoice(book, ownerCacheRoot)).write({
  'schema': 1,
  'sourceId': book.id,
  'sourceBytes': book.bytes,
  'variant': progressiveVariant,
});

/// Automatic progressive conversion is chosen by local edition identity, not
/// by historical/synced reading positions. An old v3 edition can only keep
/// precedence when its existing private cache validates against this exact
/// raw file and recorded digest. No files are created or removed here.
FutureOr<String> selectNativePdfVariant({
  required NativeBook book,
  required Directory ownerCacheRoot,
  required bool progressiveEnabled,
  required String requestedVariant,
  required String legacyVariant,
  required String progressiveVariant,
  bool preferProgressive = false,
  Future<bool> Function()? existingProgressive,
}) {
  if (!progressiveEnabled ||
      requestedVariant != legacyVariant ||
      book.format != BookFormat.pdf) {
    return requestedVariant;
  }
  if (preferProgressive) return progressiveVariant;
  final stem = p.join(
    ownerCacheRoot.path,
    'derived-pdf-v1',
    '${book.id}-$pdfConversionRevision',
  );
  if (!File('$stem.json').existsSync() || !File('$stem.epub').existsSync())
    return progressiveVariant;
  return () async {
    try {
      if (existingProgressive != null && await existingProgressive())
        return progressiveVariant;
    } catch (_) {}
    try {
      final existing = await PdfConversionJob.prepare(
        book,
        ownerCacheRoot,
        existingOnly: true,
      );
      try {
        return existing.cached != null ? legacyVariant : progressiveVariant;
      } finally {
        await existing.cancel();
      }
    } catch (_) {
      // A partial/missing/corrupt old edition is not evidence that this
      // book must use the obsolete converter. Keep its files untouched.
      return progressiveVariant;
    }
  }();
}

/// Optional improved revision policy. With the feature enabled, an exact
/// existing V6 copy still wins, then a genuinely validated V3 copy; a
/// new/no-valid-copy import receives the improved converter. Explicit
/// per-book intent always wins. A foreign preference is not an authority
/// to select a new revision; fall back to existing legacy/V6 policy.
FutureOr<String> selectNativePdfVariantWithImproved({
  required NativeBook book,
  required Directory ownerCacheRoot,
  required bool progressiveEnabled,
  required bool improvedEnabled,
  required String requestedVariant,
  required String legacyVariant,
  required String progressiveVariant,
  required String improvedVariant,
  required Future<bool> Function() existingProgressive,
}) {
  final choice = currentPdfConversionChoice(book, ownerCacheRoot);
  FutureOr<String> ordinary() => selectNativePdfVariant(
    book: book,
    ownerCacheRoot: ownerCacheRoot,
    progressiveEnabled: progressiveEnabled,
    requestedVariant: requestedVariant,
    legacyVariant: legacyVariant,
    progressiveVariant: progressiveVariant,
    preferProgressive: choice == progressiveVariant,
    existingProgressive: existingProgressive,
  );
  if (!progressiveEnabled ||
      !improvedEnabled ||
      requestedVariant != legacyVariant ||
      book.format != BookFormat.pdf) {
    return ordinary();
  }
  if (choice == improvedVariant) return improvedVariant;
  if (choice != null) return ordinary();
  return () async {
    try {
      if (await existingProgressive()) return progressiveVariant;
    } catch (_) {
      // An unavailable probe is not proof there was no old reading edition.
      return await ordinary();
    }
    return await selectNativePdfVariant(
      book: book,
      ownerCacheRoot: ownerCacheRoot,
      progressiveEnabled: true,
      requestedVariant: requestedVariant,
      legacyVariant: legacyVariant,
      progressiveVariant: improvedVariant,
    );
  }();
}

/// A private, per-source conversion. Only source range bytes and emitted
/// ZIP chunks cross the trusted local JS bridge; no paths or credentials.
class PdfConversionJob {
  final NativeBook book;
  final String webId;
  final Directory cache;
  final ConvertedPdfArtifact? cached;
  final Directory? _stage;
  final File? _part;
  RandomAccessFile? _input, _output;
  Future<void> _readTail = Future.value();
  Future<void> _writeTail = Future.value();
  bool _closed = false, _finishing = false;
  int _written = 0;
  PdfConversionJob._(
    this.book,
    this.webId,
    this.cache,
    this.cached,
    this._stage,
    this._part,
    this._input,
    this._output,
  );
  String get _stem => '${book.id}-$pdfConversionRevision';
  static Future<PdfConversionJob> prepare(
    NativeBook book,
    Directory root, {
    bool existingOnly = false,
  }) async {
    if (book.format != BookFormat.pdf)
      throw const PdfConversionFallback('Choose a PDF file.');
    final source = File(book.localPath);
    final webId = await nativePdfConversionId(source, book.id, book.bytes);
    final cache = Directory(p.join(root.path, 'derived-pdf-v1'));
    if (!existingOnly) await cache.create(recursive: true);
    final stem = '${book.id}-$pdfConversionRevision';
    final epub = File(p.join(cache.path, '$stem.epub')),
        meta = File(p.join(cache.path, '$stem.json'));
    if (await epub.exists() && await meta.exists()) {
      try {
        final x = jsonDecode(await meta.readAsString()) as Map;
        if (x['sourceId'] != book.id ||
            x['webId'] != webId ||
            x['revision'] != pdfConversionRevision ||
            x['bytes'] is! int ||
            x['pages'] is! int ||
            x['fixed'] is! int ||
            x['pages'] < 1 ||
            x['fixed'] < 0 ||
            x['fixed'] >= x['pages'])
          throw const FormatException('Invalid cache');
        final bytes = x['bytes'] as int;
        await validateDerivedPdfEpub(epub, bytes);
        if ((await sha256.bind(epub.openRead()).first).toString() !=
            x['sha256'])
          throw const FormatException('Invalid digest');
        return PdfConversionJob._(
          book,
          webId,
          cache,
          ConvertedPdfArtifact(
            file: epub,
            sourceId: book.id,
            webId: webId,
            bytes: bytes,
            pages: x['pages'],
            fixed: x['fixed'],
          ),
          null,
          null,
          null,
          null,
        );
      } catch (_) {
        /* Private stale cache can be replaced after valid conversion. */
      }
    }
    if (existingOnly) {
      throw const PdfConversionFallback(
        'This saved EPUB edition is not available. Your annotations remain saved.',
      );
    }
    final stage = await cache.createTemp('convert-');
    final part = File(p.join(stage.path, 'book.epub.part'));
    RandomAccessFile? input, output;
    try {
      input = await source.open();
      output = await part.open(mode: FileMode.write);
      return PdfConversionJob._(
        book,
        webId,
        cache,
        null,
        stage,
        part,
        input,
        output,
      );
    } catch (_) {
      await input?.close();
      await output?.close();
      await stage.delete(recursive: true);
      rethrow;
    }
  }

  Future<String> readRange(int begin, int end) {
    if (_closed ||
        _input == null ||
        begin < 0 ||
        end <= begin ||
        end > book.bytes ||
        end - begin > pdfConversionChunk)
      return Future.error(const FormatException('Source range invalid'));
    final task = _readTail.then((_) async {
      final f = _input;
      if (_closed || f == null)
        throw const FormatException('Conversion cancelled');
      await f.setPosition(begin);
      final b = await f.read(end - begin);
      if (b.length != end - begin)
        throw const FormatException('Short source range');
      return base64Encode(b);
    });
    _readTail = task.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return task;
  }

  Future<bool> writeChunk(int offset, String payload) {
    if (_closed ||
        _finishing ||
        payload.length > 4 * ((pdfConversionChunk + 2) ~/ 3) + 4)
      return Future.value(false);
    final task = _writeTail.then((_) async {
      final f = _output;
      if (_closed || f == null || offset != _written) return false;
      final b = base64Decode(payload);
      if (b.isEmpty ||
          b.length > pdfConversionChunk ||
          offset + b.length > _maxOutput)
        return false;
      await f.writeFrom(b);
      _written += b.length;
      return true;
    });
    _writeTail = task.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return task;
  }

  Future<ConvertedPdfArtifact> finish({
    required int bytes,
    required int pages,
    required int fixed,
  }) async {
    if (_closed ||
        _finishing ||
        _stage == null ||
        _part == null ||
        pages < 1 ||
        pages > 1200 ||
        fixed < 0 ||
        fixed >= pages)
      throw const PdfConversionFallback(
        'No safely reflowable EPUB was produced.',
      );
    _finishing = true;
    await _writeTail;
    await _readTail;
    if (_closed || _written != bytes)
      throw const PdfConversionFallback('Reading copy was incomplete.');
    await _output?.flush();
    await _output?.close();
    _output = null;
    await _input?.close();
    _input = null;
    await validateDerivedPdfEpub(_part, bytes);
    final digest = (await sha256.bind(_part.openRead()).first).toString();
    if (_closed) throw const PdfConversionFallback('Conversion cancelled.');
    final epub = File(p.join(cache.path, '$_stem.epub')),
        meta = File(p.join(cache.path, '$_stem.json'));
    final receipt = File(p.join(_stage.path, 'receipt.json'));
    await receipt.writeAsString(
      jsonEncode({
        'sourceId': book.id,
        'webId': webId,
        'revision': pdfConversionRevision,
        'bytes': bytes,
        'pages': pages,
        'fixed': fixed,
        'sha256': digest,
      }),
      flush: true,
    );
    if (_closed) throw const PdfConversionFallback('Conversion cancelled.');
    if (await epub.exists()) await epub.delete();
    await _part.rename(epub.path);
    if (await meta.exists()) await meta.delete();
    await receipt.rename(meta.path);
    _closed = true;
    await _stage.delete(recursive: true);
    return ConvertedPdfArtifact(
      file: epub,
      sourceId: book.id,
      webId: webId,
      bytes: bytes,
      pages: pages,
      fixed: fixed,
    );
  }

  Future<void> cancel() async {
    if (_closed) return;
    _closed = true;
    await _readTail;
    await _writeTail;
    try {
      await _input?.close();
    } catch (_) {}
    ;
    _input = null;
    try {
      await _output?.close();
    } catch (_) {}
    ;
    _output = null;
    try {
      if (_stage != null && await _stage.exists())
        await _stage.delete(recursive: true);
    } catch (_) {}
  }
}
