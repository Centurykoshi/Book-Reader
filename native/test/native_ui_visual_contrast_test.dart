import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_conversion_mark.dart';
import '../lib/ui/luma_shell.dart';

final variants = <LumaAppearance>[
  ...LumaAppearance.presets.values,
  LumaAppearance(
    theme: LumaThemeId.custom,
    paper: Color(0xfffffef9),
    ink: Color(0xfffffef9),
    accent: Color(0xfff9f8ee),
  ),
  LumaAppearance(
    theme: LumaThemeId.custom,
    paper: Color(0xff10161c),
    ink: Color(0xff14191d),
    accent: Color(0xff14191d),
  ),
  LumaAppearance(
    theme: LumaThemeId.custom,
    paper: Color(0xff7f8080),
    ink: Color(0xff818281),
    accent: Color(0xff818281),
  ),
];

class ReaderLifecycleProbe extends StatefulWidget {
  const ReaderLifecycleProbe({
    super.key,
    required this.onMount,
    required this.onDispose,
  });
  final VoidCallback onMount, onDispose;
  @override
  State<ReaderLifecycleProbe> createState() => _ReaderLifecycleProbeState();
}

class _ReaderLifecycleProbeState extends State<ReaderLifecycleProbe> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      const Center(child: Text('Actual reader slot'));
}

void main() {
  test('sync, dialog, menu and notice text use readable semantic roles', () {
    for (final appearance in variants) {
      final p = LumaPalette.fromAppearance(appearance);
      final theme = lumaTheme(appearance);
      final control = theme.textButtonTheme.style!.foregroundColor!.resolve(
        <WidgetState>{},
      )!;
      final surface = theme.dialogTheme.backgroundColor!;
      final menu = theme.popupMenuTheme.color!;
      expect(
        lumaContrast(control, surface),
        greaterThanOrEqualTo(4.5),
        reason: '${appearance.theme} dialog action',
      );
      expect(
        lumaContrast(theme.dialogTheme.titleTextStyle!.color!, surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        lumaContrast(theme.dialogTheme.contentTextStyle!.color!, surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        lumaContrast(theme.popupMenuTheme.textStyle!.color!, menu),
        greaterThanOrEqualTo(4.5),
      );
      expect(lumaContrast(p.noticeInk, p.work), greaterThanOrEqualTo(4.5));
      expect(lumaContrast(p.shellInk, p.shell), greaterThanOrEqualTo(4.5));
      expect(lumaContrast(p.muted, p.shell), greaterThanOrEqualTo(4.5));
      expect(
        lumaContrast(p.shellActionInk, p.shell),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        theme.filledButtonTheme.style!.foregroundColor!.resolve(
          <WidgetState>{},
        ),
        p.accentInk,
      );
    }
  });

  for (final appearance in [
    variants[0],
    variants[1],
    variants[5],
    variants[6],
  ]) {
    testWidgets(
      'account status and Close stay readable in ${appearance.theme}',
      (tester) async {
        tester.view.physicalSize = const Size(1028, 681);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const status = 'Account data synchronized';
        final notifier = ValueNotifier(
          LumaUiSnapshot(
            signedIn: true,
            visual: appearance,
            accountView: const LumaAccountView(
              state: LumaAccountState.linked,
              displayName: 'Fixture account',
              statusMessage: status,
            ),
          ),
        );
        addTearDown(notifier.dispose);
        final p = LumaPalette.fromAppearance(appearance);
        await tester.pumpWidget(
          MaterialApp(
            theme: lumaTheme(appearance),
            home: Builder(
              builder: (context) => LumaShell(
                changes: notifier,
                read: () => notifier.value,
                actions: LumaUiActions(
                  account: () => showDialog<void>(
                    context: context,
                    builder: (dialogContext) => AlertDialog(
                      title: const Text('Account'),
                      content: const Text(status),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  ),
                ),
                readerBuilder: (_, __) => const SizedBox.shrink(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final sidebar = find.text(status);
        expect(sidebar, findsOneWidget);
        final sidebarStyle = tester.widget<Text>(sidebar).style!;
        expect(
          lumaContrast(sidebarStyle.color!, p.shell),
          greaterThanOrEqualTo(4.5),
        );
        await tester.tap(find.text('Fixture account'));
        await tester.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        expect(dialog, findsOneWidget);
        final close = find.descendant(of: dialog, matching: find.text('Close'));
        final dialogStatus = find.descendant(
          of: dialog,
          matching: find.text(status),
        );
        expect(
          lumaContrast(
            DefaultTextStyle.of(tester.element(close)).style.color!,
            p.footer,
          ),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          lumaContrast(
            DefaultTextStyle.of(tester.element(dialogStatus)).style.color!,
            p.footer,
          ),
          greaterThanOrEqualTo(4.5),
        );
        await tester.tap(close);
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
      },
    );
  }

  testWidgets('validated edition actions call the real scoped callbacks once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1028, 681);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scope = Object();
    LumaUiSnapshot snapshot({bool improved = false, bool previous = false}) =>
        LumaUiSnapshot(
          selectedBookId: 'pdf',
          title: 'Fixture reading copy',
          format: 'EPUB',
          readerScope: scope,
          readerNotice: 'Saved reading copy',
          canUseImprovedReadingCopy: improved,
          canOpenPreviousReadingCopy: previous,
        );
    final notifier = ValueNotifier(snapshot(improved: true));
    addTearDown(notifier.dispose);
    final pending = Completer<void>();
    int improve = 0, previous = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: lumaTheme(const LumaAppearance()),
        home: LumaShell(
          changes: notifier,
          read: () => notifier.value,
          actions: LumaUiActions(
            useImprovedReadingCopy: () async {
              improve++;
              await pending.future;
            },
            openPreviousReadingCopy: () async {
              previous++;
            },
          ),
          readerBuilder: (_, __) => const SizedBox.shrink(),
        ),
      ),
    );
    const improveKey = ValueKey('luma-use-improved-reading-copy');
    const previousKey = ValueKey('luma-open-previous-reading-copy');
    expect(find.byKey(improveKey), findsOneWidget);
    expect(find.byKey(previousKey), findsNothing);
    await tester.tap(find.byKey(improveKey));
    await tester.pump();
    expect(improve, 1);
    expect(tester.widget<TextButton>(find.byKey(improveKey)).onPressed, isNull);
    pending.complete();
    notifier.value = snapshot(previous: true);
    await tester.pumpAndSettle();
    expect(find.byKey(improveKey), findsNothing);
    await tester.tap(find.byKey(previousKey));
    await tester.pumpAndSettle();
    expect(previous, 1);
    notifier.value = snapshot();
    await tester.pumpAndSettle();
    expect(find.byKey(previousKey), findsNothing);
  });

  testWidgets(
    'real readiness latch hides chrome, preserves reader and auto-opens desktop',
    (tester) async {
      tester.view.physicalSize = const Size(1028, 681);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final scope = Object();
      LumaUiSnapshot snap({bool preparing = false, String format = 'EPUB'}) =>
          LumaUiSnapshot(
            selectedBookId: 'pdf',
            title: 'Fixture book',
            format: format,
            readerScope: scope,
            preparingReadingCopy: preparing,
            capabilities: const LumaUiCapabilities(seek: true),
          );
      final notifier = ValueNotifier(snap(preparing: true, format: 'PDF'));
      addTearDown(notifier.dispose);
      int mounts = 0, disposes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: LumaShell(
            changes: notifier,
            read: () => notifier.value,
            actions: const LumaUiActions(),
            readerBuilder: (_, __) => ReaderLifecycleProbe(
              onMount: () => mounts++,
              onDispose: () => disposes++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      const titleKey = ValueKey('luma-reading-title-visibility');
      const footerKey = ValueKey('luma-reading-footer-visibility');
      expect(tester.widget<Visibility>(find.byKey(titleKey)).visible, isFalse);
      expect(tester.widget<Visibility>(find.byKey(footerKey)).visible, isFalse);
      expect(find.text('Your books'), findsOneWidget);
      expect(mounts, 1);
      expect(disposes, 0);
      notifier.value = snap();
      await tester.pumpAndSettle();
      expect(tester.widget<Visibility>(find.byKey(titleKey)).visible, isTrue);
      expect(tester.widget<Visibility>(find.byKey(footerKey)).visible, isTrue);
      expect(find.text('Your books'), findsNothing);
      expect(mounts, 1);
      expect(disposes, 0);
      notifier.value = snap();
      await tester.pumpAndSettle();
      expect(find.text('Your books'), findsNothing);
      expect(mounts, 1);
      expect(disposes, 0);
    },
  );

  testWidgets(
    'compact selected preparation shows live reader slot without title/footer',
    (tester) async {
      tester.view.physicalSize = const Size(393, 770);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final notifier = ValueNotifier(
        const LumaUiSnapshot(
          selectedBookId: 'pdf',
          format: 'PDF',
          preparingReadingCopy: true,
        ),
      );
      addTearDown(notifier.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: LumaShell(
            changes: notifier,
            read: () => notifier.value,
            actions: const LumaUiActions(),
            readerBuilder: (_, __) =>
                const Center(child: Text('Loading real selected session')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final reader = find.text('Loading real selected session');
      expect(reader, findsOneWidget);
      expect(tester.getSize(reader).width, greaterThan(0));
      expect(
        tester
            .widget<Visibility>(
              find.byKey(const ValueKey('luma-reading-title-visibility')),
            )
            .visible,
        isFalse,
      );
      notifier.value = const LumaUiSnapshot(
        selectedBookId: 'pdf',
        format: 'EPUB',
      );
      await tester.pumpAndSettle();
      expect(reader, findsOneWidget);
      expect(
        tester
            .widget<Visibility>(
              find.byKey(const ValueKey('luma-reading-title-visibility')),
            )
            .visible,
        isTrue,
      );
    },
  );

  testWidgets('actual opening-book painter moves then unmounts on readiness', (
    tester,
  ) async {
    final notifier = ValueNotifier(const LumaUiSnapshot(loading: true));
    addTearDown(notifier.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: LumaShell(
          changes: notifier,
          read: () => notifier.value,
          actions: const LumaUiActions(),
          readerBuilder: (_, __) => const SizedBox.shrink(),
        ),
      ),
    );
    final mark = find.byKey(const ValueKey('luma-conversion-leaf-frame'));
    expect(mark, findsOneWidget);
    expect(tester.getSize(mark), const Size(36, 26));
    final first =
        tester.widget<CustomPaint>(mark).painter! as LumaConversionMarkPainter;
    await tester.pump(const Duration(milliseconds: 600));
    final mid =
        tester.widget<CustomPaint>(mark).painter! as LumaConversionMarkPainter;
    expect(mid.frame.scaleX, isNot(first.frame.scaleX));
    expect(mid.frame.scaleX, lessThan(0));
    notifier.value = const LumaUiSnapshot();
    await tester.pumpAndSettle();
    expect(mark, findsNothing);
  });

  testWidgets('reduced motion keeps leaf static without delaying readiness', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Center(child: LumaConversionMark(color: Colors.black)),
        ),
      ),
    );
    final mark = find.byKey(const ValueKey('luma-conversion-leaf-frame'));
    final first =
        tester.widget<CustomPaint>(mark).painter! as LumaConversionMarkPainter;
    await tester.pump(const Duration(milliseconds: 600));
    final late =
        tester.widget<CustomPaint>(mark).painter! as LumaConversionMarkPainter;
    expect(late.frame.scaleX, first.frame.scaleX);
    expect(late.frame.opacity, first.frame.opacity);
  });
}
