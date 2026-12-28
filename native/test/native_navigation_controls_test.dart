import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:luma_book_reader_native/core/application_controller.dart';
import 'package:luma_book_reader_native/core/book.dart';
import 'package:luma_book_reader_native/core/reader_session.dart';
import 'package:luma_book_reader_native/reader/progressive_pdf_v6_surface.dart';
import 'package:luma_book_reader_native/ui/luma_shell.dart';

/// Test-only controlled navigation boundary. Native WebView directional
/// painting is separately verified using the exact bundled renderer, not
/// simulated by a success flag here.
class _EpubNavigation implements ReaderPagePreviewNavigation {
  LumaEpubLocation? location;
  bool? previousAvailable;
  bool? nextAvailable;
  int previousCalls = 0, nextCalls = 0;
  final previewValues = <int>[], gotoValues = <int>[];
  Completer<LumaPagePreview?>? pendingPreview;
  Completer<bool>? pendingGoto;
  Future<void> Function()? onNext;

  @override
  LumaEpubLocation? get epubLocation => location;
  @override
  bool? get canGoPrevious => previousAvailable;
  @override
  bool? get canGoNext => nextAvailable;
  @override
  Future<void> previous() async {
    previousCalls++;
  }

  @override
  Future<void> next() async {
    nextCalls++;
    await onNext?.call();
  }

  @override
  Future<void> seek(double fraction) async {}
  @override
  Future<LumaPagePreview?> previewEpub(int value) async {
    previewValues.add(value);
    if (pendingPreview != null) return pendingPreview!.future;
    return const LumaPagePreview(title: 'Synthetic chapter');
  }

  @override
  Future<bool> gotoEpub(int value) async {
    gotoValues.add(value);
    if (pendingGoto != null) return pendingGoto!.future;
    return true;
  }
}

class _OriginalNavigation implements ReaderNavigation {
  int previousCalls = 0, nextCalls = 0;
  @override
  Future<void> previous() async {
    previousCalls++;
  }

  @override
  Future<void> next() async {
    nextCalls++;
  }

  @override
  Future<void> seek(double fraction) async {}
}

NativeBook _book() => NativeBook(
  id: 'synthetic-navigation',
  name: 'fixture.epub',
  title: 'Fixture',
  localPath: 'local-test-only.epub',
  format: BookFormat.epub,
  bytes: 1,
  addedAt: DateTime.utc(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Original and owner portable source seeds keep page without foreign CFI',
    () {
      final raw = pdfV6PortableSeed(
        const ReaderPosition(page: 17, pageCount: 302, fraction: .05315),
        sourceVariant: 'pdf',
      );
      expect(raw?.cfi, isNull);
      expect(pdfV6AnchorForTotal(raw, 302)?.page, 17);
      final remote = pdfV6PortableSeed(
        const ReaderPosition(page: 29, fraction: .1),
        sourceVariant: 'pdf',
      );
      expect(pdfV6AnchorForTotal(remote, 302)?.page, 29);
      final foreign = pdfV6PortableSeed(
        const ReaderPosition(
          page: 90,
          pageCount: 90,
          cfi: 'epubcfi(/6/2)',
          chapter: 'foreign',
          pageOffset: .4,
          fraction: .5,
        ),
        sourceVariant: 'reflow-prose-dialogue-v3',
      );
      expect(foreign?.page, isNull);
      expect(foreign?.cfi, isNull);
      expect(foreign?.chapter, isNull);
      expect(foreign?.pageOffset, isNull);
      expect(pdfV6AnchorForTotal(foreign, 302)?.page, 152);
      // Wrong known total means source page is not exact, so use fraction.
      expect(pdfV6AnchorForTotal(raw, 31)?.page, 3);
      expect(pdfV6AnchorForTotal(raw, 0), isNull);
    },
  );

  test(
    'preview is non-committing, only valid targets go to active renderer',
    () async {
      final positions = <ReaderPosition>[];
      final session = ReaderSession(
        _book(),
        onPosition: (p) async {
          positions.add(p);
        },
      );
      final first = _EpubNavigation()
        ..location = const LumaEpubLocation(
          chapter: 'Start',
          page: 1,
          total: 31,
          ready: 30,
          sourcePages: true,
          fraction: 0,
        )
        ..nextAvailable = true
        ..previousAvailable = false;
      session.attach(first);
      expect(session.hasEpubNavigation, isTrue);
      expect(session.epubLocation?.ready, 30);
      expect(await session.previewEpub(2), isNotNull);
      expect(await session.previewEpub(31), isNull);
      expect(await session.gotoEpub(31), isFalse);
      expect(first.previewValues, [2]);
      expect(first.gotoValues, isEmpty);
      expect(positions, isEmpty);
      await session.previous();
      await session.next();
      expect(first.previousCalls, 0);
      expect(first.nextCalls, 1);
      expect(await session.gotoEpub(30), isTrue);
      expect(first.gotoValues, [30]);
      expect(positions, isEmpty);

      first.pendingPreview = Completer<LumaPagePreview?>();
      first.pendingGoto = Completer<bool>();
      final stalePreview = session.previewEpub(3);
      final staleGoto = session.gotoEpub(3);
      final next = _EpubNavigation()
        ..location = const LumaEpubLocation(fraction: .35)
        ..nextAvailable = false
        ..previousAvailable = true;
      session.attach(next);
      var notices = 0;
      session.addListener(() => notices++);
      session.navigationChanged(first);
      session.detach(first);
      expect(notices, 0);
      session.navigationChanged(next);
      expect(notices, 1);
      first.pendingPreview!.complete(const LumaPagePreview(title: 'old'));
      first.pendingGoto!.complete(true);
      expect(await stalePreview, isNull);
      expect(await staleGoto, isFalse);
      await session.next();
      await session.previous();
      expect(next.nextCalls, 0);
      expect(next.previousCalls, 1);
      session.dispose();
    },
  );

  test(
    'actual controller uses renderer boundaries and persists genuine position',
    () async {
      final root = await Directory.systemTemp.createTemp('luma-nav-controls-');
      final c = NativeReaderController(root, enableAccount: false);
      try {
        await c.initialize();
        final book = await c.repository.importFile(
          XFile('test/fixtures/native_sample/original/little-window.epub'),
        );
        await c.openBook(book.id);
        final s = c.session!;
        final fake = _EpubNavigation()
          ..location = const LumaEpubLocation(chapter: 'Start', fraction: .485)
          ..previousAvailable = false
          ..nextAvailable = true;
        s.attach(fake);
        await s.setPosition(
          const ReaderPosition(
            cfi: 'epubcfi(/6/2!/4/2/1:0)',
            fraction: .485,
            chapter: 'Start',
          ),
        );
        expect(c.snapshot().preparingReadingCopy, isFalse);
        expect(
          c.snapshot().canPrev,
          isFalse,
          reason:
              'Foliate reports first spread although progress is already ~49%',
        );
        expect(c.snapshot().canNext, isTrue);
        expect(await c.previewEpub(80), isNotNull);
        expect(
          c.repository.books.single.position?.cfi,
          'epubcfi(/6/2!/4/2/1:0)',
        );
        await c.previous();
        expect(fake.previousCalls, 0);
        fake.onNext = () => s.setPosition(
          const ReaderPosition(
            cfi: 'epubcfi(/6/4!/4/2/1:0)',
            fraction: .971,
            chapter: 'Next',
          ),
        );
        await c.next();
        expect(fake.nextCalls, 1);
        expect(
          c.repository.books.single.position?.cfi,
          'epubcfi(/6/4!/4/2/1:0)',
        );
        fake.nextAvailable = false;
        s.navigationChanged(fake);
        expect(
          c.snapshot().canNext,
          isFalse,
          reason: 'actual end of last visible spread, even if fraction rounds below 1',
        );
        await c.next();
        expect(fake.nextCalls, 1);
      } finally {
        c.dispose();
        await root.delete(recursive: true);
      }
    },
  );

  test('preparing derived copy ends only at accepted real source position', () async {
    final root = await Directory.systemTemp.createTemp('luma-copy-ready-');
    final c = NativeReaderController(root, enableAccount: false);
    try {
      await c.initialize();
      final raw = await c.repository.importFile(
        XFile('test/fixtures/reflow/prose.pdf'),
      );
      await c.repository.savePosition(
        raw.id,
        const ReaderPosition(
          representation: 'pdf',
          page: 2,
          pageCount: 3,
          fraction: .5,
        ),
      );
      await c.openBook(raw.id);
      expect(c.snapshot().preparingReadingCopy, isTrue);
      final source = c.session!;
      if (nativePdfV6PreviewEnabled) {
        expect(c.activeVariant, nativePdfV6Variant);
        expect(source.position.page, 2);
        expect(source.position.cfi, isNull);
        final scope = c.account.scope;
        c.reportV6Displayed(source, scope, 2, 3);
        expect(c.snapshot().preparingReadingCopy, isTrue);
        // Receipt and invalid/unready page aren't accepted renderer positions.
        await c.reportV6Position(
          source,
          scope,
          const ReaderPosition(
            representation: nativePdfV6Variant,
            page: 3,
            pageCount: 3,
            cfi: 'epubcfi(/6/6)',
            fraction: 1,
          ),
          false,
        );
        expect(c.snapshot().preparingReadingCopy, isTrue);
        await c.reportV6Position(
          source,
          scope,
          const ReaderPosition(
            representation: nativePdfV6Variant,
            page: 2,
            pageCount: 3,
            cfi: 'epubcfi(/6/4)',
            fraction: .5,
          ),
          false,
        );
        expect(c.snapshot().preparingReadingCopy, isFalse);
        c.reportV6Displayed(source, scope, 3, 3);
        expect(
          c.snapshot().preparingReadingCopy,
          isFalse,
          reason: 'final edition replacement must not reopen initial shelf',
        );
        expect(c.repository.books.single.position?.representation, 'pdf');
        expect(c.repository.books.single.position?.page, 2);
        expect(c.repository.books.single.position?.cfi, isNull);
      }
      c.setPdfMode(LumaPdfMode.original);
      expect(c.snapshot().preparingReadingCopy, isFalse);
    } finally {
      c.dispose();
      await root.delete(recursive: true);
    }
  });

  testWidgets(
    'visible EPUB and Original PDF navigation taps reach current controller',
    (t) async {
      late Directory root;
      late NativeReaderController c;
      late _EpubNavigation epub;
      late String pdfId;
      await t.runAsync(() async {
        root = await Directory.systemTemp.createTemp('luma-nav-widget-');
        c = NativeReaderController(root, enableAccount: false);
        await c.initialize();
        final first = await c.repository.importFile(
          XFile('test/fixtures/native_sample/original/little-window.epub'),
        );
        final pdf = await c.repository.importFile(
          XFile('test/fixtures/reflow/prose.pdf'),
        );
        pdfId = pdf.id;
        await c.openBook(first.id);
        epub = _EpubNavigation()
          ..location = const LumaEpubLocation(chapter: 'Start', fraction: .485)
          ..previousAvailable = false
          ..nextAvailable = true;
        c.session!.attach(epub);
      });
      try {
        t.view.physicalSize = const Size(1200, 800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        await t.pumpWidget(
          MaterialApp(
            home: LumaShell(
              changes: c,
              read: c.snapshot,
              actions: LumaUiActions(
                previous: () => unawaited(c.previous()),
                next: () => unawaited(c.next()),
                seek: (f) => unawaited(c.seek(f)),
                previewEpub: c.previewEpub,
                gotoEpub: c.gotoEpub,
              ),
              readerBuilder: (_, __) => const Text('Synthetic content surface'),
            ),
          ),
        );
        await t.pumpAndSettle();
        final nextButton = find.byKey(const ValueKey('luma-reader-next'));
        final previousButton = find.byKey(
          const ValueKey('luma-reader-previous'),
        );
        expect(nextButton, findsOne);
        expect(previousButton, findsOne);
        await t.tap(nextButton);
        await t.pump();
        expect(epub.nextCalls, 1);
        await t.tap(previousButton);
        await t.pump();
        expect(epub.previousCalls, 0);
        epub.previousAvailable = true;
        c.session!.navigationChanged(epub);
        await t.pumpAndSettle();
        await t.tap(previousButton);
        await t.pump();
        expect(epub.previousCalls, 1);

        final original = _OriginalNavigation();
        await t.runAsync(() async {
          c.setPdfMode(LumaPdfMode.original);
          await c.openBook(pdfId);
          c.session!.attach(original);
          await c.session!.setPosition(
            const ReaderPosition(
              page: 1,
              pageCount: 3,
              fraction: 0,
              representation: 'pdf',
            ),
          );
        });
        await t.pumpAndSettle();
        expect(nextButton, findsOne);
        await t.tap(nextButton);
        await t.pump();
        expect(original.nextCalls, 1);
        expect(epub.nextCalls, 1, reason: 'never dispatch to replaced reader');
      } finally {
        await t.pumpWidget(const SizedBox());
        await t.runAsync(() async {
          c.dispose();
          await root.delete(recursive: true);
        });
      }
    },
  );
}
