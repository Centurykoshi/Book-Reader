import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_shell.dart';

const _appearance = ValueKey('luma-appearance-quick');
const _classic = ValueKey('luma-paper-turn-classic');
const _smooth = ValueKey('luma-paper-turn-smooth');
const _visual = LumaAppearance(
  theme: LumaThemeId.custom,
  paper: Color(0xfff5e6cc),
  ink: Color(0xff30261d),
  fontSize: 23,
  margin: 33,
  pageTurnSound: false,
);
const _book = LumaBookTile(id: 'fixture', title: 'Fixture', format: 'EPUB');

class _PaperHarness extends ValueNotifier<LumaUiSnapshot> {
  _PaperHarness({this.effects = true, this.allowChoice = true})
    : super(const LumaUiSnapshot()) {
    value = snapshot(PaperTurnStyle.classic);
  }

  final bool effects, allowChoice;
  final _scope = Object();
  final choices = <PaperTurnStyle>[];
  final appearanceWrites = <LumaAppearance>[];
  LumaUiSnapshot snapshot(PaperTurnStyle style) => LumaUiSnapshot(
    books: const [_book],
    selectedBookId: 'fixture',
    title: 'Fixture',
    format: 'EPUB',
    readerScope: _scope,
    visual: _visual,
    paperTurnStyle: style,
    capabilities: LumaUiCapabilities(
      appearance: true,
      pageTurnEffects: effects,
      typography: true,
    ),
  );
  Widget app() => MaterialApp(
    home: LumaShell(
      changes: this,
      read: () => value,
      actions: LumaUiActions(
        setAppearance: appearanceWrites.add,
        setPaperTurnStyle: allowChoice ? (style) async {
          choices.add(style);
          value = snapshot(style);
        } : null,
      ),
      readerBuilder: (_, __) => const Center(child: Text('Actual reader slot')),
    ),
  );
}

Future<void> _mount(WidgetTester t, _PaperHarness h) async {
  t.view.physicalSize = const Size(1028, 681);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(h.dispose);
  await t.pumpWidget(h.app());
  await t.pumpAndSettle();
}

Future<void> _open(WidgetTester t) async {
  expect(find.byKey(_appearance).hitTestable(), findsOneWidget);
  await t.tap(find.byKey(_appearance));
  await t.pumpAndSettle();
}

Future<void> _choose(WidgetTester t, Key key) async {
  final button = find.byKey(key);
  await t.ensureVisible(button);
  expect(button.hitTestable(), findsOneWidget);
  await t.tap(button);
  await t.pumpAndSettle();
}

void main() {
  test('Classic remains the snapshot default', () {
    expect(const LumaUiSnapshot().paperTurnStyle, PaperTurnStyle.classic);
  });

  testWidgets('optional Windows Paper chooser persists selected style separately',
    (t) async {
      final h = _PaperHarness();
      await _mount(t, h);
      await _open(t);
      expect(find.text('Page-turn sound'), findsOneWidget);
      final segment = find.byType(SegmentedButton<PaperTurnStyle>);
      expect(t.widget<SegmentedButton<PaperTurnStyle>>(segment).selected,
        {PaperTurnStyle.classic});
      await _choose(t, _smooth);
      expect(h.choices, [PaperTurnStyle.smooth]);
      expect(h.appearanceWrites, isEmpty);
      expect(identical(h.value.visual, _visual), isTrue);
      expect(h.value.visual.pageTurnSound, isFalse);
      expect(h.value.visual.margin, 33);
      expect(h.value.visual.fontSize, 23);
      await _open(t);
      expect(t.widget<SegmentedButton<PaperTurnStyle>>(segment).selected,
        {PaperTurnStyle.smooth});
      await _choose(t, _classic);
      expect(h.choices, [PaperTurnStyle.smooth, PaperTurnStyle.classic]);
      expect(h.appearanceWrites, isEmpty);
      expect(find.text('Actual reader slot'), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets('mobile does not show the Windows-only style selector',
    (t) async {
      final h = _PaperHarness();
      await _mount(t, h);
      await _open(t);
      expect(find.text('Page-turn sound'), findsOneWidget);
      expect(find.byKey(_classic), findsNothing);
      expect(find.byKey(_smooth), findsNothing);
      expect(h.choices, isEmpty);
      expect(defaultTargetPlatform, TargetPlatform.android);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets('unsupported page-turn effects hide style even on Windows',
    (t) async {
      final h = _PaperHarness(effects: false);
      await _mount(t, h);
      await _open(t);
      expect(find.byKey(_smooth), findsNothing);
      expect(find.byKey(_classic), findsNothing);
      expect(h.choices, isEmpty);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets('missing style setter hides choice without removing sound',
    (t) async {
      final h = _PaperHarness(allowChoice: false);
      await _mount(t, h);
      await _open(t);
      expect(find.text('Page-turn sound'), findsOneWidget);
      expect(find.byKey(_smooth), findsNothing);
      expect(find.byKey(_classic), findsNothing);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );
}
