import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/book.dart';
import '../lib/core/pdf_conversion_v6_receipts.dart';
import '../lib/reader/progressive_pdf_v6_surface.dart';
import '../lib/renderers/pdf_conversion_v6_view.dart';

const output = {
  'kind': 'checkpoint',
  'ready': 30.0,
  'total': 31.0,
  'bytes': 4453.0,
  'stats': {'recognized': 0.0, 'fixed': 0.0, 'textChars': 2000.0},
};

void main() {
  test('exact bridge metadata normalizes integral JS values only', () {
    final normalized = normalizeV6Output(output)!;
    expect(normalized['ready'], isA<int>());
    expect(PdfV6Output.fromJson(normalized).ready, 30);
    expect(normalizeV6Output({...output, 'ready': 30.5}), isNull);
    expect(normalizeV6Output({...output, 'unexpected': true}), isNull);
    expect(normalizeV6Output({...output, 'kind': 'final'}), isNull);
    expect(
      normalizeV6Output({
        ...output,
        'stats': {'recognized': 30, 'fixed': 1, 'textChars': 10},
      }),
      isNull,
    );
  });

  test('completion must attest the exact final committed receipt', () {
    final stats = PdfV6Stats(0, 0, 2100);
    final finalOutput = PdfV6Output('final', 31, 31, 5011, stats);
    final receipt = PdfV6Receipt(
      generation: 'g-fixture',
      ownerDigest: 'fixture-owner',
      rawId: 'fixture-raw',
      webId: 'fixture-web',
      sha256Hex: 'fixture-sha',
      sourceBytes: 20704,
      createdAtMs: 1,
      output: finalOutput,
      file: File('unused.epub'),
    );
    final value = {
      'bytes': 5011.0,
      'pages': 31.0,
      'fixed': 0.0,
      'recognized': 0.0,
      'stats': stats.toJson(),
      'resumed': 30.0,
    };
    expect(validV6Completion(value, receipt, 30), isTrue);
    expect(validV6Completion({...value, 'resumed': 0}, receipt, 30), isFalse);
    expect(validV6Completion({...value, 'extra': 1}, receipt, 30), isFalse);
    expect(validV6Completion({...value, 'bytes': 5012}, receipt, 30), isFalse);
    expect(validV6Completion(value, null, 30), isFalse);
  });

  test(
    'OCR loader rejects path, range and corrupt package before serving',
    () async {
      var calls = 0;
      final reader = PdfV6OcrAssetReader(
        load: (path) async {
          calls++;
          return ByteData(111162); // exact size but wrong checksum
        },
      );
      await expectLater(
        reader.read('../worker.min.js', 0, 1),
        throwsFormatException,
      );
      await expectLater(
        reader.read('worker.min.js', 0, 111163),
        throwsFormatException,
      );
      expect(calls, 0);
      await expectLater(
        reader.read('worker.min.js', 0, 1),
        throwsFormatException,
      );
      expect(calls, 1);
      reader.close();
      await expectLater(
        reader.read('worker.min.js', 0, 1),
        throwsFormatException,
      );
    },
  );

  test('exact bundled OCR worker is verified lazily once and served in bounded ranges', () async {
    var calls = 0;
    final reader = PdfV6OcrAssetReader(
      load: (path) async {
        calls++;
        final bytes = await File(path).readAsBytes();
        return ByteData.sublistView(bytes);
      },
    );
    final a = base64Decode(await reader.read('worker.min.js', 0, 100));
    final b = base64Decode(await reader.read('worker.min.js', 100, 200));
    final raw = await File('assets/pdf_conversion_v6/ocr-v1/worker.min.js')
        .readAsBytes();
    expect([...a, ...b], raw.sublist(0, 200));
    expect(calls, 1);
    reader.close();
  });

  test(
    'v6 position sidecar owner/revision guard leaves original bytes intact',
    () async {
      final temp = await Directory.systemTemp.createTemp('luma-v6-position-');
      final source = File('test/fixtures/reflow/prose.pdf').absolute;
      const raw =
          '375beb5f1e85e42635d905c06cc5f9892fd4237fa6dafe109176147253e06c55';
      var current = true;
      PdfV6ReceiptStore? store;
      try {
        store = await PdfV6ReceiptStore.prepare(
          root: temp,
          source: source,
          ownerScope: 'guest',
          rawId: raw,
          sourceBytes: 1042,
          token: '1' * 32,
          isCurrentOwner: () => current,
        );
        final side = PdfV6PositionStore(store, () => current);
        final receipt = PdfV6Receipt(
          generation: 'g-fixture',
          ownerDigest: store.ownerDigest,
          rawId: raw,
          webId: store.webId,
          sha256Hex: 'fixture',
          sourceBytes: 1042,
          createdAtMs: 1,
          output: const PdfV6Output('final', 1, 1, 100, PdfV6Stats(0, 0, 10)),
          file: source,
        );
        const position = ReaderPosition(
          representation: nativePdfV6Variant,
          page: 1,
          pageCount: 1,
          cfi: 'epubcfi(/6/2!/4/2:0)',
        );
        await side.save(position, receipt);
        expect((await side.load())?.cfi, position.cfi);
        current = false;
        expect(await side.load(), isNull);
        await side.save(
          const ReaderPosition(
            representation: nativePdfV6Variant,
            page: 1,
            pageCount: 1,
            cfi: 'epubcfi(/6/4!/4/2:0)',
          ),
          receipt,
        );
        // Re-enable only in this isolated unit fixture to verify stale write rejected.
        current = true;
        expect((await side.load())?.cfi, position.cfi);
        expect(await source.length(), 1042);
        expect(await File('${temp.path}/library-v1.json').exists(), isFalse);
      } finally {
        await store?.close();
        await temp.delete(recursive: true);
      }
    },
  );
}
