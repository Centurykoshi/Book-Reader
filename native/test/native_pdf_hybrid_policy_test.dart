import 'package:flutter_test/flutter_test.dart';

import 'native_pdf_hybrid_policy_smoke.dart' as smoke;

void main() => test(
  'optional hybrid selection preserves exact previous editions and local choices',
  smoke.main,
);
