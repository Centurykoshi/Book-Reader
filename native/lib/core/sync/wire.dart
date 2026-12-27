import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

import '../book.dart';
import '../dictionary_meaning.dart';

enum SyncKind { vocabulary, shelf, appearance }

final _hex = RegExp(r'^[0-9a-f]{64}$');
final _jsTrim = RegExp(
  r'^[\u0009-\u000d\u0020\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000\ufeff]+|[\u0009-\u000d\u0020\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000\ufeff]+$',
);
String jsTrim(String text) => text.replaceAll(_jsTrim, '');

/// ECMAScript's lowercase uses Unicode default case conversion. The
/// unconditional dotted-I expansion is not guaranteed by Dart's simple
/// casing. Final sigma also needs the surrounding cased context.
String jsLower(String text) {
  final points = text.runes.toList();
  bool cased(int n) {
    final s = String.fromCharCode(n);
    return s.toUpperCase() != s.toLowerCase();
  }

  // Unicode case-ignorable marks and punctuation around Greek sigma.
  final ignorable = RegExp(
    r"^[\p{Mn}\p{Me}\p{Cf}\p{Lm}\p{Sk}'’·:\u0387]$",
    unicode: true,
  );
  bool finalSigma(int i) {
    bool before = false;
    for (int j = i - 1; j >= 0; j--) {
      if (ignorable.hasMatch(String.fromCharCode(points[j]))) continue;
      before = cased(points[j]);
      break;
    }
    if (!before) return false;
    for (int j = i + 1; j < points.length; j++) {
      if (ignorable.hasMatch(String.fromCharCode(points[j]))) continue;
      return !cased(points[j]);
    }
    return true;
  }

  final b = StringBuffer();
  for (int i = 0; i < points.length; i++) {
    final cp = points[i];
    if (cp == 0x130) {
      b.write('i\u0307');
    } else if (cp == 0x3a3) {
      b.write(finalSigma(i) ? 'ς' : 'σ');
    } else {
      b.write(String.fromCharCode(cp).toLowerCase());
    }
  }
  return b.toString();
}

String canonicalVocabularyIdentity(
  String term,
  String pos,
  String definition,
) => jsonEncode([
  jsLower(jsTrim(unorm.nfkc(term))),
  jsLower(jsTrim(unorm.nfkc(pos))),
  jsTrim(unorm.nfkc(definition)),
]);
String canonicalVocabularyKey(String term, String pos, String definition) =>
    sha256
        .convert(
          utf8.encode(canonicalVocabularyIdentity(term, pos, definition)),
        )
        .toString();

Map<String, dynamic> _map(Object? x) {
  if (x is! Map || x.keys.any((k) => k is! String))
    throw const FormatException('Expected object');
  return Map<String, dynamic>.from(x);
}

void _only(
  Map<String, dynamic> m,
  Set<String> fields, {
  Set<String>? requiredFields,
}) {
  if (m.keys.any((k) => !fields.contains(k)) ||
      !(requiredFields ?? fields).every(m.containsKey))
    throw const FormatException('Unexpected sync fields');
}

int _stamp(Object? x, {bool allowZero = false}) {
  if (x is! int || x < (allowZero ? 0 : 1) || x > 9007199254740991)
    throw const FormatException('Invalid timestamp');
  return x;
}

String _string(Object? x, int max, {bool empty = false}) {
  if (x is! String || x.length > max || (!empty && jsTrim(x).isEmpty))
    throw const FormatException('Invalid text');
  return x;
}

List<String> _words(Object? x) {
  if (x is! List || x.length > 30)
    throw const FormatException('Invalid word list');
  return x.map((v) => jsTrim(_string(v, 200))).toList();
}

Map<String, dynamic> _copy(Map<String, dynamic> x) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(x)));
String _checkKey(Object? key) {
  if (key is! String || !_hex.hasMatch(key))
    throw const FormatException('Invalid dictionary identity');
  return key;
}

/// A vocabulary wire record has exactly the fields allowed by the existing
/// production web API. No book, passage, location, local path or annotations.
class VocabularyWire {
  final String key;
  final int at;
  final bool deleted;
  final Map<String, dynamic> _value;
  VocabularyWire._(this.key, this.at, this.deleted, this._value);
  Map<String, dynamic> get json => _copy(_value);
  static VocabularyWire fromJson(Object? raw) {
    final x = _map(raw);
    final key = _checkKey(x['key']), at = _stamp(x['at']);
    if (x['deleted'] == true) {
      _only(x, {'key', 'at', 'deleted'});
      return VocabularyWire._(key, at, true, {
        'key': key,
        'at': at,
        'deleted': true,
      });
    }
    if (x['deleted'] != false)
      throw const FormatException('Invalid deletion flag');
    _only(x, {'key', 'at', 'deleted', 'term', 'sense', 'separateHindi'});
    final term = jsTrim(_string(x['term'], 200)), s = _map(x['sense']);
    _only(s, {'pos', 'definition', 'synonyms', 'hi', 'source'});
    final pos = jsTrim(_string(s['pos'], 100, empty: true)),
        definition = jsTrim(_string(s['definition'], 2500));
    final source = s['source'];
    if (source != 'WordNet 3.0' && source != 'Wiktionary')
      throw const FormatException('Unsupported cloud dictionary source');
    if (canonicalVocabularyKey(term, pos, definition) != key)
      throw const FormatException('Dictionary identity mismatch');
    final value = {
      'key': key,
      'at': at,
      'deleted': false,
      'term': term,
      'sense': {
        'pos': pos,
        'definition': definition,
        'synonyms': _words(s['synonyms']),
        'hi': _words(s['hi']),
        'source': source,
      },
      'separateHindi': _words(x['separateHindi']),
    };
    if (utf8.encode(jsonEncode(value)).length > 24000)
      throw const FormatException('Meaning too large for sync');
    return VocabularyWire._(key, at, false, value);
  }

  /// FreeDict-only definitions remain local until web schema explicitly supports them.
  static VocabularyWire? fromMeaning(DictionaryMeaning m, int at) {
    if (m.source != 'WordNet 3.0' && m.source != 'Wiktionary') return null;
    List<String> safe(List<String> items) => items
        .map(jsTrim)
        .where((x) => x.isNotEmpty && x.length <= 200)
        .take(30)
        .toList();
    final key = canonicalVocabularyKey(m.term, m.pos, m.definition);
    return fromJson({
      'key': key,
      'at': at,
      'deleted': false,
      'term': m.term,
      'sense': {
        'pos': m.pos,
        'definition': m.definition,
        'synonyms': safe(m.synonyms),
        'hi': safe(m.hindi),
        'source': m.source,
      },
      'separateHindi': <String>[],
    });
  }

  static VocabularyWire tombstone(String key, int at) =>
      fromJson({'key': key, 'at': at, 'deleted': true});
  bool newerThan(VocabularyWire? old) =>
      old == null || at > old.at || (at == old.at && deleted && !old.deleted);
  DictionaryMeaning? toMeaning() {
    if (deleted) return null;
    final s = _value['sense'] as Map;
    return DictionaryMeaning(
      term: _value['term'],
      pos: s['pos'],
      definition: s['definition'],
      source: s['source'],
      synonyms: List<String>.from(s['synonyms']),
      hindi: {
        ...List<String>.from(s['hi']),
        ...List<String>.from(_value['separateHindi']),
      }.toList(),
    );
  }
}

/// Exact existing web PDF source key. Web hashes each fixed 4MiB chunk,
/// then hashes eight-byte big-endian original size + concatenated hashes.
/// Native original raw SHA remains its local file identity.
Future<String> webShelfKeyFor(NativeBook book) async {
  if (book.format == BookFormat.epub) return 'file:${_checkKey(book.id)}';
  final file = File(book.localPath), n = await file.length();
  if (n != book.bytes || n <= 0 || n > 150 * 1024 * 1024)
    throw const FormatException(
      'PDF source size mismatch or unsupported for sync',
    );
  const step = 4 * 1024 * 1024;
  final digestInput = BytesBuilder(copy: false);
  final header = ByteData(8)..setUint64(0, n, Endian.big);
  digestInput.add(header.buffer.asUint8List());
  final raw = await file.open();
  try {
    for (int remain = n; remain > 0; remain -= step) {
      final count = remain < step ? remain : step;
      final bytes = await raw.read(count);
      if (bytes.length != count)
        throw const FileSystemException('PDF original changed during hashing');
      digestInput.add(sha256.convert(bytes).bytes);
    }
  } finally {
    await raw.close();
  }
  return 'pdf:${sha256.convert(digestInput.takeBytes())}';
}

String safeShelfName(String name, String ext) {
  final last = name.split(RegExp(r'[/\\]')).last;
  final clean = String.fromCharCodes(
    last.runes.where((x) => x >= 32 && x != 127),
  ).trim();
  final stem = clean
      .replaceFirst(RegExp(r'\.' + ext + r'$', caseSensitive: false), '')
      .trim();
  return '${stem.isEmpty
      ? 'Untitled book'
      : stem.length > 194
      ? stem.substring(0, 194)
      : stem}.$ext';
}

class ShelfWire {
  final String key;
  final int at;
  final Map<String, dynamic> _value;
  ShelfWire._(this.key, this.at, this._value);
  Map<String, dynamic> get json => _copy(_value);
  static ShelfWire fromJson(Object? raw) {
    final x = _map(raw);
    _only(x, {'key', 'name', 'ext', 'size', 'progress'});
    final key = _string(x['key'], 69), ext = x['ext'];
    if (ext != 'pdf' && ext != 'epub')
      throw const FormatException('Unsupported shelf format');
    final prefix = ext == 'pdf' ? 'pdf:' : 'file:';
    if (!key.startsWith(prefix) || !_hex.hasMatch(key.substring(prefix.length)))
      throw const FormatException('Invalid shelf identity');
    final name = _string(x['name'], 200);
    if (name.runes.any((c) => c < 32 || c == 127 || c == 47 || c == 92))
      throw const FormatException('Invalid shelf name');
    final size = x['size'];
    if (size is! int || size < 1 || size > 150 * 1024 * 1024)
      throw const FormatException('Invalid shelf byte count');
    Map<String, dynamic>? progress;
    int at = 0;
    if (x['progress'] != null) {
      final p = _map(x['progress']);
      _only(
        p,
        {'at', 'variant', 'page', 'fraction', 'cfi'},
        requiredFields: {'at', 'variant'},
      );
      at = _stamp(p['at']);
      final variant = _string(p['variant'], 60);
      if (!RegExp(r'^[a-z0-9-]{1,60}$').hasMatch(variant))
        throw const FormatException('Invalid representation');
      progress = {'at': at, 'variant': variant};
      if (p.containsKey('page')) {
        final v = p['page'];
        if (v is! int || v < 1 || v > 1000000)
          throw const FormatException('Invalid page');
        progress['page'] = v;
      }
      if (p.containsKey('fraction')) {
        final v = p['fraction'];
        if (v is! num || !v.isFinite || v < 0 || v > 1)
          throw const FormatException('Invalid fraction');
        progress['fraction'] = v;
      }
      if (p.containsKey('cfi')) {
        final v = _string(p['cfi'], 1800);
        if (!RegExp(r'^epubcfi\([^\r\n]+\)$').hasMatch(v) || v.length < 8)
          throw const FormatException('Invalid CFI');
        progress['cfi'] = v;
      }
      if (progress.length == 2)
        throw const FormatException('Missing reading position');
    }
    return ShelfWire._(key, at, {
      'key': key,
      'name': name,
      'ext': ext,
      'size': size,
      'progress': progress,
    });
  }

  static Future<ShelfWire> fromBook(
    NativeBook book, {
    required int at,
    ReaderPosition? position,
    String? variant,
  }) async {
    final key = await webShelfKeyFor(book), ext = book.format.name;
    final p = position;
    return fromJson({
      'key': key,
      'name': safeShelfName(book.name, ext),
      'ext': ext,
      'size': book.bytes,
      'progress': p == null
          ? null
          : {
              'at': at,
              'variant': variant ?? ext,
              if (p.page != null) 'page': p.page,
              'fraction': p.fraction,
              if (p.cfi != null &&
                  p.cfi!.length <= 1800 &&
                  RegExp(r'^epubcfi\([^\r\n]+\)$').hasMatch(p.cfi!))
                'cfi': p.cfi,
            },
    });
  }

  bool newerThan(ShelfWire? old) => old == null || at > old.at;

  /// Remote CFI/page exact only for same variant, otherwise portable fraction.
  ReaderPosition? positionForVariant(String variant) {
    final p = _value['progress'];
    if (p is! Map) return null;
    if (p['variant'] == variant)
      return ReaderPosition.fromJson(Map<String, dynamic>.from(p));
    if (p['fraction'] is num)
      return ReaderPosition(fraction: (p['fraction'] as num).toDouble());
    return null;
  }
}

/// Generic envelope for native-only gateway. Gets only validated domain data.
class NativeSyncRecord {
  final SyncKind kind;
  final String key;
  final int at;
  final Map<String, dynamic> _wire;
  NativeSyncRecord._(this.kind, this.key, this.at, this._wire);
  Map<String, dynamic> get wire => _copy(_wire);
  static NativeSyncRecord vocabulary(VocabularyWire x) =>
      NativeSyncRecord._(SyncKind.vocabulary, x.key, x.at, x.json);
  static NativeSyncRecord shelf(ShelfWire x) =>
      NativeSyncRecord._(SyncKind.shelf, x.key, x.at, x.json);
  static NativeSyncRecord appearance(Object? raw) {
    final x = _map(raw);
    // Native gateway accepts only an appearance patch. Server merges it
    // with the existing saved preset list, rather than replacing the list.
    _only(
      x,
      {'at', 'selected', 'preset', 'highlightColor', 'customHighlightColor'},
      requiredFields: {'at', 'selected'},
    );
    final at = _stamp(x['at']);
    final selected = _string(x['selected'], 43);
    final preset = x['preset'];
    final custom = RegExp(r'^custom-[a-f0-9-]{10,36}$');
    final colors = RegExp(r'^#[0-9a-f]{6}$');
    if (!{'light', 'dark', 'sepia', 'rose', 'slate'}.contains(selected) &&
        !custom.hasMatch(selected))
      throw const FormatException('Invalid appearance theme');
    final allowed = {
      'id',
      'name',
      'base',
      'paper',
      'text',
      'font',
      'size',
      'spacing',
      'measure',
      'fontFamily',
      'margin',
      'letterSpacing',
      'wordSpacing',
      'paragraphSpacing',
      'alignment',
    };
    Map<String, dynamic>? p;
    if (preset != null) {
      p = _map(preset);
      _only(
        p,
        allowed,
        requiredFields: {
          'id',
          'name',
          'base',
          'paper',
          'text',
          'font',
          'size',
          'spacing',
          'measure',
        },
      );
      if (p['id'] != selected || !custom.hasMatch(selected))
        throw const FormatException('Invalid preset identity');
      if (!{'light', 'dark', 'sepia', 'rose', 'slate'}.contains(p['base']) ||
          !{'default', 'georgia', 'sans', 'mono'}.contains(p['font']))
        throw const FormatException('Invalid preset type');
      _string(p['name'], 40);
      if (!colors.hasMatch(_string(p['paper'], 7)) ||
          !colors.hasMatch(_string(p['text'], 7)))
        throw const FormatException('Invalid paper or ink');
      void range(String field, double lo, double hi, {bool integer = false}) {
        if (!p!.containsKey(field)) return;
        final v = p[field];
        if (v is! num ||
            !v.isFinite ||
            v < lo ||
            v > hi ||
            (integer && v is! int))
          throw const FormatException('Invalid typography setting');
      }

      range('size', 14, 32, integer: true);
      range('spacing', 1.3, 2.4);
      range('measure', 38, 90, integer: true);
      range('margin', 0, 48, integer: true);
      range('letterSpacing', -.03, .16);
      range('wordSpacing', 0, .4);
      range('paragraphSpacing', 0, 2);
      if (p.containsKey('fontFamily') &&
          !RegExp(
            r'^[\p{L}\p{M}\p{N} ._-]{1,80}$',
            unicode: true,
          ).hasMatch(_string(p['fontFamily'], 80)))
        throw const FormatException('Invalid font family');
      if (p.containsKey('alignment') &&
          !{'start', 'center', 'justify'}.contains(p['alignment']))
        throw const FormatException('Invalid alignment');
    }
    for (final field in ['highlightColor', 'customHighlightColor']) {
      if (x.containsKey(field) && !colors.hasMatch(_string(x[field], 7)))
        throw const FormatException('Invalid highlight preference');
    }
    return NativeSyncRecord._(SyncKind.appearance, 'appearance', at, _copy(x));
  }

  static NativeSyncRecord fromWire(SyncKind kind, Object? wire) =>
      switch (kind) {
        SyncKind.vocabulary => vocabulary(VocabularyWire.fromJson(wire)),
        SyncKind.shelf => shelf(ShelfWire.fromJson(wire)),
        SyncKind.appearance => appearance(wire),
      };
  factory NativeSyncRecord.fromJson(Object? raw) {
    final x = _map(raw);
    _only(x, {'kind', 'record'});
    return fromWire(SyncKind.values.byName(x['kind'] as String), x['record']);
  }
  Map<String, dynamic> toJson() => {'kind': kind.name, 'record': wire};
  String get slot => '${kind.name}:$key';
  bool newerThan(NativeSyncRecord? old) {
    if (old == null) return true;
    if (old.slot != slot) throw StateError('Incompatible sync records');
    switch (kind) {
      case SyncKind.vocabulary:
        return VocabularyWire.fromJson(_wire)
            .newerThan(VocabularyWire.fromJson(old._wire));
      case SyncKind.shelf:
        return at > old.at;
      case SyncKind.appearance:
        return at > old.at;
    }
  }
}
