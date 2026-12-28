import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../lib/core/book.dart';
import '../lib/core/pdf_conversion_job.dart';

void require(bool condition, String reason) {
  if (!condition) throw StateError(reason);
}

Future<void> reject(Future<void> Function() task) async {
  bool failed = false;
  try {
    await task();
  } catch (_) {
    failed = true;
  }
  require(failed, 'expected rejection');
}

Future<void> main() async {
  final root = await Directory.systemTemp.createTemp('luma-conversion-bridge-');
  try {
    final pdf = File('test/fixtures/native_sample/original/little-window.pdf')
        .absolute;
    final epub = File('test/fixtures/native_sample/original/little-window.epub')
        .absolute;
    final raw = (await sha256.bind(pdf.openRead()).first).toString();
    final book = NativeBook(
      id: raw,
      name: 'Original PDF.pdf',
      title: 'Synthetic',
      localPath: pdf.path,
      format: BookFormat.pdf,
      bytes: await pdf.length(),
      addedAt: DateTime.utc(2026),
    );
    await reject(() async {
      await PdfConversionJob.prepare(book, root, existingOnly: true);
    });
    require(
      (await root.list().toList()).isEmpty,
      'missing annotation edition created cache',
    );
    final job = await PdfConversionJob.prepare(book, root);
    require(job.cached == null, 'unexpected cache');
    final chunk = base64Decode(await job.readRange(0, 20));
    require(
      chunk.toString() ==
          (await pdf.openRead(0, 20).expand((v) => v).toList()).toString(),
      'local range mismatch',
    );
    await reject(() async {
      await job.readRange(0, book.bytes + 1);
    });
    require(
      !await job.writeChunk(1, base64Encode([1, 2])),
      'accepted wrong output offset',
    );
    final bytes = await epub.readAsBytes();
    for (var off = 0; off < bytes.length; off += 77) {
      final end = (off + 77).clamp(0, bytes.length).toInt();
      require(
        await job.writeChunk(off, base64Encode(bytes.sublist(off, end))),
        'bounded chunk failed',
      );
    }
    final artifact = await job.finish(bytes: bytes.length, pages: 2, fixed: 0);
    require(
      artifact.sourceId == raw && artifact.file.path != pdf.path,
      'duplicate/raw book overwritten',
    );
    require(
      (await sha256.bind(artifact.file.openRead()).first).toString() ==
          sha256.convert(bytes).toString(),
      'derived ZIP mismatch',
    );
    final reopened = await PdfConversionJob.prepare(
      book,
      root,
      existingOnly: true,
    );
    require(
      reopened.cached?.file.path == artifact.file.path,
      'atomic cache lost on reopen',
    );
    await reopened.cancel();
    await artifact.file.writeAsBytes([1, 2, 3]);
    final before = await Directory(artifact.file.parent.path)
        .list()
        .map((entity) => entity.path)
        .toList();
    await reject(() async {
      await PdfConversionJob.prepare(book, root, existingOnly: true);
    });
    final after = await Directory(artifact.file.parent.path)
        .list()
        .map((entity) => entity.path)
        .toList();
    require(
      before.length == after.length &&
          before.every(after.contains) &&
          (await artifact.file.readAsBytes()).length == 3,
      'missing/corrupt annotation edition must not regenerate or replace bytes',
    );
    final regenerated = await PdfConversionJob.prepare(book, root);
    require(regenerated.cached == null, 'corrupt cache reused');
    require(
      await regenerated.writeChunk(0, base64Encode([1, 2, 3])),
      'bridge should accept chunk before ZIP validation',
    );
    await reject(() async {
      await regenerated.finish(bytes: 3, pages: 2, fixed: 0);
    });
    await regenerated.cancel();
    require(
      (await sha256.bind(pdf.openRead()).first).toString() == raw,
      'original PDF changed',
    );
    print(
      'Native local bridge/cache actual file tests PASS: bounded source range, wrong offset rejected, ZIP validation+atomic private commit, exact identity, cache reopen, invalid cache rejected, original retained. Fixture EPUB is test data, not conversion parity.',
    );
  } finally {
    await root.delete(recursive: true);
  }
}
