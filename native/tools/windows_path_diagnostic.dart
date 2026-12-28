// Isolated synthetic Windows filesystem probe, no user files or configuration.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

void report(int length, String stage, bool ok, [Object? error]) {
  final code = error is FileSystemException ? error.osError?.errorCode : null;
  print(jsonEncode({
    'length': length,
    'stage': stage,
    'ok': ok,
    if (!ok) 'errorClass': error is FileSystemException ? 'filesystem' : 'other',
    if (code != null && code >= 0 && code <= 65535) 'osErrorCode': code,
  }));
}

Future<bool> attempt(int length, String stage, Future<void> Function() f) async {
  try {
    await f();
    report(length, stage, true);
    return true;
  } catch (e) {
    report(length, stage, false, e);
    return false;
  }
}

Future<Directory> target(Directory root, int length) async {
  var dir = root;
  while (dir.path.length < length) {
    final remaining = length - dir.path.length - 1;
    if (remaining < 1) throw const FormatException('Target length');
    final n = remaining == 49 ? 47 : min(remaining, 48);
    dir = Directory('${dir.path}\\${List.filled(n, 'x').join()}');
    // Intentionally create with the same nonrecursive call as production.
    await dir.create();
  }
  if (dir.path.length != length) throw const FormatException('Target length');
  return dir;
}

Future<void> probe(int length) async {
  final root = await Directory.systemTemp.createTemp('luma-v6-path-probe-');
  Directory? cache;
  RandomAccessFile? lock;
  try {
    if (!await attempt(length, 'create-cache', () async {
      cache = await target(root, length);
    })) return;
    final current = cache!;
    final lockFile = File('${current.path}\\conversion.lock');
    if (await attempt(length, 'open-append-lock-file', () async {
      lock = await lockFile.open(mode: FileMode.append);
    })) {
      await attempt(length, 'exclusive-lock', () async {
        await lock!.lock(FileLock.exclusive);
      });
    }
    await attempt(length, 'directory-list-raw', () async {
      await current.list(followLinks: false).toList();
    });
    await attempt(length, 'directory-list-sync-raw', () async {
      current.listSync(followLinks: false);
    });
    await attempt(length, 'directory-list-extended', () async {
      await Directory(r'\\?\' + current.absolute.path).list(followLinks: false).toList();
    });
    Directory? stage;
    if (await attempt(length, 'create-temp-stage', () async {
      stage = await current.createTemp('.stage-');
    })) {
      await attempt(length, 'rename-temp-generation', () async {
        await stage!.rename(current.path + Platform.pathSeparator + 'g-' + List.filled(32, 'b').join());
      });
    }
    await attempt(length, 'create-temp-stage-extended', () async {
      await Directory(r'\\?\' + current.absolute.path).createTemp('.stage-');
    });
    await attempt(length, 'immutable-generation-write-read', () async {
      final gen = Directory('${current.path}\\g-${List.filled(32, 'a').join()}');
      await gen.create();
      final file = File('${gen.path}\\book.epub');
      await file.writeAsBytes([1, 2, 3], flush: true);
      final readback = await file.readAsBytes();
      if (readback.length != 3 || readback[0] != 1 || readback[1] != 2 || readback[2] != 3) throw const FormatException('Wrong contents');
    });
  } finally {
    try { await lock?.unlock(); } catch (_) {}
    try { await lock?.close(); } catch (_) {}
    try { await root.delete(recursive: true); }
    catch (_) {
      // Only our synthetic temporary directory; hosted runner is disposable.
      try { await Directory(r'\\?\' + root.absolute.path).delete(recursive: true); } catch (_) {}
    }
  }
}

Future<void> main() async {
  if (!Platform.isWindows || Platform.environment['GITHUB_ACTIONS'] != 'true') {
    throw StateError('Hosted Windows-only probe');
  }
  for (final length in [200, 250, 257, 258, 263]) {
    await probe(length);
  }
}
