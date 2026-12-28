import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_book_reader_native/core/application_controller.dart';
import 'package:luma_book_reader_native/core/book.dart';
import 'package:luma_book_reader_native/platform/native_auth.dart';
import 'package:luma_book_reader_native/ui/luma_ui_contract.dart';
import 'native_account_sync_test.dart' show TestVault, OwnerServer;

class _CountingVault extends TestVault {
  int calls = 0;
  @override Future<String?> read() { calls++; return super.read(); }
  @override Future<void> write(String value) { calls++; return super.write(value); }
  @override Future<void> clear() { calls++; return super.clear(); }
}
class _CountingServer extends OwnerServer {
  int calls = 0;
  @override Future<Map<String,dynamic>> send(String path, {required String method, Map<String,dynamic>? body, Map<String,String>? query, String? token}) {
    calls++;
    throw const SocketException('synthetic offline-only');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('offline preview guest initializes and restores local EPUB/words without touching saved account credentials', () async {
    final root = await Directory.systemTemp.createTemp('luma-offline-restart-');
    final vault = _CountingVault()..select('synthetic-owner');
    final savedCredential = vault.value;
    final server = _CountingServer();
    NativeReaderController fresh() => NativeReaderController(root, enableAccount: false,
        auth: NativeAuthClient(vault: vault, transport: server, platform: 'android'));
    NativeReaderController? c;
    const cfi = 'epubcfi(/6/4!/4/2/1:0)';
    const ownerCfi = 'epubcfi(/6/2!/4/2/1:0)';
    try {
      c = fresh();
      await c.initialize();
      expect(c.account.scope, startsWith('guest:'));
      expect(c.account.transitioning || c.account.blocked, isFalse);
      expect(c.snapshot().accountView.state, LumaAccountState.localOnly);
      final words = await c.dictionary.lookup('serene');
      expect(words.first.hindi, contains('प्रशान्त'));
      await c.account.save(words.first);
      final b = await c.repository.importFile(XFile('test/fixtures/native_sample/original/little-window.epub'));
      await c.repository.linkGuestBookToOwner(b.id, 'synthetic-owner');
      await c.repository.savePosition(b.id, const ReaderPosition(representation: 'epub', cfi: ownerCfi), ownerId: 'synthetic-owner');
      await c.openBook(b.id);
      expect(c.session, isNotNull);
      await c.reportRendererPosition(c.session!, 'epub', const ReaderPosition(cfi: cfi, fraction: .75), true);
      expect(c.repository.books.single.position?.cfi, cfi);
      c.dispose();
      c = fresh();
      await c.initialize();
      expect(c.account.scope, startsWith('guest:'));
      expect(c.account.transitioning || c.account.blocked, isFalse);
      expect(c.snapshot().accountView.state, LumaAccountState.localOnly);
      expect(c.snapshot().books.single.id, b.id);
      expect(c.account.contains(words.first), isTrue);
      expect(c.account.saved.single.key, words.first.key);
      expect(c.repository.books.single.position?.cfi, cfi);
      await c.openBook(b.id);
      expect(c.session?.position.cfi, cfi);
      expect(c.repository.booksForOwner('synthetic-owner').single.position?.cfi, ownerCfi);
      expect((await sha256.bind(File(b.localPath).openRead()).first).toString(), b.id);
      expect(vault.calls, 0);
      expect(server.calls, 0);
      expect(vault.value, savedCredential);
    } finally {
      c?.dispose();
      await root.delete(recursive: true);
    }
  });
}
