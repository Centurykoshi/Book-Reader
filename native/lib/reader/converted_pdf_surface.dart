import 'dart:io';

import 'package:flutter/material.dart';

import '../core/appearance.dart';
import '../core/book.dart';
import '../core/reader_session.dart';
import 'epub_surface.dart';

/// Exact existing web conversion revision: src/pdf-reimport.ts and
/// src/shelf-sync.ts. Only actual output from that converter can use this
/// shared representation. The raw PDF identity is never changed.
const nativePdfEpubRevision = 'prose-dialogue-v3';
const nativePdfEpubVariant = 'reflow-prose-dialogue-v3';

ReaderPosition convertedPdfPosition(
  ReaderPosition? position, {
  required bool sameRevision,
}) => ReaderPosition(
  fraction: position?.fraction ?? 0,
  cfi: sameRevision ? position?.cfi : null,
  chapter: sameRevision ? position?.chapter : null,
);

/// Renderer-only adapter: the raw PDF remains the library/session identity.
/// The converter provides a separately verified EPUB file in app-private
/// cache. Only the file bytes enter the trusted Foliate renderer; neither
/// the original source path nor the cache path is exposed to book content.
class NativeConvertedPdfSurface extends StatelessWidget {
  final NativeBook book;
  final File epubFile;
  final int epubBytes;
  final String sourceId, revision;
  final ReaderAppearance appearance;
  final ReaderSession session;
  final ReaderPosition? initialPosition;
  final EpubPositionSink onPosition;
  final void Function(String text, String? cfi)? onSelection;

  const NativeConvertedPdfSurface({
    super.key,
    required this.book,
    required this.epubFile,
    required this.epubBytes,
    required this.sourceId,
    required this.revision,
    required this.appearance,
    required this.session,
    required this.initialPosition,
    required this.onPosition,
    this.onSelection,
  });

  @override
  Widget build(BuildContext context) {
    final source = DerivedEpubSource(
      sourceId: sourceId,
      revision: revision,
      file: epubFile,
      bytes: epubBytes,
    );
    if (revision != nativePdfEpubRevision ||
        !source.matchesRawPdf(book, session.book)) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'The converted edition does not match this original PDF. Reopen the original or rebuild the reading edition.',
            textAlign: TextAlign.center,
            style: TextStyle(color: appearance.foreground),
          ),
        ),
      );
    }
    return NativeEpubSurface(
      book: book,
      session: session,
      appearance: appearance,
      derivedSource: source,
      // Caller provides a CFI only for the exact conversion revision.
      // A cross-edition restore is always portable fraction, never a PDF page
      // or a CFI from another edition.
      initialPosition: initialPosition == null
          ? convertedPdfPosition(session.position, sameRevision: false)
          : convertedPdfPosition(initialPosition, sameRevision: true),
      onPosition: (position, userMoved) => onPosition(
        convertedPdfPosition(position, sameRevision: true),
        userMoved,
      ),
      onSelection: onSelection,
    );
  }
}
