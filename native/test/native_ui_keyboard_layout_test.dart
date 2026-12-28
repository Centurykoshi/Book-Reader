import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_dictionary_layout.dart';
import '../lib/ui/luma_shell.dart';

const books = [
  LumaBookTile(id: 'a', title: 'Garden', format: 'EPUB'),
  LumaBookTile(id: 'b', title: 'Field notes', format: 'PDF'),
];
const caps = LumaUiCapabilities(
  importBook: true,
  dictionary: true,
  appearance: true,
);

class Harness extends ValueNotifier<LumaUiSnapshot> {
  Harness() : super(const LumaUiSnapshot(books: books, capabilities: caps));
  final query = TextEditingController();
  final results = ValueNotifier<int>(0);
  int lookups = 0;
  @override
  void dispose() {
    query.dispose();
    results.dispose();
    super.dispose();
  }

  Widget app() => MaterialApp(
    home: Builder(
      builder: (context) => LumaShell(
        changes: this,
        read: () => value,
        actions: LumaUiActions(
          openBook: (id) async {
            value = LumaUiSnapshot(
              books: books,
              selectedBookId: id,
              title: 'Garden',
              format: 'EPUB',
              capabilities: caps,
              readerScope: Object(),
            );
          },
          dictionary: () => unawaited(
            showDialog<void>(
              context: context,
              builder: (dialog) => ValueListenableBuilder<int>(
                valueListenable: results,
                builder: (_, count, _) => LumaDictionaryLayout(
                  query: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: query,
                          autofocus: true,
                          decoration: const InputDecoration(
                            hintText: 'Look up a word',
                          ),
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) {
                            lookups++;
                            results.value = 6;
                            FocusScope.of(dialog).unfocus();
                          },
                        ),
                      ),
                      IconButton(
                        onPressed: () {
                          lookups++;
                          results.value = 6;
                          FocusScope.of(dialog).unfocus();
                        },
                        icon: const Icon(Icons.search),
                        tooltip: 'Look up',
                      ),
                    ],
                  ),
                  tabs: Wrap(
                    children: [
                      TextButton(
                        onPressed: () {},
                        child: const Text('Meanings'),
                      ),
                      TextButton(
                        onPressed: () {},
                        child: const Text('Saved words'),
                      ),
                    ],
                  ),
                  loading: false,
                  emptyMessage: 'Enter a word to look up its offline meaning.',
                  itemCount: count,
                  itemBuilder: (_, i) => ListTile(
                    title: Text('Fixture meaning $i'),
                    subtitle: const Text(
                      'A real callback supplies the definitions.',
                    ),
                  ),
                  footer: const Text(
                    'Saved only on this device · Offline dictionary',
                    textAlign: TextAlign.center,
                  ),
                  onClose: () => Navigator.pop(dialog),
                ),
              ),
            ),
          ),
        ),
        readerBuilder: (_, _) => const Text('Fixture renderer'),
      ),
    ),
  );
}

void phoneSurface(WidgetTester t, Size logical) {
  t.view.physicalSize = logical;
  t.view.devicePixelRatio = 1;
  t.view.padding = const FakeViewPadding(top: 24, bottom: 20);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetViewInsets);
  addTearDown(t.view.resetPadding);
}

void main() {
  for (final entry in [
    (const Size(393, 698), 344.0),
    (const Size(320, 620), 370.0),
  ]) {
    testWidgets(
      'mobile dictionary modal above IME has visible query, scrollable results and no underlying overflow at ${entry.$1.width}',
      (t) async {
        phoneSurface(t, entry.$1);
        final h = Harness();
        addTearDown(h.dispose);
        await t.pumpWidget(h.app());
        await t.pumpAndSettle();
        final libDictionary = find.widgetWithText(OutlinedButton, 'Dictionary');
        await t.tap(libDictionary);
        await t.pumpAndSettle();
        final queryField = find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        );
        expect(queryField, findsOneWidget);
        t.view.viewInsets = FakeViewPadding(bottom: entry.$2);
        await t.pumpAndSettle();
        expect(
          t.widget<Scaffold>(find.byType(Scaffold)).resizeToAvoidBottomInset,
          false,
        );
        final dialogRect = t.getRect(
          find.byKey(const ValueKey('dictionary-compact-scroll')),
        );
        expect(
          dialogRect.bottom,
          lessThanOrEqualTo(entry.$1.height - entry.$2 + 1),
        );
        expect(
          find.byKey(const ValueKey('dictionary-compact-scroll')),
          findsOneWidget,
        );
        expect(t.getRect(queryField).bottom, lessThan(dialogRect.bottom));
        await t.enterText(queryField, 'garden');
        await t.testTextInput.receiveAction(TextInputAction.search);
        await t.pumpAndSettle();
        expect(h.lookups, 1);
        // Keep the simulated IME inset to prove results are reachable even
        // while Gboard is still dismissing, then restore the full height.
        final scroll = find
            .descendant(
              of: find.byKey(const ValueKey('dictionary-compact-scroll')),
              matching: find.byType(Scrollable),
            )
            .first;
        await t.scrollUntilVisible(
          find.text('Fixture meaning 5'),
          100,
          scrollable: scroll,
        );
        expect(find.text('Fixture meaning 5'), findsOneWidget);
        expect(t.takeException(), isNull);
        t.view.viewInsets = const FakeViewPadding();
        await t.pumpAndSettle();
        await t.scrollUntilVisible(
          find.byTooltip('Close'),
          -100,
          scrollable: scroll,
        );
        await t.tap(find.byTooltip('Close'));
        await t.pumpAndSettle();
        expect(find.text('Luma Book Reader'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'inline shelf search resizes to IME and scrolls within safe height',
    (t) async {
      phoneSurface(t, const Size(393, 698));
      final h = Harness();
      addTearDown(h.dispose);
      await t.pumpWidget(h.app());
      await t.pumpAndSettle();
      final search = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == 'Find a book…',
      );
      await t.tap(search);
      await t.pumpAndSettle();
      t.view.viewInsets = const FakeViewPadding(bottom: 344);
      await t.pumpAndSettle();
      expect(
        t.widget<Scaffold>(find.byType(Scaffold)).resizeToAvoidBottomInset,
        true,
      );
      expect(
        find.byKey(const ValueKey('library-short-scroll')),
        findsOneWidget,
      );
      await t.enterText(search, 'Garden');
      await t.pumpAndSettle();
      expect(h.value.books, hasLength(2));
      expect(find.text('Field notes'), findsNothing);
      expect(t.takeException(), isNull);
      t.view.viewInsets = const FakeViewPadding();
      await t.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-short-scroll')), findsNothing);
    },
  );

  testWidgets('mobile status icons follow actual shelf and reader contrast', (
    t,
  ) async {
    phoneSurface(t, const Size(393, 698));
    final h = Harness();
    addTearDown(h.dispose);
    await t.pumpWidget(h.app());
    await t.pumpAndSettle();
    final region = find.byWidgetPredicate(
      (w) =>
          w is AnnotatedRegion<SystemUiOverlayStyle> &&
          w.value.statusBarColor == Colors.transparent,
    );
    SystemUiOverlayStyle style() =>
        t.widget<AnnotatedRegion<SystemUiOverlayStyle>>(region).value;
    expect(style().statusBarIconBrightness, Brightness.light);
    await t.tap(find.text('Garden'));
    await t.pumpAndSettle();
    expect(find.text('Fixture renderer'), findsOneWidget);
    expect(style().statusBarIconBrightness, Brightness.dark);
    h.value = LumaUiSnapshot(
      books: books,
      selectedBookId: 'a',
      title: 'Garden',
      format: 'EPUB',
      capabilities: caps,
      readerScope: h.value.readerScope,
      visual: LumaAppearance.presets[LumaThemeId.dark]!,
    );
    await t.pumpAndSettle();
    expect(style().statusBarIconBrightness, Brightness.light);
    expect(t.takeException(), isNull);
  });

  testWidgets('desktop still uses established full-size dictionary layout', (
    t,
  ) async {
    phoneSurface(t, const Size(1280, 850));
    final h = Harness();
    addTearDown(h.dispose);
    await t.pumpWidget(h.app());
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(OutlinedButton, 'Dictionary').first);
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.byKey(const ValueKey('dictionary-compact-scroll')),
      findsNothing,
    );
    expect(t.takeException(), isNull);
  });
}
