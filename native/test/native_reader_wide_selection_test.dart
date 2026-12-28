import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/appearance.dart';
import '../lib/core/book.dart';
import '../lib/core/reader_session.dart';
import '../lib/core/inline_lookup.dart';
import '../lib/core/dictionary_meaning.dart';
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
    final old = super.find(target);
    rows = [
      ...rows.where((row) => !row.target.matches(target)),
      LocalMark(target, 'mark-fixture', note ?? old?.note ?? '', color ?? old?.color,
        highlight ?? old?.highlight ?? false, 1, 2),
    ];
    notifyListeners();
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

  testWidgets(
    'web-style selection auto dictionary and real mark controls share the anchored reader',
    (tester) async {
      tester.view.physicalSize = const Size(1028, 681);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final root = Directory.systemTemp.createTempSync('luma-inline-widget-');
      addTearDown(() => root.deleteSync(recursive: true));
      final id = '2' * 64;
      final marks = SelectionMarks(LocalMarks(root, null, id));
      final session = ReaderSession(
        NativeBook(id: id, name: 'Fixture.epub', title: 'Fixture',
          localPath: 'fixture', format: BookFormat.epub, bytes: 1,
          addedAt: DateTime(2026)),
        onPosition: (_) async {}, marks: marks,
      );
      final nav = SelectionNav();
      session.attach(nav);
      final account = ValueNotifier(true);
      final saved = <String>{};
      final requests = <String>[];
      const first = DictionaryMeaning(
        term: 'morning', pos: 'noun', definition: 'The time from sunrise to noon.',
        source: 'fixture', synonyms: ['forenoon'], hindi: ['सुबह'],
      );
      const second = DictionaryMeaning(
        term: 'morning', pos: 'noun', definition: 'The earliest period of a day.',
        source: 'fixture',
      );
      const phrase = DictionaryMeaning(
        term: 'quiet garden', pos: 'noun', definition: 'A tranquil outdoor space.',
        source: 'WordNet 3.0',
      );
      final lookup = InlineLookupController(
        session: session,
        lookup: (term) async {
          requests.add(term);
          return term == 'morning' ? [first, second] : <DictionaryMeaning>[];
        },
        lookupPhrase: (term) async => term == 'quiet garden' ? [phrase] : <DictionaryMeaning>[],
        contains: (m) => saved.contains(m.key),
        saveMeaning: (m) async { saved.add(m.key); },
        current: () => account.value,
        scopeChanges: account,
      );
      addTearDown(() { lookup.dispose(); session.dispose(); account.dispose(); });
      await tester.pumpWidget(MaterialApp(
        theme: lumaTheme(const LumaAppearance()),
        home: Scaffold(body: FractionalTranslation(
          translation: const Offset(.01, .015),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 40, 20, 30),
            child: SelectionMarkTools(
              key: const ValueKey('inline-reader-pane'),
              marks: marks, session: session, color: const Color(0xfff5b8ce),
              paper: const Color(0xfffffdf6), inlineLookup: lookup,
              child: const ColoredBox(color: Colors.white),
            ),
          ),
        )),
      ));
      const card = ValueKey('luma-inline-dictionary-card');
      const mark = ValueKey('luma-selection-actions');
      const highlight = ValueKey('luma-selection-highlight');
      const note = ValueKey('luma-selection-note');
      const more = ValueKey('luma-inline-dictionary-more');
      const save = ValueKey('luma-inline-dictionary-save');
      const close = ValueKey('luma-inline-dictionary-close');
      const paneKey = ValueKey('inline-reader-pane');
      expect(find.byKey(card), findsNothing);
      final pane = tester.getRect(find.byKey(paneKey));
      final anchor = Rect.fromLTWH(pane.left + 380, pane.top + 125, 66, 22);
      final target = MarkTarget.parse('epub', {
        'kind': 'epub', 'cfi': 'epubcfi(/6/2!/4/2:0)',
      }, 'morning');
      session.setSelection('morning', anchor: anchor, source: nav);
      marks.select(target);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(highlight).hitTestable(), findsOneWidget);
      expect(find.byKey(note).hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('luma-selection-dictionary')), findsNothing);
      expect(tester.getRect(find.byKey(mark)).top, greaterThanOrEqualTo(anchor.bottom));
      expect(find.byKey(card), findsNothing);
      await tester.pump(const Duration(milliseconds: 999));
      expect(find.byKey(card), findsNothing);
      expect(requests, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pumpAndSettle();
      expect(requests, ['morning']);
      expect(find.byKey(card), findsOneWidget);
      expect(find.byKey(const ValueKey('luma-inline-dictionary-heading')), findsOneWidget);
      expect(find.text('The time from sunrise to noon.'), findsOneWidget);
      expect(find.byKey(more).hitTestable(), findsOneWidget);
      expect(find.byKey(save).hitTestable(), findsOneWidget);
      expect(tester.getRect(find.byKey(card)).width, 292);
      expect(tester.getRect(find.byKey(card)).top, greaterThanOrEqualTo(anchor.bottom));
      expect(tester.getRect(find.byKey(mark)).bottom, lessThanOrEqualTo(anchor.top));
      expect(tester.getRect(find.byKey(card)).left, closeTo(anchor.left, 1));
      await tester.tap(find.byKey(more));
      await tester.pumpAndSettle();
      expect(find.text('Less'), findsOneWidget);
      expect(tester.getRect(find.byKey(card)).width, 344);
      expect(find.text('The earliest period of a day.'), findsOneWidget);
      expect(find.text('Hindi: सुबह'), findsOneWidget);
      await tester.tap(find.byKey(more));
      await tester.pumpAndSettle();
      expect(find.text('More'), findsOneWidget);
      expect(tester.getRect(find.byKey(card)).width, 292);
      await tester.tap(find.byKey(save));
      await tester.pumpAndSettle();
      expect(saved, {first.key});
      expect(find.text('Saved'), findsOneWidget);
      await tester.tap(find.byKey(highlight));
      await tester.pumpAndSettle();
      expect(marks.edits.single['target'], target.anchor);
      expect(marks.edits.single['color'], '#f5b8ce');
      expect(find.text('Remove highlight'), findsOneWidget);
      expect(find.byKey(card), findsOneWidget);
      await tester.tap(find.byKey(highlight));
      await tester.pumpAndSettle();
      expect(marks.edits.last['highlight'], isFalse);
      expect(find.text('Highlight'), findsOneWidget);
      expect(session.selection, 'morning');

      // A second actual selection is a new stable query, not a stale card.
      tester.view.physicalSize = const Size(320, 440);
      await tester.pumpAndSettle();
      final narrow = tester.getRect(find.byKey(paneKey));
      session.setSelection('quiet garden',
        anchor: Rect.fromLTWH(narrow.left + 4, narrow.top + 4, 100, 20), source: nav);
      marks.select(MarkTarget.parse('epub', {
        'kind': 'epub', 'cfi': 'epubcfi(/6/2!/4/4:0)',
      }, 'quiet garden'));
      await tester.pump();
      expect(find.byKey(card), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byKey(card), findsOneWidget);
      expect(find.text('A tranquil outdoor space.'), findsOneWidget);
      final compact = tester.getRect(find.byKey(card));
      expect(compact.left, greaterThanOrEqualTo(narrow.left));
      expect(compact.right, lessThanOrEqualTo(narrow.right));
      expect(compact.top, greaterThanOrEqualTo(narrow.top));
      expect(compact.bottom, lessThanOrEqualTo(narrow.bottom));
      await tester.ensureVisible(find.byKey(close));
      await tester.tap(find.byKey(close));
      await tester.pumpAndSettle();
      expect(find.byKey(card), findsNothing);
      expect(find.byKey(mark), findsNothing);
      expect(nav.clears, 1);
      expect(session.selection, isEmpty);

      session.setSelection('morning', anchor: anchor, source: nav);
      await tester.pump();
      account.value = false;
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byKey(card), findsNothing);
      expect(tester.takeException(), isNull);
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
