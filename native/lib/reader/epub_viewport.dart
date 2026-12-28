import 'dart:math' as math;

import '../core/appearance.dart';

/// Keep the web's real default two-page measure on wide Windows derived
/// reading copies, without changing any saved appearance preference.
/// A bounded actual native view (not a CSS mask) avoids copying blank paper.
class NativeEpubViewport {
  const NativeEpubViewport(this.width, this.wideDefault);
  final double width;
  final bool wideDefault;

  static const double wideThreshold = 1280;
  static const double maxDefaultSpread = 1500;

  factory NativeEpubViewport.resolve({
    required double available,
    required bool windows,
    required bool verifiedDerivedReflow,
    required ReaderAppearance appearance,
  }) {
    final wideDefault =
        available.isFinite &&
        available >= wideThreshold &&
        windows &&
        verifiedDerivedReflow &&
        appearance.theme != 'custom' &&
        appearance.measure == 68 &&
        appearance.margin == null;
    return NativeEpubViewport(
      wideDefault ? math.min(available, maxDefaultSpread) : available,
      wideDefault,
    );
  }
}

/// A completed receipt is quiet only once the same final generation has
/// truly painted. Never hide a newer ready-copy action or real error.
bool redundantFinalConversionStatus({
  required bool displayFinal,
  required bool sameGeneration,
  required bool readerReady,
  required bool converting,
  required bool paused,
  required bool readerFailed,
  required bool unaccepted,
  required int? total,
  required String status,
}) =>
    displayFinal &&
    sameGeneration &&
    readerReady &&
    !converting &&
    !paused &&
    !readerFailed &&
    !unaccepted &&
    total != null &&
    total > 0 &&
    status == 'All ${total} source pages are ready.';
