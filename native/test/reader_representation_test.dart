import 'package:flutter_test/flutter_test.dart';
import 'package:luma_book_reader_native/core/book.dart';

void main() {
  test(
    'original and actual web conversion use distinct exact restore identities',
    () {
      const x = ReaderPosition(
        page: 3,
        pageCount: 9,
        pageOffset: .45,
        fraction: .3,
        representation: 'pdf',
      );
      final derived = positionForRepresentation(x, 'reflow-prose-dialogue-v3');
      expect(derived.fraction, .3);
      expect(derived.page, isNull);
      expect(derived.pageOffset, isNull);
      const cfi = ReaderPosition(
        cfi: 'epubcfi(/6/4!/4/2:6)',
        chapter: 'Chapter',
        fraction: .45,
        representation: 'reflow-prose-dialogue-v3',
      );
      final same = ReaderPosition.fromJson(cfi.toJson());
      expect(
        positionForRepresentation(same, 'reflow-prose-dialogue-v3').cfi,
        cfi.cfi,
      );
      final original = positionForRepresentation(same, 'pdf');
      expect(original.cfi, isNull);
      expect(original.fraction, .45);
      expect(
        ReaderPosition.fromJson({'page': 2, 'fraction': .5}).representation,
        isNull,
      );
    },
  );
}
