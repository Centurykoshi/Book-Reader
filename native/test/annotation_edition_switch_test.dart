// Legacy PDF notes remain stored without switching out of the reading copy.
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:luma_book_reader_native/core/application_controller.dart';
import 'package:luma_book_reader_native/marks/local_marks.dart';
import 'package:luma_book_reader_native/platform/native_auth.dart';
import 'package:luma_book_reader_native/reader/converted_pdf_surface.dart';
import 'package:luma_book_reader_native/ui/luma_ui_contract.dart';
import 'native_account_sync_test.dart' show TestVault, OwnerServer, until;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final owner in [false, true]) {
    test(
      'legacy PDF note retains ${owner ? 'owner' : 'guest'} reading mode across books',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'luma-annotation-edition-switch-',
        );
        final vault = TestVault(), server = OwnerServer();
        if (owner) vault.select('synthetic-edition-owner');
        final controller = NativeReaderController(
          root,
          enableAccount: owner,
          auth: NativeAuthClient(
            vault: vault,
            transport: server,
            platform: 'windows',
          ),
        );
        try {
          await controller.initialize();
          if (owner)
            await until(
              () =>
                  controller.account.signedIn &&
                  !controller.account.transitioning,
            );
          final ownerId = owner ? controller.account.session!.ownerId : null;
          final first = await controller.repository.importFile(
            XFile('test/fixtures/native_sample/original/little-window.pdf'),
            ownerId: ownerId,
          );
          final second = await controller.repository.importFile(
            XFile('test/fixtures/reflow/prose.pdf'),
            ownerId: ownerId,
          );
          String rowId(String id) => owner ? 'local:$id' : id;
          await controller.openBook(rowId(first.id));
          final source = controller.session!;
          expect(controller.pdfMode, LumaPdfMode.automatic);
          expect(controller.activeVariant, nativePdfEpubVariant);
          await until(() => source.marks?.ready == true);
          final target = MarkTarget.parse('pdf', {
            'kind': 'pdf',
            'page': 1,
            'rects': [
              {'x': .15, 'y': .25, 'w': .1, 'h': .04},
            ],
          }, 'Synthetic Original note');
          await source.marks!.store.edit(
            target,
            note: 'Private original annotation',
          );
          await source.marks!.reload();
          final before = owner
              ? controller.account.appearance!.mode
              : (await controller.preferences.read())['pdfMode'];
          final sentBefore = server.sent
              .where((v) => v.contains(':appearance:'))
              .toList();
          final pending = controller.openMarkEdition(
            source,
            controller.account.scope,
            target,
          );
          expect(await pending, isFalse);
          expect(controller.session, same(source));
          expect(source.marks!.bookRows.any((m) => m.target.matches(target)), isTrue);
          expect(controller.snapshot().pdfMode, LumaPdfMode.automatic);
          expect(
            owner
                ? controller.account.appearance!.mode
                : (await controller.preferences.read())['pdfMode'],
            before,
          );
          expect(
            server.sent.where((v) => v.contains(':appearance:')).toList(),
            sentBefore,
          );
          await controller.openBook(rowId(second.id));
          expect(controller.book?.id, second.id);
          expect(controller.activeVariant, nativePdfEpubVariant);
          expect(controller.snapshot().pdfMode, LumaPdfMode.automatic);
          expect(
            owner
                ? controller.account.appearance!.mode
                : (await controller.preferences.read())['pdfMode'],
            before,
          );
        } finally {
          controller.dispose();
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await root.delete(recursive: true);
        }
      },
    );
  }
}
