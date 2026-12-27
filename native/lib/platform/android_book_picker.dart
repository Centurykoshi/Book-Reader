import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

/// Android's document provider data is copied natively in bounded chunks.
/// The Flutter file_selector Android backend otherwise eagerly returns bytes.
const _androidPicker = MethodChannel('art.luma.reader/bookPicker');

Future<XFile?> selectAndroidBook() async {
  final path = await _androidPicker.invokeMethod<String>('pick');
  if (path == null) return null;
  return XFile(path);
}

/// Only deletes temporary files created by the Android picker, never originals.
Future<void> releaseAndroidPick(XFile book) async {
  // Failure to delete cache is not a failed import: startup and Android reclaim it.
  try {
    await _androidPicker.invokeMethod<bool>('release', {'path': book.path});
  } on PlatformException {
    // Avoid exposing provider paths or turning a successful import into failure.
  } on MissingPluginException {
    // Unit tests and non-Android hosts may not register an Android channel.
  }
}
