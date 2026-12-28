import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_shell.dart';

LumaUiSnapshot pageState({
  required Object owner,
  required Object reader,
  String format = 'PDF',
  int? page = 2,
  int? total = 8,
  double progress = 1 / 7,
}) => LumaUiSnapshot(
  books: [LumaBookTile(id: 'a', title: 'Fixture book', format: format)],
  selectedBookId: 'a',
  title: 'Fixture book',
  format: format,
  progress: progress,
  positionLabel: format.toLowerCase() == 'epub'
      ? 'Chapter two'
      : 'Page $page / $total',
  accountScope: owner,
  readerScope: reader,
  originalPdfPage: page,
  originalPdfPageCount: total,
  capabilities: const LumaUiCapabilities(seek: true),
);

class Harness extends ValueNotifier<LumaUiSnapshot> {
  Harness(LumaUiSnapshot state) : super(state);
  final List<double> seeks = [];
  Widget app() => MaterialApp(
    home: LumaShell(
      changes: this,
      read: () => value,
      actions: LumaUiActions(seek: seeks.add),
      readerBuilder: (_, _) => const Text('Actual fixture renderer'),
    ),
  );
}

void main() {
  testWidgets(
    'Original PDF shows real Page X / Y and accepts exact bounded numeric page only',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final h = Harness(pageState(owner: Object(), reader: Object()));
      addTearDown(h.dispose);
      await t.pumpWidget(h.app());
      await t.pumpAndSettle();
      await t.tap(find.text('Page 2 / 8'));
      await t.pumpAndSettle();
      expect(find.text('Go to page'), findsOneWidget);
      expect(find.text('Pages 1–8'), findsOneWidget);
      final input = find.byType(TextFormField);
      expect(t.widget<TextFormField>(input).controller!.text, '2');
      for (final bad in [
        '0',
        '9',
        '-1',
        '2.5',
        '1e1',
        '',
        '9000000000000000000000000',
      ]) {
        await t.enterText(input, bad);
        await t.tap(find.text('Go'));
        await t.pumpAndSettle();
        expect(
          find.text('Enter a whole page number from 1 to 8.'),
          findsOneWidget,
        );
        expect(h.seeks, isEmpty);
      }
      await t.enterText(input, ' 5 ');
      await t.testTextInput.receiveAction(TextInputAction.go);
      await t.pumpAndSettle();
      expect(h.seeks, [closeTo(4 / 7, 1e-14)]);
      expect(find.text('Go to page'), findsNothing);
      // Reverse the actual PDFium seek implementation: exact one-based target.
      expect((1 + h.seeks.single * (8 - 1)).round(), 5);
      await t.tap(find.text('Page 2 / 8'));
      await t.pumpAndSettle();
      await t.enterText(input, '8');
      await t.tap(find.text('Go'));
      await t.pumpAndSettle();
      expect(h.seeks.last, 1.0);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Single-page Original has page 1 only and cancel never seeks', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final h = Harness(
      pageState(
        owner: Object(),
        reader: Object(),
        page: 1,
        total: 1,
        progress: 1,
      ),
    );
    addTearDown(h.dispose);
    await t.pumpWidget(h.app());
    await t.pumpAndSettle();
    await t.tap(find.text('Page 1 / 1'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(h.seeks, isEmpty);
    await t.tap(find.text('Page 1 / 1'));
    await t.pumpAndSettle();
    await t.tap(find.text('Go'));
    await t.pumpAndSettle();
    expect(h.seeks, [0.0]);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'EPUB uses real progress even if stray page fields exist; stale PDF dialog cannot target a new reader',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final owner = Object(), reader = Object();
      final h = Harness(
        pageState(owner: owner, reader: reader, format: 'EPUB'),
      );
      addTearDown(h.dispose);
      await t.pumpWidget(h.app());
      await t.pumpAndSettle();
      await t.tap(find.text('Chapter two'));
      await t.pumpAndSettle();
      expect(find.text('Go to position'), findsOneWidget);
      expect(find.text('Go to page'), findsNothing);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      h.value = pageState(owner: owner, reader: reader);
      await t.pumpAndSettle();
      await t.tap(find.text('Page 2 / 8'));
      await t.pumpAndSettle();
      h.value = pageState(owner: owner, reader: Object());
      await t.pumpAndSettle();
      expect(find.text('Go to page'), findsNothing);
      expect(h.seeks, isEmpty);
      expect(t.takeException(), isNull);
    },
  );
}
