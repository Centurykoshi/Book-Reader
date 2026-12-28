import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/ui/luma_shell.dart';

const contentKey = ValueKey('reader-test-content');
const previewKey = ValueKey('luma-reader-position');
const sliderKey = ValueKey('luma-page-preview-slider');
const nextKey = ValueKey('luma-reader-next');
const editKey = ValueKey('reader-test-editor');
const fixtureBooks = [LumaBookTile(id: 'book', title: 'A synthetic book', format: 'EPUB')];

class Harness extends ValueNotifier<LumaUiSnapshot> {
  Harness({bool open = true, this.rtl = false, this.original = false})
      : super(const LumaUiSnapshot()) {
    page = 2;
    value = open ? snapshot() : const LumaUiSnapshot(books: fixtureBooks);
  }
  final bool rtl, original;
  final readerScope = Object();
  final webViewFocus = FocusNode(debugLabel: 'Windows texture child');
  final editorFocus = FocusNode(debugLabel: 'Test editor');
  final editor = TextEditingController(text: 'text');
  final navigator = GlobalKey<NavigatorState>();
  final calls = <String>[];
  final previewCalls = <int>[];
  int page = 2;
  bool selected = false, ready = true;

  LumaUiSnapshot snapshot() => LumaUiSnapshot(
    books: fixtureBooks,
    selectedBookId: 'book',
    title: 'A synthetic book',
    readerScope: readerScope,
    format: original ? 'PDF' : 'EPUB',
    originalPdfPage: original ? page : null,
    originalPdfPageCount: original ? 4 : null,
    positionLabel: 'Page $page',
    canPrev: ready && page > 1,
    canNext: ready && page < 4,
    hasReaderSelection: selected,
    preparingReadingCopy: !ready,
    capabilities: const LumaUiCapabilities(seek: true, dictionary: true),
    epubLocation: original ? null : LumaEpubLocation(
      page: page, total: 4, ready: 4, sourcePages: true, fraction: page / 4,
    ),
  );

  void turn(int delta) {
    calls.add(delta > 0 ? 'next' : 'previous');
    page += delta;
    value = snapshot();
  }

  Widget app() => MaterialApp(
    navigatorKey: navigator,
    builder: (_, child) => Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr, child: child!,
    ),
    home: LumaShell(
      changes: this,
      read: () => value,
      actions: LumaUiActions(
        openBook: (_) async => value = snapshot(),
        previous: () => turn(-1),
        next: () => turn(1),
        previewEpub: (n) async {
          previewCalls.add(n);
          return LumaPagePreview(title: 'Preview $n', lines: ['Actual detached text $n']);
        },
        gotoEpub: (n) async {
          calls.add('go $n');
          page = n;
          value = snapshot();
          return true;
        },
        dictionary: () => showDialog<void>(
          context: navigator.currentContext!,
          builder: (_) => const AlertDialog(
            title: Text('Dictionary'),
            content: TextField(autofocus: true, key: ValueKey('dialog-editor')),
          ),
        ),
      ),
      readerBuilder: (_, state) => Column(
        children: [
          Expanded(
            child: Focus(
              // Shape of the pinned Windows texture-mounted WebView Focus.
              focusNode: webViewFocus,
              child: GestureDetector(
                key: contentKey,
                behavior: HitTestBehavior.opaque,
                onTap: webViewFocus.requestFocus,
                child: Center(child: Text('Rendered page $page')),
              ),
            ),
          ),
          SizedBox(height: 46, child: TextField(
            key: editKey, focusNode: editorFocus, controller: editor,
          )),
        ],
      ),
    ),
  );
  @override
  void dispose() {
    webViewFocus.dispose();
    editorFocus.dispose();
    editor.dispose();
    super.dispose();
  }
}

Future<void> mount(WidgetTester t, Harness h) async {
  t.view.physicalSize = const Size(1028, 681);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(h.dispose);
  await t.pumpWidget(h.app());
  await t.pumpAndSettle();
}

// Flutter testWidgets tears its official platform variant down in the
// test-body finally block, before binding.postTest verifies debug globals.
// The ordinary package-level tearDown ran too late for that invariant.
void windowsWidgetTest(String description, WidgetTesterCallback callback) {
  testWidgets(description, callback,
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );
}

void main() {
  windowsWidgetTest('Windows reader opens with arrow focus and real nested texture Focus bubbles once', (t) async {
    final h = Harness();
    await mount(t,h);
    // No click into book required after ready.
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(h.calls, ['next']);
    expect(find.text('Rendered page 3'), findsOneWidget);
    await t.tap(find.byKey(contentKey));
    await t.pumpAndSettle();
    expect(h.webViewFocus.hasFocus, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pumpAndSettle();
    expect(h.calls, ['next','previous']);
    expect(find.text('Rendered page 2'), findsOneWidget);
    await t.tap(find.byKey(nextKey));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pumpAndSettle();
    expect(h.calls, ['next','previous','next','previous']);
  });

  windowsWidgetTest('Windows original PDF uses the same guarded actions and no held/modifier/boundary duplicate', (t) async {
    final h = Harness(original: true);
    await mount(t,h);
    await t.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(h.calls, ['next']);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(h.calls,['next']);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(h.calls,['next','next']);
    expect(h.page,4);
  });

  windowsWidgetTest('Windows selected reader text, input and dictionary do not turn pages', (t) async {
    final h = Harness();
    await mount(t,h);
    h.selected = true;
    h.value = h.snapshot();
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(h.calls,isEmpty);
    h.selected = false;
    h.value = h.snapshot();
    await t.pumpAndSettle();
    await t.tap(find.byKey(editKey));
    await t.pumpAndSettle();
    expect(h.editorFocus.hasFocus,isTrue);
    h.editor.selection = const TextSelection.collapsed(offset:2);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pumpAndSettle();
    expect(h.editor.selection.baseOffset,1);
    expect(h.calls,isEmpty);
    await t.tap(find.text('Dictionary').first);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('dialog-editor')),findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(h.calls,isEmpty);
    h.navigator.currentState!.pop();
    await t.pumpAndSettle();
    await t.tap(find.byKey(contentKey));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(h.calls,['next']);
  });

  windowsWidgetTest('preview slider arrows change draft only, closing restores actual reader key path', (t) async {
    final h = Harness();
    await mount(t,h);
    await t.tap(find.byKey(previewKey));
    await t.pump(const Duration(milliseconds:100));
    await t.pumpAndSettle();
    final slider = t.widget<Slider>(find.byKey(sliderKey));
    expect(slider.value,2);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump(const Duration(milliseconds:100));
    await t.pumpAndSettle();
    expect(t.widget<Slider>(find.byKey(sliderKey)).value,3);
    expect(h.calls,isEmpty);
    expect(h.page,2);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(h.calls,['next']);
  });

  windowsWidgetTest('book opened from shelf restores focus; non-Windows does not add a duplicate route', (t) async {
    final h = Harness(open:false);
    await mount(t,h);
    await t.tap(find.text('A synthetic book').hitTestable());
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(h.calls,['next']);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await t.pumpWidget(h.app());
    await t.pumpAndSettle();
    await t.tap(find.byKey(contentKey));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(h.calls,['next']);
  });

  windowsWidgetTest('RTL shell maps physical arrows to corresponding logical footer turns', (t) async {
    final h = Harness(rtl:true);
    await mount(t,h);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(h.calls,['next','previous']);
  });
}
