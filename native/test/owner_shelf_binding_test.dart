import 'package:flutter_test/flutter_test.dart';

import 'shelf_binding_smoke.dart' as smoke;

void main() => test(
  'owner-only shelf bindings and exact streaming content identity',
  smoke.main,
);
