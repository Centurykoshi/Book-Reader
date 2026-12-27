import 'dart:io';

import 'package:path/path.dart' as p;

enum BookFormat { pdf, epub }

class ReaderPosition {
  final int? page, pageCount;
  final String? cfi;
  final String? chapter, representation;
  final double fraction;
  final double? pageOffset;
  const ReaderPosition({
    this.page,
    this.pageCount,
    this.cfi,
    this.chapter,
    this.fraction = 0,
    this.pageOffset,
    this.representation,
  });
  Map<String, dynamic> toJson() => {
    if (page != null) 'page': page,
    if (pageCount != null) 'pageCount': pageCount,
    if (cfi != null) 'cfi': cfi,
    if (chapter != null) 'chapter': chapter,
    if (representation != null) 'representation': representation,
    if (pageOffset != null && pageOffset!.isFinite)
      'pageOffset': pageOffset!.clamp(0, 1).toDouble(),
    'fraction': fraction.isFinite ? fraction.clamp(0, 1).toDouble() : 0,
  };
  factory ReaderPosition.fromJson(Map<String, dynamic> json) => ReaderPosition(
    pageCount: json['pageCount'] is int && json['pageCount'] > 0
        ? json['pageCount'] as int
        : null,
    page: json['page'] is int && json['page'] > 0 ? json['page'] as int : null,
    cfi: json['cfi'] is String ? json['cfi'] as String : null,
    chapter: json['chapter'] is String ? json['chapter'] as String : null,
    representation:
        json['representation'] is String &&
            RegExp(r'^[a-z0-9-]{1,60}$').hasMatch(json['representation'])
        ? json['representation'] as String
        : null,
    pageOffset:
        json['pageOffset'] is num && (json['pageOffset'] as num).isFinite
        ? (json['pageOffset'] as num).clamp(0, 1).toDouble()
        : null,
    fraction: json['fraction'] is num && (json['fraction'] as num).isFinite
        ? (json['fraction'] as num).clamp(0, 1).toDouble()
        : 0,
  );
}

/// A CFI or source page is exact only within the representation that
/// produced it. Cross-representation restoration uses portable fraction.
ReaderPosition positionForRepresentation(
  ReaderPosition? position,
  String variant, {
  String? sourceVariant,
}) {
  final p = position ?? const ReaderPosition();
  final same = (sourceVariant ?? p.representation) == variant;
  return ReaderPosition(
    representation: variant,
    fraction: p.fraction,
    page: same ? p.page : null,
    pageCount: same ? p.pageCount : null,
    pageOffset: same ? p.pageOffset : null,
    cfi: same ? p.cfi : null,
    chapter: same ? p.chapter : null,
  );
}

class NativeBook {
  final String id, name, title, localPath;
  final BookFormat format;
  final int bytes;
  final DateTime addedAt;
  final DateTime? openedAt;
  final ReaderPosition? position;
  const NativeBook({
    required this.id,
    required this.name,
    required this.title,
    required this.localPath,
    required this.format,
    required this.bytes,
    required this.addedAt,
    this.openedAt,
    this.position,
  });
  bool get hasLocalFile => File(localPath).existsSync();
  NativeBook copyWith({
    String? name,
    String? title,
    DateTime? openedAt,
    ReaderPosition? position,
  }) => NativeBook(
    id: id,
    name: name ?? this.name,
    title: title ?? this.title,
    localPath: localPath,
    format: format,
    bytes: bytes,
    addedAt: addedAt,
    openedAt: openedAt ?? this.openedAt,
    position: position ?? this.position,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'title': title,
    'format': format.name,
    'bytes': bytes,
    'addedAt': addedAt.toUtc().toIso8601String(),
    if (openedAt != null) 'openedAt': openedAt!.toUtc().toIso8601String(),
    if (position != null) 'position': position!.toJson(),
  };
  factory NativeBook.fromJson(Map<String, dynamic> x, String booksDirectory) {
    final id = x['id'];
    if (id is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(id))
      throw FormatException('Invalid content identity');
    final format = BookFormat.values.byName(x['format'] as String);
    final name = x['name'] as String, title = x['title'] as String;
    final length = x['bytes'];
    if (length is! int || length <= 0)
      throw FormatException('Invalid byte count');
    return NativeBook(
      id: id,
      name: name,
      title: title,
      format: format,
      bytes: length,
      localPath: p.join(booksDirectory, '$id.${format.name}'),
      addedAt: DateTime.parse(x['addedAt'] as String),
      openedAt: x['openedAt'] is String
          ? DateTime.tryParse(x['openedAt'])
          : null,
      position: x['position'] is Map
          ? ReaderPosition.fromJson(Map<String, dynamic>.from(x['position']))
          : null,
    );
  }
}
