/// Exact source page wins, otherwise transfer a portable fraction from a
/// different representation (web conversion revision, native PDF mode).
({int page, double offset}) resolvePdfSourceLocation({
  required int count,
  int? page,
  double? pageOffset,
  required double fraction,
}) {
  if (count < 1) return (page: 1, offset: 0);
  if (page != null) {
    return (
      page: page.clamp(1, count).toInt(),
      offset: pageOffset != null && pageOffset.isFinite
          ? pageOffset.clamp(0, 1).toDouble()
          : 0,
    );
  }
  final scaled = (fraction.isFinite ? fraction.clamp(0, 1) : 0) * count;
  final n = (scaled.floor() + 1).clamp(1, count).toInt();
  return (page: n, offset: (scaled - n + 1).clamp(0, 1).toDouble());
}
