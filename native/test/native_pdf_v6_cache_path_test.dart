import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../lib/core/pdf_conversion_v6_receipts.dart';

const hostRaw =
    '80f57df4337640c7705e10c6bd77b570939e0064d437f31b68a141a58f60adff';
const expectedGuest =
    '0bb753ccda04f84ba036031777a8320905d8632eeebc550bc2bb8859e9a03eec';
const windowsRoot =
    r'C:\Users\runneradmin\AppData\Roaming\com.centurykoshi\Luma Book Reader\luma-native-v1';

String key(Directory root, String owner, String raw) => p.basename(
  pdfV6CacheDirectory(root: root, ownerScope: owner, rawId: raw).path,
);

String canonical(String owner, String raw, String revision) {
  final ownerDigest = sha256.convert(utf8.encode(owner)).toString();
  return sha256
      .convert(utf8.encode(jsonEncode([ownerDigest, raw, revision])))
      .toString();
}

void main() {
  // No filesystem writes, account data, fixtures, or Windows-specific API
  // required. Actual pinned Windows path API behavior is tested separately.
  final root = Directory(windowsRoot);
  test('exact compact full SHA256 tuple matches hosted runner key', () {
    expect(key(root, 'guest', hostRaw), expectedGuest);
    expect(
      key(root, 'guest', hostRaw),
      canonical('guest', hostRaw, pdfV6Revision),
    );
    expect(expectedGuest, matches(RegExp(r'^[a-f0-9]{64}$')));
  });

  test('guest and signed owner share safe common root depth', () {
    final signedOwner = sha256
        .convert(utf8.encode('synthetic-signed-owner'))
        .toString();
    final guest = key(root, 'guest', hostRaw);
    final signed = key(root, signedOwner, hostRaw);
    expect(guest, isNot(signed));
    for (final k in [guest, signed]) {
      final cache = p.windows.join(windowsRoot, 'derived-pdf-v6', k);
      final stage = p.windows.join(cache, '.stage-0123456789abcdef');
      final gen = p.windows.join(cache, 'gen-${List.filled(32, 'a').join()}');
      expect(cache.length, equals(165));
      expect(cache.length, lessThan(248));
      expect(stage.length, lessThan(248));
      expect(p.windows.join(cache, 'conversion.lock').length, lessThan(260));
      expect(
        p.windows.join(cache, 'reader-position-v1.json').length,
        lessThan(260),
      );
      expect(p.windows.join(stage, 'receipt.json').length, lessThan(260));
      expect(p.windows.join(gen, 'book.epub').length, lessThan(260));
    }
    final forbiddenOldSignedRoot = p.windows.join(
      windowsRoot,
      'owners-v1',
      signedOwner,
      'conversion',
    );
    expect(
      p.windows
          .join(
            forbiddenOldSignedRoot,
            'derived-pdf-v6',
            signed,
            '.stage-0123456789abcdef',
          )
          .length,
      greaterThanOrEqualTo(250),
      reason: 'v6 must not use the deeper v3 owner root',
    );
  });

  test(
    'owner and raw and revision tuple remain isolated and casefold safe',
    () {
      final a = key(root, 'guest', hostRaw);
      expect(key(root, 'other-account', hostRaw), isNot(a));
      expect(key(root, 'guest', List.filled(64, 'f').join()), isNot(a));
      expect(canonical('guest', hostRaw, 'english-scan-v7'), isNot(a));
      final unusual = pdfV6CacheDirectory(
        root: root,
        ownerScope: '../synthetic/owner',
        rawId: hostRaw,
      );
      expect(p.basename(unusual.path), matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(p.dirname(unusual.path), p.join(root.path, 'derived-pdf-v6'));
    },
  );

  test(
    'invalid raw identity and invalid owner rejected before path construction',
    () {
      for (final raw in ['../path', hostRaw.toUpperCase(), '', '0' * 63]) {
        expect(() => key(root, 'guest', raw), throwsFormatException);
      }
      expect(() => key(root, '', hostRaw), throwsFormatException);
      expect(() => key(root, 'a' * 513, hostRaw), throwsFormatException);
    },
  );
}
