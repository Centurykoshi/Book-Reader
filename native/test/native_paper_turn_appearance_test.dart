import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_shell.dart';
import '../lib/ui/luma_appearance_sheet.dart';

const _appearance = ValueKey('luma-appearance-quick');
const _classic = ValueKey('luma-paper-turn-classic');
const _smooth = ValueKey('luma-paper-turn-smooth');
const _close = ValueKey('luma-appearance-quick-close');
const _sound = ValueKey('luma-appearance-page-turn-sound');
const _active = ValueKey('luma-appearance-active-theme');
const _scroll = PageStorageKey('luma-appearance-quick-scroll');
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
  LumaAppearance visual = _visual;
  LumaUiSnapshot snapshot(PaperTurnStyle style) => LumaUiSnapshot(
    books: const [_book],
    selectedBookId: 'fixture',
    title: 'Fixture',
    format: 'EPUB',
    readerScope: _scope,
    visual: visual,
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
        setAppearance: (next) {
          appearanceWrites.add(next);
          visual = next;
          value = snapshot(value.paperTurnStyle);
        },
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
      // Same popup remains open, with fresh selected state.
      expect(find.byKey(_close), findsOneWidget);
      expect(t.widget<SegmentedButton<PaperTurnStyle>>(segment).selected,
        {PaperTurnStyle.smooth});
      await _choose(t, _classic);
      expect(h.choices, [PaperTurnStyle.smooth, PaperTurnStyle.classic]);
      expect(h.appearanceWrites, isEmpty);
      expect(find.byKey(_close), findsOneWidget);
      await _choose(t, _close);
      expect(find.byKey(_close), findsNothing);
      expect(find.text('Actual reader slot'), findsOneWidget);
      await _open(t);
      expect(t.widget<SegmentedButton<PaperTurnStyle>>(segment).selected,
        {PaperTurnStyle.classic});
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets('changing small controls keeps Custom and the actual Quick popup open',
    (t) async {
      final h = _PaperHarness();
      await _mount(t, h);
      await _open(t);
      final popupScroll = find.descendant(
        of: find.byKey(_scroll), matching: find.byType(Scrollable),
      ).first;
      final initialScroll = t.state<ScrollableState>(popupScroll);
      expect(t.widget<Text>(find.byKey(_active)).data, 'Custom');
      await t.ensureVisible(find.byKey(_sound));
      final offset = initialScroll.position.pixels;
      expect(t.widget<SwitchListTile>(find.byKey(_sound)).value, isFalse);
      await _choose(t, _sound);
      expect(find.byKey(_close), findsOneWidget);
      expect(t.widget<Text>(find.byKey(_active)).data, 'Custom');
      expect(t.widget<SwitchListTile>(find.byKey(_sound)).value, isTrue);
      expect(h.appearanceWrites.length, 1);
      expect(h.value.visual.paper, _visual.paper);
      expect(h.value.visual.ink, _visual.ink);
      expect(h.value.visual.fontSize, 23);
      expect(h.value.visual.margin, 33);
      expect(identical(t.state<ScrollableState>(popupScroll), initialScroll),
        isTrue);
      expect(initialScroll.position.pixels, closeTo(offset, 1));

      await _choose(t, _smooth);
      expect(find.byKey(_close), findsOneWidget);
      expect(t.widget<Text>(find.byKey(_active)).data, 'Custom');
      expect(h.appearanceWrites.length, 1);
      expect(h.value.paperTurnStyle, PaperTurnStyle.smooth);

      await _choose(t, const ValueKey('luma-appearance-theme-rose'));
      expect(t.widget<Text>(find.byKey(_active)).data, 'Rose');
      expect(h.value.visual.theme, LumaThemeId.rose);
      expect(h.value.visual.pageTurnSound, isTrue);
      expect(h.value.paperTurnStyle, PaperTurnStyle.smooth);
      expect(h.value.visual.fontSize, 23);
      expect(h.value.visual.margin, 33);
      await _choose(t, const ValueKey('luma-appearance-theme-dark'));
      expect(t.widget<Text>(find.byKey(_active)).data, 'Dark');
      expect(h.appearanceWrites.length, 3);
      await _choose(t, const ValueKey('luma-appearance-theme-dark'));
      expect(h.appearanceWrites.length, 3);
      expect(identical(t.state<ScrollableState>(popupScroll), initialScroll),
        isTrue);

      // Opening Custom is deliberate, and edits remain drafts until Apply.
      await _choose(t, const ValueKey('luma-appearance-theme-custom'));
      expect(find.byType(LumaAppearanceEditor), findsOneWidget);
      expect(find.byKey(_close), findsNothing);
      final paper = find.byWidgetPredicate((w) =>
        w is TextField && w.decoration?.labelText == 'Paper hex');
      await t.ensureVisible(paper);
      await t.enterText(paper, '#ecdccc');
      await t.pumpAndSettle();
      expect(find.byType(LumaAppearanceEditor), findsOneWidget);
      expect(t.widget<TextField>(paper).controller!.text, '#ecdccc');
      expect(h.appearanceWrites.length, 3);

      // Explicit advanced layout remains reachable and editing it stays
      // inside the same Custom form instead of discarding earlier fields.
      final advanced = find.text('Advanced reading layout');
      await t.ensureVisible(advanced);
      await t.tap(advanced);
      await t.pumpAndSettle();
      expect(find.text('Side margins'), findsOneWidget);
      await t.ensureVisible(find.text('Side margins'));
      final slider = find.byKey(const ValueKey('luma-appearance-slider-Side margins'));
      await t.ensureVisible(slider);
      expect(slider.hitTestable(), findsOneWidget);
      final sliderRect = t.getRect(slider);
      await t.tapAt(Offset(sliderRect.left + sliderRect.width * .25, sliderRect.center.dy));
      await t.pumpAndSettle();
      final margin = t.widget<Slider>(slider).value;
      expect(margin, isNot(33));
      expect(find.byType(LumaAppearanceEditor), findsOneWidget);
      expect(find.text('Side margins'), findsOneWidget);
      expect(t.widget<TextField>(paper).controller!.text, '#ecdccc');
      final apply = find.widgetWithText(FilledButton, 'Apply');
      await t.ensureVisible(apply);
      await t.tap(apply);
      await t.pumpAndSettle();
      expect(find.byType(LumaAppearanceEditor), findsNothing);
      expect(h.appearanceWrites.length, 4);
      expect(h.value.visual.theme, LumaThemeId.custom);
      expect(h.value.visual.paper, const Color(0xffecdccc));
      expect(h.value.visual.fontSize, 23);
      expect(h.value.visual.margin, margin);
      expect(h.value.visual.pageTurnSound, isTrue);
      expect(h.value.paperTurnStyle, PaperTurnStyle.smooth);
      await _open(t);
      expect(t.widget<Text>(find.byKey(_active)).data, 'Custom');
      expect(t.widget<SwitchListTile>(find.byKey(_sound)).value, isTrue);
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
