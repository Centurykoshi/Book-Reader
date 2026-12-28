import 'package:flutter/services.dart';

import '../ui/luma_theme.dart';
import '../ui/luma_ui_contract.dart';

/// Match the real native reader header; use the more readable monochrome
/// caption text, letting Windows retain its standard system caption controls.
({int caption, int text}) nativeWindowCaptionColors(LumaAppearance appearance) {
  final color = LumaPalette.fromAppearance(appearance).footer;
  return (
    caption: color.toARGB32() & 0xffffff,
    text: lumaBestText(color).toARGB32() & 0xffffff,
  );
}

/// Windows runner method channel; no persistent or synchronized values.
/// A missing/unsupported native implementation must never block the reader.
class NativeWindowChrome {
  final MethodChannel channel;
  NativeWindowChrome({
    this.channel = const MethodChannel('art.luma.reader/windowChrome'),
  });
  ({int caption, int text})? _last;

  Future<void> apply(LumaAppearance appearance) async {
    final palette = nativeWindowCaptionColors(appearance);
    if (palette == _last) return;
    _last = palette;
    try {
      await channel.invokeMethod<bool>('applyCaption', {
        'caption': palette.caption,
        'text': palette.text,
      });
    } on MissingPluginException {
      if (_last == palette) _last = null;
      // Older or development runner: keep its native system title bar.
    } on PlatformException {
      // An unsupported DWM attribute must not affect application operation.
    }
  }
}
