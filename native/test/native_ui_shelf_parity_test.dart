import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_shell.dart';

const books = [
  LumaBookTile(
    id: 'a',
    title: 'First title',
    author: 'A Writer',
    format: 'PDF',
  ),
  LumaBookTile(
    id: 'b',
    title: 'Second title',
    author: 'Another Writer',
    format: 'EPUB',
  ),
];
const capabilities = LumaUiCapabilities(
  importBook: true,
  dictionary: true,
  highlights: true,
  appearance: true,
  notes: true,
  ink: true,
  pdfZoom: true,
  seek: true,
);

LumaUiSnapshot state({
  String? selected,
  Object? reader,
  String? error,
  bool loading = false,
  Object? owner,
  bool signedIn = false,
  List<LumaBookTile> shelf = books,
}) => LumaUiSnapshot(
  books: shelf,
  selectedBookId: selected,
  title: selected == null
      ? null
      : shelf.firstWhere((b) => b.id == selected).title,
  format: selected == null
      ? ''
      : shelf.firstWhere((b) => b.id == selected).format,
  capabilities: capabilities,
  readerScope: reader,
  error: error,
  loading: loading,
  accountScope: owner,
  signedIn: signedIn,
);

class Harness extends ValueNotifier<LumaUiSnapshot> {
  Harness() : super(state());
  Future<void> Function(String)? onOpen;
  Future<void> Function()? onImport;
  Widget app() => MaterialApp(
    home: LumaShell(
      changes: this,
      read: () => value,
      actions: LumaUiActions(
        openBook: (id) async {
          final fn = onOpen;
          if (fn != null) {
            await fn(id);
            return;
          }
          value = state(selected: id, reader: Object());
        },
        importBook: () async {
          await onImport?.call();
        },
        dictionary: () {},
        notes: () {},
        ink: () {},
        setAppearance: (_) {},
        setHighlight: (_, {Color? custom}) {},
        setPdfZoom: (_) {},
      ),
      readerBuilder: (_, s) => Text('Fixture renderer ${s.selectedBookId}'),
    ),
  );
}

void main() {
  testWidgets(
    'confirmed open hides shelf once; explicit expand survives progress notifications and empty resets',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1366, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final h = Harness();
      addTearDown(h.dispose);
      await t.pumpWidget(h.app());
      await t.pumpAndSettle();
      expect(find.text('Luma Book Reader'), findsOneWidget);
      expect(find.byTooltip('Hide library'), findsNothing);
      await t.tap(find.text('First title'));
      await t.pumpAndSettle();
      expect(find.text('Fixture renderer a'), findsOneWidget);
      expect(find.text('Luma Book Reader'), findsNothing);
      await t.tap(find.byTooltip('Show library'));
      await t.pumpAndSettle();
      expect(find.text('Luma Book Reader'), findsOneWidget);
      final reader = h.value.readerScope;
      h.value = state(selected: 'a', reader: reader);
      await t.pumpAndSettle();
      expect(find.text('Luma Book Reader'), findsOneWidget);
      await t.tap(find.text('Second title'));
      await t.pumpAndSettle();
      expect(find.text('Fixture renderer b'), findsOneWidget);
      expect(find.text('Luma Book Reader'), findsNothing);
      h.value = state();
      await t.pumpAndSettle();
      expect(find.text('Luma Book Reader'), findsOneWidget);
      expect(find.byTooltip('Hide library'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'failed and canceled action keep library, successful import hides it, stale account completion cannot hide new library',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1366, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final h = Harness();
      addTearDown(h.dispose);
      h.onOpen = (_) async {
        h.value = state(error: 'Book failed');
      };
      await t.pumpWidget(h.app());
      await t.pumpAndSettle();
      await t.tap(find.text('First title'));
      await t.pumpAndSettle();
      expect(find.text('Luma Book Reader'), findsOneWidget);
      await t.tap(find.text('Import books'));
      await t.pumpAndSettle();
      expect(find.text('Luma Book Reader'), findsOneWidget);
      h.onImport = () async {
        h.value = state(selected: 'b', reader: Object());
      };
      await t.tap(find.text('Import books'));
      await t.pumpAndSettle();
      expect(find.text('Fixture renderer b'), findsOneWidget);
      expect(find.text('Luma Book Reader'), findsNothing);
      await t.tap(find.byTooltip('Show library'));
      await t.pumpAndSettle();
      h.onImport = () async {}; // canceled picker with previous book still open
      await t.tap(find.text('Import books'));
      await t.pumpAndSettle();
      expect(find.text('Luma Book Reader'), findsOneWidget);
      final wait = Completer<void>();
      h.onOpen = (_) async {
        await wait.future;
      };
      await t.tap(find.text('First title'));
      await t.pump();
      h.value = state(
        selected: 'a',
        reader: Object(),
        owner: Object(),
        signedIn: true,
      );
      wait.complete();
      await t.pumpAndSettle();
      expect(find.text('Luma Book Reader'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'externally opened desktop book hides once, changing reader scope on the same book preserves manual expand',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1366, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final h = Harness();
      addTearDown(h.dispose);
      await t.pumpWidget(h.app());
      await t.pumpAndSettle();
      h.value = state(selected: 'a', reader: Object(), loading: true);
      await t.pump();
      expect(find.text('Luma Book Reader'), findsOneWidget);
      final original = h.value.readerScope;
      h.value = state(selected: 'a', reader: original);
      await t.pumpAndSettle();
      expect(find.text('Fixture renderer a'), findsOneWidget);
      expect(find.text('Luma Book Reader'), findsNothing);
      await t.tap(find.byTooltip('Show library'));
      await t.pumpAndSettle();
      h.value = state(selected: 'a', reader: Object());
      await t.pumpAndSettle();
      expect(find.text('Luma Book Reader'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'account shelf reconnect replaces a remote row and opens the confirmed local reader',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1366, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final h = Harness();
      addTearDown(h.dispose);
      final owner = Object();
      const remote = [
        LumaBookTile(id: 'remote:abc', title: 'Missing copy', format: 'EPUB'),
      ];
      const local = [
        LumaBookTile(id: 'local:abc', title: 'Missing copy', format: 'EPUB'),
      ];
      h.value = state(owner: owner, signedIn: true, shelf: remote);
      h.onOpen = (id) async {
        expect(id, 'remote:abc');
        h.value = state(
          selected: 'local:abc',
          reader: Object(),
          owner: owner,
          signedIn: true,
          shelf: local,
        );
      };
      await t.pumpWidget(h.app());
      await t.pumpAndSettle();
      await t.tap(find.text('Missing copy'));
      await t.pumpAndSettle();
      expect(find.text('Fixture renderer local:abc'), findsOneWidget);
      expect(find.text('Luma Book Reader'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'format search, web navy empty button, 14px tool order, narrow desktop avoids toolbar overflow',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1366, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final h = Harness();
      addTearDown(h.dispose);
      await t.pumpWidget(h.app());
      await t.pumpAndSettle();
      final button = find.widgetWithText(FilledButton, 'Choose a file');
      final style = t.widget<FilledButton>(button).style!;
      expect(style.backgroundColor!.resolve({}), const Color(0xff192129));
      expect(style.foregroundColor!.resolve({}), const Color(0xffeff8f4));
      final search = find.byType(TextField).first;
      await t.enterText(search, 'epub');
      await t.pumpAndSettle();
      expect(find.text('First title'), findsNothing);
      expect(find.text('Second title'), findsOneWidget);
      await t.enterText(search, 'a writer');
      await t.pumpAndSettle();
      expect(find.text('First title'), findsOneWidget);
      expect(find.text('Second title'), findsNothing);
      await t.enterText(search, '');
      await t.pumpAndSettle();
      final toolbar = find.byKey(const ValueKey('reader-toolbar'));
      expect(toolbar, findsOneWidget);
      // Scope all measurements to the reader toolbar: the shelf also has
      // a Dictionary button, which must never be used for the 14px assertion.
      Finder tool(Finder matching) =>
          find.descendant(of: toolbar, matching: matching);
      final dict = tool(find.widgetWithText(OutlinedButton, 'Dictionary'));
      final hButton = tool(find.widgetWithText(TextButton, 'H'));
      final notes = tool(
        find.byWidgetPredicate(
          (w) => w is IconButton && w.tooltip == 'Notes & highlights',
        ),
      );
      final appearance = tool(find.widgetWithText(TextButton, 'Appearance'));
      expect(dict, findsOneWidget);
      expect(hButton, findsOneWidget);
      expect(notes, findsOneWidget);
      expect(appearance, findsOneWidget);
      expect(t.getRect(hButton).left - t.getRect(dict).right, closeTo(14, 1));
      expect(t.getRect(notes).left, greaterThan(t.getRect(hButton).right));
      expect(t.getRect(appearance).left, greaterThan(t.getRect(notes).right));
      await t.binding.setSurfaceSize(const Size(780, 800));
      await t.pumpAndSettle();
      expect(find.text('Luma Book Reader'), findsOneWidget);
      expect(
        tool(find.widgetWithText(OutlinedButton, 'Dictionary')),
        findsNothing,
      );
      expect(
        tool(
          find.byWidgetPredicate(
            (w) => w is IconButton && w.tooltip == 'Dictionary',
          ),
        ),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'async open follows actual pane constraints when resized desktop to phone',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final h = Harness();
      addTearDown(h.dispose);
      final opened = Completer<void>();
      h.onOpen = (id) async {
        await opened.future;
        h.value = state(selected: id, reader: Object());
      };
      await t.pumpWidget(h.app());
      await t.pumpAndSettle();
      await t.tap(find.text('First title'));
      await t.pump();
      await t.binding.setSurfaceSize(const Size(390, 740));
      await t.pump();
      opened.complete();
      await t.pumpAndSettle();
      expect(find.text('Fixture renderer a'), findsOneWidget);
      expect(find.byTooltip('Library'), findsOneWidget);
      await t.tap(find.byTooltip('Library'));
      await t.pumpAndSettle();
      expect(find.text('First title'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
