import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/appearance.dart';
import '../lib/core/book.dart';
import '../lib/core/reader_session.dart';
import '../lib/marks/local_marks.dart';
import '../lib/marks/mark_controls.dart';
import '../lib/marks/mark_session.dart';
import '../lib/reader/epub_viewport.dart';
import '../lib/ui/luma_shell.dart';

class SelectionNav implements ReaderSelectionNavigation {
  int clears = 0;
  @override
  Future<void> clearSelection() async {
    clears++;
  }

  @override
  Future<void> previous() async {}
  @override
  Future<void> next() async {}
  @override
  Future<void> seek(double fraction) async {}
}

class SelectionMarks extends MarkSession {
  final edits = <Map<String, Object?>>[];
  SelectionMarks(LocalMarks store) : super(store, 'epub') {
    ready = true;
  }
  @override
  Future<void> edit(
    MarkTarget target, {
    bool? highlight,
    String? note,
    String? color,
  }) async {
    edits.add({
      'target': target.anchor,
      'highlight': highlight,
      'note': note,
      'color': color,
    });
  }
}

void main() {
  test('wide default Windows derived view uses real width, explicit settings unchanged', () {
    NativeEpubViewport pick(
      double w,
      ReaderAppearance a, {
      bool windows = true,
      bool derived = true,
    }) => NativeEpubViewport.resolve(
      available: w,
      windows: windows,
      verifiedDerivedReflow: derived,
      appearance: a,
    );
    const plain = ReaderAppearance(theme: 'sepia');
    expect(pick(1919, plain).width, 1500);
    expect(pick(1919, plain).wideDefault, isTrue);
    expect(pick(1363, plain).width, 1363);
    expect(pick(1363, plain).wideDefault, isTrue);
    for (final width in [393.0, 1028.0]) {
      expect(pick(width, plain).width, width);
      expect(pick(width, plain).wideDefault, isFalse);
    }
    for (final custom in [
      const ReaderAppearance(theme: 'custom'),
      const ReaderAppearance(measure: 90),
      const ReaderAppearance(margin: 12),
    ]) {
      expect(pick(1919, custom).width, 1919);
      expect(pick(1919, custom).wideDefault, isFalse);
    }
    expect(pick(1919, plain, windows: false).wideDefault, isFalse);
    expect(pick(1919, plain, derived: false).wideDefault, isFalse);
  });

  test('completed strip hidden only for same accepted final, not actionable or failed', () {
    bool quiet({
      bool finalCopy = true,
      bool same = true,
      bool ready = true,
      bool busy = false,
      bool paused = false,
      bool failed = false,
      bool unaccepted = false,
      String status = 'All 813 source pages are ready.',
    }) => redundantFinalConversionStatus(
      displayFinal: finalCopy,
      sameGeneration: same,
      readerReady: ready,
      converting: busy,
      paused: paused,
      readerFailed: failed,
      unaccepted: unaccepted,
      total: 813,
      status: status,
    );
    expect(quiet(), isTrue);
    expect(quiet(same: false), isFalse);
    expect(quiet(finalCopy: false), isFalse);
    expect(quiet(ready: false), isFalse);
    expect(quiet(busy: true), isFalse);
    expect(quiet(paused: true), isFalse);
    expect(quiet(failed: true), isFalse);
    expect(quiet(unaccepted: true), isFalse);
    expect(
      quiet(status: 'Could not save this local reading position.'),
      isFalse,
    );
  });

  testWidgets(
    'real session selection surfaces anchored Dictionary and mark actions',
    (tester) async {
      tester.view.physicalSize = const Size(1028, 681);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final root = Directory.systemTemp.createTempSync(
        'luma-selection-widget-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final id = '1' * 64;
      final marks = SelectionMarks(LocalMarks(root, null, id));
      final session = ReaderSession(
        NativeBook(
          id: id,
          name: 'Fixture.epub',
          title: 'Fixture',
          localPath: 'fixture',
          format: BookFormat.epub,
          bytes: 1,
          addedAt: DateTime(2026),
        ),
        onPosition: (_) async {},
        marks: marks,
      );
      addTearDown(session.dispose);
      final nav = SelectionNav();
      session.attach(nav);
      final dictionary = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: lumaTheme(const LumaAppearance()),
          home: Scaffold(
            body: FractionalTranslation(
              // Route transitions use this ancestor transform. Reading it
              // from the child-layout delegate used to assert in debug.
              translation: const Offset(0.015, 0.025),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
                child: SelectionMarkTools(
                  key: const ValueKey('actual-reader-pane'),
                  marks: marks,
                  session: session,
                  color: const Color(0xffaabbcc),
                  onDictionary: (text) async {
                    dictionary.add(text);
                  },
                  child: const ColoredBox(color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      );
      const toolbar = ValueKey('luma-selection-actions');
      const dict = ValueKey('luma-selection-dictionary');
      const highlight = ValueKey('luma-selection-highlight');
      const note = ValueKey('luma-selection-note');
      const close = ValueKey('luma-selection-dismiss');
      expect(find.byKey(toolbar), findsNothing);
      final pane = tester.getRect(
        find.byKey(const ValueKey('actual-reader-pane')),
      );
      final anchor = Rect.fromLTWH(pane.left + 450, pane.top + 420, 70, 21);
      session.setSelection('morning', anchor: anchor, source: nav);
      marks.select(
        MarkTarget.parse('epub', {
          'kind': 'epub',
          'cfi': 'epubcfi(/6/2!/4/2:0)',
        }, 'morning'),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(dict).hitTestable(), findsOneWidget);
      expect(find.byKey(highlight).hitTestable(), findsOneWidget);
      expect(find.byKey(note).hitTestable(), findsOneWidget);
      final menu = tester.getRect(find.byKey(toolbar));
      expect(menu.bottom, lessThanOrEqualTo(anchor.top));
      expect(menu.left, greaterThanOrEqualTo(pane.left + 8));
      expect(menu.right, lessThanOrEqualTo(pane.right - 8));
      expect(menu.center.dx, closeTo(anchor.center.dx, 1));
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(dict));
      await tester.pumpAndSettle();
      expect(dictionary, ['morning']);
      expect(session.selection, 'morning');
      await tester.tap(find.byKey(highlight));
      await tester.pumpAndSettle();
      expect(marks.edits.single['color'], '#aabbcc');
      expect(marks.edits.single['highlight'], isTrue);

      tester.view.physicalSize = const Size(320, 440);
      await tester.pumpAndSettle();
      final resizedPane = tester.getRect(
        find.byKey(const ValueKey('actual-reader-pane')),
      );
      final resizedAnchor = Rect.fromLTWH(
        resizedPane.left + 10,
        resizedPane.top + 12,
        170,
        45,
      );
      session.setSelection('quiet garden', anchor: resizedAnchor, source: nav);
      marks.select(
        MarkTarget.parse('epub', {
          'kind': 'epub',
          'cfi': 'epubcfi(/6/2!/4/4:0)',
        }, 'quiet garden'),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(dict).hitTestable(), findsOneWidget);
      expect(find.byKey(highlight).hitTestable(), findsOneWidget);
      final compact = tester.getRect(find.byKey(toolbar));
      expect(compact.left, greaterThanOrEqualTo(resizedPane.left + 8 - 0.01));
      expect(compact.right, lessThanOrEqualTo(resizedPane.right - 8 + 0.01));
      expect(
        compact.top,
        greaterThanOrEqualTo(resizedAnchor.bottom + 8 - 0.01),
      );
      expect(compact.bottom, lessThanOrEqualTo(resizedPane.bottom - 8 + 0.01));
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(dict));
      await tester.pumpAndSettle();
      expect(dictionary, ['morning', 'quiet garden']);
      await tester.tap(find.byKey(close));
      await tester.pumpAndSettle();
      expect(find.byKey(toolbar), findsNothing);
      expect(nav.clears, 1);
      expect(session.selection, isEmpty);
      expect(marks.selected, isNull);

      // Valid real text without a CFI still gets Dictionary but never invents a highlight.
      session.setSelection('actual word', source: nav);
      await tester.pumpAndSettle();
      expect(find.byKey(dict).hitTestable(), findsOneWidget);
      expect(find.byKey(highlight), findsNothing);
      final replacement = SelectionNav();
      session.attach(replacement);
      session.setSelection('stale old surface', source: nav);
      await tester.pumpAndSettle();
      expect(find.byKey(toolbar), findsNothing);
    },
  );

  testWidgets('reader toolbar no longer offers unused ink action', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1028, 681);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final notifier = ValueNotifier(
      const LumaUiSnapshot(
        selectedBookId: 'fixture',
        title: 'Fixture',
        format: 'EPUB',
        capabilities: LumaUiCapabilities(
          dictionary: true,
          highlights: true,
          ink: true,
          notes: true,
          appearance: true,
        ),
      ),
    );
    addTearDown(notifier.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: LumaShell(
          changes: notifier,
          read: () => notifier.value,
          actions: LumaUiActions(dictionary: () {}, ink: () {}, notes: () {}),
          readerBuilder: (_, __) => const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Pen / ink'), findsNothing);
    expect(find.byIcon(Icons.draw_outlined), findsNothing);
    expect(find.text('Dictionary'), findsWidgets);
    expect(find.byKey(const ValueKey('reader-toolbar')), findsOneWidget);
  });
}
