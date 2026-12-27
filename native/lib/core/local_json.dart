import 'dart:convert';
import 'dart:io';

/// Atomic local JSON preference and vocabulary persistence.
class LocalJson {
  final File file;
  LocalJson(this.file);
  Future<void> _tail = Future.value();
  File get backup => File('${file.path}.previous');
  Future<Map<String, dynamic>> read() async {
    await _tail;
    for (final f in [file, backup]) {
      if (!await f.exists()) continue;
      try {
        final value = jsonDecode(await f.readAsString());
        if (value is Map) {
          if (f.path == backup.path) {
            if (await file.exists()) {
              await file.rename(
                '${file.path}.corrupt-${DateTime.now().microsecondsSinceEpoch}',
              );
            }
            await backup.copy(file.path);
          }
          return Map<String, dynamic>.from(value);
        }
      } catch (_) {}
    }
    if (await file.exists() || await backup.exists())
      throw FormatException('Local settings are damaged.');
    return {};
  }

  Future<void> write(Map<String, dynamic> value) {
    final task = _tail.then((_) async {
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.new');
      await tmp.writeAsString(jsonEncode(value), flush: true);
      if (await file.exists()) {
        if (await backup.exists()) await backup.delete();
        await file.rename(backup.path);
      }
      try {
        await tmp.rename(file.path);
      } catch (_) {
        if (await backup.exists() && !await file.exists())
          await backup.copy(file.path);
        rethrow;
      }
    });
    _tail = task.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return task;
  }
}
