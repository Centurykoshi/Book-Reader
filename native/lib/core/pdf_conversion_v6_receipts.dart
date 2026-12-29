import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'pdf_conversion_job.dart' show nativePdfConversionId;
import 'pdf_progressive_edition.dart';
export 'pdf_progressive_edition.dart'
    show
        PdfProgressiveEdition,
        useScanV7,
        pdfV6Revision,
        defaultPdfProgressiveEdition;

const pdfV6Chunk = 128 * 1024;
const _maxBytes = 128 * 1024 * 1024;
const _maxPages = 8000;
const _maxEntries = 20000;
const _maxExpanded = 320 * 1024 * 1024;
const _maxTextChars = 7500001;
final _hex = RegExp(r'^[a-f0-9]{64}$');
final _token = RegExp(r'^[a-f0-9]{32}$');
final _generation = RegExp(r'^g-[a-f0-9]{32}$');
Never _bad() => throw const FormatException('Invalid local v6 reading receipt');
void _keys(Map raw, Set<String> expected) {
  if (raw.length != expected.length || !expected.every(raw.containsKey)) _bad();
}

int _int(Object? v, int min, int max) =>
    v is int && v >= min && v <= max ? v : _bad();

class PdfV6Stats {
  final int recognized, fixed, textChars;
  const PdfV6Stats(this.recognized, this.fixed, this.textChars);
  factory PdfV6Stats.fromJson(Object? raw, int ready) {
    if (raw is! Map) _bad();
    _keys(raw, const {'recognized', 'fixed', 'textChars'});
    final r = _int(raw['recognized'], 0, ready),
        f = _int(raw['fixed'], 0, ready),
        c = _int(raw['textChars'], 0, _maxTextChars);
    if (r + f > ready) _bad();
    return PdfV6Stats(r, f, c);
  }
  Map<String, int> toJson() => {
    'recognized': recognized,
    'fixed': fixed,
    'textChars': textChars,
  };
  bool same(PdfV6Stats x) =>
      recognized == x.recognized &&
      fixed == x.fixed &&
      textChars == x.textChars;
  bool follows(PdfV6Stats x) =>
      recognized >= x.recognized &&
      fixed >= x.fixed &&
      textChars >= x.textChars;
}

class PdfV6Output {
  final String kind;
  final int ready, total, bytes;
  final PdfV6Stats stats;
  const PdfV6Output(this.kind, this.ready, this.total, this.bytes, this.stats);
  factory PdfV6Output.fromJson(Object? raw) {
    if (raw is! Map) _bad();
    _keys(raw, const {'kind', 'ready', 'total', 'bytes', 'stats'});
    final kind = raw['kind'];
    if (kind != 'checkpoint' && kind != 'final') _bad();
    final total = _int(raw['total'], 1, _maxPages),
        ready = _int(raw['ready'], 1, total);
    if (kind == 'checkpoint'
        ? ready < 10 || ready >= total
        : ready != total)
      _bad();
    return PdfV6Output(
      kind as String,
      ready,
      total,
      _int(raw['bytes'], 80, _maxBytes),
      PdfV6Stats.fromJson(raw['stats'], ready),
    );
  }
  Map<String, dynamic> toJson() => {
    'kind': kind,
    'ready': ready,
    'total': total,
    'bytes': bytes,
    'stats': stats.toJson(),
  };
  bool same(PdfV6Output x) =>
      kind == x.kind &&
      ready == x.ready &&
      total == x.total &&
      bytes == x.bytes &&
      stats.same(x.stats);
  bool follows(PdfV6Output? x, {int targetPage=1}) => x == null
      ? (kind == 'final' ? ready <= 30 : ready == 10 || ready == 30)
      : x.kind == 'checkpoint' &&
            total == x.total &&
            ready == min(total, min((x.ready ~/ 30 + 1) * 30, targetPage > x.ready ? targetPage : total)) &&
            stats.follows(x.stats) &&
            stats.recognized -
                    x.stats.recognized +
                    stats.fixed -
                    x.stats.fixed <=
                ready - x.ready;
}

class PdfV6Receipt {
  final PdfProgressiveEdition edition;
  final String generation, ownerDigest, rawId, webId, sha256Hex;
  final int sourceBytes, createdAtMs;
  final PdfV6Output output;
  final File file;
  const PdfV6Receipt({
    this.edition = defaultPdfProgressiveEdition,
    required this.generation,
    required this.ownerDigest,
    required this.rawId,
    required this.webId,
    required this.sourceBytes,
    required this.sha256Hex,
    required this.createdAtMs,
    required this.output,
    required this.file,
  });
  bool get isFinal => output.kind == 'final';
  Map<String, dynamic> get resume => {
    if (edition.requiresRevisionEnvelope) 'revision': edition.revision,
    'ready': output.ready,
    'total': output.total,
    'bytes': output.bytes,
    'stats': output.stats.toJson(),
  };
  Map<String, dynamic> toJson() => {
    'schema': 1,
    'revision': edition.revision,
    'generation': generation,
    'ownerDigest': ownerDigest,
    'rawId': rawId,
    'webId': webId,
    'sourceBytes': sourceBytes,
    'sha256': sha256Hex,
    'createdAtMs': createdAtMs,
    'output': output.toJson(),
  };
}

class _Entry {
  final String name;
  final int flags, method, crc, packed, size, offset;
  const _Entry(
    this.name,
    this.flags,
    this.method,
    this.crc,
    this.packed,
    this.size,
    this.offset,
  );
}

final _crcTable = List<int>.generate(256, (n) {
  var x = n;
  for (var i = 0; i < 8; i++) {
    x = (x & 1) != 0 ? (x >> 1) ^ 0xedb88320 : x >> 1;
  }
  return x;
});

class _EntrySink extends ByteConversionSinkBase {
  final int expected;
  final bool capture;
  final BytesBuilder data = BytesBuilder(copy: false);
  final List<int> prefix = [];
  int count = 0, crc = 0xffffffff;
  _EntrySink(this.expected, this.capture);
  @override
  void add(List<int> chunk) {
    if (count + chunk.length > expected) _bad();
    for (final b in chunk) {
      crc = _crcTable[(crc ^ b) & 255] ^ (crc >> 8);
    }
    if (prefix.length < 24) prefix.addAll(chunk.take(24 - prefix.length));
    count += chunk.length;
    if (capture) data.add(chunk);
  }

  @override
  void close() {}
  int get checksum => (crc ^ 0xffffffff) & 0xffffffff;
}

Future<Uint8List> _at(RandomAccessFile f, int offset, int amount) async {
  await f.setPosition(offset);
  final b = await f.read(amount);
  if (b.length != amount) _bad();
  return b;
}

bool _xmlName(String n) =>
    n.endsWith('.xml') ||
    n.endsWith('.opf') ||
    n.endsWith('.xhtml') ||
    n.endsWith('.css');
final _chapter = RegExp(r'^EPUB/p([1-9]\d{0,3})\.xhtml$');
final _image = RegExp(r'^EPUB/i([1-9]\d{0,3})\.(png|jpg)$');
final _inlineImage = RegExp(r'^EPUB/a([1-9]\d{0,3})\.png$');
const _required = {
  'mimetype',
  'META-INF/container.xml',
  'EPUB/book.css',
  'EPUB/book.opf',
  'EPUB/nav.xhtml',
};
bool _allowed(String n, bool hybrid) =>
    _required.contains(n) ||
    n == 'EPUB/jacket.png' ||
    _chapter.hasMatch(n) ||
    _image.hasMatch(n) || (hybrid && _inlineImage.hasMatch(n));
final _activeMarkup = RegExp(
  r'<!\s*(?:doctype|entity)|<\s*/?\s*(?:script|iframe|frame|object|embed|form|input|video|audio|svg|base)\b|<[^>]*\s+on[a-z]+\s*=',
  caseSensitive: false,
);

/// Generated-v6-only archive gate. Stream local/central ZIP records and CRCs,
/// bound aggregate/per-entry inflation, validate exact generated paths and
/// contiguous source page anchors, never extract paths or open arbitrary EPUB.
Future<void> validatePdfV6Archive(
  File file,
  PdfV6Output output,
  String webId, {PdfProgressiveEdition edition = defaultPdfProgressiveEdition,}
) async {
  final hybridEdition = edition.allowsInlineArtwork;
  if (!RegExp(r'^pdf-epub-v1:[a-f0-9]{64}$').hasMatch(webId) ||
      await file.length() != output.bytes ||
      output.bytes > _maxBytes)
    _bad();
  final f = await file.open();
  try {
    final endSize = min(output.bytes, 65557), endStart = output.bytes - endSize;
    final tail = await _at(f, endStart, endSize),
        t = ByteData.sublistView(tail);
    int e = -1;
    for (var i = tail.length - 22; i >= 0; i--) {
      if (t.getUint32(i, Endian.little) == 0x06054b50 &&
          i + 22 + t.getUint16(i + 20, Endian.little) == tail.length) {
        e = i;
        break;
      }
    }
    if (e < 0 ||
        t.getUint16(e + 4, Endian.little) != 0 ||
        t.getUint16(e + 6, Endian.little) != 0)
      _bad();
    final count = t.getUint16(e + 10, Endian.little),
        centralSize = t.getUint32(e + 12, Endian.little),
        centralOffset = t.getUint32(e + 16, Endian.little);
    if (count < 5 ||
        count > _maxEntries ||
        count != t.getUint16(e + 8, Endian.little) ||
        centralSize > 8 * 1024 * 1024 ||
        centralOffset + centralSize != endStart + e)
      _bad();
    final raw = await _at(f, centralOffset, centralSize),
        c = ByteData.sublistView(raw);
    final entries = <String, _Entry>{};
    var cursor = 0, expanded = 0;
    for (var i = 0; i < count; i++) {
      if (cursor + 46 > raw.length ||
          c.getUint32(cursor, Endian.little) != 0x02014b50)
        _bad();
      final flags = c.getUint16(cursor + 8, Endian.little),
          method = c.getUint16(cursor + 10, Endian.little),
          crc = c.getUint32(cursor + 16, Endian.little),
          packed = c.getUint32(cursor + 20, Endian.little),
          size = c.getUint32(cursor + 24, Endian.little),
          nl = c.getUint16(cursor + 28, Endian.little),
          xl = c.getUint16(cursor + 30, Endian.little),
          cl = c.getUint16(cursor + 32, Endian.little),
          disk = c.getUint16(cursor + 34, Endian.little),
          offset = c.getUint32(cursor + 42, Endian.little);
      final next = cursor + 46 + nl + xl + cl;
      expanded += size;
      if ((flags & ~0x800) != 0 ||
          !(method == 0 || method == 8) ||
          disk != 0 ||
          nl == 0 ||
          nl > 64 ||
          next > raw.length ||
          size > 80 * 1024 * 1024 ||
          expanded > _maxExpanded ||
          packed > centralOffset ||
          offset >= centralOffset ||
          (method == 0 && packed != size))
        _bad();
      final name = utf8.decode(raw.sublist(cursor + 46, cursor + 46 + nl));
      if (!_allowed(name, hybridEdition) || entries.containsKey(name) || (_inlineImage.hasMatch(name) && size > 2 * 1024 * 1024)) _bad();
      if (_xmlName(name) &&
          size > (_chapter.hasMatch(name) ? 32 * 1024 * 1024 : 4 * 1024 * 1024))
        _bad();
      entries[name] = _Entry(name, flags, method, crc, packed, size, offset);
      cursor = next;
    }
    if (cursor != raw.length || !_required.every(entries.containsKey)) _bad();
    final ordered = entries.values.toList()
      ..sort((a, b) => a.offset.compareTo(b.offset));
    if (ordered.first.name != 'mimetype' ||
        ordered.first.offset != 0 ||
        ordered.first.method != 0 ||
        ordered.first.size != 20)
      _bad();
    var position = 0, fixedPages = 0;
    final pageChapters = <int, String>{}, actualImages = <int>{};
    final actualInline = <int, (int,int)>{}, inlineRefs = <int, (int,int)>{};
    String? opf, nav, container;
    for (final entry in ordered) {
      if (entry.offset != position) _bad();
      final h = ByteData.sublistView(await _at(f, entry.offset, 30)),
          nl = h.getUint16(26, Endian.little),
          xl = h.getUint16(28, Endian.little),
          dataAt = entry.offset + 30 + nl + xl;
      if (h.getUint32(0, Endian.little) != 0x04034b50 ||
          h.getUint16(6, Endian.little) != entry.flags ||
          h.getUint16(8, Endian.little) != entry.method ||
          h.getUint32(14, Endian.little) != entry.crc ||
          h.getUint32(18, Endian.little) != entry.packed ||
          h.getUint32(22, Endian.little) != entry.size ||
          nl != entry.name.length ||
          dataAt + entry.packed > centralOffset ||
          utf8.decode(await _at(f, entry.offset + 30, nl)) != entry.name)
        _bad();
      if (entry.name == 'mimetype' && xl != 0) _bad();
      final capture = _xmlName(entry.name) || entry.name == 'mimetype',
          sink = _EntrySink(entry.size, capture);
      final decoder = entry.method == 8
          ? ZLibDecoder(raw: true).startChunkedConversion(sink)
          : sink;
      await f.setPosition(dataAt);
      for (var left = entry.packed; left > 0;) {
        final n = min(left, 4096), chunk = await f.read(n);
        if (chunk.length != n) _bad();
        decoder.add(chunk);
        left -= n;
      }
      decoder.close();
      if (sink.count != entry.size || sink.checksum != entry.crc) _bad();
      position = dataAt + entry.packed;
      if (!capture) {
        final png = entry.name.endsWith('.png');
        if (png
            ? sink.prefix.length < 8 ||
                  sink.prefix.take(8).join(',') != '137,80,78,71,13,10,26,10'
            : sink.prefix.length < 2 ||
                  sink.prefix[0] != 255 ||
                  sink.prefix[1] != 216)
          _bad();
        final m = _image.firstMatch(entry.name);
        if (m != null && !actualImages.add(int.parse(m.group(1)!))) _bad();
        final art = _inlineImage.firstMatch(entry.name);
        if (art != null) {
          if (!hybridEdition || sink.prefix.length < 24 ||
              sink.prefix.sublist(12,16).join(',') != '73,72,68,82') _bad();
          final n = int.parse(art.group(1)!),
              h = ByteData.sublistView(Uint8List.fromList(sink.prefix)),
              w = h.getUint32(16, Endian.big), height = h.getUint32(20, Endian.big);
          if (n > output.ready || w < 16 || height < 16 || w > 2048 || height > 2048 ||
              w * height > 2000000 || actualInline.containsKey(n)) _bad();
          actualInline[n] = (w,height);
        }
        continue;
      }
      final text = utf8.decode(sink.data.takeBytes());
      if (entry.name == 'mimetype') {
        if (text != 'application/epub+zip') _bad();
        continue;
      }
      if (_activeMarkup.hasMatch(text)) _bad();
      if (entry.name != 'EPUB/book.css' &&
          entry.name != 'META-INF/container.xml') {
        for (final m in RegExp(r'\b(?:src|href)="([^"]*)"').allMatches(text)) {
          final value = m.group(1)!;
          if (value.startsWith('#')) continue;
          final relative = value.split('#').first;
          if (relative.isEmpty || !entries.containsKey('EPUB/$relative'))
            _bad();
        }
      }

      if (entry.name == 'EPUB/book.css' &&
          RegExp(r'@import|url\s*\(', caseSensitive: false).hasMatch(text))
        _bad();
      if (entry.name == 'EPUB/book.opf')
        opf = text;
      else if (entry.name == 'EPUB/nav.xhtml')
        nav = text;
      else if (entry.name == 'META-INF/container.xml')
        container = text;
      else if (_chapter.hasMatch(entry.name)) {
        final name = p.basename(entry.name);
        for (final m in RegExp(
          r'<span id="page-(\d+)" epub:type="pagebreak"',
        ).allMatches(text)) {
          final page = int.parse(m.group(1)!);
          if (page < 1 || page > output.ready || pageChapters.containsKey(page))
            _bad();
          pageChapters[page] = name;
        }
        fixedPages += RegExp(r'<figure class="luma-facsimile">')
            .allMatches(text)
            .length;
        if (hybridEdition) {
          final markers = RegExp(r'<span id="page-(\d+)" epub:type="pagebreak"[^>]*></span>').allMatches(text).toList();
          var found = 0;
          for (var i=0; i<markers.length; i++) {
            final n=int.parse(markers[i].group(1)!);
            final body=text.substring(markers[i].end, i+1<markers.length?markers[i+1].start:text.length);
            final refs=RegExp(r'<figure class="luma-inline-art" data-source-page="(\d+)"><img alt="Illustration from source page (\d+)" src="a(\d+)\.png" width="(\d+)" height="(\d+)" data-pixel-width="(\d+)" data-pixel-height="(\d+)"/></figure>').allMatches(body).toList();
            final allInline=RegExp(r"""\b(?:src|href)\s*=\s*["']a[1-9]\d{0,3}\.png(?:[#?][^"']*)?["']""").allMatches(body).length;
            if (refs.length != allInline || refs.length > 1) _bad();
            if (refs.isEmpty) continue;
            final a=refs.single;
            final displayW=int.parse(a.group(4)!), displayH=int.parse(a.group(5)!),
                w=int.parse(a.group(6)!), h=int.parse(a.group(7)!);
            if (a.group(1)!='$n'||a.group(2)!='$n'||a.group(3)!='$n'||inlineRefs.containsKey(n)||
              body.contains('class="luma-facsimile"')||displayW<16||displayH<16||displayW>1024||displayH>1024||
              w<16||h<16||w>2048||h>2048||w*h>2000000||
              ((displayW/displayH)/(w/h)-1).abs()>.10) _bad();
            inlineRefs[n]=(w,h);found++;
          }
          if (found != RegExp(r'<figure class="luma-inline-art"').allMatches(text).length ||
              found != RegExp(r"""\b(?:src|href)\s*=\s*["']a[1-9]\d{0,3}\.png(?:[#?][^"']*)?["']""").allMatches(text).length) _bad();
        } else if (text.contains('<figure class="luma-inline-art"')) _bad();
        for (final m in RegExp(r'\b(?:src|href)="([^"]*)"').allMatches(text)) {
          final value = m.group(1)!;
          if (value.startsWith('#')) continue;
          if (value != 'book.css' && !entries.containsKey('EPUB/$value'))
            _bad();
        }
      }
    }
    if (position != centralOffset ||
        container == null ||
        !container.contains('full-path="EPUB/book.opf"') ||
        opf == null ||
        nav == null ||
        !opf.contains(
          '<dc:identifier id="uid">urn:luma:pdf:$webId</dc:identifier>',
        ) ||
        pageChapters.length != output.ready ||
        fixedPages != output.stats.fixed ||
        actualImages.length != fixedPages ||
        (opf.contains('<meta name="luma-conversion-revision" content="${PdfProgressiveEdition.hybrid1.revision}"/>') != hybridEdition) ||
        actualInline.length != inlineRefs.length ||
        actualInline.entries.any((item) => inlineRefs[item.key] != item.value || actualImages.contains(item.key)))
      _bad();
    final pages = RegExp(
      r'<nav epub:type="page-list">.*?<ol>(.*?)</ol>',
      dotAll: true,
    ).firstMatch(nav)?.group(1);
    if (pages == null) _bad();
    final matches = RegExp(
      r'<li><a href="(p\d+\.xhtml)#page-(\d+)">(\d+)</a></li>',
    ).allMatches(pages).toList();
    if (matches.length != output.ready) _bad();
    for (var i = 0; i < matches.length; i++) {
      final m = matches[i], page = i + 1;
      if (m.group(2) != '$page' ||
          m.group(3) != '$page' ||
          pageChapters[page] != m.group(1))
        _bad();
    }
    final manifest = RegExp(
      r'<manifest>(.*?)</manifest>',
      dotAll: true,
    ).firstMatch(opf)?.group(1);
    final spine = RegExp(
      r'<spine>(.*?)</spine>',
      dotAll: true,
    ).firstMatch(opf)?.group(1);
    if (manifest == null || spine == null) _bad();
    final ids = <String, String>{};
    final manifestPaths = <String>{};
    for (final m in RegExp(
      r'<item id="([^"]+)" href="([^"]+)" media-type="[^"]+"[^>]*/>',
    ).allMatches(manifest)) {
      final id = m.group(1)!, href = m.group(2)!;
      if (ids.containsKey(id) ||
          !manifestPaths.add('EPUB/$href') ||
          !entries.containsKey('EPUB/$href'))
        _bad();
      ids[id] = href;
    }
    for (final n in actualInline.keys) {
      final item = '<item id="a$n" href="a$n.png" media-type="image/png"/>';
      if (ids['a$n'] != 'a$n.png' || !manifest.contains(item) || !pageChapters.containsKey(n)) _bad();
    }
    final expectedPaths = entries.keys
        .where((name) => name.startsWith('EPUB/') && name != 'EPUB/book.opf')
        .toSet();
    if (manifestPaths.length != expectedPaths.length ||
        !manifestPaths.containsAll(expectedPaths))
      _bad();
    final expectedSpine = <String>[];
    for (var n = 1; n <= output.ready; n++) {
      final name = pageChapters[n]!;
      if (expectedSpine.isEmpty || expectedSpine.last != name)
        expectedSpine.add(name);
    }
    final actualSpine = RegExp(r'<itemref idref="([^"]+)"/>')
        .allMatches(spine)
        .map((m) => ids[m.group(1)!])
        .toList();
    if (actualSpine.length != expectedSpine.length) _bad();
    for (var i = 0; i < actualSpine.length; i++) {
      if (actualSpine[i] != expectedSpine[i]) _bad();
    }
    for (final n in actualImages) {
      if (!pageChapters.containsKey(n)) _bad();
    }
  } finally {
    await f.close();
  }
}

String _randomId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

Future<void> _directory(Directory dir) async {
  final kind = await FileSystemEntity.type(dir.path, followLinks: false);
  if (kind == FileSystemEntityType.notFound) {
    await dir.create();
    return;
  }
  if (kind != FileSystemEntityType.directory) _bad();
}

/// Store v6 editions under one compact, case-insensitive-safe key derived
/// from the complete owner/source/revision tuple. The app-private root is
/// distinct from the older already owner-nested v3 conversion cache. No
/// path component comes directly from a user/account string. All full
/// identity fields remain independently verified inside each receipt.
Directory pdfV6CacheDirectory({
  required Directory root,
  required String ownerScope,
  required String rawId,
  PdfProgressiveEdition edition = defaultPdfProgressiveEdition,
}) {
  if (ownerScope.isEmpty || ownerScope.length > 512 || !_hex.hasMatch(rawId)) {
    _bad();
  }
  final owner = sha256.convert(utf8.encode(ownerScope)).toString();
  final key = sha256
      .convert(utf8.encode(jsonEncode([owner, rawId, edition.revision])))
      .toString();
  return Directory(p.join(root.path, edition.cacheDirectory, key));
}

Future<PdfV6Receipt> _verifiedPdfV6Receipt(
  Directory dir, {
  required String ownerDigest,
  required String rawId,
  required String webId,
  required int sourceBytes,
  PdfProgressiveEdition edition = defaultPdfProgressiveEdition,
  bool verify = true,
}) async {
  final generation = p.basename(dir.path);
  if (!_generation.hasMatch(generation) ||
      await FileSystemEntity.type(dir.path, followLinks: false) !=
          FileSystemEntityType.directory)
    _bad();
  final meta = File(p.join(dir.path, 'receipt.json')),
      file = File(p.join(dir.path, 'book.epub'));
  if (await FileSystemEntity.type(meta.path, followLinks: false) !=
          FileSystemEntityType.file ||
      await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file ||
      await meta.length() > 16 * 1024)
    _bad();
  final m = jsonDecode(await meta.readAsString());
  if (m is! Map ||
      m['schema'] != 1 ||
      m['revision'] != edition.revision ||
      m['generation'] != generation ||
      m['ownerDigest'] != ownerDigest ||
      m['rawId'] != rawId ||
      m['webId'] != webId ||
      m['sourceBytes'] != sourceBytes ||
      m['sha256'] is! String ||
      !_hex.hasMatch(m['sha256']))
    _bad();
  _keys(m, const {
    'schema',
    'revision',
    'generation',
    'ownerDigest',
    'rawId',
    'webId',
    'sourceBytes',
    'sha256',
    'createdAtMs',
    'output',
  });
  final output = PdfV6Output.fromJson(m['output']);
  final r = PdfV6Receipt(
    edition: edition,
    generation: generation,
    ownerDigest: ownerDigest,
    rawId: rawId,
    webId: webId,
    sourceBytes: sourceBytes,
    sha256Hex: m['sha256'],
    createdAtMs: _int(m['createdAtMs'], 1, 9007199254740991),
    output: output,
    file: file,
  );
  if (verify) {
    if (await file.length() != output.bytes ||
        (await sha256.bind(file.openRead()).first).toString() != r.sha256Hex)
      _bad();
    await validatePdfV6Archive(file, output, webId, edition: edition);
  }
  return r;
}

/// Read-only preference probe: only a committed, owner/source/revision
/// matching generation with verified archive and digest can take precedence
/// over an existing valid legacy edition. No lock, directory creation,
/// deletion or recovery cleanup; the active surface revalidates before use.
Future<bool> hasValidatedPdfV6Edition({
  required Directory root,
  required File source,
  required String ownerScope,
  required String rawId,
  required int sourceBytes,
  PdfProgressiveEdition edition = defaultPdfProgressiveEdition,
}) async {
  try {
    final cache = pdfV6CacheDirectory(
      root: root,
      ownerScope: ownerScope,
      rawId: rawId,
      edition: edition,
    );
    if (await FileSystemEntity.type(cache.path, followLinks: false) !=
            FileSystemEntityType.directory ||
        await FileSystemEntity.type(source.path, followLinks: false) !=
            FileSystemEntityType.file)
      return false;
    final owner = sha256.convert(utf8.encode(ownerScope)).toString();
    // No full raw digest unless at least one actual committed generation is present.
    final candidates = <Directory>[];
    await for (final entry in cache.list(followLinks: false)) {
      if (entry is Directory && _generation.hasMatch(p.basename(entry.path))) {
        candidates.add(entry);
      }
    }
    if (candidates.isEmpty) return false;
    final before = await source.stat();
    final webId = await nativePdfConversionId(source, rawId, sourceBytes);
    final after = await source.stat();
    if (after.size != sourceBytes || before.modified != after.modified)
      return false;
    for (final candidate in candidates) {
      try {
        await _verifiedPdfV6Receipt(
          candidate,
          ownerDigest: owner,
          rawId: rawId,
          webId: webId,
          sourceBytes: sourceBytes,
          edition: edition,
        );
        return true;
      } catch (_) {}
    }
  } catch (_) {}
  return false;
}

/// Same-volume unique directory rename atomically exposes both immutable EPUB
/// and receipt. The generation directories themselves form the commit index;
/// no Windows replace-existing-pointer behavior or old-file deletion required.
class PdfV6ReceiptStore {
  int targetPage = 1;
  static final _active = <String>{};
  // Remove generated content for this owner only. Keep the exact position
  // sidecar, which contains no book bytes and is verified on reimport.
  static Future<void> forgetCopies(
    Directory root,
    String ownerScope,
    String id,
  ) async {
    for (final edition in PdfProgressiveEdition.values) {
      final cache = pdfV6CacheDirectory(
        root: root,
        ownerScope: ownerScope,
        rawId: id,
        edition: edition,
      );
      if (await FileSystemEntity.type(cache.parent.path, followLinks: false) !=
              FileSystemEntityType.directory ||
          await FileSystemEntity.type(cache.path, followLinks: false) !=
              FileSystemEntityType.directory)
        continue;
      final key = cache.absolute.path;
      for (var n = 0; n < 40 && _active.contains(key); n++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      if (!_active.add(key)) throw StateError('Reading copy still open');
      RandomAccessFile? lock;
      try {
        final file = File(p.join(cache.path, 'conversion.lock'));
        final kind = await FileSystemEntity.type(file.path, followLinks: false);
        if (kind != FileSystemEntityType.notFound &&
            kind != FileSystemEntityType.file)
          _bad();
        lock = await file.open(mode: FileMode.append);
        await lock.lock(FileLock.exclusive);
        await for (final entry in cache.list(followLinks: false)) {
          final name = p.basename(entry.path);
          if (entry is Directory &&
              (_generation.hasMatch(name) || name.startsWith('.stage-'))) {
            await entry.delete(recursive: true);
          }
        }
      } finally {
        try {
          await lock?.close();
        } finally {
          _active.remove(key);
        }
      }
    }
  }

  final Directory cache;
  final PdfProgressiveEdition edition;
  final File source;
  final String ownerDigest, rawId, webId, token;
  final int sourceBytes;
  final DateTime _sourceModified;
  final RandomAccessFile _lock;
  final bool Function() _isCurrentOwner;
  RandomAccessFile? _writer, _sourceReader;
  Directory? _stage;
  PdfV6Output? _pending;
  PdfV6Receipt? _latest, _resume;
  Future<void> _tail = Future.value();
  bool _cancelled = false, _released = false;
  int _written = 0;
  final _pinned = <String>{};
  PdfV6ReceiptStore._(
    this.cache,
    this.edition,
    this.source,
    this.ownerDigest,
    this.rawId,
    this.webId,
    this.token,
    this.sourceBytes,
    this._sourceModified,
    this._lock,
    this._isCurrentOwner,
  );
  PdfV6Receipt? get latest => _latest;
  PdfV6Receipt? get resume => _resume;
  bool get cancelled => _cancelled;

  static Future<PdfV6ReceiptStore> prepare({
    required Directory root,
    required File source,
    required String ownerScope,
    required String rawId,
    required int sourceBytes,
    required String token,
    required bool Function() isCurrentOwner,
    PdfProgressiveEdition edition = defaultPdfProgressiveEdition,
    void Function(String stage)? onPrepareStage,
  }) async {
    // Fixed labels only. A caller may trace an exact synthetic proof;
    // no source paths, owner, identifiers, exceptions, or book data.
    void stage(String label) {
      try {
        onPrepareStage?.call(label);
      } catch (_) {}
    }

    stage('prepare-validate');
    if (!isCurrentOwner() ||
        ownerScope.isEmpty ||
        ownerScope.length > 512 ||
        !_hex.hasMatch(rawId) ||
        !_token.hasMatch(token) ||
        sourceBytes <= 0 ||
        sourceBytes > 200 * 1024 * 1024)
      _bad();
    stage('prepare-source-type');
    if (await FileSystemEntity.type(source.path, followLinks: false) !=
        FileSystemEntityType.file)
      _bad();
    stage('prepare-source-hash');
    final before = await source.stat();
    final webId = await nativePdfConversionId(source, rawId, sourceBytes),
        owner = sha256.convert(utf8.encode(ownerScope)).toString();
    final stat = await source.stat();
    if (stat.size != sourceBytes ||
        stat.modified != before.modified ||
        !isCurrentOwner())
      _bad();
    stage('prepare-root');
    await _directory(root);
    final base = Directory(p.join(root.path, edition.cacheDirectory));
    stage('prepare-base');
    await _directory(base);
    final cache = pdfV6CacheDirectory(
      root: root,
      ownerScope: ownerScope,
      rawId: rawId,
      edition: edition,
    );
    stage('prepare-cache');
    await _directory(cache);
    if (!_active.add(cache.absolute.path)) _bad();
    RandomAccessFile? lock;
    PdfV6ReceiptStore? store;
    try {
      stage('prepare-lock-open');
      final file = File(p.join(cache.path, 'conversion.lock')),
          kind = await FileSystemEntity.type(file.path, followLinks: false);
      if (kind != FileSystemEntityType.notFound &&
          kind != FileSystemEntityType.file)
        _bad();
      lock = await file.open(mode: FileMode.append);
      stage('prepare-lock-acquire');
      await lock.lock(FileLock.exclusive);
      store = PdfV6ReceiptStore._(
        cache,
        edition,
        source,
        owner,
        rawId,
        webId,
        token,
        sourceBytes,
        stat.modified,
        lock,
        isCurrentOwner,
      );
      if (!store._accept(token)) _bad();
      stage('prepare-source-open');
      store._sourceReader = await source.open();
      stage('prepare-cleanup');
      await store._cleanupAbandonedStages();
      stage('prepare-recover');
      store._latest = await store._recover();
      if (store._latest?.isFinal == false) store._resume = store._latest;
      if (!store._accept(token)) _bad();
      stage('prepare-ready');
      return store;
    } catch (_) {
      if (store != null) {
        await store.close();
      } else {
        try {
          await lock?.close();
        } catch (_) {}
        _active.remove(cache.absolute.path);
      }
      rethrow;
    }
  }

  bool _accept(String candidate) =>
      !_cancelled && !_released && candidate == token && _isCurrentOwner();
  Future<T> _serial<T>(Future<T> Function() task) {
    final next = _tail.then((_) => task());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  Future<bool> _unchanged() async {
    final stat = await source.stat();
    return stat.type == FileSystemEntityType.file &&
        stat.size == sourceBytes &&
        stat.modified == _sourceModified;
  }

  Future<PdfV6Receipt> _readReceipt(Directory dir, {bool verify = true}) =>
      _verifiedPdfV6Receipt(
        dir,
        ownerDigest: ownerDigest,
        rawId: rawId,
        webId: webId,
        sourceBytes: sourceBytes,
        edition: edition,
        verify: verify,
      );

  Future<void> _cleanupAbandonedStages() async {
    await for (final entity in cache.list(followLinks: false)) {
      if (entity is Directory &&
          p.basename(entity.path).startsWith(".stage-") &&
          await FileSystemEntity.type(entity.path, followLinks: false) ==
              FileSystemEntityType.directory) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  Future<PdfV6Receipt?> _recover() async {
    final candidates = <PdfV6Receipt>[];
    await for (final entity in cache.list(followLinks: false)) {
      if (entity is! Directory ||
          !_generation.hasMatch(p.basename(entity.path)))
        continue;
      try {
        candidates.add(await _readReceipt(entity, verify: false));
      } catch (_) {}
    }
    candidates.sort((a, b) {
      final progress = b.output.ready.compareTo(a.output.ready);
      return progress == 0 ? b.createdAtMs.compareTo(a.createdAtMs) : progress;
    });
    for (final c in candidates) {
      try {
        return await _readReceipt(c.file.parent);
      } catch (_) {}
    }
    return null;
  }

  Future<String> readSource(String candidate, int begin, int end) =>
      _serial(() async {
        if (!_accept(candidate) ||
            _sourceReader == null ||
            begin < 0 ||
            end <= begin ||
            end > sourceBytes ||
            end - begin > pdfV6Chunk ||
            !await _unchanged())
          _bad();
        final bytes = await _at(_sourceReader!, begin, end - begin);
        if (!_accept(candidate)) _bad();
        return base64Encode(bytes);
      });
  Future<String> readCheckpoint(String candidate, int begin, int end) =>
      _serial(() async {
        final r = _resume;
        if (!_accept(candidate) ||
            r == null ||
            _pending != null ||
            begin < 0 ||
            end <= begin ||
            end > r.output.bytes ||
            end - begin > pdfV6Chunk)
          _bad();
        // Fixed immutable prepared generation; full digest and ZIP verified on open.
        if (await FileSystemEntity.type(r.file.path, followLinks: false) !=
                FileSystemEntityType.file ||
            await r.file.length() != r.output.bytes)
          _bad();
        final f = await r.file.open();
        try {
          final bytes = await _at(f, begin, end - begin);
          if (!_accept(candidate)) _bad();
          return base64Encode(bytes);
        } finally {
          await f.close();
        }
      });
  Future<bool> start(String candidate, Object? data) => _serial(() async {
    if (!_accept(candidate) ||
        _pending != null ||
        _writer != null ||
        !await _unchanged())
      return false;
    try {
      final output = PdfV6Output.fromJson(data);
      if (!output.follows(_latest?.output,targetPage:targetPage)) return false;
      _stage = await cache.createTemp('.stage-');
      _writer = await File(p.join(_stage!.path, 'book.epub'))
          .open(mode: FileMode.write);
      _pending = output;
      _written = 0;
      if (!_accept(candidate)) {
        await _discardStage();
        return false;
      }
      return true;
    } catch (_) {
      await _discardStage();
      return false;
    }
  });
  Future<bool> write(String candidate, int offset, String payload) =>
      _serial(() async {
        if (!_accept(candidate) ||
            _pending == null ||
            _writer == null ||
            offset != _written ||
            payload.length > 4 * ((pdfV6Chunk + 2) ~/ 3))
          return false;
        try {
          final bytes = base64Decode(payload);
          if (bytes.isEmpty ||
              bytes.length > pdfV6Chunk ||
              _written + bytes.length > _pending!.bytes)
            return false;
          await _writer!.writeFrom(bytes);
          _written += bytes.length;
          return _accept(candidate);
        } catch (_) {
          return false;
        }
      });
  Future<PdfV6Receipt?> commit(String candidate, Object? data) =>
      _serial(() async {
        if (!_accept(candidate) ||
            _pending == null ||
            _writer == null ||
            _stage == null)
          return null;
        try {
          final output = PdfV6Output.fromJson(data);
          if (!output.same(_pending!) ||
              _written != output.bytes ||
              !await _unchanged())
            _bad();
          await _writer!.flush();
          await _writer!.close();
          _writer = null;
          final file = File(p.join(_stage!.path, 'book.epub'));
          await validatePdfV6Archive(file, output, webId, edition: edition);
          final digest = (await sha256.bind(file.openRead()).first).toString();
          if (output.kind == 'final' &&
              await nativePdfConversionId(source, rawId, sourceBytes) != webId)
            _bad();
          if (!await _unchanged() || !_accept(candidate)) _bad();
          final generation = 'g-' + _randomId(),
              target = Directory(p.join(cache.path, generation));
          final receipt = PdfV6Receipt(
            edition: edition,
            generation: generation,
            ownerDigest: ownerDigest,
            rawId: rawId,
            webId: webId,
            sourceBytes: sourceBytes,
            sha256Hex: digest,
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
            output: output,
            file: File(p.join(target.path, 'book.epub')),
          );
          await File(p.join(_stage!.path, 'receipt.json'))
              .writeAsString(jsonEncode(receipt.toJson()), flush: true);
          if (!await _unchanged() ||
              await FileSystemEntity.type(target.path, followLinks: false) !=
                  FileSystemEntityType.notFound ||
              !_accept(candidate))
            _bad();
          // Atomic rename is the linearization point. Cancellation immediately
          // before it discards the stage; cancellation concurrent with atomic
          // publication safely retains the fully sealed generation.
          await _stage!.rename(target.path);
          _stage = null;
          _pending = null;
          _written = 0;
          _latest = receipt;
          return receipt;
        } catch (_) {
          await _discardStage();
          return null;
        }
      });
  Future<void> _discardStage() async {
    try {
      await _writer?.close();
    } catch (_) {}
    _writer = null;
    _pending = null;
    _written = 0;
    final stage = _stage;
    _stage = null;
    if (stage != null) {
      try {
        await stage.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// UI must pin every generation it is actively reading before pruning.
  /// Retain latest and previous verified generation plus explicit reader pins.
  void pin(String id) {
    if (!_generation.hasMatch(id)) _bad();
    _pinned.add(id);
  }

  void unpin(String id) => _pinned.remove(id);
  Future<void> pruneRetired() => _serial(() async {
    final latest = _latest;
    if (!_accept(token) || latest == null) return;
    final keep = {
      latest.generation,
      if (_resume != null) _resume!.generation,
      ..._pinned,
    };
    final prior = <PdfV6Receipt>[];
    await for (final entity in cache.list(followLinks: false)) {
      if (entity is! Directory ||
          !_generation.hasMatch(p.basename(entity.path)) ||
          keep.contains(p.basename(entity.path)))
        continue;
      try {
        prior.add(await _readReceipt(entity, verify: false));
      } catch (_) {}
    }
    prior.sort((a, b) {
      final progress = b.output.ready.compareTo(a.output.ready);
      return progress == 0 ? b.createdAtMs.compareTo(a.createdAtMs) : progress;
    });
    for (final r in prior) {
      try {
        await _readReceipt(r.file.parent);
        keep.add(r.generation);
        break;
      } catch (_) {}
    }
    for (final r in prior) {
      if (_accept(token) && !keep.contains(r.generation)) {
        try {
          final isDirectory =
              await FileSystemEntity.type(
                r.file.parent.path,
                followLinks: false,
              ) ==
              FileSystemEntityType.directory;
          // Reader pins may be added while prior receipt validation is
          // awaiting IO. Recheck immediately before the deletion invocation.
          // Host must keep each offered/displayed generation pre-pinned;
          // a new offer must never target something already being retired.
          if (isDirectory &&
              _accept(token) &&
              !_pinned.contains(r.generation) &&
              _latest?.generation != r.generation &&
              _resume?.generation != r.generation) {
            await r.file.parent.delete(recursive: true);
          }
        } catch (_) {}
      }
    }
  });

  /// Stop converter writes without releasing the owner/source lock. Keep
  /// the currently pinned committed generation readable until route disposal.
  Future<void> pause() async {
    if (_released) return;
    _cancelled = true;
    await _serial(() async {
      if (_released) return;
      await _discardStage();
      try {
        await _sourceReader?.close();
      } catch (_) {}
      _sourceReader = null;
    });
  }

  Future<void> close() async {
    if (_released) return;
    _cancelled = true;
    await _serial(() async {
      if (_released) return;
      await _discardStage();
      try {
        await _sourceReader?.close();
      } catch (_) {}
      _sourceReader = null;
      try {
        await _lock.unlock();
      } catch (_) {}
      try {
        await _lock.close();
      } catch (_) {}
      _released = true;
      _active.remove(cache.absolute.path);
    });
  }
}
