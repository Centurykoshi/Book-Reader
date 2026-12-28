import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import '../lib/core/pdf_conversion_v6_receipts.dart';
import '../lib/renderers/pdf_conversion_v6_view.dart';

void main() {
  const old = PdfProgressiveEdition.v6,
      hybrid = PdfProgressiveEdition.hybrid1,
      legacyDiagnostic = PdfProgressiveEdition.v7;
  const payload = {
    'kind': 'checkpoint',
    'ready': 30.0,
    'total': 31.0,
    'bytes': 4453.0,
    'stats': {'recognized': 0.0, 'fixed': 0.0, 'textChars': 2000.0},
  };
  test('per-book converter bridge requires only its exact revision envelope', () {
    final v6 = normalizeV6Output(payload, edition: old)!;
    expect(v6['ready'], isA<int>());
    expect(PdfV6Output.fromJson(v6).ready, 30);
    expect(normalizeV6Output({...payload, 'revision': hybrid.revision}, edition: old), isNull);
    expect(normalizeV6Output(payload, edition: hybrid), isNull);
    final exact = normalizeV6Output({...payload, 'revision': hybrid.revision}, edition: hybrid)!;
    expect(exact.containsKey('revision'), isFalse);
    expect(PdfV6Output.fromJson(exact).ready, 30);
    expect(normalizeV6Output({...payload, 'revision': old.revision}, edition: hybrid), isNull);
    expect(normalizeV6Output({...payload, 'revision': hybrid.revision, 'surplus': 1}, edition: hybrid), isNull);
    expect(normalizeV6Output({...payload, 'revision': hybrid.revision, 'ready': 30.5}, edition: hybrid), isNull);
    expect(normalizeV6Output({...payload, 'revision': legacyDiagnostic.revision}, edition: legacyDiagnostic), isNotNull);
    expect(normalizeV6Output({...payload, 'revision': hybrid.revision}, edition: legacyDiagnostic), isNull);
  });
  test('completion attests exact selected receipt edition and committed counts', () {
    const stats = PdfV6Stats(0, 0, 2100);
    const output = PdfV6Output('final', 31, 31, 5011, stats);
    PdfV6Receipt receipt(PdfProgressiveEdition edition) => PdfV6Receipt(
      edition: edition, generation: 'g-fixture', ownerDigest: 'fixture-owner',
      rawId: 'fixture-raw', webId: 'fixture-web', sha256Hex: 'fixture-sha',
      sourceBytes: 20704, createdAtMs: 1, output: output, file: File('unused.epub'),
    );
    final value = {'bytes': 5011.0, 'pages': 31.0, 'fixed': 0.0,
      'recognized': 0.0, 'stats': stats.toJson(), 'resumed': 30.0};
    final normal = receipt(old), improved = receipt(hybrid);
    final complete = {...value, 'revision': hybrid.revision};
    expect(validV6Completion(value, normal, 30), isTrue);
    expect(validV6Completion(complete, normal, 30), isFalse);
    expect(validV6Completion(value, improved, 30), isFalse);
    expect(validV6Completion(complete, improved, 30), isTrue);
    expect(validV6Completion({...complete, 'revision': old.revision}, improved, 30), isFalse);
    expect(validV6Completion({...complete, 'resumed': 0}, improved, 30), isFalse);
    expect(validV6Completion({...complete, 'extra': 1}, improved, 30), isFalse);
    expect(validV6Completion({...complete, 'bytes': 5012}, improved, 30), isFalse);
  });
}
