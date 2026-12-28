import 'package:flutter_test/flutter_test.dart';

import 'native_pdf_selection_smoke.dart' as smoke;

void main() => test(
  'progressive selection uses validated owner-local legacy editions, not historical positions',
  smoke.main,
);
