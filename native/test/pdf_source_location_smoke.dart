import '../lib/renderers/pdf_source_location.dart';

void require(bool b, String message) {
  if (!b) throw StateError(message);
}

void main() {
  final middle = resolvePdfSourceLocation(count: 10, fraction: .56);
  require(
    middle.page == 6 && (middle.offset - .6).abs() < 1e-8,
    'portable fractional anchor',
  );
  final exact = resolvePdfSourceLocation(
    count: 10,
    page: 3,
    pageOffset: .4,
    fraction: .9,
  );
  require(
    exact.page == 3 && exact.offset == .4,
    'exact source page overrides unrelated fraction',
  );
  final last = resolvePdfSourceLocation(count: 10, fraction: 1);
  require(last.page == 10 && last.offset == 1, 'final page clamp');
  final first = resolvePdfSourceLocation(count: 10, fraction: double.nan);
  require(first.page == 1 && first.offset == 0, 'invalid fraction');
  print(
    'PDF source position: exact, portable, final and malformed anchors passed',
  );
}
