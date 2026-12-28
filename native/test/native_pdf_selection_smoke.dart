import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../lib/core/book.dart';
import '../lib/core/pdf_conversion_job.dart';

const legacy = 'reflow-prose-dialogue-v3';
const progressive = 'reflow-english-scan-v6';

void require(bool ok, String label) {
  if (!ok) throw StateError(label);
  print('PASS $label');
}

Future<String> selected(
  NativeBook book,
  Directory root, {
  String requested = legacy,
  bool enabled = true,
}) async => await selectNativePdfVariant(
  book: book,
  ownerCacheRoot: root,
  progressiveEnabled: enabled,
  requestedVariant: requested,
  legacyVariant: legacy,
  progressiveVariant: progressive,
);

Future<void> main() async {
  final temp = await Directory.systemTemp.createTemp('luma-selected-edition-');
  try {
    final raw = File('test/fixtures/native_sample/original/little-window.pdf');
    final epub = File(
      'test/fixtures/native_sample/original/little-window.epub',
    );
    final rawHash = (await sha256.bind(raw.openRead()).first).toString();
    final original = NativeBook(
      id: rawHash,
      name: 'Original.pdf',
      title: 'Synthetic test',
      localPath: raw.absolute.path,
      format: BookFormat.pdf,
      bytes: await raw.length(),
      addedAt: DateTime.utc(2026),
    );
    final guest = Directory('${temp.path}/guest-conversion');
    final ownerA = Directory('${temp.path}/owners-v1/ownerA/conversion');
    final ownerB = Directory('${temp.path}/owners-v1/ownerB/conversion');
    final rawHistory = original.copyWith(
      position: const ReaderPosition(
        representation: 'pdf',
        page: 17,
        pageCount: 302,
        fraction: 16 / 301,
      ),
    );
    final oldHistory = original.copyWith(
      position: const ReaderPosition(
        representation: legacy,
        cfi: 'epubcfi(/6/2!/4/2:7)',
        fraction: .2,
      ),
    );
    final modernHistory = original.copyWith(
      position: const ReaderPosition(
        representation: progressive,
        cfi: 'epubcfi(/6/4!/4/2:2)',
        fraction: .3,
      ),
    );
    require(
      await selected(original, guest) == progressive,
      'fresh guest routes modern',
    );
    require(
      await selected(original, ownerA) == progressive,
      'fresh signed-in same-byte import routes modern',
    );
    require(
      await selected(rawHistory, ownerA) == progressive,
      'remote/raw Original page17 does not route obsolete converter',
    );
    require(
      await selected(oldHistory, ownerA) == progressive,
      'synced legacy CFI without exact local edition routes modern',
    );
    require(
      await selected(modernHistory, ownerA) == progressive,
      'modern history remains modern',
    );
    require(
      !guest.existsSync() && !ownerA.existsSync(),
      'policy creates no cache directory',
    );
    require(
      await selected(rawHistory, ownerA, requested: 'pdf') == 'pdf',
      'explicit Original untouched',
    );
    require(
      await selected(original, ownerA, enabled: false) == legacy,
      'non-preview build keeps legacy policy',
    );
    final d = Directory('${ownerA.path}/derived-pdf-v1')
      ..createSync(recursive: true);
    final stem = '${d.path}/$rawHash-$pdfConversionRevision';
    final marker = File('$stem.json'), output = File('$stem.epub');
    await marker.writeAsString('{}');
    require(
      await selected(oldHistory, ownerA) == progressive,
      'orphan marker routes modern',
    );
    require(await marker.readAsString() == '{}', 'orphan marker preserved');
    await marker.delete();
    await output.writeAsBytes([1, 2, 3]);
    require(
      await selected(oldHistory, ownerA) == progressive,
      'orphan EPUB routes modern',
    );
    require(await output.length() == 3, 'orphan EPUB preserved');
    await marker.writeAsString('{}');
    require(
      await selected(oldHistory, ownerA) == progressive,
      'corrupt cache pair routes modern',
    );
    require(
      await marker.readAsString() == '{}' && await output.length() == 3,
      'corrupt bytes not deleted or overwritten',
    );
    // Create a real valid legacy receipt using the production conversion
    // job, a tiny existing synthetic test EPUB and its true source digest.
    final job = await PdfConversionJob.prepare(original, ownerA);
    final bytes = await epub.readAsBytes();
    for (var off = 0; off < bytes.length; off += 77) {
      final end = (off + 77).clamp(0, bytes.length).toInt();
      if (!await job.writeChunk(off, base64Encode(bytes.sublist(off, end)))) {
        throw StateError('fixture write failed');
      }
    }
    await job.finish(bytes: bytes.length, pages: 2, fixed: 0);
    final metaBefore = await marker.readAsBytes(),
        oldBytes = await output.readAsBytes();
    require(
      await selected(oldHistory, ownerA) == legacy,
      'actual validated local legacy edition retained',
    );
    require(
      await selected(oldHistory, ownerB) == progressive,
      'another owner cannot claim local legacy edition',
    );
    require(
      await selected(oldHistory, guest) == progressive,
      'guest cannot claim owner local legacy edition',
    );
    require(
      await selected(rawHistory, ownerA, requested: 'pdf') == 'pdf',
      'validated legacy does not override explicit Original',
    );
    require(
      await selected(original, ownerA) == legacy,
      'valid edition remains selected without history',
    );
    require(
      sha256.convert(await marker.readAsBytes()) ==
              sha256.convert(metaBefore) &&
          sha256.convert(await output.readAsBytes()) ==
              sha256.convert(oldBytes),
      'validated old receipt/EPUB exact bytes unchanged',
    );
    // Valid structure but wrong digest is corruption, not an old edition.
    final meta =
        jsonDecode(await marker.readAsString()) as Map<String, dynamic>;
    meta['sha256'] = '0' * 64;
    await marker.writeAsString(jsonEncode(meta));
    final corruptedMeta = await marker.readAsString();
    require(
      await selected(oldHistory, ownerA) == progressive,
      'wrong legacy digest routes modern',
    );
    require(
      await marker.readAsString() == corruptedMeta,
      'wrong digest receipt retained',
    );
    // Canceled or partial progressive work should still reopen modern.
    Directory('${ownerB.path}/derived-pdf-v6/${original.id}/candidate')
        .createSync(recursive: true);
    require(
      await selected(modernHistory, ownerB) == progressive,
      'partial/canceled modern directory stays modern',
    );
    require(
      (await sha256.bind(raw.openRead()).first).toString() == rawHash,
      'original bytes unchanged',
    );
    require(
      rawHistory.position?.page == 17 &&
          rawHistory.position?.pageCount == 302 &&
          oldHistory.position?.cfi == 'epubcfi(/6/2!/4/2:7)',
      'historical positions unchanged; never projected by selector',
    );
  } finally {
    await temp.delete(recursive: true);
  }
}
