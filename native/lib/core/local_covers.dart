import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import 'book.dart';
import 'local_epub_cover.dart';

const _coverWidth = 126, _coverHeight = 168;
const _imageLimit = 7 * 1024 * 1024;
const _cacheLimit = 512 * 1024;

/// The local shelf cache contains only bounded PNG thumbnails, keyed by the
/// imported book's existing content hash. No network or account access.
class LocalCoverProvider {
  LocalCoverProvider(Directory root)
    : directory = Directory(p.join(root.path, 'covers-v1'));
  final Directory directory;
  final Map<String, Future<ImageProvider<Object>?>> _pending = {};
  final Set<String> _unavailable = {};
  final Map<String, int> _revision = {};
  Future<void> _tail = Future.value();
  static bool _validId(String id) => RegExp(r'^[a-f0-9]{64}$').hasMatch(id);
  File _cached(String id) => File(p.join(directory.path, '$id.png'));

  /// Schedule after library hydration/first paint. One job at a time, never
  /// delays opening a book. Simultaneous requests for the same book share work.
  Future<ImageProvider<Object>?> coverFor(NativeBook book) {
    if (!_validId(book.id) ||
        !book.hasLocalFile ||
        _unavailable.contains(book.id)) {
      return Future.value(null);
    }
    final existing = _pending[book.id];
    if (existing != null) return existing;
    final generation = _revision[book.id] ?? 0;
    final future = _tail
        .then((_) => _load(book, generation))
        .catchError((Object _) => null);
    _pending[book.id] = future;
    _tail = future.then<void>((_) {});
    unawaited(
      future.whenComplete(() {
        if (identical(_pending[book.id], future)) _pending.remove(book.id);
      }),
    );
    return future;
  }

  Future<ImageProvider<Object>?> _load(NativeBook book, int generation) async {
    bool current() => (_revision[book.id] ?? 0) == generation;
    if (!current() || !book.hasLocalFile) return null;
    await directory.create(recursive: true);
    final cache = _cached(book.id);
    final type = await FileSystemEntity.type(cache.path, followLinks: false);
    if (type == FileSystemEntityType.file) {
      final length = await cache.length();
      if (length > 16 && length <= _cacheLimit) {
        final old = await cache.readAsBytes();
        if (isCoverPng(old) && _cachePngDimensions(old)) {
          unawaited(
            cache
                .setLastModified(DateTime.now())
                .catchError((Object _) => cache),
          );
          return current() && book.hasLocalFile ? FileImage(cache) : null;
        }
      }
      await cache.delete();
    } else if (type != FileSystemEntityType.notFound) {
      return null; // Don't follow unexpected symlinks or overwrite directories.
    }
    Uint8List? png;
    try {
      if (book.format == BookFormat.pdf) {
        png = await _pdfThumbnail(book.localPath);
      } else {
        final path = book.localPath;
        final bytes = await Isolate.run(() => readDeclaredEpubCover(path));
        if (bytes != null) png = await _rasterThumbnail(bytes);
      }
    } catch (_) {
      // An unreadable cover is never a book-open failure or persistent
      // negative cache (e.g. PDFium startup/temporary memory pressure).
      return null;
    }
    if (!current() || !book.hasLocalFile) return null;
    if (png == null ||
        png.length > _cacheLimit ||
        !isCoverPng(png) ||
        !_cachePngDimensions(png)) {
      if (_unavailable.length >= 150) _unavailable.remove(_unavailable.first);
      _unavailable.add(book.id);
      return null;
    }
    final tmp = File(
      '${cache.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await tmp.writeAsBytes(png, flush: true);
      if (!current() || !book.hasLocalFile) return null;
      await tmp.rename(cache.path);
      if (!current() || !book.hasLocalFile) {
        await cache.delete();
        return null;
      }
      await _prune();
      return current() ? FileImage(cache) : null;
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }

  /// Safe after an actual library deletion. Invalidate outstanding results,
  /// remove only this exact derived image, never touch imported originals.
  Future<void> forget(String id) async {
    if (!_validId(id)) return;
    _revision[id] = (_revision[id] ?? 0) + 1;
    _unavailable.remove(id);
    _pending.remove(id);
    final f = _cached(id);
    if (await FileSystemEntity.type(f.path, followLinks: false) ==
        FileSystemEntityType.file) {
      await FileImage(f).evict();
      await f.delete();
    }
  }

  Future<void> _prune() async {
    try {
      final entries = <(File, DateTime)>[];
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File ||
            !RegExp(r'^[a-f0-9]{64}\.png$').hasMatch(p.basename(entity.path)))
          continue;
        entries.add((entity, (await entity.stat()).modified));
      }
      if (entries.length <= 150) return;
      entries.sort((a, b) => a.$2.compareTo(b.$2));
      for (final entry in entries.take(entries.length - 150)) {
        await entry.$1.delete();
      }
    } catch (_) {
      // Cache housekeeping has no effect on reading.
    }
  }
}

bool _cachePngDimensions(Uint8List b) {
  if (!isCoverPng(b)) return false;
  final v = ByteData.sublistView(b);
  final w = v.getUint32(16), h = v.getUint32(20);
  return w > 0 && h > 0 && w <= _coverWidth && h <= _coverHeight;
}

(int, int) _fitted(double w, double h) {
  if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0)
    throw const FormatException('Invalid cover dimensions');
  final f = math.min(_coverWidth / w, _coverHeight / h);
  return (
    (w * f).round().clamp(1, _coverWidth).toInt(),
    (h * f).round().clamp(1, _coverHeight).toInt(),
  );
}

Future<Uint8List?> _png(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data?.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

Future<Uint8List?> _pdfThumbnail(String path) async {
  await pdfrxFlutterInitialize();
  return Pdfrx.runAsBackgroundWork(() async {
    PdfDocument? doc;
    ui.Image? image;
    try {
      doc = await PdfDocument.openFile(path, useProgressiveLoading: true);
      if (doc.pages.isEmpty) return null;
      final page = await doc.pages.first.ensureLoaded();
      final (w, h) = _fitted(page.width, page.height);
      image = await page.renderForDisplay(
        width: w,
        height: h,
        fullWidth: w.toDouble(),
        fullHeight: h.toDouble(),
        backgroundColor: 0xffffffff,
        annotationRenderingMode: PdfAnnotationRenderingMode.none,
      );
      if (image == null) return null;
      final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (rgba == null) return null;
      // Same nonblank decision as the existing website first-page cover.
      var visible = 0, min = 255, max = 0;
      for (var i = 0; i < rgba.lengthInBytes; i += 4) {
        final r = rgba.getUint8(i),
            g = rgba.getUint8(i + 1),
            b = rgba.getUint8(i + 2);
        final lo = math.min(r, math.min(g, b)),
            hi = math.max(r, math.max(g, b));
        if (lo <= 224) visible++;
        min = math.min(min, lo);
        max = math.max(max, hi);
      }
      if (visible < 20 || max - min < 13) return null;
      return await _png(image);
    } finally {
      image?.dispose();
      await doc?.dispose();
    }
  });
}

Future<Uint8List?> _rasterThumbnail(Uint8List bytes) async {
  if (bytes.length > _imageLimit || !isCoverRaster(bytes)) return null;
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    if (descriptor.width <= 0 ||
        descriptor.height <= 0 ||
        descriptor.width * descriptor.height > 16000000 ||
        descriptor.width > 8192 ||
        descriptor.height > 8192)
      return null;
    final (w, h) = _fitted(
      descriptor.width.toDouble(),
      descriptor.height.toDouble(),
    );
    codec = await descriptor.instantiateCodec(targetWidth: w, targetHeight: h);
    image = (await codec.getNextFrame()).image;
    return await _png(image);
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}
