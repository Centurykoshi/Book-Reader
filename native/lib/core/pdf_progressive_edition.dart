/// Explicit immutable PDF-derived edition identity. Never infer an edition
/// from another revision's CFI or a cache directory without its receipt.
enum PdfProgressiveEdition {
  v6(
    'english-scan-v6',
    'derived-pdf-v6',
    'assets/pdf_conversion_v6/converter-v6.html',
    false,
    false,
  ),
  v7(
    'english-scan-v7',
    'derived-pdf-v7',
    'assets/pdf_conversion_v7/converter-v7.html',
    true,
    false,
  ),
  hybrid1(
    'english-scan-v6-hybrid1',
    'derived-pdf-v6-hybrid1',
    'assets/pdf_conversion_hybrid1/converter-hybrid1.html',
    true,
    true,
  );

  final String revision, cacheDirectory, asset;
  final bool requiresRevisionEnvelope, allowsInlineArtwork;
  const PdfProgressiveEdition(
    this.revision,
    this.cacheDirectory,
    this.asset,
    this.requiresRevisionEnvelope,
    this.allowsInlineArtwork,
  );
  String get variant => 'reflow-$revision';
  static PdfProgressiveEdition? fromVariant(String? value) {
    for (final edition in values) {
      if (edition.variant == value) return edition;
    }
    return null;
  }

  static PdfProgressiveEdition? fromRevision(String? value) {
    for (final edition in values) {
      if (edition.revision == value) return edition;
    }
    return null;
  }
}

const useScanV7 = bool.fromEnvironment('LUMA_PDF_V7_PREVIEW');
const pdfV6Revision = useScanV7 ? 'english-scan-v7' : 'english-scan-v6';
const defaultPdfProgressiveEdition = useScanV7
    ? PdfProgressiveEdition.v7
    : PdfProgressiveEdition.v6;
const nativePdfV6PreviewEnabled = bool.fromEnvironment('LUMA_PDF_V6_PREVIEW');

/// Bundled but never activated in the current V6 release. A separately
/// verified build must explicitly enable this option. Existing validated
/// V6/V3 copies stay intact; only fresh or explicitly selected books may
/// use hybrid1.
const nativePdfHybrid1Enabled =
    nativePdfV6PreviewEnabled &&
    !useScanV7 &&
    bool.fromEnvironment('LUMA_PDF_HYBRID1_ENABLED');

PdfProgressiveEdition? enabledPdfProgressiveEdition(String? variant) {
  if (!nativePdfV6PreviewEnabled) return null;
  final edition = PdfProgressiveEdition.fromVariant(variant);
  if (edition == defaultPdfProgressiveEdition ||
      nativePdfHybrid1Enabled && edition == PdfProgressiveEdition.hybrid1) {
    return edition;
  }
  return null;
}
