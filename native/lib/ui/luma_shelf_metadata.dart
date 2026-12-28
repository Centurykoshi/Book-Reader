/// Original web reader size display: rounded KB (at least 1 for a real
/// positive-size book), and MB to one decimal from the 1 MiB threshold.
/// Unknown/invalid byte counts are omitted rather than presenting a fake size.
String lumaShortBookBytes(int bytes) {
  if (bytes <= 0) return '';
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  final kb = (bytes / 1024).round();
  return '${kb < 1 ? 1 : kb} KB';
}

/// Search the original display filename + format, as on web, while retaining
/// native title/author/format search for metadata that differs from the name.
/// Nothing here changes the fingerprint, stored filename or account shelf ID.
bool lumaShelfMatches({
  required String query,
  required String fileName,
  required String title,
  required String author,
  required String format,
}) {
  final q = query.trim().toLowerCase();
  return q.isEmpty ||
      '$fileName $format'.toLowerCase().contains(q) ||
      '$title $author $format'.toLowerCase().contains(q);
}
