import 'package:flutter_test/flutter_test.dart';
import '../lib/core/pdf_conversion_v6_receipts.dart';
import '../lib/renderers/pdf_conversion_v6_view.dart';

void main() {
  test('reject cross-edition converter output before persistence', () {
    const data = {
      'kind': 'checkpoint', 'ready': 30, 'total': 31, 'bytes': 4453,
      'stats': {'recognized': 0, 'fixed': 0, 'textChars': 2000},
    };
    expect(normalizeV6Output({...data, 'revision': 'english-scan-v6'}), isNull);
    expect(normalizeV6Output(data) != null, !useScanV7);
    expect(normalizeV6Output({...data, 'revision': 'english-scan-v7'}) != null, useScanV7);
    expect(nativePdfV6Asset.endsWith(useScanV7 ? 'converter-v7.html' : 'converter-v6.html'), isTrue);
  });
}
