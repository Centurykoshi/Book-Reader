import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_appearance_sheet.dart';
import '../lib/ui/luma_shell.dart';

class Harness extends ChangeNotifier {
  String value = 'Aptos Display';
  final changes = <String>[];
  Widget app({LumaAppearance appearance = const LumaAppearance()}) =>
      MaterialApp(
        theme: lumaTheme(appearance),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 440,
              child: AnimatedBuilder(
                animation: this,
                builder: (_, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LumaFontField(
                      value: value,
                      onChanged: (text) {
                        value = text;
                        changes.add(text);
                        notifyListeners();
                      },
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: () {},
                      child: const Text('Next control'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

void main() {
  test(
    '53 matching web families, prefix-first search, safe Unicode font names',
    () {
      expect(lumaFontFamilies, hasLength(53));
      expect(lumaMatchingFontFamilies(''), lumaFontFamilies);
      final found = lumaMatchingFontFamilies('c');
      final starts = found
          .where((s) => s.toLowerCase().startsWith('c'))
          .toList();
      expect(found.take(starts.length), starts);
      expect(lumaMatchingFontFamilies('APT'), [
        'Aptos',
        'Aptos Display',
        'Aptos Narrow',
      ]);
      for (final valid in [
        '',
        'Aptos Display',
        '字体',
        'निर्मला',
        'e\u0301',
        'Font_Name-2',
      ]) {
        expect(lumaValidFontName(valid), true, reason: valid);
      }
      for (final invalid in [
        'Foo, Bar',
        'font: bad',
        '<script>',
        'A+Font',
        '💡',
        'x;url()',
        List.filled(81, 'a').join(),
      ]) {
        expect(lumaValidFontName(invalid), false, reason: invalid);
      }
    },
  );

  testWidgets(
    'opening existing family exposes all fonts; arrows preview selection without mutation, Enter selects',
    (t) async {
      final h = Harness();
      addTearDown(h.dispose);
      await t.pumpWidget(h.app());
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Show font families'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('font-option-Arial')), findsOneWidget);
      expect(h.value, 'Aptos Display');
      expect(h.changes, isEmpty);
      await t.enterText(find.byType(TextField), 'apt');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('font-option-Aptos')), findsOneWidget);
      expect(h.value, 'apt');
      final before = h.changes.length;
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pumpAndSettle();
      expect(h.changes, hasLength(before));
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(h.value, 'Aptos');
      expect(find.byKey(const ValueKey('appearance-font-list')), findsNothing);
      // Opening again shows the full list, and Escape closes without changing the draft.
      await t.tap(find.byTooltip('Show font families'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('font-option-Arial')), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.end);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('font-option-Verdana')), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(h.value, 'Aptos');
      expect(find.byKey(const ValueKey('appearance-font-list')), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'custom font mouse choice and real quick aliases; themed list scroll controller; outside click closes',
    (t) async {
      final h = Harness();
      addTearDown(h.dispose);
      final appearance = const LumaAppearance(
        theme: LumaThemeId.custom,
        paper: Color(0xff443353),
        ink: Color(0xfff1eaf9),
      );
      await t.pumpWidget(h.app(appearance: appearance));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Show font families'));
      await t.pumpAndSettle();
      final list = find.byKey(const ValueKey('appearance-font-list'));
      final scroll = find
          .ancestor(of: list, matching: find.byType(Scrollbar))
          .first;
      expect(
        t.widget<Scrollbar>(scroll).controller,
        t.widget<ListView>(list).controller,
      );
      expect(t.widget<Scrollbar>(scroll).thumbVisibility, true);
      final colour = Theme.of(t.element(list)).scrollbarTheme.thumbColor!
          .resolve({});
      expect(colour, LumaPalette.fromAppearance(appearance).scrollThumb);
      await t.enterText(find.byType(TextField), 'My Custom Family');
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('font-option-My Custom Family')));
      await t.pumpAndSettle();
      expect(h.value, 'My Custom Family');
      await t.tap(find.widgetWithText(ChoiceChip, 'Sans'));
      await t.pumpAndSettle();
      expect(h.value, 'System');
      await t.tap(find.widgetWithText(ChoiceChip, 'Mono'));
      await t.pumpAndSettle();
      expect(h.value, 'Monospace');
      await t.tap(find.widgetWithText(ChoiceChip, 'Default'));
      await t.pumpAndSettle();
      expect(h.value, '');
      await t.tap(find.byTooltip('Show font families'));
      await t.pumpAndSettle();
      await t.tap(find.text('Next control'));
      await t.pumpAndSettle();
      expect(list, findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Appearance font change is draft only until Apply and Reset clears invalid input',
    (t) async {
      await t.binding.setSurfaceSize(const Size(1280, 850));
      addTearDown(() => t.binding.setSurfaceSize(null));
      LumaAppearance? applied;
      const initial = LumaAppearance(fontFamily: 'Georgia');
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  applied = await showLumaAppearance(
                    context,
                    initial,
                    const LumaUiCapabilities(typography: true),
                  );
                },
                child: const Text('Open editor'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Open editor'));
      await t.pumpAndSettle();
      final fontField = find.descendant(
        of: find.byType(LumaFontField),
        matching: find.byType(TextField),
      );
      await t.ensureVisible(fontField);
      await t.enterText(fontField, 'invalid:');
      await t.pumpAndSettle();
      expect(find.text('Enter a valid font name'), findsOneWidget);
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Apply'))
            .onPressed,
        isNull,
      );
      await t.tap(find.text('Reset draft'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(fontField).controller!.text, 'Georgia');
      await t.ensureVisible(find.widgetWithText(ChoiceChip, 'Mono'));
      await t.tap(find.widgetWithText(ChoiceChip, 'Mono'));
      await t.pumpAndSettle();
      expect(applied, isNull);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(applied, isNull);
      await t.tap(find.text('Open editor'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(fontField).controller!.text, 'Georgia');
      await t.ensureVisible(find.widgetWithText(ChoiceChip, 'Mono'));
      await t.tap(find.widgetWithText(ChoiceChip, 'Mono'));
      await t.pumpAndSettle();
      await t.tap(find.text('Apply'));
      await t.pumpAndSettle();
      expect(applied?.fontFamily, 'Monospace');
      expect(t.takeException(), isNull);
    },
  );
}
