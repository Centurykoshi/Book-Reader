import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:math' as math;

import 'package:archive/archive_io.dart';

const _imageLimit = 7 * 1024 * 1024;
const _metadataLimit = 1024 * 1024;
const _archiveLimit = 512 * 1024 * 1024;

/// Preflight the standard single-disk ZIP central directory before the
/// archive reader parses any metadata. Native import already has a similar
/// bounded gate; repeat only for the derived background cover path.
bool _boundedDirectory(File file) {
  RandomAccessFile? f;
  try {
    f = file.openSync();
    final length = f.lengthSync(), n = math.min(length, 65557);
    if (n < 22) return false;
    f.setPositionSync(length - n);
    final data = f.readSync(n), v = ByteData.sublistView(data);
    for (var i = n - 22; i >= 0; i--) {
      if (v.getUint32(i, Endian.little) != 0x06054b50 ||
          i + 22 + v.getUint16(i + 20, Endian.little) != n)
        continue;
      final entries = v.getUint16(i + 10, Endian.little),
          size = v.getUint32(i + 12, Endian.little),
          offset = v.getUint32(i + 16, Endian.little);
      return v.getUint16(i + 4, Endian.little) == 0 &&
          v.getUint16(i + 6, Endian.little) == 0 &&
          v.getUint16(i + 8, Endian.little) == entries &&
          entries > 0 &&
          entries <= 10000 &&
          size <= 8 * 1024 * 1024 &&
          offset + size <= length - n + i;
    }
    return false;
  } catch (_) {
    return false;
  } finally {
    f?.closeSync();
  }
}

bool isCoverPng(Uint8List b) =>
    b.length >= 24 &&
    b[0] == 137 &&
    b[1] == 80 &&
    b[2] == 78 &&
    b[3] == 71 &&
    b[4] == 13 &&
    b[5] == 10 &&
    b[6] == 26 &&
    b[7] == 10;
bool isCoverRaster(Uint8List b) {
  if (b.length < 12) return false;
  return isCoverPng(b) ||
      (b[0] == 255 && b[1] == 216) ||
      (ascii.decode(b.sublist(0, 4), allowInvalid: true) == 'GIF8') ||
      (ascii.decode(b.sublist(0, 4), allowInvalid: true) == 'RIFF' &&
          ascii.decode(b.sublist(8, 12), allowInvalid: true) == 'WEBP');
}

/// Resolve relative EPUB URI paths *within the archive*. Never read a path
/// from the host filesystem. A cover can legitimately be in ../Images as
/// long as it remains inside the EPUB root.
String? _entryPath(String reference, {String from = ''}) {
  String raw;
  try {
    raw = Uri.decodeComponent(reference.trim());
  } catch (_) {
    return null;
  }
  if (raw.isEmpty ||
      raw.startsWith('/') ||
      raw.contains('\\') ||
      raw.contains(':') ||
      raw.contains('?') ||
      raw.contains('#') ||
      raw.codeUnits.any((v) => v < 32 || v == 127))
    return null;
  final out = from.isEmpty ? <String>[] : (from.split('/')..removeLast());
  for (final part in raw.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (out.isEmpty) return null;
      out.removeLast();
    } else {
      out.add(part);
    }
  }
  return out.isEmpty ? null : out.join('/');
}

String? _decodedXml(String s) {
  var invalid = false;
  final out = s.replaceAllMapped(RegExp(r'&([^;]+);'), (match) {
    final token = match[1]!;
    const named = {'amp': '&', 'quot': '"', 'apos': "'", 'lt': '<', 'gt': '>'};
    if (named.containsKey(token)) return named[token]!;
    final n = token.startsWith('#x')
        ? int.tryParse(token.substring(2), radix: 16)
        : token.startsWith('#')
        ? int.tryParse(token.substring(1))
        : null;
    if (n == null || n < 32 || n > 0x10ffff || (n >= 0xd800 && n <= 0xdfff)) {
      invalid = true;
      return '';
    }
    return String.fromCharCode(n);
  });
  return invalid || RegExp(r'&[^;\s]+;').hasMatch(out) ? null : out;
}

List<Map<String, String>> _tags(String xml, String tag) {
  if (RegExp(
    r'<!DOCTYPE|<!ENTITY|<!\[CDATA\[',
    caseSensitive: false,
  ).hasMatch(xml))
    return [];
  final safe = xml.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
  final tagMatcher = RegExp(
    '''<(?:(?:[A-Za-z_][\\w.-]*):)?$tag\\b((?:[^<>"']|"[^"]*"|'[^']*')*)>''',
    caseSensitive: false,
  );
  final attrs = RegExp(
    r'''([A-Za-z_][\w:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  );
  final result = <Map<String, String>>[];
  for (final m in tagMatcher.allMatches(safe)) {
    final map = <String, String>{};
    var valid = true;
    for (final a in attrs.allMatches(m[1]!)) {
      final key = a[1]!.toLowerCase(), v = _decodedXml(a[2] ?? a[3]!);
      if (v == null || map.containsKey(key)) {
        valid = false;
        break;
      }
      map[key] = v;
    }
    if (valid) result.add(map);
  }
  return result;
}

Uint8List? _readEntry(Archive archive, String? name, int bound) {
  if (name == null) return null;
  final entry = archive.findFile(name);
  if (entry == null ||
      !entry.isFile ||
      entry.isSymbolicLink ||
      entry.isHardLink ||
      entry.size <= 0 ||
      entry.size > bound ||
      (entry.rawContent?.length ?? 0) > bound)
    return null;
  final bytes = entry.content;
  return bytes.length == entry.size && bytes.length <= bound ? bytes : null;
}

/// Actual declared EPUB 2/3 embedded cover, never external artwork. This
/// runs in a worker isolate in production; malformed/oversize entries fail
/// closed and the existing illustrated jacket remains the safe fallback.
Uint8List? readDeclaredEpubCover(String path) {
  final file = File(path);
  if (!file.existsSync() ||
      file.lengthSync() > _archiveLimit ||
      !_boundedDirectory(file))
    return null;
  InputFileStream? input;
  try {
    input = InputFileStream(path);
    final names = <String>{};
    final archive = ZipDecoder().decodeStream(
      input,
      verify: true,
      throwOnError: true,
      callback: (entry) {
        if (names.length >= 10000 || !names.add(entry.name))
          throw const FormatException('Ambiguous EPUB entries');
      },
    );
    final container = _readEntry(
      archive,
      'META-INF/container.xml',
      _metadataLimit,
    );
    if (container == null) return null;
    final roots = _tags(utf8.decode(container), 'rootfile');
    if (roots.isEmpty) return null;
    final root = roots.firstWhere(
      (r) => r['media-type'] == 'application/oebps-package+xml',
      orElse: () => roots.first,
    );
    final opfPath = _entryPath(root['full-path'] ?? '');
    final opfBytes = _readEntry(archive, opfPath, _metadataLimit);
    if (opfBytes == null || opfPath == null) return null;
    final opf = utf8.decode(opfBytes);
    final items = _tags(opf, 'item');
    final coverIds = _tags(opf, 'meta')
        .where((m) => m['name'] == 'cover')
        .map((m) => m['content'])
        .whereType<String>()
        .toSet();
    final candidates = items.where(
      (m) =>
          (m['properties'] ?? '')
              .split(RegExp(r'\s+'))
              .contains('cover-image') ||
          coverIds.contains(m['id']),
    );
    for (final item in candidates) {
      if (!const {
        'image/jpeg',
        'image/png',
        'image/gif',
        'image/webp',
      }.contains(item['media-type']))
        continue;
      final name = _entryPath(item['href'] ?? '', from: opfPath);
      final cover = _readEntry(archive, name, _imageLimit);
      if (cover != null && isCoverRaster(cover))
        return Uint8List.fromList(cover);
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    input?.closeSync();
  }
}
