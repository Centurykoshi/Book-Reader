import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_shell.dart';

void main() {
  const title = 'Garden window';
  final books = [
    LumaBookTile(
      id: 'a',
      title: title,
      author: 'K. Reader',
      format: 'EPUB',
      progress: .49,
      sizeLabel: '2 KB',
      lastRead: DateTime(2026, 12, 1),
    ),
    const LumaBookTile(
      id: 'b',
      title: 'Field notes',
      format: 'PDF',
      sizeLabel: 'Add file on this device',
    ),
  ];
  final name = find.semantics.byLabel(title);
  final menu = find.semantics.byLabel('Book actions for $title');
  Widget app(ValueNotifier<LumaUiSnapshot> state, LumaUiActions actions) =>
      MaterialApp(
        home: LumaShell(
          changes: state,
          read: () => state.value,
          actions: actions,
          readerBuilder: (_, __) => const SizedBox(),
        ),
      );
  ValueNotifier<LumaUiSnapshot> initial(WidgetTester t) {
    t.view.physicalSize = const Size(393, 780);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final state = ValueNotifier(
      LumaUiSnapshot(
        books: books,
        capabilities: const LumaUiCapabilities(deleteBook: true),
        accountScope: 'a',
      ),
    );
    addTearDown(state.dispose);
    return state;
  }

  testWidgets('one actual title semantic, metadata value, separate actions', (
    t,
  ) async {
    final state = initial(t);
    final opened = <String>[];
    final deleted = <String>[];
    await t.pumpWidget(
      app(
        state,
        LumaUiActions(
          openBook: (id) async => opened.add(id),
          deleteBook: (id) async => deleted.add(id),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(name, findsOne);
    expect(
      name,
      isSemantics(
        label: title,
        value: 'K. Reader · EPUB · 2 KB · 49%',
        isButton: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    expect(menu, findsOne);
    expect(
      menu,
      isSemantics(
        label: 'Book actions for $title',
        isButton: true,
        hasTapAction: true,
      ),
    );
    expect(find.semantics.byLabel('GW'), findsNothing);
    expect(find.semantics.byLabel('EPUB'), findsNothing);
    expect(find.semantics.byLabel('K. Reader'), findsNothing);
    expect(find.semantics.byLabel('EPUB · 2 KB · 49%'), findsNothing);
    expect(find.text('EPUB · 2 KB · 49%'), findsOneWidget);
    expect(
      find.semantics.byLabel('Field notes'),
      isSemantics(value: 'PDF · Add file on this device', hasTapAction: true),
    );
    t.semantics.tap(menu);
    await t.pumpAndSettle();
    expect(find.text('Remove'), findsOneWidget);
    await t.tap(find.text('Remove'));
    await t.pumpAndSettle();
    expect(find.text('Remove book?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(opened, isEmpty);
    expect(deleted, isEmpty);
    t.semantics.tap(name);
    await t.pumpAndSettle();
    expect(opened, ['a']);
    expect(t.takeException(), isNull);
  });

  testWidgets('card keeps existing pointer and keyboard activation', (t) async {
    final state = initial(t);
    final opened = <String>[];
    await t.pumpWidget(
      app(state, LumaUiActions(openBook: (id) async => opened.add(id))),
    );
    await t.pumpAndSettle();
    await t.tap(find.text(title));
    await t.pumpAndSettle();
    expect(opened, ['a']);
    // Focus the card's original InkWell Focus node, then use ordinary Enter.
    Focus.of(t.element(find.text(title))).requestFocus();
    await t.pumpAndSettle();
    expect(name, isSemantics(isFocused: true, hasTapAction: true));
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(opened, ['a', 'a']);
    expect(t.takeException(), isNull);
  });

  testWidgets('disabled and pending opens expose no tap action', (t) async {
    final state = initial(t);
    await t.pumpWidget(app(state, const LumaUiActions()));
    await t.pumpAndSettle();
    expect(
      name,
      isSemantics(isButton: true, isEnabled: false, hasTapAction: false),
    );
    final pending = Completer<void>();
    final opened = <String>[];
    await t.pumpWidget(
      app(
        state,
        LumaUiActions(
          openBook: (id) {
            opened.add(id);
            return pending.future;
          },
        ),
      ),
    );
    await t.pumpAndSettle();
    t.semantics.tap(name);
    await t.pump();
    expect(name, isSemantics(isEnabled: false, hasTapAction: false));
    expect(
      find.semantics.byLabel('Field notes'),
      isSemantics(isEnabled: false, hasTapAction: false),
    );
    pending.complete();
    await t.pumpAndSettle();
    expect(name, isSemantics(isEnabled: true, hasTapAction: true));
    expect(opened, ['a']);
    expect(t.takeException(), isNull);
  });
}
