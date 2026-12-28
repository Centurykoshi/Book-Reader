import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/reader/epub_surface.dart';

class _PlatformController extends PlatformInAppWebViewController {
  _PlatformController(int id)
    : super.implementation(
        PlatformInAppWebViewControllerCreationParams(id: id),
      );
}

void main() {
  test('Windows load-stop and created wrappers can be different objects', () {
    final platform = _PlatformController(11);
    final created = InAppWebViewController.fromPlatform(platform: platform);
    final loadStop = InAppWebViewController.fromPlatform(platform: platform);
    expect(identical(created, loadStop), isFalse);
    expect(created == loadStop, isFalse);
    expect(sameNativeEpubController(loadStop, created), isTrue);
    expect(sameNativeEpubController(created, created), isTrue);
  });

  test('stale controller with same reused view id is still rejected', () {
    final created = InAppWebViewController.fromPlatform(
      platform: _PlatformController(11),
    );
    final stale = InAppWebViewController.fromPlatform(
      platform: _PlatformController(11),
    );
    final other = InAppWebViewController.fromPlatform(
      platform: _PlatformController(12),
    );
    expect(sameNativeEpubController(stale, created), isFalse);
    expect(sameNativeEpubController(other, created), isFalse);
    expect(sameNativeEpubController(stale, null), isFalse);
  });
}
