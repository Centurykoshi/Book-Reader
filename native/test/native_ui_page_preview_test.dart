import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_page_preview.dart';
import '../lib/ui/luma_shell.dart';

const sliderKey = ValueKey('luma-page-preview-slider');
const cardKey = ValueKey('luma-page-preview-card');
const goKey = ValueKey('luma-page-preview-go');
const jumpKey = ValueKey('luma-page-preview-jump');
const positionKey = ValueKey('luma-reader-position');
const nextKey = ValueKey('luma-reader-next');
const previousKey = ValueKey('luma-reader-previous');
const books = [LumaBookTile(id: 'a', title: 'Actual fixture', format: 'EPUB')];

class Harness extends ValueNotifier<LumaUiSnapshot> {
  Harness({this.ready = 4}) : super(const LumaUiSnapshot()) {
    value = snapshot(1);
  }
  final int ready;
  final scope = Object();
  final calls = <int>[], commits = <int>[], directTurns = <String>[];
  final pending = <int, Completer<LumaPagePreview?>>{};

  LumaUiSnapshot snapshot(int page, {String id = 'a', Object? otherScope}) =>
      LumaUiSnapshot(
        books: books,
        selectedBookId: id,
        canPrev: page > 1,
        canNext: page < ready,
        title: 'Actual fixture',
        format: 'EPUB',
        progress: (page - 1) / 4,
        positionLabel: 'old native label',
        readerScope: otherScope ?? scope,
        capabilities: const LumaUiCapabilities(seek: true),
        epubLocation: LumaEpubLocation(
          chapter: 'Chapter $page',
          sourcePages: true,
          page: page,
          total: 4,
          ready: ready,
          fraction: (page - 1) / 4,
        ),
      );

  Future<LumaPagePreview?> preview(int page) {
    calls.add(page);
    return (pending[page] = Completer<LumaPagePreview?>()).future;
  }

  void answerText(int page) => pending[page]!.complete(
    LumaPagePreview(
      title: 'Chapter $page',
      lead: 'Real preview $page',
      lines: ['A detached paragraph $page'],
    ),
  );

  void answerImage(int page) => pending[page]!.complete(
    LumaPagePreview(
      title: 'Illustrated page',
      image: base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGMMqkhiYGBgYmBgYGBgAAAOKgEwyn5h2wAAAABJRU5ErkJggg==',
      ),
    ),
  );

  Widget app() => MaterialApp(
    home: LumaShell(
      changes: this,
      read: () => value,
      actions: LumaUiActions(
        openBook: (_) async {
          value = snapshot(1);
        },
        previous: () {
          directTurns.add('previous');
          value = snapshot(value.epubLocation!.page! - 1);
        },
        next: () {
          directTurns.add('next');
          value = snapshot(value.epubLocation!.page! + 1);
        },
        previewEpub: preview,
        gotoEpub: (target) async {
          commits.add(target);
          value = snapshot(target);
          return true;
        },
      ),
      readerBuilder: (_, state) => Center(
        child: Text('Live source page ' + state.epubLocation!.page.toString()),
      ),
    ),
  );
}

Future<void> open(
  WidgetTester t,
  Harness h, {
  Size size = const Size(1028, 681),
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(h.dispose);
  if (size.width < 600) h.value = const LumaUiSnapshot(books: books);
  await t.pumpWidget(h.app());
  await t.pumpAndSettle();
  if (size.width < 600) {
    final book = find.text('Actual fixture').hitTestable();
    // The real short-window shelf intentionally scrolls its entire contents.
    // A text element can be built outside the viewport: scroll it into view
    // by a real shelf drag before using the normal tap callback.
    if (book.evaluate().isEmpty) {
      final shelf = find
          .byKey(const ValueKey('library-short-scroll'))
          .hitTestable();
      expect(shelf, findsOneWidget);
      await t.dragUntilVisible(
        book,
        shelf,
        const Offset(0, -120),
        maxIteration: 8,
      );
      await t.pumpAndSettle();
    }
    expect(book, findsOneWidget);
    await t.tap(book);
    await t.pumpAndSettle();
  }
  final position = find.byKey(positionKey).hitTestable();
  expect(position, findsOneWidget);
  await t.tap(position);
  await t.pump();
  await t.pump(lumaPagePreviewDebounce);
}

Future<void> right(WidgetTester t) async {
  await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
  await t.pump();
  await t.pump(lumaPagePreviewDebounce);
}

void main() {
  test('source page counter uses actual page/total and preserves distinct fixed and percent labels', () {
    const beginning = LumaEpubLocation(
      page: 1,
      total: 31,
      ready: 30,
      sourcePages: true,
      fraction: .002,
    );
    const finalPage = LumaEpubLocation(
      page: 31,
      total: 31,
      ready: 31,
      sourcePages: true,
      fraction: .97,
    );
    expect(beginning.label, '1 / 31');
    expect(beginning.percent, '3%');
    expect(beginning.available(31), false);
    expect(finalPage.label, '31 / 31');
    expect(finalPage.percent, '100%');
    expect(finalPage.available(31), true);
    for (final invalid in [
      const LumaEpubLocation(sourcePages: true, page: 1, total: 31),
      const LumaEpubLocation(sourcePages: true, page: 1, total: 31, ready: 0),
      const LumaEpubLocation(sourcePages: true, page: 1, total: 31, ready: 32),
      const LumaEpubLocation(sourcePages: true, page: 3, total: 31, ready: 2),
    ]) {
      expect(invalid.validSourceReady, false);
      expect(invalid.available(1), false);
      expect(invalid.available(31), false);
    }
    const fixed = LumaEpubLocation(page: 1, total: 4, fraction: 0);
    expect(fixed.label, 'Page 1 / 4');
    expect(fixed.percent, '0%');
    const reflow = LumaEpubLocation(chapter: 'The sill', fraction: .49);
    expect(reflow.label, 'The sill');
    expect(reflow.value, 49);
    expect(reflow.maximum, 100);
    expect(reflow.minimum, 0);
    expect(
      const LumaEpubLocation(publisherPage: 'Pages 3–4').label,
      'Pages 3–4',
    );
  });

  testWidgets('malformed source readiness cannot expose preview or invoke Go', (
    t,
  ) async {
    final h = Harness();
    h.value = LumaUiSnapshot(
      selectedBookId: 'a',
      title: 'Actual fixture',
      format: 'EPUB',
      progress: 0,
      readerScope: h.scope,
      capabilities: const LumaUiCapabilities(seek: true),
      epubLocation: const LumaEpubLocation(
        sourcePages: true,
        page: 1,
        total: 4,
      ),
    );
    t.view.physicalSize = const Size(1028, 681);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(h.dispose);
    await t.pumpWidget(h.app());
    await t.pumpAndSettle();
    expect(t.widget<TextButton>(find.byKey(positionKey)).onPressed, isNull);
    expect(find.byKey(cardKey), findsNothing);
    expect(h.calls, isEmpty);
    expect(h.commits, isEmpty);
  });

  testWidgets(
    'closed EPUB footer has actual visible next and previous callbacks',
    (t) async {
      final h = Harness();
      t.view.physicalSize = const Size(1028, 681);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(h.dispose);
      await t.pumpWidget(h.app());
      await t.pumpAndSettle();
      expect(t.widget<TextButton>(find.byKey(previousKey)).onPressed, isNull);
      await t.tap(find.byKey(nextKey));
      await t.pumpAndSettle();
      expect(h.directTurns, ['next']);
      expect(find.text('Live source page 2'), findsOneWidget);
      await t.tap(find.byKey(previousKey));
      await t.pumpAndSettle();
      expect(h.directTurns, ['next', 'previous']);
      expect(find.text('Live source page 1'), findsOneWidget);
      expect(h.calls, isEmpty);
      expect(h.commits, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'web-style card opens and scrub has no persisted navigation until Go',
    (t) async {
      final h = Harness();
      await open(t, h);
      expect(find.byKey(cardKey), findsOneWidget);
      expect(h.calls, [1]);
      h.answerText(1);
      await t.pumpAndSettle();
      expect(find.text('Real preview 1'), findsOneWidget);
      expect(find.text('Live source page 1'), findsOneWidget);
      expect(t.getSize(find.byKey(cardKey)).width, 340);
      await right(t);
      expect(h.calls, [1, 2]);
      h.answerText(2);
      await t.pumpAndSettle();
      expect(find.text('Real preview 2'), findsOneWidget);
      expect(h.commits, isEmpty);
      expect(h.value.epubLocation!.page, 1);
      expect(find.text('25%'), findsOneWidget);
      await t.tap(find.byKey(goKey));
      await t.pumpAndSettle();
      expect(h.commits, [2]);
      expect(find.byKey(cardKey), findsNothing);
      expect(find.text('Live source page 2'), findsOneWidget);
      expect(find.text('2 / 4'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'rapid scrubbing discards stale previews and the actual image card commits once',
    (t) async {
      final h = Harness();
      await open(t, h);
      h.answerText(1);
      await t.pumpAndSettle();
      await right(t);
      expect(h.calls, [1, 2]);
      await right(t);
      expect(h.calls, [1, 2, 3]);
      h.answerImage(3);
      await t.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      h.answerText(2);
      await t.pumpAndSettle();
      expect(find.text('Real preview 2'), findsNothing);
      expect(find.byType(Image), findsOneWidget);
      expect(h.commits, isEmpty);
      await t.tap(find.byKey(jumpKey));
      await t.pumpAndSettle();
      expect(h.commits, [3]);
      expect(find.text('Live source page 3'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'progressive pending page is visible in range but unavailable and Escape does not seek',
    (t) async {
      final h = Harness(ready: 2);
      await open(t, h, size: const Size(393, 698));
      h.answerText(1);
      await t.pumpAndSettle();
      await right(t);
      h.answerText(2);
      await t.pumpAndSettle();
      await right(t);
      expect(h.calls, [1, 2]);
      expect(find.text('Page 3 is not yet ready.'), findsOneWidget);
      expect(t.widget<OutlinedButton>(find.byKey(goKey)).onPressed, isNull);
      expect(h.commits, isEmpty);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.byKey(cardKey), findsNothing);
      expect(h.value.epubLocation!.page, 1);
      expect(h.commits, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'preview timeout and same-owner reader replacement never expose old content',
    (t) async {
      final h = Harness();
      await open(t, h, size: const Size(320, 620));
      await t.pump(lumaPagePreviewTimeout);
      expect(find.text('Preview unavailable'), findsOneWidget);
      h.answerText(1);
      await t.pumpAndSettle();
      expect(find.text('Real preview 1'), findsNothing);
      await right(t);
      expect(h.calls, [1, 2]);
      h.value = h.snapshot(1, id: 'b', otherScope: Object());
      await t.pumpAndSettle();
      h.answerText(2);
      await t.pumpAndSettle();
      expect(find.byKey(cardKey), findsNothing);
      expect(find.text('Real preview 2'), findsNothing);
      expect(h.commits, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('outside click consumes the tap and keeps the actual position', (
    t,
  ) async {
    final h = Harness();
    await open(t, h, size: const Size(360, 320));
    expect(h.calls, [1]);
    h.answerText(1);
    await t.pumpAndSettle();
    expect(find.byKey(cardKey), findsOneWidget);
    expect(find.text('Real preview 1'), findsOneWidget);
    expect(h.commits, isEmpty);
    expect(h.directTurns, isEmpty);
    expect(h.value.epubLocation!.page, 1);
    const outside = Offset(10, 65);
    expect(t.getRect(find.byKey(cardKey)).contains(outside), isFalse);
    expect(
      t
          .getRect(find.byKey(const ValueKey('luma-page-preview-dock')))
          .contains(outside),
      isFalse,
    );
    expect(
      t
          .getRect(find.byKey(const ValueKey('luma-page-preview-outside')))
          .contains(outside),
      isTrue,
    );
    await t.tapAt(outside);
    await t.pumpAndSettle();
    expect(find.byKey(cardKey), findsNothing);
    expect(h.commits, isEmpty);
    expect(h.directTurns, isEmpty);
    expect(h.value.epubLocation!.page, 1);
    expect(t.takeException(), isNull);
  });
}
