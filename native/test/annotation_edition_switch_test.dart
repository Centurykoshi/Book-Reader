// Controller-only synthetic proof, not a physical PDF/EPUB gesture test.
// Actual local PDF bytes and marks are used; navigation is injected solely to
// assert the exact edition target and that the view does not change defaults.
import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:luma_book_reader_native/core/application_controller.dart';
import 'package:luma_book_reader_native/core/reader_session.dart';
import 'package:luma_book_reader_native/marks/local_marks.dart';
import 'package:luma_book_reader_native/platform/native_auth.dart';
import 'package:luma_book_reader_native/reader/converted_pdf_surface.dart';
import 'package:luma_book_reader_native/ui/luma_ui_contract.dart';
import 'native_account_sync_test.dart' show TestVault, OwnerServer, until;

class _Navigation implements ReaderNavigation {
  @override
  Future<void> previous() async {}
  @override
  Future<void> next() async {}
  @override
  Future<void> seek(double fraction) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final owner in [false, true]) {
    test(
      'annotation edition switch preserves ${owner ? 'owner' : 'guest'} PDF default and future book',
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
          await until(() => !identical(controller.session, source));
          final opened = controller.session!;
          expect(opened.book.id, first.id);
          expect(opened.marks!.variant, 'pdf');
          await until(() => opened.marks!.ready);
          bool revealed = false;
          opened.marks!.reveal = (saved) async {
            expect(saved.variant, 'pdf');
            expect(saved.anchor['kind'], 'pdf');
            expect(saved.anchor['page'], 1);
            expect(saved.anchor.containsKey('cfi'), false);
            revealed = true;
            return true;
          };
          opened.attach(_Navigation());
          expect(await pending, isTrue);
          expect(revealed, isTrue);
          expect(controller.pdfMode, LumaPdfMode.automatic);
          expect(controller.snapshot().pdfMode, LumaPdfMode.original);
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
          // Explicit manual choice of the prior default works even while a
          // temporary Original reader is active.
          controller.setPdfMode(LumaPdfMode.automatic);
          expect(controller.activeVariant, nativePdfEpubVariant);
          expect(controller.snapshot().pdfMode, LumaPdfMode.automatic);
          final again = controller.session!;
          await until(() => again.marks?.ready == true);
          final next = controller.openMarkEdition(
            again,
            controller.account.scope,
            target,
          );
          await until(() => !identical(controller.session, again));
          final temporary = controller.session!;
          await until(() => temporary.marks!.ready);
          temporary.marks!.reveal = (_) async => true;
          temporary.attach(_Navigation());
          expect(await next, isTrue);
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
