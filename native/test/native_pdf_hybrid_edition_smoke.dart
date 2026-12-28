import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../lib/core/book.dart';
import '../lib/core/pdf_conversion_job.dart';
import '../lib/core/pdf_conversion_v6_receipts.dart';
import '../lib/core/pdf_progressive_position.dart';
import '../lib/core/pdf_progressive_edition.dart';
import '../lib/marks/local_marks.dart';

/// Reuses the already-generated synthetic five-page comparison archives,
/// not a real book or another conversion run. Pass fixture root containing
/// fixtures/authored-readable-and-footer.pdf, output/native-baseline.epub,
/// candidate/output/native-baseline.epub and paired native-baseline.json.
void need(bool ok, String label) {
  if (!ok) throw StateError(label);
  print('PASS $label');
}

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('Pass synthetic same-source comparison fixture root.');
    exitCode = 64;
    return;
  }
  final source = File(
    '${args.single}/fixtures/authored-readable-and-footer.pdf',
  );
  final rawId = (await sha256.bind(source.openRead()).first).toString(),
      bytes = await source.length();
  const old = PdfProgressiveEdition.v6, newer = PdfProgressiveEdition.hybrid1;
  final raw = NativeBook(
    id: rawId,
    name: 'Original synthetic study.pdf',
    title: 'Synthetic',
    localPath: source.absolute.path,
    format: BookFormat.pdf,
    bytes: bytes,
    addedAt: DateTime.utc(2026),
  );
  final root = await Directory.systemTemp.createTemp(
    'luma-dual-progressive-edition-',
  );
  final cache = Directory('${root.path}/owners-a/conversion'),
      foreign = Directory('${root.path}/owners-b/conversion');
  const owner = 'synthetic-a';
  const legacy = 'reflow-prose-dialogue-v3';
  Future<bool> probe(PdfProgressiveEdition edition, String scope) =>
      hasValidatedPdfV6Edition(
        root: root,
        source: source,
        ownerScope: scope,
        rawId: rawId,
        sourceBytes: bytes,
        edition: edition,
      );
  Future<String> choose(
    NativeBook book,
    Directory choiceRoot,
    String scope, {
    bool improved = true,
    bool enabled = true,
    String requested = legacy,
  }) async => await selectNativePdfVariantWithImproved(
    book: book,
    ownerCacheRoot: choiceRoot,
    progressiveEnabled: enabled,
    improvedEnabled: improved,
    requestedVariant: requested,
    legacyVariant: legacy,
    progressiveVariant: old.variant,
    improvedVariant: newer.variant,
    existingProgressive: () => probe(old, scope),
  );
  Future<PdfV6ReceiptStore> open(PdfProgressiveEdition edition, String token) =>
      PdfV6ReceiptStore.prepare(
        root: root,
        source: source,
        ownerScope: owner,
        rawId: rawId,
        sourceBytes: bytes,
        token: token,
        isCurrentOwner: () => true,
        edition: edition,
      );
  Future<PdfV6Receipt> install(
    PdfV6ReceiptStore s,
    String token,
    String folder,
  ) async {
    final report = jsonDecode(
      await File('$folder/native-baseline.json').readAsString(),
    ) as Map;
    final epub = File('$folder/native-baseline.epub');
    final output = PdfV6Output(
      'final',
      report['sourcePages'] as int,
      report['sourcePages'] as int,
      await epub.length(),
      // Fixed/recognized counts come from the actual paired conversion
      // report. The test supplies bounded textChars (not a new OCR measurement).
      PdfV6Stats(report['recognized'] as int, report['fixed'] as int, 0),
    );
    need(
      await s.start(token, output.toJson()),
      '${s.edition.revision} real archive commit start',
    );
    final data = await epub.readAsBytes();
    for (int off = 0; off < data.length; off += pdfV6Chunk) {
      final end = min(off + pdfV6Chunk, data.length);
      if (!await s.write(token, off, base64Encode(data.sublist(off, end))))
        throw StateError('bounded write failed');
    }
    final receipt = await s.commit(token, output.toJson());
    need(
      receipt != null && receipt.sha256Hex == sha256.convert(data).toString(),
      '${s.edition.revision} exact original converter artifact committed',
    );
    return receipt!;
  }

  ReaderPosition pos(PdfProgressiveEdition edition, int page, String cfi) =>
      ReaderPosition(
        page: page,
        pageCount: 5,
        cfi: cfi,
        fraction: (page - 1) / 4,
        representation: edition.variant,
      );
  PdfV6ReceiptStore? a, b;
  try {
    need(
      await choose(raw, cache, owner) == newer.variant,
      'feature enabled fresh source defaults improved',
    );
    need(
      await choose(
            raw.copyWith(
              position: const ReaderPosition(
                page: 3,
                pageCount: 5,
                representation: 'pdf',
                fraction: .5,
              ),
            ),
            cache,
            owner,
          ) ==
          newer.variant,
      'Original history without local edition does not block fresh improved',
    );
    need(
      await choose(raw, cache, owner, improved: false) == old.variant,
      'feature disabled fresh defaults V6',
    );
    need(
      await choose(raw, cache, owner, enabled: false) == legacy,
      'non-progressive build keeps prior route',
    );
    need(
      await choose(raw, cache, owner, requested: 'pdf') == 'pdf',
      'explicit Original respected',
    );
    need(
      enabledPdfProgressiveEdition(old.variant) == old &&
          enabledPdfProgressiveEdition(newer.variant) == newer,
      'feature-enabled build exposes both exact per-book descriptors',
    );
    // Old V3 selector fixture uses a genuine ZIP and production V3 receipt
    // writer, not a claim that this generated test book came from V3.
    final legacyJob = await PdfConversionJob.prepare(raw, foreign);
    final legacyData = await File('${args.single}/output/native-baseline.epub')
        .readAsBytes();
    for (int off = 0; off < legacyData.length; off += pdfConversionChunk) {
      final end = min(off + pdfConversionChunk, legacyData.length);
      if (!await legacyJob.writeChunk(
        off,
        base64Encode(legacyData.sublist(off, end)),
      ))
        throw StateError('legacy fixture write');
    }
    final legacyReceipt = await legacyJob.finish(
      bytes: legacyData.length,
      pages: 5,
      fixed: 1,
    );
    need(
      await choose(raw, foreign, 'synthetic-b') == legacy,
      'validated V3 edition without V6 stays legacy, not fresh hybrid',
    );
    final legacyDigest = sha256
        .convert(await legacyReceipt.file.readAsBytes())
        .toString();
    await requestCurrentPdfConversion(raw, foreign, old.variant);
    need(
      await choose(raw, foreign, 'synthetic-b') == old.variant,
      'explicit V6 choice with no V6 receipt selects authentic V6 converter',
    );
    await Directory('${foreign.path}/current-pdf-v1').delete(recursive: true);
    final legacyMeta = File(
      legacyReceipt.file.path.replaceFirst(RegExp(r'\.epub$'), '.json'),
    );
    final legacyMap = (jsonDecode(await legacyMeta.readAsString()) as Map)
        .cast<String, dynamic>();
    legacyMap['sha256'] = '0' * 64;
    await legacyMeta.writeAsString(jsonEncode(legacyMap));
    need(
      await choose(raw, foreign, 'synthetic-b') == newer.variant,
      'corrupt V3 receipt is not validated prior edition; fresh hybrid selected',
    );
    need(
      sha256.convert(await legacyReceipt.file.readAsBytes()).toString() ==
          legacyDigest,
      'corrupt prior V3 book bytes retained without silent replacement',
    );
    final oldPath = pdfV6CacheDirectory(
          root: root,
          ownerScope: owner,
          rawId: rawId,
          edition: old,
        ),
        newPath = pdfV6CacheDirectory(
          root: root,
          ownerScope: owner,
          rawId: rawId,
          edition: newer,
        );
    final ownerDigest = sha256.convert(utf8.encode(owner)).toString(),
        legacyKey = sha256
            .convert(
              utf8.encode(jsonEncode([ownerDigest, rawId, 'english-scan-v6'])),
            )
            .toString();
    need(
      oldPath.path.endsWith('/derived-pdf-v6/$legacyKey'),
      'exact historical V6 cache key preserved',
    );
    need(
      oldPath.path != newPath.path &&
          newPath.path.contains('derived-pdf-v6-hybrid1'),
      'hybrid uses distinct immutable cache',
    );
    final t1 = '1' * 32, t2 = '2' * 32;
    a = await open(old, t1);
    final oldReceipt = await install(a, t1, '${args.single}/output');
    final oldPos = pos(old, 2, 'epubcfi(/6/2!/4/2:7)'),
        newPos = pos(newer, 3, 'epubcfi(/6/4!/4/2:11)');
    final oldPositions = PdfV6PositionStore(a, () => true);
    need(
      await oldPositions.save(oldPos, oldReceipt),
      'old edition local CFI saved',
    );
    final oldProof = File('${oldPath.path}/reader-position-v1.json'),
        oldProofDigest = sha256
            .convert(await oldProof.readAsBytes())
            .toString();
    await a.close();
    a = null;
    need(
      await choose(raw, cache, owner) == old.variant,
      'validated historical V6 wins over fresh default',
    );
    need(
      await choose(raw, foreign, 'synthetic-b') == newer.variant,
      'other owner cannot claim V6 receipt',
    );
    need(
      !await probe(newer, owner),
      'same raw valid V6 not interpreted as hybrid',
    );
    // Explicit old then new choice; backup must not make both preferences true.
    await requestCurrentPdfConversion(raw, cache, old.variant);
    await requestCurrentPdfConversion(raw, cache, newer.variant);
    need(
      currentPdfConversionChoice(raw, cache) == newer.variant &&
          !prefersCurrentPdfConversion(raw, cache, old.variant),
      'one current explicit revision beats previous backup',
    );
    need(
      await choose(raw, cache, owner) == newer.variant,
      'explicit improved choice preserves previous valid V6',
    );
    need(
      await choose(raw, cache, owner, improved: false) == old.variant,
      'disabled hybrid choice does not hide prior V6 copy',
    );
    b = await open(newer, t2);
    need(
      b.latest == null && b.resume == null,
      'new edition never resumes old checkpoint',
    );
    final newReceipt = await install(b, t2, '${args.single}/candidate/output');
    final newPositions = PdfV6PositionStore(b, () => true);
    need(await newPositions.load() == null, 'new sidecar never loads old CFI');
    need(
      !await newPositions.save(newPos, oldReceipt),
      'hybrid sidecar rejects V6 receipt even same raw owner',
    );
    need(
      !await newPositions.save(oldPos, newReceipt),
      'hybrid sidecar rejects old CFI representation',
    );
    need(
      await newPositions.save(newPos, newReceipt),
      'hybrid exact local CFI saved separately',
    );
    need(
      sha256.convert(await oldProof.readAsBytes()).toString() == oldProofDigest,
      'old exact sidecar bytes untouched by hybrid',
    );
    final seed = pdfV6PortableSeed(
      oldPos,
      sourceVariant: old.variant,
      edition: newer,
    );
    need(
      seed?.page == 2 &&
          seed?.pageCount == 5 &&
          seed?.cfi == null &&
          seed?.representation == newer.variant,
      'switch copies only valid source page, never old CFI',
    );
    final foreignSeed = pdfV6PortableSeed(
      oldPos,
      sourceVariant: 'epub',
      edition: newer,
    );
    need(
      foreignSeed?.page == null && foreignSeed?.cfi == null,
      'foreign rendition supplies approximate fraction only',
    );
    need(
      pdfV6AnchorForTotal(seed, 5, edition: newer)?.page == 2 &&
          pdfV6AnchorForTotal(seed, 5, edition: old) == null,
      'anchor target edition validated',
    );
    final marks = LocalMarks(root, owner, rawId);
    final tOld = MarkTarget.parse(old.variant, {
          'kind': 'epub',
          'cfi': 'epubcfi(/6/2!/4/2:7)',
        }, 'Old synthetic annotation'),
        tNew = MarkTarget.parse(newer.variant, {
          'kind': 'epub',
          'cfi': 'epubcfi(/6/2!/4/2:7)',
        }, 'New synthetic annotation');
    await marks.edit(tOld, note: 'Old note', highlight: true);
    await marks.edit(tNew, note: 'New note', highlight: true);
    need(
      (await marks.list(old.variant)).single.note == 'Old note' &&
          (await marks.list(newer.variant)).single.note == 'New note',
      'same CFI string different edition keeps separate marks',
    );
    need(
      (await LocalMarks(root, 'synthetic-b', rawId).listAll()).isEmpty,
      'marks owner scope unchanged',
    );
    await b.close();
    b = null;
    a = await open(old, '3' * 32);
    need(
      a.latest?.sha256Hex == oldReceipt.sha256Hex && a.latest?.edition == old,
      'old exact receipt cold reopens',
    );
    need(
      (await PdfV6PositionStore(a, () => true).load())?.cfi == oldPos.cfi,
      'old exact CFI cold reopens',
    );
    await a.close();
    a = null;
    b = await open(newer, '4' * 32);
    need(
      b.latest?.sha256Hex == newReceipt.sha256Hex && b.latest?.edition == newer,
      'hybrid exact receipt cold reopens',
    );
    need(
      (await PdfV6PositionStore(b, () => true).load())?.cfi == newPos.cfi,
      'hybrid exact CFI cold reopens',
    );
    need(
      (await sha256.bind(source.openRead()).first).toString() == rawId,
      'source bytes never changed',
    );
  } finally {
    await a?.close();
    await b?.close();
    await root.delete(recursive: true);
  }
}
