import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_conversion_loading.dart';
import '../lib/ui/luma_conversion_mark.dart';

void main() {
  const paper = Color(0xfffffef9);
  const ink = Color(0xff202927);
  final leaf = find.byKey(const ValueKey('luma-conversion-leaf-frame'));
  Widget app({
    required bool active,
    bool reduced = false,
    String status = 'Preparing your EPUB reading copy…',
    double? progress,
    VoidCallback? cancel,
  }) => MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
      child: child!,
    ),
    home: Scaffold(
      body: active
          ? LumaConversionLoading(
              paper: paper,
              ink: ink,
              status: status,
              progress: progress,
              onCancel: cancel,
            )
          : const Text('Actual host has removed its loading state'),
    ),
  );
  LumaConversionMarkFrame frame(WidgetTester t) =>
      (t.widget<CustomPaint>(leaf).painter! as LumaConversionMarkPainter).frame;
  testWidgets(
    'actual host status drives display; loading leaf repeats not resets on status updates',
    (t) async {
      await t.pumpWidget(app(active: true));
      await t.pump();
      expect(leaf, findsOneWidget);
      expect(find.text('Preparing your EPUB reading copy…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await t.pump(const Duration(milliseconds: 480));
      final before = frame(t);
      expect(before.scaleX, lessThan(.5));
      await t.pumpWidget(
        app(
          active: true,
          status: 'Reading 5 of 10 source pages…',
          progress: .35,
        ),
      );
      expect(frame(t).scaleX, closeTo(before.scaleX, .03));
      expect(find.text('Reading 5 of 10 source pages…'), findsOneWidget);
      expect(
        t
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .35,
      );
      await t.pump(const Duration(milliseconds: 80));
      expect(frame(t).scaleX, lessThan(before.scaleX));
      await t.pumpWidget(app(active: false));
      await t.pumpAndSettle();
      expect(leaf, findsNothing);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'cancel invokes only host callback once, reduced motion is static',
    (t) async {
      var count = 0;
      await t.pumpWidget(
        app(active: true, reduced: true, cancel: () => count++),
      );
      await t.pumpAndSettle();
      expect(frame(t).scaleX, 1);
      await t.pump(const Duration(milliseconds: 600));
      expect(frame(t).scaleX, 1);
      await t.tap(find.text('Return to library'));
      await t.pumpAndSettle();
      expect(count, 1);
      // Only the host can finish; the decorative widget cannot remove the state.
      expect(leaf, findsOneWidget);
      await t.pumpWidget(app(active: false));
      await t.pumpAndSettle();
      expect(leaf, findsNothing);
    },
  );
  testWidgets('loading panel scrolls without overflow in a small pane', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 180);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    var count = 0;
    await t.pumpWidget(
      app(
        active: true,
        reduced: true,
        status: 'Reading 105 of 1200 source pages…',
        progress: .1,
        cancel: () => count++,
      ),
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.ensureVisible(find.text('Return to library'));
    await t.tap(find.text('Return to library'));
    await t.pumpAndSettle();
    expect(count, 1);
  });
}
