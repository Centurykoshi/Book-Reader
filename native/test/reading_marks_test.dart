import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

import '../lib/marks/local_marks.dart';
import '../lib/marks/mark_session.dart';
import '../lib/marks/mark_controls.dart';
import '../lib/marks/pdf_marks.dart';
import 'local_marks_io_checks.dart' as io;

class _Page implements PdfPage {
  @override
  final PdfPageRotation rotation;
  _Page(this.rotation);
  @override
  double get width => rotation.index.isOdd ? 800 : 600;
  @override
  double get height => rotation.index.isOdd ? 600 : 800;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  test(
    'cold restart, racing writes, scopes, variants and independent highlight/note removal',
    () async => io.main(),
  );
  test('non-square original PDF page correct for each intrinsic rotation', () {
    const box = PdfRect(60, 720, 180, 640);
    const expected = [
      Rect.fromLTRB(.1, .1, .3, .2),
      Rect.fromLTRB(.8, .1, .9, .3),
      Rect.fromLTRB(.7, .8, .9, .9),
      Rect.fromLTRB(.1, .7, .2, .9),
    ];
    for (final rot in PdfPageRotation.values) {
      expect(normalizedPdfMarkRect(box, _Page(rot)), expected[rot.index]);
    }
  });
  testWidgets(
    'real selection opens a scoped Note editor; no old draft after account closes',
    (tester) async {
      final marks = MarkSession(
        LocalMarks(Directory.systemTemp, null, 'a' * 64),
        'epub',
      )..ready = true;
      final target = MarkTarget.parse('epub', {
        'kind': 'epub',
        'cfi': 'epubcfi(/6/2!/4/2,/1:0,/1:4)',
      }, 'Synthetic field notes');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SelectionMarkTools(
              marks: marks,
              color: Colors.pink,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      expect(find.text('Highlight'), findsNothing);
      marks.select(target);
      await tester.pump();
      expect(find.text('Highlight'), findsOneWidget);
      await tester.tap(find.text('Note'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField),
        'private prior-owner draft',
      );
      await tester.pump();
      marks.dispose();
      await tester.pumpAndSettle();
      expect(find.text('private prior-owner draft'), findsNothing);
      expect(find.text('Save note'), findsNothing);
    },
  );
  testWidgets(
    'nested Delete note confirmation closes with editor on owner switch',
    (tester) async {
      final m = MarkSession(
        LocalMarks(Directory.systemTemp, null, 'a' * 64),
        'epub',
      )..ready = true;
      final t = MarkTarget.parse('epub', {
        'kind': 'epub',
        'cfi': 'epubcfi(/6/2!/4/2,/1:0,/1:4)',
      }, 'Old local excerpt');
      m.rows = [
        LocalMark(t, 'id', 'Old local private note', '#abcdef', true, 1, 1),
      ];
      m.select(t);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SelectionMarkTools(
              marks: m,
              color: Colors.pink,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Edit note'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete note'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this note?'), findsOneWidget);
      m.dispose();
      await tester.pumpAndSettle();
      expect(find.text('Delete this note?'), findsNothing);
      expect(find.text('Old local private note'), findsNothing);
      await expectLater(m.edit(t, note: 'stale'), throwsStateError);
    },
  );

  testWidgets('paint unavailable retains local note and highlight actions', (
    tester,
  ) async {
    final m = MarkSession(
      LocalMarks(Directory.systemTemp, null, 'a' * 64),
      'epub',
    )..ready = true;
    final t = MarkTarget.parse('epub', {
      'kind': 'epub',
      'cfi': 'epubcfi(/6/2!/4/2,/1:0,/1:4)',
    }, 'Synthetic local passage');
    m.select(t);
    m.paintFailure(
      'Rendering unavailable; annotations are still saved locally.',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelectionMarkTools(
            marks: m,
            color: Colors.pink,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    expect(
      find.text('Rendering unavailable; annotations are still saved locally.'),
      findsOneWidget,
    );
    expect(find.text('Highlight'), findsOneWidget);
    await tester.tap(find.text('Note'));
    await tester.pumpAndSettle();
    expect(find.text('Save note'), findsOneWidget);
    m.dispose();
    await tester.pumpAndSettle();
  });
  testWidgets(
    'pending passage reveal disables overlap and never closes unrelated dialog',
    (tester) async {
      final m = MarkSession(
        LocalMarks(Directory.systemTemp, null, 'a' * 64),
        'epub',
      )..ready = true;
      final t = MarkTarget.parse('epub', {
        'kind': 'epub',
        'cfi': 'epubcfi(/6/2!/4/2,/1:0,/1:4)',
      }, 'Synthetic local passage');
      m.rows = [LocalMark(t, 'id', 'Synthetic note', '#abcdef', true, 1, 1)];
      final pending = Completer<bool>();
      m.reveal = (_) => pending.future;
      final navigator = GlobalKey<NavigatorState>();
      final scope = ValueNotifier<int>(0);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showReadingMarks(
                  ctx,
                  m,
                  isActive: () => m.isActive,
                  scopeChanges: scope,
                ),
                child: const Text('Open marks'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open marks'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Go to passage'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Edit note'))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Go to passage'),
            )
            .onPressed,
        isNull,
      );
      unawaited(
        navigator.currentState!.push(
          DialogRoute<void>(
            context: navigator.currentContext!,
            builder: (_) => const AlertDialog(title: Text('Unrelated dialog')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      pending.complete(true);
      await tester.pumpAndSettle();
      expect(find.text('Unrelated dialog'), findsOneWidget);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('Notes & highlights'), findsNothing);
      m.dispose();
      scope.dispose();
    },
  );

  testWidgets(
    'same book editions list separately; only exact stored target is passed to edition switch',
    (tester) async {
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('luma-book-mark-edition-test-'),
      ))!;
      try {
        final store = LocalMarks(dir, null, 'a' * 64);
        final pdf = MarkTarget.parse('pdf', {
          'kind': 'pdf',
          'page': 3,
          'rects': [
            {'x': .1, 'y': .2, 'w': .2, 'h': .03},
          ],
        }, 'Original page selection');
        final cfi = 'epubcfi(/6/2!/4/2,/1:0,/1:4)';
        final known = MarkTarget.parse('reflow-prose-dialogue-v3', {
          'kind': 'epub',
          'cfi': cfi,
        }, 'Known EPUB selection');
        final unknown = MarkTarget.parse('reflow-prose-dialogue-v4', {
          'kind': 'epub',
          'cfi': cfi,
        }, 'Unavailable EPUB selection');
        await tester.runAsync(() async {
          await store.edit(pdf, note: 'PDF note');
          await store.edit(known, note: 'EPUB note');
          await store.edit(unknown, note: 'Historical note');
        });
        final m = MarkSession(store, 'pdf');
        await tester.runAsync(m.reload);
        expect(m.rows.single.target.variant, 'pdf');
        expect(m.bookRows.length, 3);
        MarkTarget? called;
        final scope = ValueNotifier<int>(0);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => showReadingMarks(
                    ctx,
                    m,
                    isActive: () => m.isActive,
                    scopeChanges: scope,
                    canOpenEdition: (v) => v == known.variant,
                    openEdition: (t) async {
                      called = t;
                      return false;
                    },
                  ),
                  child: const Text('Open marks'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open marks'));
        await tester.pumpAndSettle();
        // Unknown historical edition is visible, preserved and not selectable.
        final old = find.ancestor(
          of: find.text('Unavailable EPUB selection'),
          matching: find.byType(ListTile),
        );
        final oldButton = find.descendant(
          of: old,
          matching: find.widgetWithText(
            TextButton,
            'Open edition & go to passage',
          ),
        );
        expect(oldButton, findsOneWidget);
        expect(tester.widget<TextButton>(oldButton).onPressed, isNull);
        expect(
          find.descendant(of: old, matching: find.text('Edit note')),
          findsNothing,
        );
        final entry = find.ancestor(
          of: find.text('Known EPUB selection'),
          matching: find.byType(ListTile),
        );
        final action = find.descendant(
          of: entry,
          matching: find.widgetWithText(
            TextButton,
            'Open edition & go to passage',
          ),
        );
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(called?.variant, known.variant);
        expect(called?.anchor['cfi'], cfi);
        expect(m.rows.single.target.variant, 'pdf');
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        m.dispose();
        scope.dispose();
      } finally {
        await tester.runAsync(() => dir.delete(recursive: true));
      }
    },
  );
}
