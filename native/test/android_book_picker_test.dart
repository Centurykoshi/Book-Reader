import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_book_reader_native/platform/android_book_picker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('art.luma.reader/bookPicker');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('Android picker returns a path; release only passes the cache path back', () async {
    const path =
        '/data/user/0/com.centurykoshi.lumareader/cache/luma-imports/11111111-1111-1111-1111-111111111111/Reading.epub';
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'pick') return path;
      if (call.method == 'release') return true;
      throw MissingPluginException();
    });
    final picked = await selectAndroidBook();
    expect(picked!.path, path);
    expect(picked.name, 'Reading.epub');
    await releaseAndroidPick(picked);
    expect(calls.map((c) => c.method).toList(), ['pick', 'release']);
    expect(calls[1].arguments, {'path': path});
  });
  test('user cancellation does not create a book', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    expect(await selectAndroidBook(), isNull);
  });
  test('native error is explicit', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'BOOK_IMPORT_FAILED'),
    );
    await expectLater(selectAndroidBook(), throwsA(isA<PlatformException>()));
  });
}
