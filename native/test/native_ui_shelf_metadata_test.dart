import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_shell.dart';

void main() {
  test('exact web KB/MB labels, invalid byte counts do not invent a size', () {
    expect(lumaShortBookBytes(-1), '');
    expect(lumaShortBookBytes(0), '');
    final cases = <int, String>{
      1: '1 KB',
      1023: '1 KB',
      1024: '1 KB',
      1535: '1 KB',
      1536: '2 KB',
      2048: '2 KB',
      1048575: '1024 KB',
      1048576: '1.0 MB',
      1310720: '1.3 MB',
      25 * 1024 * 1024: '25.0 MB',
    };
    for (final entry in cases.entries) {
      expect(lumaShortBookBytes(entry.key), entry.value);
    }
  });

  test('original filename and format query retains title/author query', () {
    bool matches(String query) => lumaShelfMatches(
      query: query,
      fileName: 'archive-2026-edition.PDF',
      title: 'The Art of Thought',
      author: 'A Writer',
      format: 'pdf',
    );
    for (final q in [
      '',
      ' archive-2026 ',
      'EDITION.PDF PDF',
      'a writer pdf',
      'art of thought',
      'PDF',
    ]) {
      expect(matches(q), true, reason: q);
    }
    for (final q in ['archive-2025', 'epub', 'someone else']) {
      expect(matches(q), false, reason: q);
    }
  });

  testWidgets(
    'shelf displays accurate small size, local-only and missing labels; searches real filenames',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1280, 850));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final owner = Object();
      final initial = LumaUiSnapshot(
        accountScope: owner,
        signedIn: true,
        books: [
          LumaBookTile(
            id: 'local:1',
            title: 'The Art of Thought',
            author: 'A Writer',
            fileName: 'archive-2026-edition.PDF',
            format: 'pdf',
            sizeLabel: lumaShortBookBytes(1536),
          ),
          LumaBookTile(
            id: 'local:2',
            title: 'A second title',
            fileName: 'other-book.epub',
            format: 'epub',
            sizeLabel: '${lumaShortBookBytes(1048576)} · Local only',
          ),
          const LumaBookTile(
            id: 'remote:3',
            title: 'A missing title',
            fileName: 'remote-copy.epub',
            format: 'epub',
            sizeLabel: 'Add file on this device',
          ),
        ],
      );
      final h = ValueNotifier(initial);
      addTearDown(h.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: LumaShell(
            changes: h,
            read: () => h.value,
            actions: const LumaUiActions(),
            readerBuilder: (_, _) => const SizedBox(),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('PDF · 2 KB'), findsOneWidget);
      expect(find.text('EPUB · 1.0 MB · Local only'), findsOneWidget);
      expect(find.text('EPUB · Add file on this device'), findsOneWidget);
      final search = find.byType(TextField).first;
      await t.enterText(search, 'EDITION.PDF PDF');
      await t.pumpAndSettle();
      expect(find.text('The Art of Thought'), findsOneWidget);
      expect(find.text('A second title'), findsNothing);
      expect(find.text('A missing title'), findsNothing);
      await t.enterText(search, 'a writer pdf');
      await t.pumpAndSettle();
      expect(find.text('The Art of Thought'), findsOneWidget);
      await t.enterText(search, 'remote-copy.epub');
      await t.pumpAndSettle();
      expect(find.text('A missing title'), findsOneWidget);
      expect(find.text('EPUB · Add file on this device'), findsOneWidget);
      // New account exposes only its current snapshot, never a prior owner row.
      h.value = LumaUiSnapshot(
        accountScope: Object(),
        signedIn: true,
        books: const [
          LumaBookTile(
            id: 'local:4',
            title: 'New owner title',
            fileName: 'other-file.pdf',
            format: 'pdf',
          ),
        ],
      );
      await t.pumpAndSettle();
      expect(find.text('A missing title'), findsNothing);
      await t.enterText(search, '');
      await t.pumpAndSettle();
      expect(find.text('New owner title'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
