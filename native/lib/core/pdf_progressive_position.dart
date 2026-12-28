import 'dart:io';

import 'package:path/path.dart' as p;

import 'book.dart';
import 'local_json.dart';
import 'pdf_conversion_v6_receipts.dart';

bool validPdfProgressiveCfi(String? cfi) =>
    cfi != null &&
    cfi.length <= 4096 &&
    cfi.startsWith('epubcfi(') &&
    cfi.endsWith(')') &&
    !cfi.contains(RegExp(r'[\x00-\x1f]'));

/// An original PDF page is portable within the verified original bytes.
/// Old converted editions may provide a fraction, but never a reusable CFI,
/// EPUB page, chapter, or within-page offset. This seed is read-only intent;
/// it is not a reading-position receipt and must not reach the sidecar.
ReaderPosition? pdfV6PortableSeed(
  ReaderPosition? value, {
  required String sourceVariant,
  PdfProgressiveEdition edition = defaultPdfProgressiveEdition,
}) {
  if (value == null) return null;
  final source =
      sourceVariant == 'pdf' ||
      PdfProgressiveEdition.fromVariant(sourceVariant) != null;
  final page = source && value.page != null && value.page! > 0
      ? value.page
      : null;
  final total =
      page != null && value.pageCount != null && value.pageCount! >= page
      ? value.pageCount
      : null;
  final fraction = value.fraction.isFinite
      ? value.fraction.clamp(0, 1).toDouble()
      : 0.0;
  if (page == null && fraction == 0) return null;
  return ReaderPosition(
    representation: edition.variant,
    page: page,
    pageCount: total,
    fraction: fraction,
  );
}

/// Only a validated receipt determines actual source page count. A missing
/// wire count is normal; a mismatched count must not project an exact page.
ReaderPosition? pdfV6AnchorForTotal(
  ReaderPosition? seed,
  int total, {
  PdfProgressiveEdition edition = defaultPdfProgressiveEdition,
}) {
  if (seed == null ||
      seed.representation != edition.variant ||
      total < 1 ||
      total > 8000)
    return null;
  final page =
      seed.page != null &&
          seed.page! >= 1 &&
          seed.page! <= total &&
          (seed.pageCount == null || seed.pageCount == total)
      ? seed.page!
      : (1 + seed.fraction.clamp(0, 1) * (total - 1)).round();
  return ReaderPosition(
    representation: edition.variant,
    page: page,
    pageCount: total,
    fraction: total == 1 ? 1 : (page - 1) / (total - 1),
  );
}

/// Local-only, owner/source/revision-specific v6 progress. The original
/// library-v1 PDF position and any existing v3 EPUB CFI stay untouched.
class PdfV6PositionStore {
  final PdfV6ReceiptStore store;
  final bool Function() isCurrentOwner;
  Future<void> _saveTail = Future.value();
  late final LocalJson _disk = LocalJson(
    File(p.join(store.cache.path, 'reader-position-v1.json')),
  );
  PdfV6PositionStore(this.store, this.isCurrentOwner);

  ReaderPosition? _validate(Object? raw) {
    if (raw is! Map) return null;
    try {
      final pos = ReaderPosition.fromJson(Map<String, dynamic>.from(raw));
      if (pos.representation != store.edition.variant ||
          !validPdfProgressiveCfi(pos.cfi) ||
          pos.page == null ||
          pos.pageCount == null ||
          pos.page! < 1 ||
          pos.page! > pos.pageCount! ||
          pos.pageCount! > 8000)
        return null;
      return pos;
    } catch (_) {
      return null;
    }
  }

  Future<ReaderPosition?> load() async {
    if (!isCurrentOwner()) return null;
    try {
      final v = await _disk.read();
      if (!isCurrentOwner() ||
          v['schema'] != 1 ||
          v['sourceId'] != store.rawId ||
          v['sourceBytes'] != store.sourceBytes ||
          v['revision'] != store.edition.revision ||
          v['ownerDigest'] != store.ownerDigest)
        return null;
      return _validate(v['position']);
    } catch (_) {
      return null;
    }
  }

  Future<bool> save(ReaderPosition value, PdfV6Receipt receipt) {
    final task = _saveTail.then((_) async {
      if (!isCurrentOwner() ||
          receipt.rawId != store.rawId ||
          receipt.ownerDigest != store.ownerDigest ||
          receipt.sourceBytes != store.sourceBytes ||
          receipt.edition != store.edition ||
          _validate(value.toJson()) == null ||
          value.page! > receipt.output.ready ||
          value.pageCount != receipt.output.total)
        return false;
      // Recheck epoch inside this serial queue, just before the actual write.
      await _disk.write({
        'schema': 1,
        'sourceId': store.rawId,
        'sourceBytes': store.sourceBytes,
        'ownerDigest': store.ownerDigest,
        'revision': store.edition.revision,
        'generation': receipt.generation,
        'position': value.toJson(),
      });
      return isCurrentOwner();
    });
    _saveTail = task.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return task;
  }
}
