import 'package:flutter_test/flutter_test.dart';

import 'native_library_scope_proof.dart';

void main() {
  test(
    'native library account scopes preserve content dedup and privacy',
    verifyLibraryScopes,
  );
}
