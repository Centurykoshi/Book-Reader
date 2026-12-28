import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_book_reader_native/platform/native_window_chrome.dart';
import 'package:luma_book_reader_native/ui/luma_theme.dart';
import 'package:luma_book_reader_native/ui/luma_ui_contract.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('native caption exactly follows header with readable monochrome text', () {
    final appearances = [
      ...LumaAppearance.presets.values,
      const LumaAppearance(theme: LumaThemeId.custom, paper: Color(0xffc8d0dc)),
      const LumaAppearance(theme: LumaThemeId.custom, paper: Color(0xff1c2a42)),
    ];
    expect(nativeWindowCaptionColors(appearances[5]), (caption: 0xccd4df, text: 0));
    for (final a in appearances) {
      final p = nativeWindowCaptionColors(a);
      final bg = Color(0xff000000 | p.caption);
      final fg = Color(0xff000000 | p.text);
      // Native DWM receives 8-bit COLORREF channels, not Flutter's float Color.
      expect(bg.toARGB32(), LumaPalette.fromAppearance(a).footer.toARGB32());
      expect(p.text, anyOf(0, 0xffffff));
      expect(lumaContrast(bg, fg), greaterThanOrEqualTo(4.5));
    }
  });

  test('only changed chrome colors reach the device-local channel', () async {
    const channel = MethodChannel('luma-test/window-chrome');
    final calls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return false; // Unsupported DWM attrs must still be harmless.
    });
    try {
      final device = NativeWindowChrome(channel: channel);
      const light = LumaAppearance();
      await device.apply(light);
      await device.apply(light.copyWith(fontSize: 27));
      await device.apply(LumaAppearance.presets[LumaThemeId.dark]!);
      expect(calls.length, 2);
      expect(calls.every((c) => c.method == 'applyCaption'), true);
      expect((calls.first.arguments as Map).keys.toSet(), {'caption', 'text'});
      expect(calls.first.arguments, {'caption': 0xf8faf6, 'text': 0});
      expect(calls.last.arguments, {'caption': 0x202a31, 'text': 0xffffff});
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });
}
