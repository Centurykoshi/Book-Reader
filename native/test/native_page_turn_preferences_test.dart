import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/appearance.dart';
import '../lib/core/sync/appearance_mapping.dart';
import '../lib/ui/luma_appearance_sheet.dart';
import '../lib/ui/luma_ui_contract.dart';

void main() {
  test('page sound backward-compatible default, local persistence, no account upload', () {
    const d = ReaderAppearance();
    expect(d.pageTurnSound, isTrue);
    expect(ReaderAppearance.fromJson({}).pageTurnSound, isTrue);
    final muted = d.copyWith(pageTurnSound: false);
    expect(ReaderAppearance.fromJson(muted.toJson()).pageTurnSound, isFalse);
    expect(
      muted.copyWith(highlight: const Color(0xfff5b8ce)).pageTurnSound,
      isFalse,
    );
    final plan = planAppearanceSync(
      muted.toJson(),
      at: 1,
      customPresetId: 'custom-1234567890abcdef',
    );
    expect(plan.localOnlyFields, contains('pageTurnSound'));
    expect(plan.record!.wire.containsKey('pageTurnSound'), isFalse);
    expect(
      applyAppearanceProjection(muted.toJson(), plan.record!)['pageTurnSound'],
      false,
    );
    expect(
      const LumaAppearance()
          .copyWith(pageTurnSound: false)
          .copyWith(theme: LumaThemeId.dark)
          .pageTurnSound,
      isFalse,
    );
  });
  testWidgets(
    'actual EPUB-only appearance toggle returns changed local preference',
    (tester) async {
      LumaAppearance? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                selected = await showLumaAppearanceQuick(
                  context,
                  const LumaAppearance(),
                  const LumaUiCapabilities(pageTurnEffects: true),
                );
              },
              child: const Text('Open Appearance'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Appearance'));
      await tester.pumpAndSettle();
      expect(find.text('Page-turn sound'), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(selected!.pageTurnSound, isFalse);
    },
  );
  testWidgets('unsupported Original PDF has no false page sound control', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showLumaAppearanceQuick(
              context,
              const LumaAppearance(),
              const LumaUiCapabilities(),
            ),
            child: const Text('Open Appearance'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Appearance'));
    await tester.pumpAndSettle();
    expect(find.text('Page-turn sound'), findsNothing);
  });
}
