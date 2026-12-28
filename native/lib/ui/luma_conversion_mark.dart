import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

/// The original web's decorative book-leaf loading motion. The host owns
/// real conversion progress, cancellation and completion; this never starts
/// conversion, supplies progress, delays readiness, or manufactures pages.
@immutable
class LumaConversionMarkFrame {
  const LumaConversionMarkFrame(this.scaleX, this.opacity);
  final double scaleX, opacity;
}

const lumaConversionMarkDuration = Duration(milliseconds: 1220);
const _marks = [0.0, .12, .52, .83, 1.0];
const _scales = [1.0, 1.0, -.87, .88, 1.0];
const _alphas = [.20, .20, .45, .23, .20];

LumaConversionMarkFrame lumaConversionMarkFrame(double phase) {
  final p = phase.clamp(0, 1).toDouble();
  for (var i = 1; i < _marks.length; i++) {
    if (p <= _marks[i]) {
      // CSS animation-timing-function is applied per keyframe interval.
      final t = Curves.easeInOut.transform(
        (p - _marks[i - 1]) / (_marks[i] - _marks[i - 1]),
      );
      return LumaConversionMarkFrame(
        lerpDouble(_scales[i - 1], _scales[i], t)!,
        lerpDouble(_alphas[i - 1], _alphas[i], t)!,
      );
    }
  }
  return const LumaConversionMarkFrame(1, .20);
}

class LumaConversionMark extends StatefulWidget {
  const LumaConversionMark({super.key, required this.color});
  final Color color;
  @override
  State<LumaConversionMark> createState() => _LumaConversionMarkState();
}

class _LumaConversionMarkState extends State<LumaConversionMark>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: lumaConversionMarkDuration,
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (enabled) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (_, _) => CustomPaint(
          key: const ValueKey('luma-conversion-leaf-frame'),
          size: const Size(36, 26),
          painter: LumaConversionMarkPainter(
            color: widget.color,
            frame: lumaConversionMarkFrame(_controller.value),
          ),
        ),
      ),
    ),
  );
}

/// The exact geometry from the web's 36×26 SVG, painted in Flutter so there
/// is no extra WebView, image request, or separate animation asset.
class LumaConversionMarkPainter extends CustomPainter {
  const LumaConversionMarkPainter({required this.color, required this.frame});
  final Color color;
  final LumaConversionMarkFrame frame;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 36, size.height / 26);
    final cover = Path()
      ..moveTo(18, 6.6)
      ..cubicTo(14.3, 4, 9.3, 3.5, 3.5, 4.8)
      ..lineTo(3.5, 19.9)
      ..cubicTo(9.1, 18.8, 14.1, 19.4, 18, 22.1)
      ..cubicTo(21.9, 19.4, 26.9, 18.8, 32.5, 19.9)
      ..lineTo(32.5, 4.8)
      ..cubicTo(26.7, 3.5, 21.7, 4, 18, 6.6)
      ..close()
      ..moveTo(18, 6.6)
      ..lineTo(18, 22.1);
    canvas.drawPath(
      cover,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.45
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    final ruled = Path()
      ..moveTo(7.5, 9.1)
      ..cubicTo(10.1, 8.8, 12.3, 9.1, 14.3, 10.2)
      ..moveTo(7.5, 13.3)
      ..cubicTo(10.1, 13.0, 12.3, 13.3, 14.3, 14.4)
      ..moveTo(21.7, 10.2)
      ..cubicTo(23.7, 9.1, 26.1, 8.8, 28.5, 9.1)
      ..moveTo(21.7, 14.4)
      ..cubicTo(23.7, 13.3, 26.1, 13.0, 28.5, 13.3);
    canvas.drawPath(
      ruled,
      Paint()
        ..color = color.withValues(alpha: color.a * .45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..strokeCap = StrokeCap.round,
    );
    final leaf = Path()
      ..moveTo(18, 21.6)
      ..lineTo(18, 6.7)
      ..cubicTo(21.1, 4.3, 24.5, 3.2, 28.1, 3.5)
      ..lineTo(28.1, 18.6)
      ..cubicTo(24, 18.5, 20.7, 19.6, 18, 21.6)
      ..close();
    canvas.save();
    canvas.translate(18, 13);
    canvas.scale(frame.scaleX, 1);
    canvas.translate(-18, -13);
    canvas.drawPath(
      leaf,
      Paint()..color = color.withValues(alpha: color.a * frame.opacity),
    );
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant LumaConversionMarkPainter oldDelegate) =>
      color != oldDelegate.color ||
      frame.scaleX != oldDelegate.frame.scaleX ||
      frame.opacity != oldDelegate.frame.opacity;
}
