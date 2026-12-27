import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_shell.dart';

void main() {
  testWidgets(
    'same hash A→B cannot delete new owner book from old confirmation',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final ownerA = Object(), ownerB = Object(), changes = ValueNotifier(0);
      addTearDown(changes.dispose);
      LumaUiSnapshot make(Object owner, String title) => LumaUiSnapshot(
        accountScope: owner,
        signedIn: true,
        books: [LumaBookTile(id: 'same-hash', title: title, format: 'pdf')],
        capabilities: const LumaUiCapabilities(deleteBook: true),
      );
      var state = make(ownerA, 'Private A title');
      final deleted = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: LumaShell(
            changes: changes,
            read: () => state,
            actions: LumaUiActions(deleteBook: (id) async => deleted.add(id)),
            readerBuilder: (_, __) => const SizedBox(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      expect(find.text('Remove book?'), findsOneWidget);
      state = make(ownerB, 'Private B title');
      changes.value++;
      await tester.pumpAndSettle();
      expect(find.text('Remove book?'), findsNothing);
      expect(find.textContaining('Private A title'), findsNothing);
      expect(deleted, isEmpty);
      // A stale popup opened in B must not become a delete confirmation
      // after logout/re-authentication into the same nominal account.
      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      state = make(Object(), 'Private B title');
      changes.value++;
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      expect(find.text('Remove book?'), findsNothing);
      expect(deleted, isEmpty);
      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(deleted, ['same-hash']);
    },
  );

  testWidgets('old seek dialog cannot seek replacement actual session', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final owner = Object(), changes = ValueNotifier(0);
    addTearDown(changes.dispose);
    LumaUiSnapshot make(Object session) => LumaUiSnapshot(
      accountScope: owner,
      readerScope: session,
      signedIn: true,
      selectedBookId: 'same-hash',
      title: 'Book',
      format: 'epub',
      progress: .5,
      positionLabel: '50%',
      canNext: true,
      capabilities: const LumaUiCapabilities(seek: true),
    );
    var state = make(Object());
    final seek = <double>[];
    await tester.pumpWidget(
      MaterialApp(
        home: LumaShell(
          changes: changes,
          read: () => state,
          actions: LumaUiActions(seek: seek.add),
          readerBuilder: (_, __) => const Text('actual fixture'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '50%'));
    await tester.pumpAndSettle();
    state = make(Object());
    changes.value++;
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Go'));
    await tester.pumpAndSettle();
    expect(seek, isEmpty);
  });
}
