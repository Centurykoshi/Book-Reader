import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_shell.dart';
import '../lib/ui/luma_appearance_sheet.dart';

/// Widget harness intentionally supplies fixture values; production renderer
/// comes solely from core/native provider. These are source-only until Flutter
/// test is available on the selected computer.
class Harness extends ChangeNotifier {
  LumaUiSnapshot snapshot = const LumaUiSnapshot(
    books: [LumaBookTile(id: 'a', title: 'Fixture book', format: 'PDF')],
    capabilities: LumaUiCapabilities(
      importBook: true,
      appearance: true,
      typography: true,
      highlights: true,
      seek: true,
    ),
  );
  int opens = 0, imports = 0;
  void open(String id) {
    opens++;
    snapshot = LumaUiSnapshot(
      books: snapshot.books,
      selectedBookId: id,
      title: 'Fixture book',
      format: 'PDF',
      positionLabel: 'Page 1 of 2',
      progress: 0.5,
      canNext: true,
      capabilities: snapshot.capabilities,
      visual: snapshot.visual,
      highlightColor: snapshot.highlightColor,
      customHighlightColor: snapshot.customHighlightColor,
    );
    notifyListeners();
  }

  void applyAppearance(LumaAppearance appearance) {
    snapshot = LumaUiSnapshot(
      books: snapshot.books,
      selectedBookId: snapshot.selectedBookId,
      title: snapshot.title,
      format: snapshot.format,
      progress: snapshot.progress,
      positionLabel: snapshot.positionLabel,
      canNext: snapshot.canNext,
      capabilities: snapshot.capabilities,
      visual: appearance,
      highlightColor: snapshot.highlightColor,
      customHighlightColor: snapshot.customHighlightColor,
    );
    notifyListeners();
  }

  void highlight(Color color, {Color? custom}) {
    snapshot = LumaUiSnapshot(
      books: snapshot.books,
      selectedBookId: snapshot.selectedBookId,
      title: snapshot.title,
      format: snapshot.format,
      progress: snapshot.progress,
      positionLabel: snapshot.positionLabel,
      canNext: snapshot.canNext,
      capabilities: snapshot.capabilities,
      visual: snapshot.visual,
      highlightColor: color,
      customHighlightColor: custom ?? snapshot.customHighlightColor,
    );
    notifyListeners();
  }

  Widget app() => MaterialApp(
    home: LumaShell(
      changes: this,
      read: () => snapshot,
      actions: LumaUiActions(
        importBook: () async {
          imports++;
        },
        openBook: (id) async {
          open(id);
        },
        setAppearance: applyAppearance,
        setHighlight: highlight,
      ),
      readerBuilder: (_, s) =>
          Center(child: Text('Actual fixture renderer ${s.selectedBookId}')),
    ),
  );
}

void main() {
  test('web palette identity, custom chrome derives from paper and exact nullable reset', () {
    final light = LumaPalette.fromAppearance(const LumaAppearance());
    expect(light.paper, const Color(0xfffffef9));
    expect(light.shell, const Color(0xff192129));
    final custom = LumaPalette.fromAppearance(
      const LumaAppearance(
        theme: LumaThemeId.custom,
        paper: Color(0xff5a3030),
        ink: Color(0xfff5e5e0),
      ),
    );
    expect(custom.paper, const Color(0xff5a3030));
    expect(custom.dark, true);
    expect(lumaContrast(custom.ink, custom.footer), greaterThanOrEqualTo(4.5));
    final withMargin = const LumaAppearance(margin: 12, letterSpacing: 0.02);
    expect(withMargin.copyWith(fontSize: 20).margin, 12);
    expect(
      withMargin.copyWith(margin: null, letterSpacing: null).margin,
      isNull,
    );
    expect(
      withMargin.copyWith(margin: null, letterSpacing: null).letterSpacing,
      isNull,
    );
    expect(lumaParseHex('#ABC'), const Color(0xffaabbcc));
    expect(lumaParseHex('bad;'), isNull);
    expect(lumaValidFontName('Aptos Display'), true);
    expect(lumaValidFontName('x;url()'), false);
  });
  testWidgets(
    'desktop actual injected renderer and real provider callback; no sample book',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final h = Harness();
      await tester.pumpWidget(h.app());
      await tester.pumpAndSettle();
      expect(find.text('Fixture book'), findsOneWidget);
      expect(find.text('Actual fixture renderer a'), findsNothing);
      await tester.tap(find.text('Fixture book'));
      await tester.pumpAndSettle();
      expect(h.opens, 1);
      expect(find.text('Actual fixture renderer a'), findsOneWidget);
      expect(find.text('Page 1 of 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'faithful desktop brand, 310px shelf, original collapse and quick theme picker',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final h = Harness();
      h.snapshot = const LumaUiSnapshot(
        books: [
          LumaBookTile(id: 'a', title: 'Fixture book', format: 'PDF'),
          LumaBookTile(id: 'b', title: 'Second book', format: 'EPUB'),
          LumaBookTile(id: 'c', title: 'Third book', format: 'PDF'),
        ],
        capabilities: LumaUiCapabilities(
          importBook: true,
          appearance: true,
          typography: true,
          highlights: true,
          seek: true,
        ),
      );
      await tester.pumpWidget(h.app());
      await tester.pumpAndSettle();
      expect(find.text('Luma Book Reader'), findsOneWidget);
      expect(find.text('PERSONAL LIBRARY'), findsOneWidget);
      expect(find.text('A space for your books.'), findsOneWidget);
      expect(find.text('No reading position'), findsNothing);
      final cards = find.byType(AspectRatio);
      expect(cards, findsNWidgets(3));
      final a = tester.getTopLeft(cards.at(0)),
          b = tester.getTopLeft(cards.at(1)),
          c = tester.getTopLeft(cards.at(2));
      expect(a.dy, b.dy);
      expect(b.dx, greaterThan(a.dx));
      expect(c.dy, greaterThan(a.dy));
      expect(tester.getSize(cards.at(0)).aspectRatio, closeTo(.75, .001));
      expect(find.byTooltip('Hide library'), findsNothing);
      await tester.tap(find.text('Fixture book'));
      await tester.pumpAndSettle();
      expect(find.text('Luma Book Reader'), findsNothing);
      await tester.tap(find.byTooltip('Show library'));
      await tester.pumpAndSettle();
      expect(find.text('Luma Book Reader'), findsOneWidget);
      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();
      expect(find.text('Active appearance'), findsOneWidget);
      expect(find.text('Dark'), findsOneWidget);
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      expect(h.snapshot.visual.theme, LumaThemeId.dark);
      expect(tester.takeException(), isNull);
    },
  );
  for (final width in [320.0, 390.0]) {
    testWidgets(
      'mobile library, native reader controls and H selector at ${width.round()}',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 740));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final h = Harness();
        h.snapshot = const LumaUiSnapshot(
          books: [
            LumaBookTile(id: 'a', title: 'Fixture book', format: 'PDF'),
            LumaBookTile(id: 'b', title: 'Second book', format: 'EPUB'),
            LumaBookTile(id: 'c', title: 'Third book', format: 'PDF'),
          ],
          capabilities: LumaUiCapabilities(
            importBook: true,
            appearance: true,
            typography: true,
            highlights: true,
            seek: true,
          ),
        );
        await tester.pumpWidget(h.app());
        await tester.pumpAndSettle();
        final covers = find.byType(AspectRatio);
        expect(covers, findsNWidgets(3));
        final first = tester.getTopLeft(covers.at(0)),
            third = tester.getTopLeft(covers.at(2));
        if (width >= 360) {
          expect(third.dy, first.dy);
        } else {
          expect(third.dy, greaterThan(first.dy));
        }
        await tester.tap(find.text('Fixture book'));
        await tester.pumpAndSettle();
        expect(find.text('Actual fixture renderer a'), findsOneWidget);
        expect(find.text('H'), findsOneWidget);
        await tester.tap(find.text('H'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pink'));
        await tester.pumpAndSettle();
        expect(h.snapshot.highlightColor, const Color(0xfff5b8ce));
        await tester.tap(find.byTooltip('Library').first);
        await tester.pumpAndSettle();
        expect(find.text('Fixture book'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
