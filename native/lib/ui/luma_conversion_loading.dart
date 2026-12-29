import 'package:flutter/material.dart';

import 'luma_conversion_mark.dart';

/// Presentation of the converter's own status. No timer, callback, synthetic
/// progress or conversion lifecycle lives here; the host alone controls when
/// this widget enters/leaves and which cancellation action is available.
class LumaConversionLoading extends StatelessWidget {
  const LumaConversionLoading({
    super.key,
    required this.paper,
    required this.ink,
    required this.status,
    required this.progress,
    required this.onCancel,
  });
  final Color paper, ink;
  final String status;
  final double? progress;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: paper,
    child: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LumaConversionMark(color: ink),
              const SizedBox(height: 13),
              Semantics(
                liveRegion: true,
                child: Text(
                  status,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: ink, fontWeight: FontWeight.w600),
                ),
              ),
              // Preserve the existing converter's reported phase progress;
              // don't invent progress or display a second indeterminate spinner.
              if (progress != null) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: 180,
                  child: LinearProgressIndicator(
                    value: progress,
                    color: ink.withValues(alpha: .70),
                    backgroundColor: ink.withValues(alpha: .12),
                    minHeight: 2,
                    semanticsLabel: 'Conversion progress',
                  ),
                ),
              ],
              const SizedBox(height: 10),
              TextButton(
                onPressed: onCancel,
                style: TextButton.styleFrom(foregroundColor: ink),
                child: const Text('Return to library'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
