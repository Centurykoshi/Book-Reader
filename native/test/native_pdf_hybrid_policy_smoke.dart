import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../lib/core/book.dart';
import '../lib/core/pdf_conversion_job.dart';
import '../lib/core/pdf_progressive_edition.dart';
import '../lib/core/pdf_progressive_position.dart';

/// Fast source-policy regression; uses only the existing tiny original
/// synthetic PDF/EPUB fixtures. No generated converter assets or external
/// services. The separate same-source edition smoke verifies real receipts.
void need(bool value, String label) {
  if (!value) throw StateError(label);
  print('PASS $label');
}

Future<void> main() async {
  final root = await Directory.systemTemp.createTemp('luma-hybrid-policy-');
  try {
    final raw = File('test/fixtures/native_sample/original/little-window.pdf'),
        epub = File('test/fixtures/native_sample/original/little-window.epub');
    final id = (await sha256.bind(raw.openRead()).first).toString(),
        old = PdfProgressiveEdition.v6.variant,
        improved = PdfProgressiveEdition.hybrid1.variant;
    const legacy = 'reflow-prose-dialogue-v3';
    final book = NativeBook(
      id: id,
      name: 'Synthetic.pdf',
      title: 'Synthetic',
      localPath: raw.absolute.path,
      format: BookFormat.pdf,
      bytes: await raw.length(),
      addedAt: DateTime.utc(2026),
    );
    final owner = Directory('${root.path}/owner-a'),
        other = Directory('${root.path}/owner-b');
    Future<String> choose(
      Directory scope, {
      NativeBook? source,
      bool enabled = true,
      bool improve = true,
      String requested = legacy,
      bool oldPresent = false,
    }) async => await selectNativePdfVariantWithImproved(
      book: source ?? book,
      ownerCacheRoot: scope,
      progressiveEnabled: enabled,
      improvedEnabled: improve,
      requestedVariant: requested,
      legacyVariant: legacy,
      progressiveVariant: old,
      improvedVariant: improved,
      existingProgressive: () async => oldPresent,
    );
    need(
      await choose(owner) == improved,
      'fresh feature-enabled source uses hybrid',
    );
    need(await choose(owner, improve: false) == old, 'flag-off fresh stays V6');
    need(
      await choose(owner, enabled: false) == legacy,
      'non-progressive route unchanged',
    );
    need(
      await choose(owner, requested: 'pdf') == 'pdf',
      'explicit Original unchanged',
    );
    need(
      await choose(owner, oldPresent: true) == old,
      'validated V6 probe wins fresh policy',
    );
    final historical = book.copyWith(
      position: const ReaderPosition(
        representation: 'pdf',
        page: 17,
        pageCount: 31,
        fraction: 16 / 30,
      ),
    );
    need(
      await choose(owner, source: historical) == improved,
      'portable original history is not an edition',
    );
    need(!owner.existsSync(), 'fresh selection did not create cache');
    await requestCurrentPdfConversion(book, owner, old);
    need(
      await choose(owner) == old,
      'explicit V6 choice without prior cache preserved',
    );
    await requestCurrentPdfConversion(book, owner, improved);
    need(
      currentPdfConversionChoice(book, owner) == improved &&
          !prefersCurrentPdfConversion(book, owner, old),
      'current preference beats valid older backup',
    );
    need(
      await choose(owner, oldPresent: true) == improved,
      'explicit improved choice may switch from existing V6',
    );
    need(
      await choose(other, oldPresent: true) == old,
      'different owner not affected by explicit choice',
    );
    need(
      await choose(owner, improve: false, oldPresent: true) == old,
      'previous V6 accessible when hybrid disabled',
    );
    final job = await PdfConversionJob.prepare(book, other);
    final bytes = await epub.readAsBytes();
    for (var off = 0; off < bytes.length; off += 77) {
      final end = (off + 77).clamp(0, bytes.length).toInt();
      if (!await job.writeChunk(off, base64Encode(bytes.sublist(off, end))))
        throw StateError('fixture write rejected');
    }
    final artifact = await job.finish(bytes: bytes.length, pages: 2, fixed: 0);
    need(
      await choose(other) == legacy,
      'valid actual legacy ZIP receipt retained',
    );
    final receipt = File(
      artifact.file.path.replaceFirst(RegExp(r'\.epub$'), '.json'),
    );
    final before = await artifact.file.readAsBytes(),
        meta = (jsonDecode(await receipt.readAsString()) as Map)
            .cast<String, dynamic>();
    meta['sha256'] = '0' * 64;
    await receipt.writeAsString(jsonEncode(meta));
    need(
      await choose(other) == improved,
      'invalid legacy receipt uses modern default without deletion',
    );
    need(
      sha256.convert(await artifact.file.readAsBytes()) ==
          sha256.convert(before),
      'original legacy artifact unchanged',
    );
    final v6 = ReaderPosition(
      page: 17,
      pageCount: 31,
      fraction: 16 / 30,
      cfi: 'epubcfi(/6/2!/4/2:8)',
      representation: old,
    );
    final seed = pdfV6PortableSeed(
      v6,
      sourceVariant: old,
      edition: PdfProgressiveEdition.hybrid1,
    );
    need(
      seed?.page == 17 && seed?.cfi == null && seed?.representation == improved,
      'other edition source anchor only, never CFI',
    );
    need(
      pdfV6AnchorForTotal(seed, 31, edition: PdfProgressiveEdition.v6) == null,
      'wrong-revision seed rejected',
    );
    need(
      (enabledPdfProgressiveEdition(improved) != null) ==
          nativePdfHybrid1Enabled,
      'compiled feature registry matches flag',
    );
  } finally {
    await root.delete(recursive: true);
  }
}
