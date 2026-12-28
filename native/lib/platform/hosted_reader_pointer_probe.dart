import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../core/book.dart';
import 'hosted_paper_reader_probe.dart';

const _syntheticRaw =
    '80f57df4337640c7705e10c6bd77b570939e0064d437f31b68a141a58f60adff';
int _probePointer = 7000;

const _hostedControlKeys = {
  'luma-reader-next',
  'luma-reader-previous',
  'luma-reader-position',
  'luma-page-preview-slider',
  'luma-page-preview-ready',
  'luma-page-preview-go',
  'luma-conversion-leaf-frame',
};

const _hybridRaw =
    'b6ff3605fac0fcf4888a723f482aacf8e381cb5726c12084d796527835d83df4';
const _hybridTapKeys = {
  'luma-highlight-color',
  'luma-highlight-color-pink',
  'luma-inline-dictionary-save',
  'luma-inline-dictionary-more',
  'luma-inline-dictionary-close',
  'luma-selection-highlight',
};
const _hybridReadKeys = {
  ..._hybridTapKeys,
  'luma-inline-dictionary-card',
  'luma-inline-dictionary-heading',
  'luma-inline-dictionary-meaning',
  'luma-selection-actions',
};

bool _allowedHybrid(String key, NativeBook book, bool Function() current) =>
    Platform.isWindows &&
    Platform.environment['GITHUB_ACTIONS'] == 'true' &&
    Platform.environment['LUMA_NATIVE_PDF_HYBRID1_SMOKE'] == _hybridRaw &&
    book.id == _hybridRaw &&
    book.bytes == 161869 &&
    _hybridReadKeys.contains(key) &&
    current();

bool _allowedPaper(String key, NativeBook book, bool Function() current) =>
    HostedPaperReaderProbe.allowedBook(book) &&
    const {
      'luma-appearance-quick', 'luma-appearance-quick-close',
      'luma-appearance-theme-dark', 'luma-appearance-theme-light',
      'luma-paper-turn-classic',
      'luma-paper-turn-smooth', 'luma-reader-next', 'luma-reader-previous',
    }.contains(key) &&
    current();

bool _allowed(String key, NativeBook book, bool Function() current) =>
    Platform.isWindows &&
    Platform.environment['GITHUB_ACTIONS'] == 'true' &&
    Platform.environment['LUMA_NATIVE_PDF_V6_SMOKE'] == _syntheticRaw &&
    book.id == _syntheticRaw &&
    book.bytes == 20704 &&
    _hostedControlKeys.contains(key) &&
    current();

Element? _visibleControl(String key) {
  final matches = <Element>[];
  var visits = 0;
  void find(Element element) {
    if (++visits > 12000) return;
    if (element.widget.key == ValueKey<String>(key)) matches.add(element);
    element.visitChildElements(find);
  }

  final root = WidgetsBinding.instance.rootElement;
  if (root != null) find(root);
  if (matches.length != 1) return null;
  final element = matches.single;
  final box = element.findRenderObject();
  if (box is! RenderBox ||
      !box.attached ||
      !box.hasSize ||
      box.size.width <= 0 ||
      box.size.height <= 0)
    return null;
  final point = box.localToGlobal(box.size.center(Offset.zero));
  final view = View.of(element);
  final size = view.physicalSize / view.devicePixelRatio;
  return point.dx.isFinite &&
          point.dy.isFinite &&
          (Offset.zero & size).contains(point)
      ? element
      : null;
}

/// Read the actual mounted synthetic test widget (e.g. slider draft) without
/// invoking callbacks or changing application state.
Future<Widget?> findHostedReaderControl(
  String key, {
  required NativeBook book,
  required bool Function() current,
  bool Function(Widget)? accept,
}) async {
  if (!_allowed(key, book, current) && !_allowedHybrid(key, book, current)) {
    return null;
  }
  for (var attempt = 0; attempt < 50 && current(); attempt++) {
    await WidgetsBinding.instance.endOfFrame;
    if (!current()) return null;
    final widget = _visibleControl(key)?.widget;
    if (widget != null && (accept?.call(widget) ?? true)) return widget;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return null;
}

/// A read-only instantaneous visible-control observation, used only to verify
/// dismissal of the exact hosted hybrid selection after its normal pointer tap.
bool hostedHybridControlVisible(
  String key, {
  required NativeBook book,
  required bool Function() current,
}) => _allowedHybrid(key, book, current) && _visibleControl(key) != null;

/// Synthetic Windows CI only: dispatch a real hit-tested Flutter pointer to
/// an actual visible production control. This is NOT physical mouse/OS input.
/// The caller must have independently verified the exact fixture bytes.
Future<bool> tapHostedReaderNavigation(
  String key, {
  required NativeBook book,
  required bool Function() current,
  VoidCallback? onPointerUp,
  double? sliderFraction,
}) async {
  final hybrid = _allowedHybrid(key, book, current) &&
      _hybridTapKeys.contains(key) && sliderFraction == null &&
      onPointerUp == null;
  final paper = _allowedPaper(key, book, current) &&
      sliderFraction == null && onPointerUp == null;
  if (!hybrid && !paper && (!_allowed(key, book, current) ||
      (sliderFraction != null &&
          (key != 'luma-page-preview-slider' ||
              !sliderFraction.isFinite ||
              sliderFraction <= .1 ||
              sliderFraction >= .9)) ||
      !const {
        'luma-reader-next',
        'luma-reader-previous',
        'luma-reader-position',
        'luma-page-preview-slider',
        'luma-page-preview-go',
      }.contains(key))) {
    return false;
  }
  for (var attempt = 0; attempt < 30 && current(); attempt++) {
    await WidgetsBinding.instance.endOfFrame;
    if (!current()) return false;
    final element = _visibleControl(key);
    if (element != null) {
      final widget = element.widget;
      final enabled = widget is IconButton
          ? widget.onPressed != null
          : widget is ButtonStyleButton
          ? widget.onPressed != null
          : widget is Slider
          ? widget.onChanged != null
          : true;
      final box = element.findRenderObject();
      if (enabled &&
          box is RenderBox &&
          box.attached &&
          box.hasSize &&
          box.size.width > 0 &&
          box.size.height > 0) {
        final point = box.localToGlobal(
          sliderFraction == null
              ? box.size.center(Offset.zero)
              : Offset(box.size.width * sliderFraction, box.size.height / 2),
        );
        final view = View.of(element);
        final size = view.physicalSize / view.devicePixelRatio;
        if (point.dx.isFinite &&
            point.dy.isFinite &&
            (Offset.zero & size).contains(point)) {
          final binding = GestureBinding.instance;
          final hit = HitTestResult();
          binding.hitTestInView(hit, point, view.viewId);
          if (hit.path.any((entry) => identical(entry.target, box))) {
            if (!current()) return false;
            final pointer = ++_probePointer;
            final device = pointer;
            binding.handlePointerEvent(
              PointerAddedEvent(
                viewId: view.viewId,
                pointer: pointer,
                device: device,
                position: point,
                kind: PointerDeviceKind.mouse,
              ),
            );
            binding.handlePointerEvent(
              PointerDownEvent(
                viewId: view.viewId,
                pointer: pointer,
                device: device,
                position: point,
                kind: PointerDeviceKind.mouse,
                buttons: kPrimaryButton,
              ),
            );
            await Future<void>.delayed(const Duration(milliseconds: 45));
            if (!current()) {
              binding.handlePointerEvent(
                PointerCancelEvent(
                  viewId: view.viewId,
                  pointer: pointer,
                  device: device,
                  position: point,
                  kind: PointerDeviceKind.mouse,
                ),
              );
            } else {
              onPointerUp?.call();
              binding.handlePointerEvent(
                PointerUpEvent(
                  viewId: view.viewId,
                  pointer: pointer,
                  device: device,
                  position: point,
                  kind: PointerDeviceKind.mouse,
                ),
              );
            }
            binding.handlePointerEvent(
              PointerRemovedEvent(
                viewId: view.viewId,
                pointer: pointer,
                device: device,
                position: point,
                kind: PointerDeviceKind.mouse,
              ),
            );
            return current();
          }
        }
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return false;
}
