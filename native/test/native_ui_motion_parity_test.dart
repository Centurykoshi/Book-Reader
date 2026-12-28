import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_conversion_mark.dart';
import '../lib/ui/luma_appearance_sheet.dart';
import '../lib/ui/luma_shell.dart';

Widget app(Widget child, {bool reduced = false}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
    child: child!,
  ),
  home: Scaffold(body: child),
);

void surface(WidgetTester t, Size size) {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

void main() {
  test('conversion leaf matches original web keyframes and 1220ms period', () {
    expect(lumaConversionMarkDuration, const Duration(milliseconds: 1220));
    final expected = {
      0.0: (1.0, .20),
      .12: (1.0, .20),
      .52: (-.87, .45),
      .83: (.88, .23),
      1.0: (1.0, .20),
    };
    for (final e in expected.entries) {
      final f = lumaConversionMarkFrame(e.key);
      expect(f.scaleX, closeTo(e.value.$1, 1e-8));
      expect(f.opacity, closeTo(e.value.$2, 1e-8));
    }
    final mid = lumaConversionMarkFrame(.22);
    expect(mid.scaleX, greaterThan(-.87));
    expect(mid.scaleX, lessThan(1.0));
  });

  testWidgets(
    'leaf paints actual keyframes, stops offstage/reduced-motion and disposal',
    (t) async {
      final paint = find.byKey(const ValueKey('luma-conversion-leaf-frame'));
      LumaConversionMarkFrame frame() =>
          (t.widget<CustomPaint>(paint).painter! as LumaConversionMarkPainter)
              .frame;
      const mark = LumaConversionMark(color: Color(0xff202927));
      await t.pumpWidget(app(const Center(child: mark)));
      await t.pump();
      expect(t.getSize(paint), const Size(36, 26));
      expect(frame().scaleX, closeTo(1, .03));
      await t.pump(const Duration(milliseconds: 634));
      expect(frame().scaleX, closeTo(-.87, .03));
      expect(frame().opacity, closeTo(.45, .02));
      await t.pump(const Duration(milliseconds: 379));
      expect(frame().scaleX, closeTo(.88, .03));
      await t.pumpWidget(app(const Center(child: mark), reduced: true));
      await t.pump();
      expect(frame().scaleX, 1);
      expect(frame().opacity, .20);
      await t.pump(const Duration(milliseconds: 700));
      expect(frame().scaleX, 1);
      await t.pumpWidget(
        app(const TickerMode(enabled: false, child: Center(child: mark))),
      );
      await t.pump(const Duration(milliseconds: 500));
      expect(frame().scaleX, 1);
      await t.pumpWidget(app(const SizedBox()));
      await t.pumpAndSettle();
      expect(paint, findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'shelf uses 120ms ease-out, allocates width once, and no reverse-width animation',
    (t) async {
      surface(t, const Size(1280, 800));
      const books = [LumaBookTile(id: 'a', title: 'Fixture', format: 'EPUB')];
      final h = ValueNotifier(const LumaUiSnapshot(books: books));
      addTearDown(h.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: LumaShell(
            changes: h,
            read: () => h.value,
            actions: LumaUiActions(
              openBook: (id) async {
                h.value = LumaUiSnapshot(
                  books: books,
                  selectedBookId: id,
                  title: 'Fixture',
                  format: 'EPUB',
                  readerScope: Object(),
                );
              },
            ),
            readerBuilder: (_, _) =>
                const SizedBox.expand(key: ValueKey('fixture-reader-pane')),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Fixture'));
      await t.pumpAndSettle();
      final pane = find.byKey(const ValueKey('fixture-reader-pane'));
      expect(t.getSize(pane).width, 1280);
      await t.tap(find.byTooltip('Show library'));
      await t.pump();
      final opacity = find.byKey(const ValueKey('library-reopen-opacity'));
      expect(t.getSize(pane).width, 970);
      expect(t.widget<Opacity>(opacity).opacity, closeTo(0, .02));
      await t.pump(const Duration(milliseconds: 60));
      expect(t.getSize(pane).width, 970);
      expect(
        t.widget<Opacity>(opacity).opacity,
        closeTo(Curves.easeOut.transform(.5), .03),
      );
      await t.pump(const Duration(milliseconds: 60));
      expect(t.widget<Opacity>(opacity).opacity, closeTo(1, .01));
      await t.tap(find.byTooltip('Hide library'));
      await t.pump();
      expect(opacity, findsNothing);
      expect(t.getSize(pane).width, 1280);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('shelf reduced-motion reopen is immediate', (t) async {
    surface(t, const Size(1280, 800));
    const books = [LumaBookTile(id: 'a', title: 'Fixture', format: 'EPUB')];
    final h = ValueNotifier(const LumaUiSnapshot(books: books));
    addTearDown(h.dispose);
    await t.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: LumaShell(
          changes: h,
          read: () => h.value,
          actions: LumaUiActions(
            openBook: (id) async {
              h.value = LumaUiSnapshot(
                books: books,
                selectedBookId: id,
                title: 'Fixture',
                format: 'EPUB',
                readerScope: Object(),
              );
            },
          ),
          readerBuilder: (_, _) =>
              const SizedBox.expand(key: ValueKey('fixture-reader-pane')),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Fixture'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Show library'));
    await t.pump();
    expect(
      t
          .widget<Opacity>(find.byKey(const ValueKey('library-reopen-opacity')))
          .opacity,
      1,
    );
    expect(
      t.getSize(find.byKey(const ValueKey('fixture-reader-pane'))).width,
      970,
    );
    expect(t.takeException(), isNull);
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'Appearance exact entrance, immediate cancel, reduced motion=$reduced',
      (t) async {
        surface(t, const Size(1280, 850));
        LumaAppearance? result;
        bool resolved = false;
        await t.pumpWidget(
          app(
            Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showLumaAppearance(
                    context,
                    const LumaAppearance(),
                    const LumaUiCapabilities(typography: true),
                  );
                  resolved = true;
                },
                child: const Text('Open Appearance'),
              ),
            ),
            reduced: reduced,
          ),
        );
        await t.tap(find.text('Open Appearance'));
        await t.pump();
        final o = find.byKey(const ValueKey('appearance-enter-opacity'));
        final tr = find.byKey(const ValueKey('appearance-enter-offset'));
        expect(o, findsOneWidget);
        if (reduced) {
          expect(t.widget<Opacity>(o).opacity, 1);
          expect(t.widget<Transform>(tr).transform.getTranslation().y, 0);
        } else {
          expect(t.widget<Opacity>(o).opacity, closeTo(0, .03));
          expect(
            t.widget<Transform>(tr).transform.getTranslation().y,
            closeTo(3, .05),
          );
          await t.pump(const Duration(milliseconds: 80));
          final half = Curves.easeOut.transform(.5);
          expect(t.widget<Opacity>(o).opacity, closeTo(half, .03));
          expect(
            t.widget<Transform>(tr).transform.getTranslation().y,
            closeTo(3 * (1 - half), .08),
          );
          await t.pump(const Duration(milliseconds: 80));
          expect(t.widget<Opacity>(o).opacity, closeTo(1, .01));
        }
        await t.pumpAndSettle();
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
        expect(resolved, true);
        expect(result, isNull);
        expect(o, findsNothing);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'custom modal traps Tab focus and Escape/system back cancel rather than saving',
    (t) async {
      surface(t, const Size(1280, 850));
      final opener = FocusNode();
      addTearDown(opener.dispose);
      var completions = 0;
      LumaAppearance? result;
      await t.pumpWidget(
        app(
          Builder(
            builder: (context) => TextButton(
              focusNode: opener,
              onPressed: () async {
                result = await showLumaAppearance(
                  context,
                  const LumaAppearance(),
                  const LumaUiCapabilities(typography: true),
                );
                completions++;
              },
              child: const Text('Open Appearance'),
            ),
          ),
        ),
      );
      await t.tap(find.text('Open Appearance'));
      await t.pumpAndSettle();
      for (var i = 0; i < 22; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        expect(opener.hasPrimaryFocus, false);
        expect(find.byType(LumaAppearanceEditor), findsOneWidget);
      }
      final pickerOpen = find
          .byTooltip('Hide font families')
          .evaluate()
          .isNotEmpty;
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      if (pickerOpen) {
        expect(find.byType(LumaAppearanceEditor), findsOneWidget);
        expect(find.byTooltip('Show font families'), findsOneWidget);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
      }
      expect(find.byType(LumaAppearanceEditor), findsNothing);
      expect(completions, 1);
      expect(result, isNull);
      await t.tap(find.text('Open Appearance'));
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(LumaAppearanceEditor), findsNothing);
      expect(completions, 2);
      expect(result, isNull);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('font arrow rotates exactly 150ms and reduced motion snaps', (
    t,
  ) async {
    surface(t, const Size(800, 600));
    const field = LumaFontField(value: '', onChanged: _ignore);
    await t.pumpWidget(
      app(const Center(child: SizedBox(width: 400, child: field))),
    );
    await t.pumpAndSettle();
    final arrow = find.byKey(const ValueKey('appearance-font-chevron'));
    final transition = find.descendant(
      of: arrow,
      matching: find.byType(RotationTransition),
    );
    expect(
      t.widget<AnimatedRotation>(arrow).duration,
      const Duration(milliseconds: 150),
    );
    await t.tap(find.byTooltip('Show font families'));
    await t.pump();
    expect(
      t.widget<RotationTransition>(transition).turns.value,
      closeTo(0, .03),
    );
    await t.pump(const Duration(milliseconds: 75));
    expect(
      t.widget<RotationTransition>(transition).turns.value,
      closeTo(.5 * Curves.ease.transform(.5), .03),
    );
    await t.pump(const Duration(milliseconds: 75));
    expect(
      t.widget<RotationTransition>(transition).turns.value,
      closeTo(.5, .02),
    );
    await t.pumpWidget(
      app(
        const Center(child: SizedBox(width: 400, child: field)),
        reduced: true,
      ),
    );
    await t.pump();
    await t.tap(find.byTooltip('Hide font families'));
    await t.pump();
    expect(t.widget<AnimatedRotation>(arrow).duration, Duration.zero);
    expect(t.widget<RotationTransition>(transition).turns.value, 0);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'compact custom appearance stays reachable above keyboard and closes',
    (t) async {
      surface(t, const Size(393, 698));
      addTearDown(t.view.resetViewInsets);
      await t.pumpWidget(
        app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showLumaAppearance(
                context,
                const LumaAppearance(),
                const LumaUiCapabilities(typography: true),
              ),
              child: const Text('Open Appearance'),
            ),
          ),
        ),
      );
      await t.tap(find.text('Open Appearance'));
      await t.pumpAndSettle();
      expect(find.byType(LumaAppearanceEditor), findsOneWidget);
      t.view.viewInsets = const FakeViewPadding(bottom: 344);
      await t.pumpAndSettle();
      expect(
        t.getRect(find.byType(LumaAppearanceEditor)).bottom,
        lessThanOrEqualTo(355),
      );
      expect(t.takeException(), isNull);
      t.view.viewInsets = const FakeViewPadding();
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(find.byType(LumaAppearanceEditor), findsNothing);
    },
  );
}

void _ignore(String _) {}
