import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../lib/core/local_epub_cover.dart';

const png64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGNgAAAAAgABSK+kcQAAAABJRU5ErkJggg==';
void check(bool v, String label) {
  if (!v) throw StateError(label);
  print('PASS $label');
}

void main() {
  final root = Directory.systemTemp.createTempSync('luma-cover-test-');
  try {
    final png = base64Decode(png64);
    final f = File('${root.path}/fixture.epub');
    Uint8List? attempt(
      String opf, {
      String rootPath = 'EPUB/package.opf',
      String imagePath = 'EPUB/cover.png',
      List<int>? cover,
      String? extra,
    }) {
      final a = Archive()
        ..addFile(ArchiveFile.string('mimetype', 'application/epub+zip'))
        ..addFile(
          ArchiveFile.string(
            'META-INF/container.xml',
            '<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="$rootPath" media-type="application/oebps-package+xml"/></rootfiles></container>',
          ),
        )
        ..addFile(ArchiveFile.string(rootPath, opf))
        ..addFile(ArchiveFile.bytes(imagePath, cover ?? png));
      if (extra != null) a.addFile(ArchiveFile.bytes(extra, png));
      f.writeAsBytesSync(ZipEncoder().encode(a));
      return readDeclaredEpubCover(f.path);
    }

    const opf3 =
        '<package><metadata/><manifest><item id="cover" properties="cover-image" media-type="image/png" href="cover.png"/></manifest></package>';
    const opf2 =
        '<package><metadata><meta name="cover" content="cov"/></metadata><manifest><item id="cov" href="cover.png" media-type="image/png"/></manifest></package>';
    check(
      base64Encode(attempt(opf3) ?? []) == png64,
      'actual EPUB3 declared cover bytes',
    );
    check(
      base64Encode(attempt(opf2) ?? []) == png64,
      'actual EPUB2 cover meta bytes',
    );
    check(
      base64Encode(
            attempt(
                  opf3.replaceAll('cover.png', '../Images/cover%20art.png'),
                  imagePath: 'Images/cover art.png',
                ) ??
                [],
          ) ==
          png64,
      'safe relative percent-encoded asset',
    );
    check(
      attempt(opf3.replaceAll('cover-image', 'thumbnail')) == null,
      'undeclared asset fallback',
    );
    check(
      attempt(opf3.replaceAll('cover.png', 'https://example.org/cover.png')) ==
          null,
      'remote URL rejected',
    );
    check(
      attempt(
            opf3.replaceAll('cover.png', '../../outside.png'),
            imagePath: 'outside.png',
          ) ==
          null,
      'root escape rejected',
    );
    check(
      attempt(
            opf3.replaceAll('cover.png', '%2e%2e/%2e%2e/outside.png'),
            imagePath: 'outside.png',
          ) ==
          null,
      'encoded root escape rejected',
    );
    check(
      attempt(opf3.replaceAll('image/png', 'image/svg+xml')) == null,
      'SVG rejected',
    );
    check(
      attempt(opf3, cover: List<int>.filled(7 * 1024 * 1024 + 1, 0)) == null,
      'oversized entry rejected',
    );
    check(
      attempt('<!DOCTYPE package SYSTEM "file:///etc/passwd">$opf3') == null,
      'external entity/DTD rejected',
    );
    check(
      attempt('<!--$opf3--><package/>') == null,
      'comment tag cannot declare cover',
    );
    check(
      attempt(opf3, cover: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]) == null,
      'invalid raster magic rejected',
    );
    f.writeAsBytesSync([1, 2, 3]);
    check(readDeclaredEpubCover(f.path) == null, 'broken ZIP fallback');
  } finally {
    root.deleteSync(recursive: true);
  }
}
