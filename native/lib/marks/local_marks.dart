import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../core/local_json.dart';

typedef MarkJson = Map<String, dynamic>;
final _hex = RegExp(r'^#[0-9a-fA-F]{6}$');
final _id = RegExp(r'^[0-9a-f]{64}$');
bool goodCfi(Object? c) =>
    c is String &&
    c.length <= 4096 &&
    c.startsWith('epubcfi(') &&
    c.endsWith(')') &&
    !c.contains(RegExp(r'[\x00-\x1f]'));
const maxMarks = 3000;

class MarkTarget {
  final String variant, excerpt;
  final MarkJson anchor;
  MarkTarget._(this.variant, this.anchor, this.excerpt);
  factory MarkTarget.parse(String variant, MarkJson anchor, String text) {
    if (text.trim().isEmpty ||
        text.length > 5000 ||
        !RegExp(r'^[a-z0-9-]{1,80}$').hasMatch(variant))
      throw const FormatException('Invalid annotation target');
    late MarkJson safe;
    if (variant == 'pdf' && anchor['kind'] == 'pdf') {
      final page = anchor['page'], rects = anchor['rects'];
      if (page is! int ||
          page < 1 ||
          rects is! List ||
          rects.isEmpty ||
          rects.length > 150)
        throw const FormatException('Invalid page range');
      safe = {
        'kind': 'pdf',
        'page': page,
        'rects': List.unmodifiable(
          rects.map((e) {
            if (e is! Map) throw const FormatException('Invalid rectangle');
            final r = <String, double>{};
            for (final k in ['x', 'y', 'w', 'h']) {
              final n = e[k];
              if (n is! num || !n.isFinite || n < 0 || n > 1)
                throw const FormatException('Invalid rectangle');
              r[k] = n.toDouble();
            }
            if (r['w']! <= 0 ||
                r['h']! <= 0 ||
                r['x']! + r['w']! > 1.000001 ||
                r['y']! + r['h']! > 1.000001)
              throw const FormatException('Invalid bounds');
            return Map.unmodifiable(r);
          }),
        ),
      };
    } else if ((variant == 'epub' || variant.startsWith('reflow-')) &&
        anchor['kind'] == 'epub' &&
        goodCfi(anchor['cfi'])) {
      safe = {'kind': 'epub', 'cfi': anchor['cfi']};
    } else {
      throw const FormatException('Invalid reading edition');
    }
    final normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return MarkTarget._(
      variant,
      Map.unmodifiable(safe),
      normalized.substring(0, min(normalized.length, 420)),
    );
  }
  bool matches(MarkTarget other) {
    if (variant != other.variant || anchor['kind'] != other.anchor['kind'])
      return false;
    if (anchor['kind'] == 'epub') return anchor['cfi'] == other.anchor['cfi'];
    if (anchor['page'] != other.anchor['page']) return false;
    final a = anchor['rects'] as List, b = other.anchor['rects'] as List;
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++)
      for (final key in ['x', 'y', 'w', 'h'])
        if (((a[i][key] as num) - (b[i][key] as num)).abs() >= .003)
          return false;
    return true;
  }
}

class LocalMark {
  final MarkTarget target;
  final String id, note;
  final String? color;
  final bool highlight;
  final int created, updated;
  const LocalMark(
    this.target,
    this.id,
    this.note,
    this.color,
    this.highlight,
    this.created,
    this.updated,
  );
  MarkJson toJson() => {
    'variant': target.variant,
    'anchor': target.anchor,
    'excerpt': target.excerpt,
    'id': id,
    'note': note,
    'highlightColor': color,
    'highlight': highlight,
    'created': created,
    'updated': updated,
  };
  MarkJson toPaint() => {
    'anchor': target.anchor,
    'highlight': highlight,
    'highlightColor': color,
    'hasNote': note.isNotEmpty,
  };
  factory LocalMark.parse(MarkJson j) {
    final color = j['highlightColor'];
    if (j['id'] is! String ||
        j['note'] is! String ||
        (j['note'] as String).length > 4000 ||
        j['highlight'] is! bool ||
        (color != null && (color is! String || !_hex.hasMatch(color))))
      throw const FormatException('Invalid saved mark');
    final t = MarkTarget.parse(
      j['variant'] as String,
      Map<String, dynamic>.from(j['anchor'] as Map),
      j['excerpt'] as String,
    );
    return LocalMark(
      t,
      j['id'],
      j['note'],
      color as String?,
      j['highlight'],
      j['created'] as int,
      j['updated'] as int,
    );
  }
}

/// Local device data, deliberately independent of cloud journals; identical bytes
/// under another account have a different file, and different editions have different anchors.
class LocalMarks {
  final File file;
  final String bookId;
  static final _tails = <String, Future<void>>{};
  LocalMarks(Directory root, String? owner, this.bookId)
    : file = File(
        p.join(
          root.path,
          'marks-v1',
          owner == null
              ? 'guest'
              : 'user-${sha256.convert(utf8.encode(owner))}',
          '$bookId.json',
        ),
      ) {
    if (!_id.hasMatch(bookId) || owner != null && owner.trim().isEmpty)
      throw const FormatException('Invalid mark scope');
  }
  Future<T> _serial<T>(Future<T> Function() f) {
    final key = file.absolute.path;
    final task = (_tails[key] ?? Future<void>.value()).then((_) => f());
    final tail = task.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _tails[key] = tail;
    tail.then((_) {
      if (identical(_tails[key], tail)) _tails.remove(key);
    });
    return task;
  }

  Future<List<LocalMark>> _read() async {
    final raw = await LocalJson(file).read();
    if (raw.isEmpty) return [];
    final rows = raw['marks'];
    if (raw['version'] != 1 ||
        raw['bookId'] != bookId ||
        rows is! List ||
        rows.length > maxMarks)
      throw const FormatException('Unexpected reading marks');
    return rows
        .map((e) => LocalMark.parse(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Same owner and raw book only. Callers must retain the edition on each row.
  Future<List<LocalMark>> listAll() => _serial(
    () async => (await _read())..sort((a, b) => b.updated.compareTo(a.updated)),
  );

  Future<List<LocalMark>> list(String edition) => _serial(
    () async =>
        (await _read()).where((e) => e.target.variant == edition).toList()
          ..sort((a, b) => b.updated.compareTo(a.updated)),
  );
  Future<void> edit(
    MarkTarget t, {
    bool? highlight,
    String? note,
    String? selectedColor,
    bool Function()? isCurrent,
  }) => _serial(() async {
    if (isCurrent?.call() == false)
      throw StateError('This book is no longer active.');
    final rows = await _read();
    final i = rows.indexWhere((e) => e.target.matches(t)),
        old = i < 0 ? null : rows[i];
    final h = highlight ?? old?.highlight ?? false;
    final n = (note ?? old?.note ?? '').trim();
    if (n.length > 4000)
      throw const FormatException('Note exceeds 4000 characters');
    if (old == null && !h && n.isEmpty) return;
    if (old == null && rows.length >= maxMarks)
      throw StateError('This book has reached its mark limit.');
    final color = highlight == true && old?.highlight != true
        ? (_hex.hasMatch(selectedColor ?? '')
              ? selectedColor!.toLowerCase()
              : '#e5b744')
        : old?.color;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (i >= 0) rows.removeAt(i);
    if (h || n.isNotEmpty)
      rows.add(
        LocalMark(
          t,
          old?.id ??
              List.generate(
                16,
                (_) => Random.secure()
                    .nextInt(256)
                    .toRadixString(16)
                    .padLeft(2, '0'),
              ).join(),
          n,
          color,
          h,
          old?.created ?? now,
          now,
        ),
      );
    if (isCurrent?.call() == false)
      throw StateError('This book is no longer active.');
    await LocalJson(file).write({
      'version': 1,
      'bookId': bookId,
      'marks': rows.map((e) => e.toJson()).toList(),
    });
  });
}
